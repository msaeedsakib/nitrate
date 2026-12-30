import Foundation

enum ChannelStatus: String, Codable, Sendable {
    case connected, needsSignIn, removed
}

/// A YouTube channel the user connected. Its sign-in is in the Keychain.
struct Channel: Codable, Identifiable, Sendable {
    /// YouTube's.
    let id: String
    var name: String
    /// With its @.
    var handle: String?
    /// The name of a file in `channels/` in the app's data, or empty while YouTube has not given one.
    var picture: String
    var status = ChannelStatus.connected
    var connected = Date.now
    /// Nothing until it is filled in.
    var identity: Identity?
    /// The settings its last upload was uploaded with.
    var lastUpload: FormValues?
    /// As they were last read from YouTube.
    var playlists: [Playlist]?
}

/// What a sign-in did, with the ID of the channel that was picked at Google.
enum Connected: Equatable, Sendable {
    case new(String)
    /// It was in the app already.
    case renewed(String)
    /// It had been removed.
    case back(String)

    var id: String {
        switch self {
        case .new(let id), .renewed(let id), .back(let id): id
        }
    }
}
