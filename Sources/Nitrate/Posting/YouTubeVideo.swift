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

    private func delete(_ url: URL, for channel: String) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        let (data, response) = try await answer(request, for: channel)
        // Google's answer for an upload that was ended.
        if response.statusCode != 499 { _ = try Self.accepted(data, response) }
    }
}
