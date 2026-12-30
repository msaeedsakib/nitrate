import Foundation
import LocalHTTP

/// The videos YouTube gets.
extension StandIn {
    /// A video that has arrived whole.
    public struct Video: Sendable {
        public let id: String
        /// The ID of the channel it is on.
        public let channel: String
        /// What was sent with it, as JSON.
        public var fields: Data
        public let tellsSubscribers: Bool
        public let file: Data
        /// The picture that was sent for it.
        public var thumbnail: Data?
    }

    /// A video in a playlist. The same one can be in it more than once.
    public struct PlaylistEntry: Sendable {
        let id = UUID().uuidString
        public let playlist: String
        public let video: String
    }

    /// A file that is on its way.
    struct Upload {
        let channel: String
        let fields: Data
        let tellsSubscribers: Bool
        let size: Int
        var file = Data()
        /// The ID of the video, once the file is whole.
        var video: String?
    }

    /// Oldest first.
    public var videos: [Video] { state.withLock { $0.videos } }

    public var playlistEntries: [PlaylistEntry] { state.withLock { $0.playlistEntries } }

    /// No longer knows the addresses it gave for uploads.
    public func forgetUploads() {
        state.withLock { $0.uploads = [:] }
    }

    func startUpload(_ request: Request, to channel: String, _ behavior: Behavior) -> Response {
        if let reason = behavior.refusesUploads { return .refusal(400, "uploadLimitExceeded", reason) }
        guard request.query["uploadType"] == "resumable", request.headers["x-upload-content-type"] == "video/mp4",
            let size = request.headers["x-upload-content-length"].flatMap({ Int($0) }), size > 0,
            let fields = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any]
        else { return .refusal(400, "badRequest", "Request contains an invalid argument.") }
        // Every part that is sent has to be named too.
        guard Set((request.query["part"] ?? "").split(separator: ",").map(String.init)) == Set(fields.keys) else {
            return .refusal(400, "unexpectedPart", "The part parameter does not fit the request body.")
        }
        let id = UUID().uuidString
        state.withLock {
            $0.uploads[id] = Upload(
                channel: channel, fields: request.body, tellsSubscribers: request.query["notifySubscribers"] != "false",
                size: size)
        }
        let address = "http://\(request.headers["host"] ?? "")\(request.path)?uploadType=resumable&upload_id=\(id)"
        return Response(status: 200, headers: ["Location": address])
    }

    /// Takes a part of a file, or says how much there is of it when the part is empty.
    func takePart(_ request: Request) -> Response {
        state.withLock { state in
            let id = request.query["upload_id"] ?? ""
            guard var upload = state.uploads[id] else { return .refusal(404, "notFound", "The upload is not known.") }
            if upload.video == nil, !request.body.isEmpty {
                let range = (request.headers["content-range"] ?? "").wholeMatch(of: /bytes (\d+)-(\d+)\/(\d+)/)
                guard let range, let first = Int(range.1), let last = Int(range.2), Int(range.3) == upload.size,
                    first == upload.file.count, last - first + 1 == request.body.count, last < upload.size,
                    last + 1 == upload.size || request.body.count.isMultiple(of: 256 << 10)
                else { return .refusal(400, "badRequest", "The part does not fit the upload.") }
                let cut = state.behavior.cutsUploadAt.flatMap { last + 1 >= min($0, upload.size) ? $0 : nil }
                upload.file += request.body.prefix(max((cut ?? upload.size) - first, 0))
                if upload.file.count == upload.size {
                    state.made += 1
                    let video = Video(
                        id: "made-up-\(state.made)", channel: upload.channel, fields: upload.fields,
                        tellsSubscribers: upload.tellsSubscribers, file: upload.file)
                    state.videos.append(video)
                    (upload.video, upload.file) = (video.id, Data())
                }
                state.uploads[id] = upload
                if cut != nil {
                    (state.behavior.cutsUploadAt, state.behavior.breaksOff) = (nil, true)
                    return .brokenOff
                }
            }
            if let video = upload.video { return .json(200, ["kind": "youtube#video", "id": video]) }
            return Response(
                status: 308, headers: upload.file.isEmpty ? [:] : ["Range": "bytes=0-\(upload.file.count - 1)"])
        }
    }

    /// Forgets an upload. One that has arrived whole stays a video.
    func endUpload(_ request: Request) -> Response {
        let upload = state.withLock { $0.uploads.removeValue(forKey: request.query["upload_id"] ?? "") }
        return upload == nil ? .refusal(404, "notFound", "The upload is not known.") : Response(status: 499)
    }

    func deleteVideo(_ request: Request, of channel: String?) -> Response {
        state.withLock { state in
            guard let index = state.videos.firstIndex(where: { $0.id == request.query["id"] && $0.channel == channel }) else {
                return .refusal(404, "videoNotFound", "The video that you are trying to delete cannot be found.")
            }
            state.videos.remove(at: index)
            return Response(status: 204)
        }
    }

    // MARK: After an upload

    /// How far YouTube is with a video. One it does not have is left out of the answer.
    func video(_ request: Request, of channel: String?, _ behavior: Behavior) -> Response {
        guard request.query["part"] == "processingDetails" else {
            return .refusal(400, "unknownPart", "The stand-in does not know this part.")
        }
        let found = videos.filter { $0.id == request.query["id"] && $0.channel == channel }
        let status = behavior.isProcessing ? "processing" : "succeeded"
        return .json(200, [
            "kind": "youtube#videoListResponse",
            "items": found.map { ["id": $0.id, "processingDetails": ["processingStatus": status]] as [String: Any] },
        ])
    }

    /// While a video is being processed its picture is taken and lost, as can happen with a Short.
    func takeThumbnail(_ request: Request, of channel: String?, _ behavior: Behavior) -> Response {
        if let reason = behavior.refusesThumbnails { return .refusal(403, "forbidden", reason) }
        guard ["image/jpeg", "image/png"].contains(request.headers["content-type"]), !request.body.isEmpty else {
            return .refusal(400, "invalidImage", "The provided image content is invalid.")
        }
        return state.withLock { state in
            guard let index = state.videos.firstIndex(where: { $0.id == request.query["videoId"] && $0.channel == channel }) else {
                return .refusal(404, "videoNotFound", "The video cannot be found.")
            }
            if !behavior.isProcessing { state.videos[index].thumbnail = request.body }
            return .json(200, ["kind": "youtube#thumbnailSetResponse", "items": [[String: Any]()]])
        }
    }

    func playlistEntries(_ request: Request, of channel: String?, _ behavior: Behavior) -> Response {
        guard let playlist = request.query["playlistId"], has(playlist, channel, behavior) else { return .noPlaylist }
        let found = playlistEntries.filter { $0.playlist == playlist && $0.video == request.query["videoId"] }
        return .json(200, ["kind": "youtube#playlistItemListResponse", "items": found.map { ["id": $0.id] }])
    }

    func addToPlaylist(_ request: Request, of channel: String?, _ behavior: Behavior) -> Response {
        guard request.query["part"] == "snippet",
            let body = try? JSONSerialization.jsonObject(with: request.body) as? [String: [String: Any]],
            let playlist = body["snippet"]?["playlistId"] as? String,
            let resource = body["snippet"]?["resourceId"] as? [String: String], resource["kind"] == "youtube#video"
        else { return .refusal(400, "badRequest", "Request contains an invalid argument.") }
        guard has(playlist, channel, behavior) else { return .noPlaylist }
        guard let video = videos.first(where: { $0.id == resource["videoId"] && $0.channel == channel }) else {
            return .refusal(404, "videoNotFound", "Video not found.")
        }
        let entry = PlaylistEntry(playlist: playlist, video: video.id)
        state.withLock { $0.playlistEntries.append(entry) }
        return .json(200, ["kind": "youtube#playlistItem", "id": entry.id])
    }

    private func has(_ playlist: String, _ channel: String?, _ behavior: Behavior) -> Bool {
        !behavior.lostPlaylists.contains(playlist)
            && (0..<behavior.playlists).contains { Self.playlistID($0 + 1, of: channel) == playlist }
    }
}

extension Response {
    /// With HTML in its text, as YouTube has it.
    fileprivate static var noPlaylist: Response {
        .refusal(
            404, "playlistNotFound",
            "The playlist identified with the request's <code>playlistId</code> parameter cannot be found.")
    }
}
