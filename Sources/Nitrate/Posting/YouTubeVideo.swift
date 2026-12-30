import Foundation

/// A video in the form YouTube takes and gives it.
enum YouTubeVideo {
    /// What is sent with an upload. Its keys are the parts. A date that has passed meanwhile is sent all the same, since YouTube
    /// then makes the video public at once.
    static func body(_ values: FormValues, language: String?) -> [String: Any] {
        var snippet: [String: Any] = ["title": values.title, "description": values.description, "tags": values.tags]
        if case .id(let category) = values.category { snippet["categoryId"] = category }
        if let language {
            snippet["defaultLanguage"] = language
            snippet["defaultAudioLanguage"] = language
        }
        var status: [String: Any] = [
            "privacyStatus": values.visibility.rawValue, "selfDeclaredMadeForKids": values.madeForKids,
            "containsSyntheticMedia": values.altered, "embeddable": values.embedding, "license": values.licence.rawValue,
            "publicStatsViewable": true,
        ]
        if let date = values.when.date {
            status["privacyStatus"] = Visibility.private.rawValue
            status["publishAt"] = date.formatted(.iso8601)
        }
        return [
            "snippet": snippet, "status": status,
            "paidProductPlacementDetails": ["hasPaidProductPlacement": values.paidPromotion],
        ]
    }

    /// What YouTube gives a video that was uploaded without a category: People & Blogs.
    static let usualCategory = CategoryChoice.id("22")

    /// The parts the form has fields in, with everything in them that YouTube lets others set.
    private static let settable: [String: Set<String>] = [
        "snippet": ["title", "description", "tags", "categoryId", "defaultLanguage", "defaultAudioLanguage"],
        "status": [
            "privacyStatus", "publishAt", "license", "embeddable", "publicStatsViewable", "selfDeclaredMadeForKids",
            "containsSyntheticMedia",
        ],
        "paidProductPlacementDetails": ["hasPaidProductPlacement"],
    ]
    static let parts = settable.keys.sorted()

    /// The parts to send for a change, out of those YouTube gave. YouTube sets back whatever is missing in a part, so each is
    /// whole, with what the form does not show.
    static func changed(_ given: [String: Any], from old: FormValues, to new: FormValues) -> [String: Any] {
        let (old, new) = (body(old, language: nil), body(new, language: nil))
        var changed: [String: Any] = [:]
        for (part, keys) in settable {
            let (old, new) = (fields(part, old), fields(part, new))
            let different = keys.filter { old[$0] as? NSObject != new[$0] as? NSObject }
            if different.isEmpty { continue }
            var whole = fields(part, given).filter { keys.contains($0.key) }
            for key in different { whole[key] = new[key] }
            changed[part] = whole
        }
        return changed
    }

    /// The form's values in what YouTube gave. What it does not tell, and the playlists, stay as they are known.
    static func values(in given: [String: Any], known: FormValues) -> FormValues {
        let (snippet, status) = (fields("snippet", given), fields("status", given))
        var values = known
        values.title = snippet["title"] as? String ?? ""
        values.description = snippet["description"] as? String ?? ""
        values.tags = snippet["tags"] as? [String] ?? []
        values.category = (snippet["categoryId"] as? String).map(CategoryChoice.id) ?? .leftToYouTube
        values.visibility = (status["privacyStatus"] as? String).flatMap(Visibility.init) ?? known.visibility
        values.when = .now
        if values.visibility == .private, let date = (status["publishAt"] as? String).flatMap(date) {
            (values.visibility, values.when) = (.public, .at(date))
        }
        values.madeForKids = (status["selfDeclaredMadeForKids"] ?? status["madeForKids"]) as? Bool ?? known.madeForKids
        values.altered = status["containsSyntheticMedia"] as? Bool ?? known.altered
        values.embedding = status["embeddable"] as? Bool ?? known.embedding
        values.licence = (status["license"] as? String).flatMap(Licence.init) ?? known.licence
        values.paidPromotion =
            fields("paidProductPlacementDetails", given)["hasPaidProductPlacement"] as? Bool ?? known.paidPromotion
        return values
    }

