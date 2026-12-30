import Foundation
import LocalHTTP
import Synchronization

/// A server on this Mac that answers in place of Google AI Studio, as far as the app uses it.
///
/// The program `standin` is told how to behave with `POST /standin?refuse=<key>&fail=<status>&reason=<text>&break&slow=<seconds>`,
/// `models=<name>,<name>`, `takes=<seconds>` and `gives-up=<text>`; what is left out is as at the start. `GET /standin` lists
/// what was sent.
public final class StandIn: Sendable {
    public struct Behavior: Sendable {
        /// Keys that are not accepted.
        public var refuses: Set<String> = []
        /// Every request fails with this.
        public var failure: (status: Int, reason: String)?
        /// Every connection is broken off in the middle of the answer.
        public var breaksOff = false
        /// How long every answer takes.
        public var delay = Duration.zero
        /// None of them is a model of Google's.
        public var models = [
            "madeup-8-embedding-gemini", "madeup-8.9-gemini", "madeup-8.10-gemini", "madeup-9-preview-gemini",
            "madeup-8.10-lite-gemini", "madeup-3-banana", "madeup-2-image", "madeup-1.2-omni", "madeup-3-preview-veo",
            "madeup-8.1-tts-gemini", "madeup-4-lyria", "madeup-4-short-lyria", "madeup-1-transcribe", "madeup-7-gemma",
        ]
        /// How many models a page of the list has at most.
        public var pageSize = 1000
        /// How long something takes that is made in the background.
        public var takes = Duration.zero
        /// Why what is made in the background fails.
        public var givesUp: String?

        public init() {}
    }

    /// Something that was made in the background.
    private struct Work {
        let began = ContinuousClock.now
        let output: Output
    }

    private struct Output {
        let type: String
        let mimeType: String
        let data: Data
        /// Whether it is given as the address of a file.
        let isFile: Bool
    }

    private struct State {
        var behavior = Behavior()
        var requests: [Request] = []
        var works: [String: Work] = [:]
    }

    private let state = Mutex(State())
    private let listener = Mutex<HTTPListener?>(nil)

    public init() {}

    public var behavior: Behavior {
        get { state.withLock { $0.behavior } }
        set { state.withLock { $0.behavior = newValue } }
    }

    /// What it was sent, oldest first.
    public var requests: [Request] { state.withLock { $0.requests } }

    /// Takes a free port when none is given, and gives its address.
    public func start(port: UInt16? = nil) async throws -> URL {
        let listener = HTTPListener(port: port) { [weak self] in await self?.answer($0) ?? Response(status: 503) }
        self.listener.withLock { $0 = listener }
        return try await URL(string: "http://127.0.0.1:\(listener.start())")!
    }

    public func stop() {
        listener.withLock { $0?.stop() }
    }

    private func answer(_ request: Request) async -> Response {
        if request.path == "/standin" { return control(request) }
        let behavior = state.withLock { state in
            state.requests.append(request)
            return state.behavior
        }
        try? await Task.sleep(for: behavior.delay)
        if behavior.breaksOff {
            return Response(status: 200, body: .parts(AsyncThrowingStream { parts in
                parts.yield(Data("{".utf8))
                parts.finish(throwing: CancellationError())
            }))
        }
        if let (status, reason) = behavior.failure { return .error(status, reason) }
        guard let key = request.headers["x-goog-api-key"], !behavior.refuses.contains(key) else {
            return .error(400, "API key not valid. Please pass a valid API key.")
        }
        let name = request.path.split(separator: "/").last.map(String.init) ?? ""
        switch (request.method, request.path) {
        case ("GET", "/v1beta/models"): return models(request, behavior)
        case ("POST", "/v1beta/interactions"): return await interact(request)
        case ("GET", "/v1beta/interactions/\(name)"): return work(name, behavior)
        case ("GET", "/v1beta/files/\(name)"): return file(name)
        default: return .error(404, "The stand-in does not know \(request.method) \(request.path).")
        }
    }

    private func models(_ request: Request, _ behavior: Behavior) -> Response {
        let size = min(request.query["pageSize"].flatMap { Int($0) } ?? 50, behavior.pageSize)
        let start = request.query["pageToken"].flatMap { Int($0) } ?? 0
        let page = behavior.models.dropFirst(start).prefix(size)
        var answer: [String: Any] = ["models": page.map { ["name": "models/\($0)"] }]
        if start + size < behavior.models.count { answer["nextPageToken"] = "\(start + size)" }
        return .json(200, answer)
    }

    // MARK: Interactions

