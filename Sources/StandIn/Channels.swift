import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import LocalHTTP
import UniformTypeIdentifiers

/// Google's sign-in and what YouTube says about channels.
extension StandIn {
    /// None of them is on YouTube.
    public struct Channel: Sendable {
        public var id: String
        public var name: String
        /// With its @, or without one an address from before there were handles.
        public var customURL: String?
        /// The colour of its picture, red, green and blue from 0 to 1.
        public var color: [Double]

        public static let first = [
            Channel(id: "UCmadeup-kettle", name: "The Quiet Kettle", customURL: "@quietkettle", color: [0.85, 0.35, 0.2]),
            Channel(id: "UCmadeup-tram", name: "Tram Window Stories", customURL: "@tramwindow", color: [0.15, 0.5, 0.65]),
            Channel(id: "UCmadeup-moth", name: "Moth & Lantern", customURL: "mothandlantern", color: [0.45, 0.35, 0.7]),
        ]
    }

    /// What it gave for sign-ins.
    struct SignIns {
        struct Code {
            let request: [String: String]
            let channel: String?
        }

        var codes: [String: Code] = [:]
        /// The channel of each lasting sign-in, or nothing for an account without a channel.
        var refresh: [String: String?] = [:]
        var access: [String: (channel: String?, ends: Date)] = [:]
    }

    /// No longer accepts what it gave for the sign-ins of a channel until now.
    public func revoke(_ channel: String) {
        state.withLock {
            $0.signIns.refresh = $0.signIns.refresh.filter { $0.value != channel }
            $0.signIns.access = $0.signIns.access.filter { $0.value.channel != channel }
        }
    }

    /// Google's page, where the user is always as quick as told.
    func signInPage(_ request: Request, _ behavior: Behavior) -> Response {
        let query = request.query
        guard let back = query["redirect_uri"].flatMap(URL.init(string:)), back.host() == "127.0.0.1",
            query["response_type"] == "code", query["code_challenge_method"] == "S256", query["code_challenge"] != nil,
            query["client_id"] != nil, query["scope"] == "https://www.googleapis.com/auth/youtube",
            query["access_type"] == "offline", query["prompt"]?.contains("consent") == true
        else { return .error(400, "The stand-in cannot use this sign-in.") }
        var answer = [URLQueryItem(name: "state", value: query["state"])]
        if behavior.denies {
            answer.append(URLQueryItem(name: "error", value: "access_denied"))
        } else {
            let code = "code/\(UUID().uuidString)"
            state.withLock { $0.signIns.codes[code] = .init(request: query, channel: behavior.picks) }
            answer.append(URLQueryItem(name: "code", value: code))
        }
        return Response(status: 302, headers: ["Location": back.appending(queryItems: answer).absoluteString])
    }

    func token(_ request: Request, _ behavior: Behavior) -> Response {
        let form = URLComponents(string: "?" + String(decoding: request.body, as: UTF8.self))?.queryItems ?? []
        let fields = Dictionary(form.map { ($0.name, $0.value ?? "") }) { $1 }
        func refusal(_ error: String, _ text: String) -> Response {
            .json(400, ["error": error, "error_description": text])
        }
        guard fields["client_id"]?.isEmpty == false, fields["client_secret"]?.isEmpty == false else {
            return refusal("invalid_client", "The OAuth client was not found.")
        }
        return state.withLock { state in
            let channel: String?
            var answer: [String: Any] = [
                "token_type": "Bearer", "scope": "https://www.googleapis.com/auth/youtube", "expires_in": behavior.tokenLife,
            ]
            switch fields["grant_type"] {
            case "authorization_code":
                let digest = Data(SHA256.hash(data: Data((fields["code_verifier"] ?? "").utf8))).base64EncodedString()
                let challenge = digest.replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
                guard let code = fields["code"].flatMap({ state.signIns.codes.removeValue(forKey: $0) }),
                    code.request["code_challenge"] == challenge, code.request["redirect_uri"] == fields["redirect_uri"],
                    code.request["client_id"] == fields["client_id"]
                else { return refusal("invalid_grant", "Malformed auth code.") }
                channel = code.channel
                let refresh = "refresh-\(UUID().uuidString)"
                state.signIns.refresh[refresh] = .some(channel)
                answer["refresh_token"] = refresh
            case "refresh_token":
                guard let signedIn = fields["refresh_token"].flatMap({ state.signIns.refresh[$0] }) else {
                    return refusal("invalid_grant", "Token has been expired or revoked.")
                }
                channel = signedIn
            default: return refusal("unsupported_grant_type", "Invalid grant_type")
            }
            let access = "access-\(UUID().uuidString)"
            state.signIns.access[access] = (channel, .now.addingTimeInterval(Double(behavior.tokenLife)))
            answer["access_token"] = access
            return .json(200, answer)
        }
    }

