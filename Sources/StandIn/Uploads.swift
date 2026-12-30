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
}
