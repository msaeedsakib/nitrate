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
                upload.file += request.body
                if upload.file.count == upload.size {
                    let video = Video(
                        id: "made-up-\(state.videos.count + 1)", channel: upload.channel, fields: upload.fields,
                        tellsSubscribers: upload.tellsSubscribers, file: upload.file)
                    state.videos.append(video)
                    (upload.video, upload.file) = (video.id, Data())
                }
                state.uploads[id] = upload
            }
            if let video = upload.video { return .json(200, ["kind": "youtube#video", "id": video]) }
            return Response(
                status: 308, headers: upload.file.isEmpty ? [:] : ["Range": "bytes=0-\(upload.file.count - 1)"])
        }
    }
}
