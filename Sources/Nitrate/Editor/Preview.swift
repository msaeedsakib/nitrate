import AVFoundation
import AppKit

/// How much of their pixels scenes with `quality(q)` draw in the preview.
enum Resolution: String, CaseIterable, Sendable {
    case full, half, quarter

    var quality: Double {
        switch self {
        case .full: 1
        case .half: 0.5
        case .quarter: 0.25
        }
    }
}

/// Something in a video, by its `id`.
enum Selection: Hashable, Sendable {
    case scene(String), sound(String), caption(String), top(String)
}

/// Plays a video from its pages, which lie over each other as `Stage` draws them, and its sounds. The folder is that of a
/// version. Only the pages around the present moment are open. It has to be closed when it is not needed any more.
@MainActor @Observable
final class Preview {
    /// How many seconds before they show pages are opened.
    private static let ahead = 4.0
    /// How long playing waits for the pages that show.
    private static let patience = Duration.seconds(2)
    /// How many seconds pages and player get to start at the same time.
    private static let lead = 0.1

    private(set) var contents: Contents
    /// Where sounds end is right once `lengths` are known.
    private(set) var times: Times
    /// How long the sounds and clips are, by their path. Nothing until they were opened.
    private(set) var lengths: [String: Double]?
    /// How long the files of the clips on top are, whose sound can end earlier.
    private(set) var clipLengths: [String: Double] = [:]
    /// Where the things on top are in the picture, by their `id`.
    private(set) var drawn: [String: DrawnThing] = [:]
    private(set) var playing = false
    /// What the pages that stopped working said, by the `id` of the scene, `Stage.captionsPage` or `Stage.ownPage`.
    private(set) var failures: [String: String] = [:]
    /// Why the video plays without sound.
    private(set) var soundProblem: String?
    var resolution = Resolution.full {
        didSet { update() }
    }

    @ObservationIgnored let view: PreviewView

    private var still = 0.0
    /// When the video was at `still`, while it moves on by itself.
    private var since: Date?

    @ObservationIgnored private let folder: URL
    /// All pages of the video, from the bottom up.
    @ObservationIgnored private var sheets: [(key: String, content: PreviewPage.Content)] = []
    @ObservationIgnored private var pages: [String: PreviewPage] = [:]
    @ObservationIgnored private var failed: [String: PreviewPage.Content] = [:]
    @ObservationIgnored private var knownControls: [String: [Control]] = [:]
    @ObservationIgnored private var fonts: [String: ShownThing.FontFile] = [:]
    @ObservationIgnored private var run: Task<Void, any Error>?
    @ObservationIgnored private let player = SoundPlayer(muted: Places.current.hidden)
    @ObservationIgnored private var sound: SoundMix?
    @ObservationIgnored private var soundWork: Task<Void, Never>?
    @ObservationIgnored private var isClosed = false

    init(folder: URL, contents: Contents) {
        self.folder = folder
        self.contents = contents
        times = Times(contents)
        view = PreviewView(width: contents.width, height: contents.height)
        sheets = makeSheets()
        view.windowChanged = { [weak self] in self?.update() }
        view.windowCloses = { [weak self] in self?.pause() }
        openSounds()
    }

    /// The time of the frame that shows.
    var time: Double {
        guard let since else { return still }
        return frame(at: still + max(0, Date.now.timeIntervalSince(since)))
    }

    /// The time of the last frame.
    var end: Double {
        Frames.last(times.length, fps: contents.fps)
    }

    func play() {
        if playing || isClosed { return }
        if still >= end { still = 0 }
        playing = true
        start()
    }

    func pause() {
        run?.cancel()
        player.stop()
        still = time
        since = nil
        playing = false
        update()
    }

    func jump(to t: Double) {
        still = frame(at: t)
        since = nil
        if playing { start() } else { update() }
    }

    func step(_ frames: Int) {
        if playing { pause() }
        jump(to: Frames.snap(time, fps: contents.fps) + Double(frames) / Double(contents.fps))
    }

    /// Takes edited contents of the same version.
    func show(_ new: Contents) {
        let old = contents
        contents = new
        times = Times(new, lengths: lengths ?? [:])
        sheets = makeSheets()
        for (key, content) in failed where sheets.first(where: { $0.key == key })?.content != content {
            failed[key] = nil
            failures[key] = nil
        }
        // Not for every step of a drag.
        if new.heard != old.heard { openSounds(after: .milliseconds(200)) }
        if new.volumes != old.volumes {
            sound?.takeVolumes(of: new)
            if let sound { player.takeVolumes(of: sound) }
        }
        if time > end || times.length != Times(old).length { jump(to: min(time, end)) } else { update() }
    }

    /// Says how long a file is that comes with the next edit, so that it does not reach to the end at first.
    func know(_ length: Double, of file: String) {
        lengths?[file] = length
        clipLengths[file] = length
    }

    /// How far the end of a sound or of a clip on top can be pulled, by the path of its file.
    func lengths(for part: Selection) -> [String: Double] {
        if case .top = part { clipLengths } else { lengths ?? [:] }
    }

