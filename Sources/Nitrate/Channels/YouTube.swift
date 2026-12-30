import Foundation
import Synchronization

/// The user's own client of Google's API. All channels are signed in to with it.
struct GoogleClient: Sendable {
    let id: String
    let secret: String
}

enum YouTubeProblem: LocalizedError {
    /// Google no longer accepts the channel's sign-in, or there is none.
    case signInLost
    case offline
    /// With YouTube's own reason, such as `quotaExceeded`, and its text.
    case refused(status: Int, reason: String, message: String)

    static let videoGone = refused(
        status: 404, reason: "videoNotFound",
        message: "This video is no longer on YouTube. You can post it again with a new link.")

    /// A lost sign-in is told with the name of its channel, by those who know it.
    var errorDescription: String? {
        switch self {
        case .signInLost: nil
        case .offline: "Nitrate couldn’t reach Google. Check your internet connection and try again."
        case .refused(_, _, let message): message
        }
    }

    /// What was asked for is not there, or no longer.
    var isGone: Bool {
        if case .refused(let status, _, _) = self { status == 404 || status == 410 } else { false }
    }

    /// The same can work a little later.
    var isGooglesFault: Bool {
        if case .refused(let status, _, _) = self { status >= 500 } else { false }
    }
}

/// What YouTube says about a channel.
struct ChannelFacts: Sendable {
    let id: String
    let name: String
    let handle: String?
    /// A new channel can be without one for a day.
    let picture: URL?
}

/// The calls to YouTube, each with the sign-in of a channel. A sign-in is kept in the Keychain, and what Google gives for
/// it for an hour only in memory.
final class YouTube: Sendable {
    /// What Google gives for a sign-in.
    struct Tokens: Sendable {
        let access: String
        let ends: Date
        /// Lasts, and gives new access.
        let refresh: String?
    }

    // The shared session would write its requests to disk, and the tokens with them.
    private static let session = URLSession(configuration: .ephemeral)
    /// There was no connection, or it broke.
    private static let offline: Set<URLError.Code> = [
        .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .timedOut,
    ]
    let address: URL
    let signInPage: URL
    private let tokenAddress: URL
    let client: @Sendable () throws -> GoogleClient?
    private let keychain: Keychain
    private let access = Mutex<[String: Tokens]>([:])
    /// Is told of a channel whose sign-in is lost.
    @MainActor var lost: (String) -> Void = { _ in }

    init(
        address: URL, signIn: URL, token: URL, client: @escaping @Sendable () throws -> GoogleClient?, keychain: Keychain
    ) {
        self.address = address
        signInPage = signIn
        tokenAddress = token
        self.client = client
        self.keychain = keychain
    }

    convenience init(places: Places) {
        let store = ClientStore(places)
        self.init(
            address: places.youtube, signIn: places.signIn, token: places.token, client: { try store.read() },
            keychain: places.keychain)
    }

    // MARK: Calls

    func send(_ request: URLRequest, for channel: String) async throws -> Data {
        let (data, response) = try await answer(request, for: channel)
        return try Self.accepted(data, response)
    }

    /// For calls whose status and headers matter. When Google has trouble with renewing the sign-in, its answer to that is
    /// given in place of YouTube's.
    func answer(_ request: URLRequest, for channel: String) async throws -> (Data, HTTPURLResponse) {
        if let token = access.withLock({ $0[channel] }), token.ends > .now {
            let answer = try await Self.perform(request, with: token.access)
            // YouTube can stop taking a token before its time.
            if answer.1.statusCode != 401 { return answer }
        }
        let refresh = try keychain.read(Self.entry(channel))
        guard let client = try client(), let refresh else { throw await signInLost(refresh, of: channel) }
        let (data, response) = try await askForTokens([
            "client_id": client.id, "client_secret": client.secret, "grant_type": "refresh_token", "refresh_token": refresh,
        ])
        guard response.statusCode == 200 else {
            if Failure(data, response).reason == "invalid_grant" { throw await signInLost(refresh, of: channel) }
            return (data, response)
        }
        let tokens = try Self.tokens(in: data)
        access.withLock { $0[channel] = tokens }
        let answer = try await Self.perform(request, with: tokens.access)
        if answer.1.statusCode == 401 { throw await signInLost(refresh, of: channel) }
        return answer
    }

