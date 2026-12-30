import Foundation
import LocalHTTP
import Synchronization

/// A server on this Mac that answers in place of Google AI Studio, Google's sign-in, YouTube and GitHub, as far as the app uses
/// them.
///
/// The program `standin` is told how to behave with `POST /standin?refuse=<key>&fail=<status>&reason=<text>&break&slow=<seconds>`,
/// `models=<name>,<name>`, `takes=<seconds>`, `gives-up=<text>`, `bare`, `page=<size>`, `picks=<channel ID>`, empty for an
/// account without a channel, `denies`, `token-life=<seconds>`, `renames=<channel ID>:<name>`, `playlists=<count>` and
/// `writes=<text>|<text>`, `refuses-uploads=<text>`, `cuts-upload-at=<bytes>`, `says-late=<seconds>`, `processing`,
/// `refuses-thumbnails=<text>`, `loses-playlists=<ID>,<ID>`, `refuses-changes=<text>`, `release=<tag>` with `notes=<text>` and
/// `zip=<path of a file>`, and `zip-takes=<seconds>`; what is left out is as at the start.
/// `revokes=<channel ID>` ends the sign-ins of a channel once, `forgets-uploads` the addresses of all uploads,
/// `deletes=<video ID>` deletes a video, and `sets=<video ID>:<field>:<text>` changes a field of its `snippet`.
/// `GET /standin` lists what was sent, `GET /standin?videos` the IDs of the videos it has, and `GET /standin?video=<ID>` gives
/// the file of one.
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
        /// How many models or voices a page of a list has at most.
        public var pageSize = 1000
        /// Whether a voice-over comes as bare samples and not as a WAV file.
        public var givesBareSamples = false
        /// How long something takes that is made in the background.
        public var takes = Duration.zero
        /// Why what is made in the background fails.
        public var givesUp: String?
        public var channels = Channel.first
        /// The ID of the channel the user picks at Google, or nothing when their account has none.
        public var picks: String? = Channel.first[0].id
        /// Whether the user refuses at Google.
        public var denies = false
        /// How many seconds a token lasts that YouTube takes.
        public var tokenLife = 3599
        /// How many playlists every channel has.
        public var playlists = 3
        /// The texts that are written next, in this order. Tags have commas between them.
        public var writes: [String] = []
        /// Why YouTube takes no video.
        public var refusesUploads: String?
        /// So many bytes of a file arrive, or all when it is smaller. Then the connection breaks off without an answer, and
        /// every one after it, until `breaksOff` is set back.
        public var cutsUploadAt: Int?
        /// How long after it has taken a part of a file it says so.
        public var saysLate = Duration.zero
        /// Whether YouTube is still processing every video.
        public var isProcessing = false
        /// Why YouTube takes no thumbnail.
        public var refusesThumbnails: String?
        /// Why YouTube changes no video.
        public var refusesChanges: String?
        /// The IDs of playlists that were deleted on YouTube.
        public var lostPlaylists: Set<String> = []
        /// The newest release of the app on GitHub.
        public var release: Release?
        /// How long the download of its file takes.
        public var zipTakes = Duration.zero

        public init() {}
    }

    /// Something that was made in the background.
    struct Work {
        let began = ContinuousClock.now
        let output: Output
    }

    struct Output {
        let type: String
        let mimeType: String
        let data: Data
        /// Whether it is given as the address of a file.
        let isFile: Bool
    }

    struct State {
        var behavior = Behavior()
        var requests: [Request] = []
        var works: [String: Work] = [:]
        /// The voices that were made, newest first.
        var voices: [[String: String]] = []
        /// The words of the voice-over that was made last.
        var words: [[String: String]] = []
        var signIns = SignIns()
        var uploads: [String: Upload] = [:]
        var videos: [Video] = []
        /// How many videos there were, with those that were deleted.
        var made = 0
        /// Oldest first.
        var playlistEntries: [PlaylistEntry] = []
    }

    let state = Mutex(State())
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
            var request = request
            // The parts of a file would only fill the memory. They are in `videos`.
            if request.method == "PUT", request.path.hasPrefix("/upload/") { request.body = Data() }
            state.requests.append(request)
            return state.behavior
        }
        try? await Task.sleep(for: behavior.delay)
        if behavior.breaksOff { return .brokenOff }
        if request.path.hasPrefix("/repos/") || request.path.contains("/releases/") { return github(request, behavior) }
        if let (status, reason) = behavior.failure { return .error(status, reason) }
        let name = request.path.split(separator: "/").last.map(String.init) ?? ""
        switch (request.method, request.path) {
        case ("GET", "/auth"): return signInPage(request, behavior)
        case ("POST", "/token"): return token(request, behavior)
        case ("GET", "/pictures/\(name)"): return channelPicture(name, behavior)
        case ("GET", "/thumbnails/\(name)"): return thumbnail(name)
        case (let method, let path) where path.hasPrefix("/youtube/") || path.hasPrefix("/upload/"):
            let answer = youtube(request, behavior)
            if method == "PUT" { try? await Task.sleep(for: behavior.saysLate) }
            return answer
        default: break
        }
        guard let key = request.headers["x-goog-api-key"], !behavior.refuses.contains(key) else {
            return .error(400, "API key not valid. Please pass a valid API key.")
        }
        switch (request.method, request.path) {
        case ("GET", "/v1beta/models"): return models(request, behavior)
        case ("GET", "/v1beta/voices"): return voices(request, behavior)
        case ("POST", "/v1beta/voices"): return makeVoice(request)
        case ("POST", "/v1beta/interactions"): return await interact(request, behavior)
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

    // MARK: Voices

    private func voices(_ request: Request, _ behavior: Behavior) -> Response {
        let voices = state.withLock { $0.voices }
            + ["Pebble", "Marble", "Granite"].map { ["id": $0, "display_name": $0, "type": "prebuilt"] }
        let size = min(request.query["page_size"].flatMap { Int($0) } ?? 50, behavior.pageSize)
        let start = request.query["page_token"].flatMap { Int($0) } ?? 0
        var answer: [String: Any] = ["voices": Array(voices.dropFirst(start).prefix(size))]
        if start + size < voices.count { answer["next_page_token"] = "\(start + size)" }
        return .json(200, answer)
    }

    private func makeVoice(_ request: Request) -> Response {
        guard let body = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
            body["store"] as? Bool == true, let wanted = body["voice"] as? [String: Any],
            wanted["type"] as? String == "prompted", (wanted["prompted"] as? [String: Any])?["input"] is String
        else { return .error(400, "Request contains an invalid argument.") }
        let name = wanted["display_name"] as? String ?? ""
        let voice = ["id": "voice_\(UUID().uuidString.prefix(8).lowercased())", "display_name": name, "type": "prompted"]
        state.withLock { $0.voices.insert(voice, at: 0) }
        return .json(200, voice)
    }

    private func speak(_ text: String, _ behavior: Behavior) -> Response {
        let (samples, words) = Self.speech(text)
        state.withLock { $0.words = words }
        let part =
            behavior.givesBareSamples
            ? ["type": "audio", "mime_type": "audio/l16;rate=24000", "data": samples.base64EncodedString()]
            : [
                "type": "audio", "mime_type": "audio/wav",
                "data": (Self.header(size: samples.count, rate: 24000, channels: 1) + samples).base64EncodedString(),
            ]
        return .json(200, completed("v1_\(UUID().uuidString)", part))
    }

    /// It hears the voice-over that was made last in every sound.
    private func listen() -> Response {
        let words = state.withLock { $0.words }
        let text = words.compactMap { $0["text"] }.joined(separator: " ")
        return .json(200, completed("v1_\(UUID().uuidString)", ["type": "text", "text": text, "annotations": words]))
    }

    // MARK: Interactions

    private func interact(_ request: Request, _ behavior: Behavior) async -> Response {
        guard let body = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any] else {
            return .error(400, "Request contains an invalid argument.")
        }
        let input = body["input"] as? [[String: Any]] ?? []
        let parts = input.first?["content"] as? [[String: Any]] ?? input
        let settings = body["generation_config"] as? [String: Any] ?? [:]
        if settings["transcription_config"] != nil, parts.first?["type"] as? String == "audio" { return listen() }
        if settings["speech_config"] != nil, let text = parts.last?["text"] as? String { return speak(text, behavior) }
        guard let format = body["response_format"] as? [String: Any] else {
            return .error(400, "Request contains an invalid argument.")
        }
        if format["type"] as? String == "text" { return write(format) }
        guard let output = try? await output(body, format) else { return .error(400, "Request contains an invalid argument.") }
        let id = "v1_\(UUID().uuidString)"
        guard body["background"] as? Bool == true else { return .json(200, completed(id, output)) }
        state.withLock { $0.works[id] = Work(output: output) }
        return .json(200, ["id": id, "status": "in_progress", "object": "interaction"])
    }

    /// Fills in the form of the answer that was asked for, with texts and lists of texts.
    private func write(_ format: [String: Any]) -> Response {
        guard format["mime_type"] as? String == "application/json",
            let fields = (format["schema"] as? [String: Any])?["properties"] as? [String: [String: Any]]
        else { return .error(400, "Request contains an invalid argument.") }
        let answer = fields.map { name, field -> (String, Any) in
            let next = state.withLock { $0.behavior.writes.isEmpty ? nil : $0.behavior.writes.removeFirst() }
            if field["type"] as? String == "array" {
                return (name, (next ?? "made up,quite new").split(separator: ",").map(String.init))
            }
            return (name, next ?? "A made-up \(name)")
        }
        let json = try! JSONSerialization.data(withJSONObject: Dictionary(uniqueKeysWithValues: answer))
        let text = String(decoding: json, as: UTF8.self)
        return .json(200, completed("v1_\(UUID().uuidString)", ["type": "text", "text": text]))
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
        return completed(id, content)
    }

    private func completed(_ id: String, _ content: [String: Any]) -> [String: Any] {
        [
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
            if request.query["videos"] != nil { return .json(200, videos.map(\.id)) }
            if let id = request.query["video"] {
                guard let video = videos.first(where: { $0.id == id }) else { return Response(status: 404) }
                return Response(status: 200, headers: ["Content-Type": "video/mp4"], body: .whole(video.file))
            }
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
        behavior.givesBareSamples = request.query["bare"] != nil
        if let size = request.query["page"].flatMap({ Int($0) }) { behavior.pageSize = size }
        if let picks = request.query["picks"] { behavior.picks = picks.isEmpty ? nil : picks }
        behavior.denies = request.query["denies"] != nil
        if let life = request.query["token-life"].flatMap({ Int($0) }) { behavior.tokenLife = life }
        if let parts = request.query["renames"]?.split(separator: ":", maxSplits: 1), parts.count == 2,
            let index = behavior.channels.firstIndex(where: { $0.id == parts[0] })
        {
            behavior.channels[index].name = String(parts[1])
        }
        if let count = request.query["playlists"].flatMap({ Int($0) }) { behavior.playlists = count }
        if let texts = request.query["writes"] { behavior.writes = texts.split(separator: "|").map(String.init) }
        behavior.refusesUploads = request.query["refuses-uploads"]
        behavior.cutsUploadAt = request.query["cuts-upload-at"].flatMap { Int($0) }
        behavior.saysLate = .seconds(request.query["says-late"].flatMap { Double($0) } ?? 0)
        behavior.isProcessing = request.query["processing"] != nil
        behavior.refusesThumbnails = request.query["refuses-thumbnails"]
        if let lost = request.query["loses-playlists"] { behavior.lostPlaylists = Set(lost.split(separator: ",").map(String.init)) }
        behavior.refusesChanges = request.query["refuses-changes"]
        if let tag = request.query["release"] {
            let zip = request.query["zip"].flatMap { try? Data(contentsOf: URL(filePath: $0)) }
            behavior.release = Release(tag: tag, notes: request.query["notes"] ?? "", zip: zip)
        }
        behavior.zipTakes = .seconds(request.query["zip-takes"].flatMap { Double($0) } ?? 0)
        if request.query["forgets-uploads"] != nil { forgetUploads() }
        if let video = request.query["deletes"] { delete(video) }
        if let parts = request.query["sets"]?.split(separator: ":", maxSplits: 2).map(String.init), parts.count == 3 {
            set(parts[1], in: "snippet", of: parts[0], to: parts[2])
        }
        if let channel = request.query["revokes"] { revoke(channel) }
        self.behavior = behavior
        return Response(status: 200)
    }
}

extension Response {
    /// The connection breaks off in the middle of the answer.
    static var brokenOff: Response {
        Response(status: 200, body: .parts(AsyncThrowingStream { parts in
            parts.yield(Data("{".utf8))
            parts.finish(throwing: CancellationError())
        }))
    }

    static func json(_ status: Int, _ value: Any) -> Response {
        let data = try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
        return Response(status: status, headers: ["Content-Type": "application/json"], body: .whole(data))
    }

    /// The form Google gives its errors.
    static func error(_ status: Int, _ message: String) -> Response {
        .json(status, ["error": ["code": status, "message": message]])
    }
}