    /// Waits until the present moment is drawn and `lengths` are known, but not for ever.
    func ready() async {
        await wait { isDrawn && lengths != nil }
    }

    func close() {
        isClosed = true
        run?.cancel()
        soundWork?.cancel()
        playing = false
        since = nil
        player.stop()
        player.take(nil)
        pages.values.forEach { $0.close() }
        pages = [:]
    }

    // MARK: Asking the pages

    /// What a click at a point selects, in pixels of the video from its upper left corner, and the control it leads to.
    func hit(at point: CGPoint) async -> (thing: Selection, control: String?)? {
        let now = time
        let caption = times.captions.filter { $0.plays(at: now) }.max { $0.start < $1.start }.map { Selection.caption($0.id) }
        let scene = times.scenes(at: now).last
        func ask(_ key: String) async -> Hit {
            guard let page = pages[key], page.isOpen else { return .nothing }
            return (try? await page.page.hit(at: point)) ?? .nothing
        }

        if let caption, contents.captionsPage != nil {
            switch await ask(Stage.captionsPage) {
            case .nothing: break
            case .something: return (caption, nil)
            case .control(let name): return (caption, name)
            }
        }
        switch await ask(Stage.ownPage) {
        case .control(let id): return (.top(id), nil)
        case .something: if let caption { return (caption, nil) }
        case .nothing: break
        }
        guard let scene else { return nil }
        // An own clip fills its scene and has no controls.
        if case .control(let name) = await ask(scene.id), name != scene.id { return (.scene(scene.id), name) }
        return (.scene(scene.id), nil)
    }

    /// The controls of a scene, or those of the captions page, also when its page is not open.
    func controls(of scene: String?) async throws -> [Control] {
        let key = scene ?? Stage.captionsPage
        guard let path = sheets.first(where: { $0.key == key })?.content.page, path != Resources.ownPage else { return [] }
        if let known = knownControls[path] { return known }
        if let page = pages[key], page.isOpen {
            knownControls[path] = page.page.controls
            return page.page.controls
        }
        let page = ScenePage(page: path, folder: folder, width: contents.width, height: contents.height)
        defer { page.close() }
        let window = try OffscreenWindow(page.view)
        defer { window.close() }
        try await page.open()
        knownControls[path] = page.controls
        return page.controls
    }

    // MARK: Playing

    private func frame(at t: Double) -> Double {
        let fps = Double(contents.fps)
        return min(max(0, ((t + Frames.tolerance) * fps).rounded(.down) / fps), end)
    }

    private func wait(until isDone: () -> Bool) async {
        let limit = ContinuousClock.now + Self.patience
        while !isDone(), ContinuousClock.now < limit, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
    }

    /// Lets pages and player begin anew at `still`, once both are there.
    private func start() {
        run?.cancel()
        player.stop()
        since = nil
        update()
        run = Task {
            var isPrepared = false
            let sound = Task {
                await soundWork?.value
                await player.prepare(at: still)
                isPrepared = true
            }
            defer { sound.cancel() }
            await wait { isPrepared && isDrawn }
            try Task.checkCancellation()
            player.start(at: still, when: CMClock.hostTimeClock.time + CMTime(Self.lead))
            since = .now + Self.lead
            while time < end {
                update()
                try await Task.sleep(for: .seconds(min(0.25, max(0.01, end - time))))
            }
            // The last frame is seen as long as the others.
            try await Task.sleep(for: .seconds(1 / Double(contents.fps)))
            pause()
        }
    }

    private func openSounds(after pause: Duration = .zero) {
        soundWork?.cancel()
        soundWork = Task { [contents] in
            do {
                try await Task.sleep(for: pause)
                for case let path? in contents.top.filter({ $0.type == .clip }).map(\.file) where clipLengths[path] == nil {
                    guard let file = VersionFolder.file(path, in: folder) else { continue }
                    clipLengths[path] = try? await OwnFile.length(file)
                }
                var mix = try await SoundMix.make(contents, folder: folder)
                try Task.checkCancellation()
                // They can be others by now.
                mix.takeVolumes(of: self.contents)
                player.take(mix)
                // Something that was removed can come back.
                (sound, soundProblem) = (mix, nil)
                lengths = (lengths ?? [:]).merging(mix.lengths) { $1 }
            } catch {
                if Task.isCancelled { return }
                player.take(nil)
                (sound, lengths, soundProblem) = (nil, lengths ?? [:], error.localizedDescription)
            }
            times = Times(self.contents, lengths: lengths ?? [:])
            if since != nil { jump(to: time) }
        }
    }

    // MARK: Pages

