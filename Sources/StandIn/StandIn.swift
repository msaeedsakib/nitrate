import Foundation
import LocalHTTP
import Synchronization

/// A server on this Mac that answers in place of Google AI Studio, as far as the app uses it.
///
/// The program `standin` is told how to behave with `POST /standin?refuse=<key>&fail=<status>&reason=<text>&break&slow=<seconds>`
/// and `models=<name>,<name>`; what is left out is as at the start. `GET /standin` lists what was sent.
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

        public init() {}
    }

    private let state = Mutex((behavior: Behavior(), requests: [Request]()))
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
        switch (request.method, request.path) {
        case ("GET", "/v1beta/models"): return models(request, behavior)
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

    private func control(_ request: Request) -> Response {
        if request.method == "GET" {
            return .json(200, requests.map {
                ["method": $0.method, "path": $0.path, "query": $0.query, "headers": $0.headers, "size": $0.body.count]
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