    /// The address of the video's thumbnail in a wide shape without black bars.
    static func thumbnail(in given: [String: Any]) -> URL? {
        let pictures = fields("snippet", given)["thumbnails"] as? [String: [String: Any]]
        return (pictures?["medium"]?["url"] as? String).flatMap { URL(string: $0) }
    }

    private static func fields(_ part: String, _ given: [String: Any]) -> [String: Any] {
        given[part] as? [String: Any] ?? [:]
    }

    /// With or without fractions of a second.
    private static func date(_ text: String) -> Date? {
        [false, true].lazy.compactMap { try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: $0)) }
            .first
    }
}

/// How much of a file YouTube has.
enum Arrived: Equatable, Sendable {
    /// So many bytes from the start.
    case part(Int64)
    /// With the ID of the video.
    case whole(String)
}

extension YouTube {
    /// Gives the address that takes a file of this size, in bytes.
    func startUpload(_ values: FormValues, language: String?, size: Int64, for channel: String) async throws -> URL {
        let body = YouTubeVideo.body(values, language: language)
        let query = [
            ("uploadType", "resumable"), ("part", body.keys.sorted().joined(separator: ",")),
            ("notifySubscribers", "\(values.tellSubscribers)"),
        ].map(URLQueryItem.init)
        var request = URLRequest(url: address.appending(path: "upload/youtube/v3/videos").appending(queryItems: query))
        request.httpMethod = "POST"
        request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("video/mp4", forHTTPHeaderField: "X-Upload-Content-Type")
        request.setValue("\(size)", forHTTPHeaderField: "X-Upload-Content-Length")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await answer(request, for: channel)
        _ = try Self.accepted(data, response)
        guard let place = response.value(forHTTPHeaderField: "Location").flatMap({ URL(string: $0) }) else {
            throw URLError(.badServerResponse)
        }
        return place
    }

    /// Sends the part of a file that begins at `start`. An empty one only asks how much has arrived.
    func send(
        _ part: Data, from start: Int64, of size: Int64, to upload: URL, for channel: String
    ) async throws -> Arrived {
        var request = URLRequest(url: upload)
        request.httpMethod = "PUT"
        // The time runs on while a part is being sent, and 8 MB take long on a slow connection. A question is answered at once,
        // and holds up the other jobs when the internet is gone.
        request.timeoutInterval = part.isEmpty ? 20 : 600
        request.setValue("video/mp4", forHTTPHeaderField: "Content-Type")
        let range = part.isEmpty ? "*" : "\(start)-\(start + Int64(part.count) - 1)"
        request.setValue("bytes \(range)/\(size)", forHTTPHeaderField: "Content-Range")
        request.httpBody = part
        let (data, response) = try await answer(request, for: channel)
        if response.statusCode == 308 {
            // Such as `bytes=0-999`. It is missing while nothing has arrived.
            let last = response.value(forHTTPHeaderField: "Range")?.split(separator: "-").last.flatMap { Int64($0) }
            return .part(last.map { $0 + 1 } ?? 0)
        }
        struct Video: Decodable { let id: String }
        return .whole(try Self.read(Video.self, in: Self.accepted(data, response)).id)
    }

    /// Leaves nothing of an upload on YouTube. When it has arrived whole it is a video already, which is deleted.
    func endUpload(at upload: URL, size: Int64, for channel: String) async throws {
        do {
            switch try await send(Data(), from: 0, of: size, to: upload, for: channel) {
            case .part: try await delete(upload, for: channel)
            case .whole(let id):
                let videos = address.appending(path: "youtube/v3/videos")
                try await delete(videos.appending(queryItems: [URLQueryItem(name: "id", value: id)]), for: channel)
            }
        } catch let problem as YouTubeProblem where problem.isGone {}
    }

    /// Whether YouTube has finished processing a video, also when that failed.
    func processed(_ video: String, channel: String) async throws -> Bool {
        struct Answer: Decodable {
            struct Video: Decodable {
                struct Details: Decodable { let processingStatus: String? }
                let processingDetails: Details?
            }
            let items: [Video]?
        }
        let query = [("part", "processingDetails"), ("id", video)].map(URLQueryItem.init)
        let url = address.appending(path: "youtube/v3/videos").appending(queryItems: query)
        guard let found = try await Self.read(Answer.self, in: send(URLRequest(url: url), for: channel)).items?.first else {
            throw YouTubeProblem.videoGone
        }
        return found.processingDetails?.processingStatus.map { $0 != "processing" } ?? false
    }

