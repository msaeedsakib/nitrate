import Foundation

/// Who a video is for.
enum Owner: Hashable, Codable, Sendable {
    case other
    /// The channel's ID on YouTube.
    case channel(String)

    var channel: String? {
        if case .channel(let id) = self { id } else { nil }
    }
}

enum Kind: String, Codable, Sendable {
    case short, normal

    var shape: Shape { self == .short ? .vertical : .horizontal }
}

enum Shape: String, Codable, Sendable {
    case vertical, horizontal

    var width: Int { self == .vertical ? 1080 : 1920 }
    var height: Int { self == .vertical ? 1920 : 1080 }
    /// What a video of this shape becomes on a channel.
    var kind: Kind { self == .vertical ? .short : .normal }
}

enum Status: String, Codable, CaseIterable, Sendable {
    case notMade, ready, posted, saved
}

/// A look the agent is asked for.
struct Style: Hashable, Codable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var line: String
    /// The name of a file in `pictures/` in the app's data.
    var picture: String?
}

/// A style of a video or an identity: one from the list, with how it last was, or typed text.
enum StyleChoice: Hashable, Codable, Sendable {
    case listed(UUID, last: Style)
    case typed(String)

    func isListed(_ id: UUID) -> Bool {
        if case .listed(id, _) = self { true } else { false }
    }
}

/// One version of a video, in `versions/<number>/`.
struct VersionInfo: Hashable, Codable, Sendable {
    var number: Int
    /// When another version took its place. The current one has none.
    var replaced: Date?
}

/// An agent's working folder, `work/<number>/`.
struct WorkInfo: Hashable, Codable, Sendable {
    var number: Int
    /// The version the agent started from. Without one the video was Not made yet.
    var base: Int?
    /// The contents the agent started from. Without a `base` they come from another video.
    var start: Contents?
    /// Whether it was taken in.
    var closed = false
}

/// A file that the video was saved as.
struct SavedFile: Hashable, Codable, Sendable {
    var place: URL
    var date = Date.now
}

/// A video as it stands in the `nitrate.json` of its folder.
struct Video: Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var owner: Owner
    /// Only a channel video has one, and its shape comes from it.
    var kind: Kind?
    var shape: Shape
    var request: String
    var style: StyleChoice?
    var status = Status.notMade
    var created = Date.now
    /// The names of the user's files in `files/`.
    var files: [String] = []
    /// The number of the current version.
    var current: Int?
    var versions: [VersionInfo] = []
    /// The working folders, closed ones too.
    var work: [WorkInfo] = []
    /// The last one saved is the last one here.
    var saved: [SavedFile] = []
    /// What is set for posting it. In "Other" it is kept and not shown.
    var form = Form()
    /// The newest one is the last one here.
    var posts: [Post] = []

    /// Where the video is. Not stored, since the folder can be moved.
    var folder: URL

    /// The name a file gets that it is saved as.
    var savedName: String { name.asFileName + ".mp4" }
}

extension Video: Codable {
    private enum CodingKeys: CodingKey {
        case id, name, owner, kind, shape, request, style, status, created, files, current, versions, work, saved, form,
            posts
    }

    /// A field added later is read with `decodeIfPresent` and a starting value, so that older files still open.
    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(UUID.self, forKey: .id)
        name = try fields.decode(String.self, forKey: .name)
        owner = try fields.decode(Owner.self, forKey: .owner)
        kind = try fields.decodeIfPresent(Kind.self, forKey: .kind)
        shape = try fields.decode(Shape.self, forKey: .shape)
        request = try fields.decode(String.self, forKey: .request)
        style = try fields.decodeIfPresent(StyleChoice.self, forKey: .style)
        status = try fields.decode(Status.self, forKey: .status)
        created = try fields.decode(Date.self, forKey: .created)
        files = try fields.decode([String].self, forKey: .files)
        current = try fields.decodeIfPresent(Int.self, forKey: .current)
        versions = try fields.decodeIfPresent([VersionInfo].self, forKey: .versions) ?? []
        work = try fields.decodeIfPresent([WorkInfo].self, forKey: .work) ?? []
        saved = try fields.decodeIfPresent([SavedFile].self, forKey: .saved) ?? []
        form = try fields.decodeIfPresent(Form.self, forKey: .form) ?? Form()
        posts = try fields.decodeIfPresent([Post].self, forKey: .posts) ?? []
        folder = URL(filePath: "/")
    }
}

/// What a new video starts with.
struct NewVideo: Sendable {
    var name: String
    var owner: Owner
    var kind: Kind?
    var shape: Shape
    var request = ""
    var style: StyleChoice?
}