    private func makeSheets() -> [(key: String, content: PreviewPage.Content)] {
        let frames = Frames.count(times.length, fps: contents.fps)
        func span(_ start: Double, _ end: Double, _ skip: Double) -> Span {
            Span(start: start, end: end, skip: skip, fps: contents.fps, frames: frames)
        }
        let whole = span(0, times.length, 0)
        var sheets = times.scenes.compactMap { placed -> (key: String, content: PreviewPage.Content)? in
            guard let scene = contents.scenes.first(where: { $0.id == placed.id }) else { return nil }
            let span = span(placed.start, placed.end, placed.skip)
            if scene.clip != nil {
                return (scene.id, PreviewPage.Content(page: Resources.ownPage, span: span, things: [.scene(scene)]))
            }
            let page = scene.page ?? ""
            return (scene.id, PreviewPage.Content(page: page, span: span, controls: contents.controls, values: scene.values))
        }
        let captions = ShownCaption.all(in: contents, times)
        let ownCaptions = contents.captionsPage == nil ? captions : []
        if !times.top.isEmpty || !ownCaptions.isEmpty {
            fonts = ShownThing.FontFile.all(in: contents, folder: folder, known: fonts)
            let things = ShownThing.all(in: contents, times, fonts: fonts)
            sheets.append(
                (Stage.ownPage,
                    PreviewPage.Content(page: Resources.ownPage, span: whole, things: things, captions: ownCaptions)))
        }
        if let page = contents.captionsPage {
            sheets.append(
                (Stage.captionsPage,
                    PreviewPage.Content(
                        page: page, span: whole, controls: contents.controls, values: contents.captionsValues,
                        captions: captions)))
        }
        return sheets
    }

    /// The scenes at this moment, the next two if they come soon, and the one before when it is still open.
    private func isNeeded(_ key: String, at now: Double) -> Bool {
        guard let index = times.scenes.firstIndex(where: { $0.id == key }) else { return true }
        let showing = times.scenes.indices.filter { times.scenes[$0].plays(at: now) }
        guard let first = showing.first, let last = showing.last else { return false }
        if index < first { return index == first - 1 && pages[key] != nil }
        return index <= last || (index <= last + 2 && times.scenes[index].start < now + Self.ahead)
    }

    private var isDrawn: Bool {
        guard view.window != nil else { return false }
        let now = time
        return !sheets.contains { key, content in
            content.span.start <= now + Frames.tolerance && now < content.span.end && pages[key]?.isBusy == true
        }
    }

    /// Opens and closes pages and tells each what to show.
    private func update() {
        guard !isClosed, view.window != nil else { return }
        let now = time
        let moment = PreviewPage.Moment(time: still, since: since)
        let needed = sheets.enumerated().filter { isNeeded($0.element.key, at: now) && failed[$0.element.key] == nil }
        for (key, page) in pages {
            let sheet = needed.first { $0.element.key == key }?.element.content
            if sheet?.page != page.path { close(key) }
        }
        for (index, (key, content)) in needed {
            if let page = pages[key] {
                page.show(content, quality: resolution.quality, at: moment)
            } else {
                let page = ScenePage(page: content.page, folder: folder, width: contents.width, height: contents.height)
                view.add(page.view)
                pages[key] = PreviewPage(
                    page, content, quality: resolution.quality, at: moment,
                    drawn: key == Stage.ownPage ? { [weak self] in self?.take($0) } : nil
                ) { [weak self] message in
                    self?.close(key)
                    self?.failed[key] = self?.sheets.first { $0.key == key }?.content
                    self?.failures[key] = message
                }
            }
            pages[key]?.page.view.layer?.zPosition = Double(index)
        }
    }

    private func take(_ things: [DrawnThing]) {
        let new = Dictionary(uniqueKeysWithValues: things.map { ($0.id, $0) })
        if new != drawn { drawn = new }
    }

    private func close(_ key: String) {
        pages.removeValue(forKey: key)?.close()
    }
}

/// Holds the pages at the size of the video and shows them at its own size. The pages keep the pixels of the video, and the
/// Mac scales what they have drawn. A `pageZoom` would make them draw anew at every size, and some font sizes wrong.
final class PreviewView: NSView {
    var windowChanged = {}
    var windowCloses = {}
    private let pages = NSView()
    private let size: NSSize

    init(width: Int, height: Int) {
        size = NSSize(width: width, height: height)
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.backgroundColor = .black
        clipsToBounds = true
        addSubview(pages)
    }

    required init?(coder: NSCoder) { nil }

    func add(_ page: NSView) {
        pages.addSubview(page)
    }

    override func layout() {
        super.layout()
        pages.frame = bounds
        pages.setBoundsSize(size)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        if let window {
            NotificationCenter.default.addObserver(
                self, selector: #selector(close), name: NSWindow.willCloseNotification, object: window)
        }
        windowChanged()
    }

    @objc private func close() { windowCloses() }
}

extension Contents {
    /// Everything that has to do with what is heard, apart from how loud it is.
    fileprivate var heard: Contents {
        var heard = self
        (heard.controls, heard.captions, heard.captionsPage, heard.captionsValues) = ([], [], nil, [:])
        heard.top.removeAll { $0.type != .clip }
        for index in heard.sounds.indices { heard.sounds[index].volume = 1 }
        for index in heard.scenes.indices { (heard.scenes[index].values, heard.scenes[index].volume) = ([:], 1) }
        for index in heard.top.indices {
            (heard.top[index].x, heard.top[index].y, heard.top[index].width, heard.top[index].volume) = (0, 0, nil, 1)
        }
        return heard
    }
}