    func setThumbnail(_ data: Data, type: String, video: String, channel: String) async throws {
        let query = [("uploadType", "media"), ("videoId", video)].map(URLQueryItem.init)
        let url = address.appending(path: "upload/youtube/v3/thumbnails/set").appending(queryItems: query)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        // 50 MB take long on a slow connection.
        request.timeoutInterval = 600
        request.setValue(type, forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        _ = try await send(request, for: channel)
    }

    /// Gives the ID of the video's entry in the playlist. One that is there already stays the only one, since the answer to an
    /// earlier try can have been lost.
    func addToPlaylist(_ playlist: String, video: String, channel: String) async throws -> String {
        if let entry = try await entry(of: video, in: playlist, channel: channel) { return entry }
        struct Entry: Decodable { let id: String }
        let entries = address.appending(path: "youtube/v3/playlistItems")
        var request = URLRequest(url: entries.appending(queryItems: [URLQueryItem(name: "part", value: "snippet")]))
        request.httpMethod = "POST"
        request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        let resource = ["kind": "youtube#video", "videoId": video]
        request.httpBody = try JSONSerialization.data(
            withJSONObject: ["snippet": ["playlistId": playlist, "resourceId": resource] as [String: Any]])
        return try await Self.read(Entry.self, in: send(request, for: channel)).id
    }

    // MARK: Changing a post

    /// Everything YouTube gives of a video, by its parts, or nothing when it no longer has it.
    func video(_ id: String, channel: String) async throws -> [String: Any]? {
        let query = [("part", YouTubeVideo.parts.joined(separator: ",")), ("id", id)].map(URLQueryItem.init)
        let url = address.appending(path: "youtube/v3/videos").appending(queryItems: query)
        let answer = try await Self.object(in: send(URLRequest(url: url), for: channel))
        return (answer["items"] as? [[String: Any]])?.first
    }

    /// Puts these parts of a video, as JSON with its ID, in place of what it has, and gives them as they are then.
    func update(_ video: Data, parts: [String], channel: String) async throws -> [String: Any] {
        let query = [URLQueryItem(name: "part", value: parts.joined(separator: ","))]
        var request = URLRequest(url: address.appending(path: "youtube/v3/videos").appending(queryItems: query))
        request.httpMethod = "PUT"
        request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = video
        return try await Self.object(in: send(request, for: channel))
    }

    /// The entry of a video in each of these playlists that has it, by the playlist's ID.
    func entries(of video: String, in playlists: [String], channel: String) async throws -> [String: String] {
        try await withThrowingTaskGroup { group in
            for playlist in playlists {
                group.addTask {
                    do {
                        return (playlist, try await self.entry(of: video, in: playlist, channel: channel))
                    } catch let problem as YouTubeProblem where problem.isGone {
                        // The playlist was deleted just now.
                        return (playlist, nil)
                    }
                }
            }
            return try await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
    }

    /// One that is gone already is no problem.
    func removeFromPlaylist(_ entry: String, channel: String) async throws {
        let entries = address.appending(path: "youtube/v3/playlistItems")
        do {
            try await delete(entries.appending(queryItems: [URLQueryItem(name: "id", value: entry)]), for: channel)
        } catch let problem as YouTubeProblem where problem.isGone {}
    }

    private func entry(of video: String, in playlist: String, channel: String) async throws -> String? {
        struct Answer: Decodable {
            struct Entry: Decodable { let id: String }
            let items: [Entry]?
        }
        let query = [("part", "id"), ("playlistId", playlist), ("videoId", video)].map(URLQueryItem.init)
        let url = address.appending(path: "youtube/v3/playlistItems").appending(queryItems: query)
        return try await Self.read(Answer.self, in: send(URLRequest(url: url), for: channel)).items?.first?.id
    }

    private static func object(in data: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        return object
    }

    private func delete(_ url: URL, for channel: String) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        let (data, response) = try await answer(request, for: channel)
        // Google's answer for an upload that was ended.
        if response.statusCode != 499 { _ = try Self.accepted(data, response) }
    }
}