    /// Tells of it, unless the user has signed in again while Google was refusing the old sign-in.
    @MainActor private func signInLost(_ refresh: String?, of channel: String) -> YouTubeProblem {
        if let kept = try? keychain.read(Self.entry(channel)), kept != refresh { return .signInLost }
        lost(channel)
        return .signInLost
    }

    /// The channel that was picked at Google.
    func channel(using token: String) async throws -> ChannelFacts {
        let (data, response) = try await Self.perform(channelRequest, with: token)
        return try Self.facts(in: Self.accepted(data, response))
    }

    /// What YouTube says now about a channel that is connected.
    func channel(_ id: String) async throws -> ChannelFacts {
        try await Self.facts(in: send(channelRequest, for: id))
    }

    private var channelRequest: URLRequest {
        let query = [URLQueryItem(name: "part", value: "snippet"), URLQueryItem(name: "mine", value: "true")]
        return URLRequest(url: address.appending(path: "youtube/v3/channels").appending(queryItems: query))
    }

    private static func facts(in data: Data) throws -> ChannelFacts {
        struct Answer: Decodable {
            struct Channel: Decodable {
                struct Snippet: Decodable {
                    struct Picture: Decodable { let url: URL }
                    let title: String
                    let customUrl: String?
                    let thumbnails: [String: Picture]?
                }
                let id: String
                let snippet: Snippet
            }
            let items: [Channel]?
        }
        guard let found = try read(Answer.self, in: data).items?.first else { throw ConnectProblem.noChannel }
        let pictures = found.snippet.thumbnails ?? [:]
        return ChannelFacts(
            id: found.id, name: found.snippet.title,
            // Channels from before there were handles can have an address of another kind here.
            handle: found.snippet.customUrl.flatMap { $0.hasPrefix("@") ? $0 : nil },
            picture: (pictures["medium"] ?? pictures["high"] ?? pictures["default"])?.url)
    }

    /// All playlists the channel has, in YouTube's order.
    func playlists(of channel: String) async throws -> [Playlist] {
        struct Page: Decodable {
            struct Listed: Decodable {
                struct Snippet: Decodable { let title: String }
                let id: String
                let snippet: Snippet
            }
            let items: [Listed]?
            let nextPageToken: String?
        }
        var playlists: [Playlist] = []
        var next: String?
        repeat {
            var query = [("part", "snippet"), ("mine", "true"), ("maxResults", "50")].map(URLQueryItem.init)
            if let next { query.append(URLQueryItem(name: "pageToken", value: next)) }
            let url = address.appending(path: "youtube/v3/playlists").appending(queryItems: query)
            let page = try await Self.read(Page.self, in: send(URLRequest(url: url), for: channel))
            playlists += (page.items ?? []).map { Playlist(id: $0.id, title: $0.snippet.title) }
            next = page.nextPageToken
        } while next?.isEmpty == false
        return playlists
    }

    /// The categories a video can be given in a region, such as `US`.
    func categories(region: String, for channel: String) async throws -> [Category] {
        struct Answer: Decodable {
            struct Listed: Decodable {
                struct Snippet: Decodable {
                    let title: String
                    let assignable: Bool?
                }
                let id: String
                let snippet: Snippet
            }
            let items: [Listed]?
        }
        let query = [("part", "snippet"), ("regionCode", region)].map(URLQueryItem.init)
        let url = address.appending(path: "youtube/v3/videoCategories").appending(queryItems: query)
        let answer = try await Self.read(Answer.self, in: send(URLRequest(url: url), for: channel))
        return (answer.items ?? []).filter { $0.snippet.assignable == true }
            .map { Category(id: $0.id, title: $0.snippet.title) }
    }