    private func interact(_ request: Request) async -> Response {
        guard let body = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
            let format = body["response_format"] as? [String: Any], let output = try? await output(body, format)
        else { return .error(400, "Request contains an invalid argument.") }
        let id = "v1_\(UUID().uuidString)"
        guard body["background"] as? Bool == true else { return .json(200, completed(id, output)) }
        state.withLock { $0.works[id] = Work(output: output) }
        return .json(200, ["id": id, "status": "in_progress", "object": "interaction"])
    }

    private func output(_ body: [String: Any], _ format: [String: Any]) async throws -> Output? {
        let isFile = format["delivery"] as? String == "uri"
        switch format["type"] as? String {
        case "image":
            let transparent = format["background"] as? String == "transparent"
            let picture = try Self.picture(ratio: format["aspect_ratio"] as? String ?? "1:1", transparent: transparent)
            return Output(type: "image", mimeType: transparent ? "image/png" : "image/jpeg", data: picture, isFile: isFile)
        case "video":
            let seconds = (format["duration"] as? String).flatMap { Int($0.dropLast()) } ?? 10
            let clip = try await Self.clip(seconds: seconds, vertical: format["aspect_ratio"] as? String != "16:9")
            return Output(type: "video", mimeType: "video/mp4", data: clip, isFile: isFile)
        case "audio":
            let texts = (body["input"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined()
            let seconds = texts.firstMatch(of: /Length: (\d+) seconds/).flatMap { Int($0.1) } ?? 60
            return Output(type: "audio", mimeType: "audio/wav", data: Self.sound(seconds: seconds), isFile: isFile)
        default: return nil
        }
    }

    private func completed(_ id: String, _ output: Output) -> [String: Any] {
        var content = ["type": output.type, "mime_type": output.mimeType]
        if output.isFile {
            content["uri"] = "https://generativelanguage.googleapis.com/v1beta/files/\(id):download?alt=media"
        } else {
            content["data"] = output.data.base64EncodedString()
        }
        return [
            "id": id, "status": "completed", "object": "interaction",
            "steps": [
                ["type": "thought", "content": [["type": "thought", "text": "Hm."]]],
                ["type": "model_output", "content": [content]],
            ],
        ]
    }

    private func work(_ id: String, _ behavior: Behavior) -> Response {
        guard let work = state.withLock({ $0.works[id] }) else { return .error(404, "Requested entity was not found.") }
        if work.began.duration(to: .now) < behavior.takes {
            return .json(200, ["id": id, "status": "in_progress", "object": "interaction"])
        }
        if let reason = behavior.givesUp {
            return .json(200, ["id": id, "status": "failed", "errors": [["code": "safety", "message": reason]]])
        }
        return .json(200, completed(id, work.output))
    }

    private func file(_ name: String) -> Response {
        let parts = name.split(separator: ":")
        guard let work = state.withLock({ $0.works[String(parts[0])] }) else {
            return .error(404, "Requested entity was not found.")
        }
        if parts.last == "download" {
            return Response(status: 200, headers: ["Content-Type": work.output.mimeType], body: .whole(work.output.data))
        }
        return .json(200, ["name": "files/\(name)", "state": "ACTIVE"])
    }

    // MARK: The program

    private func control(_ request: Request) -> Response {
        if request.method == "GET" {
            return .json(200, requests.map {
                [
                    "method": $0.method, "path": $0.path, "query": $0.query, "headers": $0.headers,
                    "body": String(decoding: $0.body, as: UTF8.self),
                ]
            })
        }
        var behavior = Behavior()
        behavior.refuses = Set([request.query["refuse"]].compactMap { $0 })
        if let status = request.query["fail"].flatMap({ Int($0) }) {
            behavior.failure = (status, request.query["reason"] ?? "The stand-in was told to fail.")
        }
        behavior.breaksOff = request.query["break"] != nil
        behavior.delay = .seconds(request.query["slow"].flatMap { Double($0) } ?? 0)
        if let models = request.query["models"] { behavior.models = models.split(separator: ",").map(String.init) }
        behavior.takes = .seconds(request.query["takes"].flatMap { Double($0) } ?? 0)
        behavior.givesUp = request.query["gives-up"]
        self.behavior = behavior
        return Response(status: 200)
    }
}

extension Response {
    static func json(_ status: Int, _ value: Any) -> Response {
        let data = try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
        return Response(status: status, headers: ["Content-Type": "application/json"], body: .whole(data))
    }

    /// The form Google gives its errors.
    static func error(_ status: Int, _ message: String) -> Response {
        .json(status, ["error": ["code": status, "message": message]])
    }
}
