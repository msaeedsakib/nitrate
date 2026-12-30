import AVFoundation
import CryptoKit

/// What was found in a working folder that is handed over.
struct Checked: Sendable {
    /// As they are in the file, without new IDs. Nothing when the file has mistakes.
    var contents: Contents?
    var given = Given(top: false, captionsValues: false, scenes: [], sounds: [])
    /// How long each sound and clip is, by its path.
    var lengths: [String: Double] = [:]
    /// Everything that is broken, in words for the agent.
    var problems: [String] = []
    /// The controls of the pages by the name of the scene, and `""` for the captions page.
    var controls: [String: [Control]] = [:]
}

@MainActor
enum HandOver {
    /// Finds everything that is broken in a working folder. After a problem it goes on with the rest wherever it can. When the
    /// task is cancelled, it stops with what it has found so far.
    static func check(
        folder: URL, video: Video, progress: ToolProgress, openLimit: Duration = .seconds(15),
        drawLimit: Duration = .seconds(10)
    ) async -> Checked {
        var checked = Checked()
        guard let data = try? Data(contentsOf: Contents.file(in: folder)) else {
            checked.problems = ["There is no video.json in \(folder.path)."]
            return checked
        }
        checked.problems = Contents.problems(in: data, shape: video.shape).map(\.words)
        if checked.problems.isEmpty {
            checked.contents = try? JSONDecoder().decode(Contents.self, from: data)
            checked.given = (try? Given.read(folder)) ?? checked.given
        }
        for (name, place) in VersionFolder.links
        where (try? FileManager.default.destinationOfSymbolicLink(atPath: folder.appending(path: name).path)) != place {
            checked.problems.append("`\(name)` has to be the link to `\(place)` that was in the working folder.")
        }
        guard let contents = checked.contents ?? Contents(readableIn: data, shape: video.shape) else { return checked }

        progress.report(0, "Opening the files")
        var opened: [NamedFile: OpenedFile] = [:]
        func open(_ path: String, as use: NamedFile.Use, for place: String) async {
            let named = NamedFile(path: path, use: use)
            let file = if let known = opened[named] { known } else { await named.open(in: folder) }
            opened[named] = file
            if let length = file.length { checked.lengths[path] = length }
            if let fault = file.fault { checked.problems.append("\(place): \(path) \(fault)") }
        }
        for scene in contents.scenes {
            if let clip = scene.clip {
                await open(clip, as: .clip, for: scene.place)
            } else if let page = scene.page {
                await open(page, as: .page, for: scene.place)
            }
        }
        for sound in contents.sounds { await open(sound.file, as: .sound, for: "sound \"\(sound.name)\"") }
        if let page = contents.captionsPage { await open(page, as: .page, for: Stage.captionsPage) }
        for thing in contents.top {
            if let file = thing.file, thing.type != .text {
                await open(file, as: thing.type == .clip ? .clip : .picture, for: "\(thing.type.rawValue) on top")
            }
        }
        for control in contents.controls {
            if let path = control.file { await open(path, as: .control, for: "control \"\(control.name)\"") }
        }

        let pages = PageCheck.all(of: contents).filter { opened[NamedFile(path: $0.path, use: .page)]?.fault == nil }
        for (index, page) in pages.enumerated() {
            if Task.isCancelled { return checked }
            progress.report(Double(index) / Double(pages.count), "Drawing the \(page.place)")
            let (controls, problems) = await page.run(
                folder: folder, contents: contents, openLimit: openLimit, drawLimit: drawLimit)
            checked.controls[page.scene] = controls
            checked.problems += problems
            for control in controls {
                var changed = control
                changed.value = page.values[control.name] ?? control.value
                for path in Set([control, changed].compactMap(\.file)).sorted() {
                    await open(path, as: .control, for: "\(page.place), control \"\(control.name)\"")
                }
            }
        }
        return checked
    }
}

// MARK: Files

/// A file that a `video.json` or a control names, and what it is used as.
private struct NamedFile: Hashable {
    enum Use {
        case page, sound, clip, picture, control
    }

    let path: String
    let use: Use

    @concurrent
    func open(in folder: URL) async -> OpenedFile {
        guard let file = VersionFolder.file(path, in: folder) else {
            return OpenedFile(fault: "is outside the video's folder.")
        }
        guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else {
            return OpenedFile(fault: "does not exist.")
        }
        guard FileManager.default.isReadableFile(atPath: file.path) else { return OpenedFile(fault: "could not be opened.") }
        do {
            switch use {
            case .page, .control:
                return OpenedFile()
            case .picture:
                return OpenedFile(fault: SmallPicture.read(file) == nil ? "is not a picture that can be shown." : nil)
            case .sound, .clip:
                guard try await plays(file) else {
                    return OpenedFile(fault: "has no \(use == .sound ? "sound" : "picture") that macOS can play.")
                }
                return OpenedFile(length: try await SoundMix.length(of: file))
            }
        } catch {
            return OpenedFile(fault: "could not be opened. \(error.localizedDescription)")
        }
    }

    private func plays(_ file: URL) async throws -> Bool {
        for track in try await AVURLAsset(url: file).loadTracks(withMediaType: use == .sound ? .audio : .video) {
            let (isPlayable, isEnabled) = try await track.load(.isPlayable, .isEnabled)
            if isPlayable, isEnabled { return true }
        }
        return false
    }
}

private struct OpenedFile {
    /// Why it cannot be used, in words that follow its path.
    var fault: String?
    var length: Double?
}

// MARK: Pages

