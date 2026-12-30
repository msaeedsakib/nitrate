import WebKit

/// What is at a point of a page.
enum Hit: Hashable, Sendable {
    /// The page is transparent there.
    case nothing
    case something
    /// Something that belongs to the control of this name.
    case control(String)
}

/// What went wrong in a page, in words for the agent.
struct SceneProblem: LocalizedError, Hashable {
    let errorDescription: String?

    init(_ message: String) {
        errorDescription = message
    }
}

/// When a page shows in a video, in seconds from its start.
struct Span: Hashable {
    let start: Double
    let end: Double
    /// The time in the page itself at `start`.
    let skip: Double
    let fps: Int
    /// How many frames the video has.
    let frames: Int
}

/// The page of a scene or the captions page. The folder is that of a version. The view needs a window before `open`, and
/// the page has to be closed when it is not needed any more.
@MainActor
final class ScenePage: NSObject {
    let view: WKWebView
    /// Known once the page is open.
    private(set) var controls: [Control] = []
    /// What the page did wrong, also when it went on working.
    private(set) var errors: [String] = []
    /// The addresses outside the video's folder that the page tried to load.
    private(set) var blocked: [String] = []
    var openLimit = Duration.seconds(15)
    var drawLimit = Duration.seconds(10)

    private let page: String
    private let width: Int
    private let height: Int
    private let scripts = WKUserContentController()
    /// Why the page cannot be opened.
    private var broken: SceneProblem?
    private var crashed = false
    private var isLate = false
    /// Whether a page can be told that a pixel is a point, also in a window of a Retina screen. Its pixels are then those of
    /// the video, however large the view is shown. The method is not documented.
    private static let isExact = WKWebView.instancesRespond(to: Selector(("_setOverrideDeviceScaleFactor:")))
    /// What a view has once it is made. Copies share what WebKit knows of the Mac's fonts; to find that out anew for every
    /// page keeps the app still for 50 ms, and the pages that play with it.
    private static let common = WKWebView().configuration
    /// After a crash or a time limit nothing more can be asked of the page.
    var isOver: Bool { crashed || isLate }