    func youtube(_ request: Request, _ behavior: Behavior) -> Response {
        let token = request.headers["authorization"]?.replacing("Bearer ", with: "")
        guard let (id, ends) = token.flatMap({ token in state.withLock { $0.signIns.access[token] } }), ends > .now else {
            return .refusal(401, "authError", "Invalid Credentials")
        }
        switch (request.method, request.path) {
        case ("POST", "/upload/youtube/v3/videos"): return startUpload(request, to: id ?? "", behavior)
        case ("PUT", "/upload/youtube/v3/videos"): return takePart(request)
        case ("DELETE", "/upload/youtube/v3/videos"): return endUpload(request)
        case ("DELETE", "/youtube/v3/videos"): return deleteVideo(request, of: id)
        case ("GET", "/youtube/v3/videos"): return video(request, of: id, behavior)
        case ("PUT", "/youtube/v3/videos"): return change(request, of: id, behavior)
        case ("POST", "/upload/youtube/v3/thumbnails/set"): return takeThumbnail(request, of: id, behavior)
        case ("GET", "/youtube/v3/playlistItems"): return playlistEntries(request, of: id, behavior)
        case ("POST", "/youtube/v3/playlistItems"): return addToPlaylist(request, of: id, behavior)
        case ("DELETE", "/youtube/v3/playlistItems"): return removeFromPlaylist(request, of: id)
        case ("GET", "/youtube/v3/channels") where request.query["mine"] == "true":
            // An account without a channel gets an answer without `items`.
            guard let channel = behavior.channels.first(where: { $0.id == id }) else {
                return .json(200, ["kind": "youtube#channelListResponse"])
            }
            let address = "http://\(request.headers["host"] ?? "")/pictures/\(channel.id)"
            var snippet: [String: Any] = [
                "title": channel.name,
                "thumbnails": ["default": ["url": address], "medium": ["url": address], "high": ["url": address]],
            ]
            snippet["customUrl"] = channel.customURL
            return .json(200, [
                "kind": "youtube#channelListResponse", "items": [["id": channel.id, "snippet": snippet] as [String: Any]],
            ])
        case ("GET", "/youtube/v3/playlists") where request.query["mine"] == "true":
            let size = min(request.query["maxResults"].flatMap { Int($0) } ?? 5, 50)
            let start = request.query["pageToken"].flatMap { Int($0) } ?? 0
            let numbers = (1...max(behavior.playlists, 1)).prefix(behavior.playlists).dropFirst(start).prefix(size)
            let listed = numbers.map { (id: Self.playlistID($0, of: id), title: Self.playlist($0)) }
                .filter { !behavior.lostPlaylists.contains($0.id) }
            var answer: [String: Any] = [
                "kind": "youtube#playlistListResponse",
                "items": listed.map { ["id": $0.id, "snippet": ["title": $0.title]] as [String: Any] },
            ]
            if start + size < behavior.playlists { answer["nextPageToken"] = "\(start + size)" }
            return .json(200, answer)
        case ("GET", "/youtube/v3/videoCategories") where request.query["regionCode"]?.count == 2:
            let categories = [
                ("1", "Film & Animation", true), ("18", "Short Movies", false), ("22", "People & Blogs", true),
                ("26", "Howto & Style", true), ("27", "Education", true), ("28", "Science & Technology", true),
            ]
            return .json(200, [
                "kind": "youtube#videoCategoryListResponse",
                "items": categories.map { ["id": $0, "snippet": ["title": $1, "assignable": $2]] as [String: Any] },
            ])
        default: return .refusal(404, "notFound", "The stand-in does not know \(request.method) \(request.path).")
        }
    }

    static func playlistID(_ number: Int, of channel: String?) -> String { "PL\(channel ?? "")-\(number)" }

    private static func playlist(_ number: Int) -> String {
        let names = ["Kitchen Sounds", "Small Machines", "Rainy Day Repairs"]
        return number <= names.count ? names[number - 1] : "Shelf \(number)"
    }

    func channelPicture(_ id: String, _ behavior: Behavior) -> Response {
        guard let channel = behavior.channels.first(where: { $0.id == id }), let picture = Self.circle(channel.color) else {
            return Response(status: 404)
        }
        return Response(status: 200, headers: ["Content-Type": "image/png"], body: .whole(picture))
    }

    /// A light circle on a colour.
    private static func circle(_ color: [Double]) -> Data? {
        let context = CGContext(
            data: nil, width: 240, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: color[0], green: color[1], blue: color[2], alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 240, height: 240))
        context.setFillColor(CGColor(gray: 1, alpha: 0.85))
        context.fillEllipse(in: CGRect(x: 70, y: 70, width: 100, height: 100))
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, context.makeImage()!, nil)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }
}

extension Response {
    /// The form YouTube gives its errors.
    static func refusal(_ status: Int, _ reason: String, _ message: String) -> Response {
        let item = ["message": message, "domain": "youtube", "reason": reason]
        return .json(status, ["error": ["code": status, "message": message, "errors": [item]] as [String: Any]])
    }
}
