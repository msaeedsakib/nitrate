import Foundation
import LocalHTTP

extension StandIn.Video {
    /// What was sent with it, by its parts.
    var parts: [String: [String: Any]] {
        get { (try? JSONSerialization.jsonObject(with: fields) as? [String: [String: Any]]) ?? [:] }
        set { fields = try! JSONSerialization.data(withJSONObject: newValue) }
    }

    /// Who can see it now. YouTube makes a video public by itself when its date comes.
    var privacy: String {
        let status = parts["status"] ?? [:]
        if let date = (status["publishAt"] as? String).flatMap({ try? Date($0, strategy: .iso8601) }), date <= .now {
            return "public"
        }
        return status["privacyStatus"] as? String ?? "public"
    }
}

/// What YouTube gives of the videos it has, and what others change of them.
extension StandIn {
    /// What can be changed, by the parts of a video. A field that is left out of a part is set back as in `reset`, or stays when
    /// it is in `kept`, or is emptied.
    private static let settable: [String: Set<String>] = [
        "snippet": ["title", "description", "tags", "categoryId", "defaultLanguage", "defaultAudioLanguage"],
        "status": [
            "privacyStatus", "publishAt", "license", "embeddable", "publicStatsViewable", "selfDeclaredMadeForKids",
            "containsSyntheticMedia",
        ],
        "paidProductPlacementDetails": ["hasPaidProductPlacement"],
    ]
    private static var reset: [String: [String: Any]] {
        [
            "snippet": ["defaultAudioLanguage": "en-US"],
            "status": ["embeddable": false, "publicStatsViewable": false, "license": "youtube"],
        ]
    }
    private static let kept = ["privacyStatus", "selfDeclaredMadeForKids", "containsSyntheticMedia", "defaultLanguage"]

    /// Changes a field as if it was done on YouTube itself, such as `title` in `snippet`.
    public func set(_ field: String, in part: String, of video: String, to value: some Sendable) {
        state.withLock { state in
            guard let index = state.videos.firstIndex(where: { $0.id == video }) else { return }
            if state.videos[index].privacy == "public" { state.videos[index].wasPublic = true }
            state.videos[index].parts[part, default: [:]][field] = value
        }
    }

    public func delete(_ video: String) {
        state.withLock { $0.videos.removeAll { $0.id == video } }
    }

    /// The parts of a video that were asked for. One it does not have is left out of the answer.
    func video(_ request: Request, of channel: String?, _ behavior: Behavior) -> Response {
        let parts = (request.query["part"] ?? "").split(separator: ",").map(String.init)
        guard !parts.isEmpty, parts.allSatisfy({ Self.settable[$0] != nil || $0 == "processingDetails" }) else {
            return .refusal(400, "unknownPart", "The stand-in does not know this part.")
        }
        let found = videos.filter { $0.id == request.query["id"] && $0.channel == channel }
        return .json(200, [
            "kind": "youtube#videoListResponse",
            "items": found.map { video in
                var item = given(video, parts, request, behavior)
                // YouTube gives this one only to those who have just sent it.
                var status = item["status"] as? [String: Any]
                status?["containsSyntheticMedia"] = nil
                item["status"] = status
                return item
            },
        ])
    }

    /// Puts the parts that were sent in place of those a video has.
    func change(_ request: Request, of channel: String?, _ behavior: Behavior) -> Response {
        if let reason = behavior.refusesChanges { return .refusal(403, "forbidden", reason) }
        guard var sent = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
            let id = sent.removeValue(forKey: "id") as? String, let parts = sent as? [String: [String: Any]], !parts.isEmpty,
            parts.allSatisfy({ name, fields in Self.settable[name].map { Set(fields.keys).isSubset(of: $0) } == true })
        else { return .refusal(400, "badRequest", "Request contains an invalid argument.") }
        guard Set((request.query["part"] ?? "").split(separator: ",").map(String.init)) == Set(parts.keys) else {
            return .refusal(400, "unexpectedPart", "The part parameter does not fit the request body.")
        }
        if let snippet = parts["snippet"], (snippet["title"] as? String ?? "").isEmpty || snippet["categoryId"] == nil {
            return .refusal(400, "invalidVideoMetadata", "The request metadata is invalid.")
        }
        guard var video = videos.first(where: { $0.id == id && $0.channel == channel }) else {
            return .refusal(404, "videoNotFound", "The video cannot be found.")
        }
        if video.privacy == "public" { video.wasPublic = true }
        if let status = parts["status"], status["publishAt"] != nil,
            status["privacyStatus"] as? String != "private" || video.wasPublic
        {
            return .refusal(400, "invalidPublishAt", "The request metadata specifies an invalid scheduled publishing time.")
        }
        for (name, fields) in parts {
            let before = (video.parts[name] ?? [:]).filter { Self.kept.contains($0.key) }
            video.parts[name] = (Self.reset[name] ?? [:]).merging(before) { $1 }.merging(fields) { $1 }
        }
        state.withLock { state in state.videos.firstIndex { $0.id == id }.map { state.videos[$0] = video } }
        return .json(200, given(video, Array(parts.keys), request, behavior))
    }

    /// The picture YouTube shows for a video.
    func thumbnail(_ video: String) -> Response {
        guard let video = videos.first(where: { $0.id == video }),
            let picture = try? video.thumbnail ?? Self.picture(ratio: "16:9")
        else { return Response(status: 404) }
        return Response(status: 200, headers: ["Content-Type": "image/jpeg"], body: .whole(picture))
    }

    /// With what YouTube adds and nobody can set.
    private func given(_ video: Video, _ parts: [String], _ request: Request, _ behavior: Behavior) -> [String: Any] {
        var item: [String: Any] = ["kind": "youtube#video", "id": video.id]
        for part in parts {
            var fields = video.parts[part] ?? [:]
            switch part {
            case "snippet":
                let picture = ["url": "http://\(request.headers["host"] ?? "")/thumbnails/\(video.id)"]
                fields["categoryId"] = fields["categoryId"] ?? "22"
                fields["publishedAt"] = "2026-12-29T14:00:00Z"
                fields["channelId"] = video.channel
                fields["liveBroadcastContent"] = "none"
                fields["thumbnails"] = ["default": picture, "medium": picture, "high": picture]
                fields["localized"] = ["title": fields["title"], "description": fields["description"]].compactMapValues { $0 }
                if (fields["tags"] as? [String])?.isEmpty == true { fields["tags"] = nil }
            case "status":
                fields["privacyStatus"] = video.privacy
                if video.privacy == "public" { fields["publishAt"] = nil }
                fields["uploadStatus"] = "processed"
                fields["madeForKids"] = fields["selfDeclaredMadeForKids"]
            case "processingDetails":
                fields["processingStatus"] = behavior.isProcessing ? "processing" : "succeeded"
            default: break
            }
            item[part] = fields
        }
        return item
    }
}