    init(page: String, folder: URL, width: Int, height: Int) {
        self.page = page.hasPrefix("/") ? page : "/\(page)"
        self.width = width
        self.height = height
        let files = SceneFiles(folder: folder)
        scripts.addUserScript(
            WKUserScript(source: Resources.sceneScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let configuration = Self.common.copy() as! WKWebViewConfiguration
        configuration.userContentController = scripts
        configuration.setURLSchemeHandler(files, forURLScheme: "scene")
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .audio
        configuration.preferences.inactiveSchedulingPolicy = .none
        view = PageView(frame: NSRect(x: 0, y: 0, width: width, height: height), configuration: configuration)
        view.setValue(false, forKey: "drawsBackground")
        if Self.isExact { view.setValue(1, forKey: "overrideDeviceScaleFactor") }
        view.underPageBackgroundColor = .clear
        super.init()
        files.failed = { [weak self] in self?.note("\($0) could not be loaded.") }
        scripts.add(self, name: "nitrate")
        view.navigationDelegate = self
    }

    /// Loads the page and waits until it is ready.
    func open() async throws {
        scripts.add(try await Self.internetBlock())
        var address = URLComponents()
        address.scheme = "scene"
        address.host = "video"
        address.path = page
        guard let address = address.url else { throw SceneProblem("\(page) is not a path.") }

        view.load(URLRequest(url: address))
        let late = "The page was not ready within \(openLimit.words). It has to set `window.scene` when everything has loaded."
        try await within(openLimit, or: late) { [self] in
            // Asking fails while there is no page yet.
            let question = "return await __nitrate('isReady')"
            while (try? await view.callAsyncJavaScript(question, contentWorld: .page)) as? Bool != true {
                if let broken { throw broken }
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        if let broken { throw broken }
        try await readControls()
    }

    /// Changes a control. The next `draw` shows it.
    func set(_ name: String, _ value: ControlValue) async throws {
        let value: Any =
            switch value {
            case .text(let text): text
            case .number(let number): number
            }
        try await call("set", name, value)
    }

    /// Gives the page the controls of the whole video and then its own that were changed. A value whose control is gone or
    /// does not take it any more is left out.
    func set(_ shared: [Control], _ values: [String: ControlValue]) async throws {
        for control in shared { try await set(control.name, control.value) }
        for control in controls {
            if let value = values[control.name], control.takes(value) { try await set(control.name, value) }
        }
    }

    func setCaptions(_ captions: [ShownCaption]) async throws {
        try await call("set", "captions", captions.map { ["text": $0.text, "from": $0.from, "to": $0.to] })
    }

    /// Only the app's own page takes them.
    func setThings(_ things: [ShownThing]) async throws {
        try await call("set", "things", JSONSerialization.jsonObject(with: JSONEncoder().encode(things)))
    }

    /// Where the things are, also those that do not show at this moment. A clip has its height once it was drawn.
    func drawnThings() async throws -> [DrawnThing] {
        guard let list = try await call("things") as? String else { return [] }
        return try JSONDecoder().decode([DrawnThing].self, from: Data(list.utf8))
    }

    /// Moves the page to a moment, in seconds from its own start.
    func draw(_ t: Double) async throws {
        try await call("draw", t)
    }

    /// Moves the page to a moment of the video, where it shows only within its span. With `since`, the time at which the
    /// video was at that moment, it plays on by itself from there, until it is placed again.
    func place(_ t: Double, in span: Span, since: Date?) async throws {
        let span: [String: Any] = [
            "start": span.start, "end": span.end, "skip": span.skip, "fps": span.fps, "frames": span.frames,
        ]
        try await call("place", t, span, since.map { $0.timeIntervalSince1970 * 1000 } ?? NSNull())
    }

    /// Throws what went wrong since the page plays.
    func follow() async throws {
        try await call("follow")
    }

    /// How much of its pixels a scene draws in each direction, when it offers that.
    func quality(_ q: Double) async throws {
        try await call("quality", q)
    }

    /// The page as it was drawn last. Where it is transparent, the picture is too.
    func picture() async throws -> CGImage {
        try await picture(of: view.bounds, width: width)
    }

    /// The point is in pixels of the video, from its upper left corner.
    func hit(at point: CGPoint) async throws -> Hit {
        let scale = view.bounds.width / Double(width)
        let around = CGRect(x: point.x - 8, y: point.y - 8, width: 16, height: 16)
            .intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !around.isEmpty else { return .nothing }
        let picture = try await picture(
            of: around.applying(CGAffineTransform(scaleX: scale, y: scale)), width: Int(around.width.rounded(.up)))
        guard picture.isPainted else { return .nothing }
        guard let control = try await call("control", point.x, point.y) as? String else { return .something }
        return .control(control)
    }

    /// Ends the page's process too, since one that never comes back from a script would go on for ever.
    func close() {
        view.navigationDelegate = nil
        scripts.removeAllScriptMessageHandlers()
        view.removeFromSuperview()
        let end = Selector(("_killWebContentProcessAndResetState"))
        if view.responds(to: end) { view.perform(end) }
    }

    // MARK: Talking to the page

    @discardableResult
    private func call(_ name: String, _ values: Any...) async throws -> Any? {
        if crashed { throw SceneProblem(Self.crash) }
        let known = ["place", "follow"].contains(name) ? "draw" : name
        let answer = try await within(drawLimit, or: "`\(known)` did not end within \(drawLimit.words).") { [view] in
            JavaScriptValue(
                value: try await view.callAsyncJavaScript(
                    "return await __nitrate(name, ...values)", arguments: ["name": name, "values": values],
                    contentWorld: .page))
        }
        return answer.value
    }

    /// WebKit does not break off what it was asked to do. When it takes too long it goes on, and nobody waits for it.
    private func within<Answer>(
        _ limit: Duration, or late: String, _ work: @escaping @MainActor () async throws -> Answer
    ) async throws -> Answer {
        let (answers, answer) = AsyncThrowingStream.makeStream(of: Answer.self)
        let work = Task {
            do { answer.yield(try await work()) } catch { answer.finish(throwing: Self.problem(error)) }
        }
        let clock = Task {
            try await Task.sleep(for: limit)
            isLate = true
            answer.finish(throwing: SceneProblem(late))
        }
        defer {
            work.cancel()
            clock.cancel()
        }
        for try await answer in answers { return answer }
        throw CancellationError()
    }

    /// The page's own words for its error. When a page crashes, WebKit says that it cannot give what the script returned.
    private static func problem(_ error: any Error) -> any Error {
        let crashes: [WKError.Code?] = [.webContentProcessTerminated, .javaScriptResultTypeIsUnsupported]
        if let error = error as? WKError, crashes.contains(error.code) { return SceneProblem(crash) }
        let message = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
        return message.map(SceneProblem.init) ?? error
    }

    private func readControls() async throws {
        guard let list = try await call("controls") as? String else { return }
        let read = Control.read(Data(list.utf8))
        controls = read.controls
        for problem in read.problems { note(problem.words) }
    }

    private func note(_ error: String) {
        if !errors.contains(error) { errors.append(error) }
    }

    private func picture(of part: CGRect, width: Int) async throws -> CGImage {
        let configuration = WKSnapshotConfiguration()
        configuration.rect = part
        let scale = Self.isExact ? 1 : view.window?.backingScaleFactor ?? 1
        configuration.snapshotWidth = NSNumber(value: Double(width) / scale)
        if crashed { throw SceneProblem(Self.crash) }
        return try await within(drawLimit, or: "There was no picture of the page within \(drawLimit.words).") { [view] in
            let picture = try await view.takeSnapshot(configuration: configuration)
            guard let picture = picture.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                throw SceneProblem("There is no picture of the page.")
            }
            return picture
        }
    }

    private static let crash = "The page crashed."

    private static var block: WKContentRuleList?

    private static func internetBlock() async throws -> WKContentRuleList {
        if let block { return block }
        let rules = ["^https?:", "^wss?:", "^file:"].map {
            #"{ "trigger": { "url-filter": "\#($0)" }, "action": { "type": "block" } }"#
        }
        let store = WKContentRuleListStore(url: .temporaryDirectory.appending(path: "Nitrate rules"))
        block = try await store?.compileContentRuleList(
            forIdentifier: "internet", encodedContentRuleList: "[\(rules.joined(separator: ","))]")
        guard let block else { throw SceneProblem("The internet could not be blocked for the page.") }
        return block
    }
}

extension ScenePage: WKScriptMessageHandler, WKNavigationDelegate {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let note = message.body as? [String], note.count == 2 else { return }
        switch note[0] {
        case "blocked": noteBlocked(note[1])
        case "thrown": fail(note[1])
        default: self.note(note[1])
        }
    }

    /// A page stays on addresses of its own.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let address = action.request.url else { return .cancel }
        if ["scene", "about", "blob", "data"].contains(address.scheme) { return .allow }
        noteBlocked(address.absoluteString)
        return .cancel
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        fail("\(page) could not be loaded.")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        crashed = true
        fail(Self.crash)
    }

    private func noteBlocked(_ address: String) {
        if !blocked.contains(address) { blocked.append(address) }
    }

    private func fail(_ message: String) {
        note(message)
        broken = broken ?? SceneProblem(message)
    }
}

/// Keeps the mouse, the keys and dropped files away from the page, which would change what it shows.
private final class PageView: WKWebView {
    override var acceptsFirstResponder: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func addTrackingArea(_ area: NSTrackingArea) {}
    override func removeTrackingArea(_ area: NSTrackingArea) {}
    override func registerForDraggedTypes(_ types: [NSPasteboard.PasteboardType]) {}
}

/// What JavaScript gives back. It stays on the main thread.
private struct JavaScriptValue: @unchecked Sendable {
    let value: Any?
}

extension Duration {
    fileprivate var words: String { "\(components.seconds) seconds" }
}

extension CGImage {
    /// Whether any pixel is not fully transparent.
    fileprivate var isPainted: Bool {
        var alpha = [UInt8](repeating: 0, count: width * height)
        alpha.withUnsafeMutableBytes {
            let context = CGContext(
                data: $0.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
            context?.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return alpha.contains { $0 > 0 }
    }
}