/// The page of a scene or the captions page, which is drawn at some moments forwards and then backwards.
@MainActor
private struct PageCheck {
    /// The name of the scene, or `""` for the captions page.
    let scene: String
    let place: String
    let path: String
    let values: [String: ControlValue]
    /// Whole frames, in seconds from the start of the uncut scene, or of the video for the captions page.
    let moments: [Double]
    let captions: [ShownCaption]?

    /// Own clips have no page of their own.
    static func all(of contents: Contents) -> [PageCheck] {
        var pages: [PageCheck] = []
        for scene in contents.scenes where scene.clip == nil {
            guard let page = scene.page else { continue }
            pages.append(
                PageCheck(
                    scene: scene.name, place: scene.place, path: page, values: scene.values,
                    moments: moments(scene.length, fps: contents.fps), captions: nil))
        }
        if let page = contents.captionsPage {
            var contents = contents
            contents.giveIDs()
            let times = Times(contents)
            let captions = ShownCaption.all(in: contents, times)
            let first = captions.min { $0.from < $1.from }
            let middle = first.map { Frames.snap(($0.from + $0.to) / 2, fps: contents.fps) }
            pages.append(
                PageCheck(
                    scene: "", place: Stage.captionsPage, path: page, values: contents.captionsValues,
                    moments: Set(moments(times.length, fps: contents.fps) + [middle].compactMap(\.self)).sorted(),
                    captions: captions))
        }
        return pages
    }

    /// The start, a quarter, half, three quarters and the last frame.
    private static func moments(_ length: Double, fps: Int) -> [Double] {
        let last = Double(max(0, Frames.count(length, fps: fps) - 1))
        return Set([0, 0.25, 0.5, 0.75, 1].map { (last * $0).rounded() / Double(fps) }).sorted()
    }

    func run(
        folder: URL, contents: Contents, openLimit: Duration, drawLimit: Duration
    ) async -> (controls: [Control], problems: [String]) {
        let page = ScenePage(page: path, folder: folder, width: contents.width, height: contents.height)
        page.openLimit = openLimit
        page.drawLimit = drawLimit
        var window: OffscreenWindow?
        defer {
            page.close()
            window?.close()
        }

        /// What went wrong, and at which moments.
        var faults: [(message: String, moments: Set<Double>)] = []
        func note(_ message: String, at moment: Double? = nil) {
            let index = faults.firstIndex { $0.message == message } ?? faults.endIndex
            if index == faults.endIndex { faults.append((message, [])) }
            if let moment { faults[index].moments.insert(moment) }
        }
        do {
            window = try OffscreenWindow(page.view)
            try await page.open()
            try await page.set(contents.controls, values)
            if let captions { try await page.setCaptions(captions) }
            await draw(page, note)
        } catch {
            note(error.localizedDescription)
        }
        for error in page.errors { note(error) }
        for address in page.blocked { note("It tried to load \(address). Nothing is loaded from the internet.") }

        let problems = faults.map { message, moments in
            let times = moments.sorted().map(\.seconds).joined(separator: ", ")
            return "\(place)\(moments.isEmpty ? "" : ", at \(times) s"): \(message)"
        }
        return (page.controls, problems)
    }

    private func draw(_ page: ScenePage, _ note: (String, Double?) -> Void) async {
        var pictures: [Double: SHA256Digest] = [:]
        for moment in moments + moments.reversed() {
            do {
                try await page.draw(moment)
                let picture = await Self.digest(of: try await page.picture())
                if let before = pictures.updateValue(picture, forKey: moment), before != picture {
                    note("It gives another picture when it is drawn again. The same `t` must always give the same picture.", moment)
                }
            } catch {
                note(error.localizedDescription, moment)
                if page.isOver || Task.isCancelled { return }
            }
        }
    }

    @concurrent
    private nonisolated static func digest(of picture: CGImage) async -> SHA256Digest {
        SHA256.hash(data: picture.dataProvider?.data as Data? ?? Data())
    }
}

extension SceneItem {
    fileprivate var place: String { "scene \"\(name)\"" }
}

extension Control {
    /// The path it is set to, when it takes a file.
    fileprivate var file: String? {
        if type == .file, case .text(let path) = value { path } else { nil }
    }
}

// MARK: A video.json with mistakes

extension Contents {
    /// What can be read of a file with mistakes in it. Parts that cannot be read are left out.
    fileprivate init?(readableIn data: Data, shape: Shape) {
        guard let read = try? JSONDecoder().decode(Readable.self, from: data) else { return nil }
        self.init(
            width: shape.width, height: shape.height, fps: read.fps?.value == 60 ? 60 : 30,
            controls: read.controls?.parts.filter { $0.takes($0.value) } ?? [], scenes: read.scenes?.parts ?? [],
            sounds: read.sounds?.parts ?? [], captions: read.captions?.parts ?? [], captionsPage: read.captionsPage?.value,
            captionsValues: read.captionsValues?.value ?? [:], top: read.top?.parts ?? [])
    }
}

private struct Readable: Decodable {
    let fps: Attempt<Double>?
    let controls: Parts<Control>?
    let scenes: Parts<SceneItem>?
    let sounds: Parts<Sound>?
    let captions: Parts<Caption>?
    let captionsPage: Attempt<String>?
    let captionsValues: Attempt<[String: ControlValue]>?
    let top: Parts<Top>?
}

private struct Attempt<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: any Decoder) {
        value = try? Value(from: decoder)
    }
}

private struct Parts<Part: Decodable>: Decodable {
    let parts: [Part]

    init(from decoder: any Decoder) {
        parts = (try? [Attempt<Part>](from: decoder))?.compactMap(\.value) ?? []
    }
}