    func picture(at address: URL) async throws -> Data {
        // A new thumbnail has the address of the one before.
        let request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData)
        let (data, response) = try await Self.perform(request)
        return try Self.accepted(data, response)
    }

    // MARK: Tokens

    /// Keeps the sign-in of a channel in place of the one it had.
    func keep(_ tokens: Tokens, for channel: String) throws {
        if let refresh = tokens.refresh { try keychain.write(Self.entry(channel), refresh) }
        access.withLock { $0[channel] = tokens }
    }

    /// Deletes the sign-in of a channel.
    func forget(_ channel: String) throws {
        access.withLock { $0[channel] = nil }
        try keychain.remove(Self.entry(channel))
    }

    func tokens(for code: String, verifier: String, back: String, client: GoogleClient) async throws -> Tokens {
        let (data, response) = try await askForTokens([
            "client_id": client.id, "client_secret": client.secret, "grant_type": "authorization_code", "code": code,
            "code_verifier": verifier, "redirect_uri": back,
        ])
        return try Self.tokens(in: Self.accepted(data, response))
    }

    private static func entry(_ channel: String) -> String { "youtube-\(channel)" }

    private func askForTokens(_ fields: [String: String]) async throws -> (Data, HTTPURLResponse) {
        let unreserved = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        var request = URLRequest(url: tokenAddress)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let form = fields.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: unreserved)!)" }
        request.httpBody = Data(form.joined(separator: "&").utf8)
        return try await Self.perform(request)
    }

    private static func tokens(in data: Data) throws -> Tokens {
        struct Answer: Decodable {
            let access_token: String
            let expires_in: Double
            let refresh_token: String?
        }
        let answer = try read(Answer.self, in: data)
        // A minute early, so that a token does not end on its way.
        return Tokens(
            access: answer.access_token, ends: .now.addingTimeInterval(answer.expires_in - 60), refresh: answer.refresh_token)
    }

    // MARK: Requests

    /// The two forms in which Google says why: YouTube's, and that of the sign-in.
    private struct Failure: Decodable {
        struct Details: Decodable {
            struct Item: Decodable { let reason: String? }
            let message: String?
            let errors: [Item]?
        }
        private enum CodingKeys: CodingKey { case error, error_description }

        let reason: String?
        let message: String?

        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            if let name = try? values.decode(String.self, forKey: .error) {
                reason = name
                message = try values.decodeIfPresent(String.self, forKey: .error_description) ?? name
            } else {
                let details = try values.decode(Details.self, forKey: .error)
                reason = details.errors?.first?.reason
                message = details.message
            }
        }

        init(_ data: Data, _ response: HTTPURLResponse) {
            let given = try? JSONDecoder().decode(Failure.self, from: data)
            reason = given?.reason
            message = given?.message ?? HTTPURLResponse.localizedString(forStatusCode: response.statusCode)
        }
    }

    static func accepted(_ data: Data, _ response: HTTPURLResponse) throws -> Data {
        if 200..<300 ~= response.statusCode { return data }
        let failure = Failure(data, response)
        // YouTube puts HTML into some of its texts, such as `<code>` around the name of a parameter.
        let message = (failure.message ?? "").replacing(/<[^>]*>/, with: "")
        throw YouTubeProblem.refused(status: response.statusCode, reason: failure.reason ?? "", message: message)
    }

    static func read<Answer: Decodable>(_ type: Answer.Type, in data: Data) throws -> Answer {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw YouTubeProblem.refused(status: 200, reason: "", message: error.localizedDescription)
        }
    }

    private static func perform(_ request: URLRequest, with token: String? = nil) async throws -> (Data, HTTPURLResponse) {
        var request = request
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        do {
            let (data, response) = try await session.data(for: request)
            return (data, response as! HTTPURLResponse)
        } catch {
            try Task.checkCancellation()
            if let error = error as? URLError, offline.contains(error.code) { throw YouTubeProblem.offline }
            throw error
        }
    }
}
