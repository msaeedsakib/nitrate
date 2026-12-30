import Foundation
import MCP

/// The fields of a form that an agent gave with a call.
struct GivenFields {
    /// Without the playlists, the category and the thumbnail until they were looked up.
    private(set) var form = Form()
    /// Whether a date was given for a video that would not be public.
    let hidesDate: Bool
    private let playlists: [String]?
    private let category: String?
    private let thumbnail: String?
    private let moment: Double?

    static let schema: [String: Value] = [
        "title": ["type": "string", "description": "At most 100 characters, without < and >."],
        "description": ["type": "string", "description": "At most 5,000 characters, without < and >."],
        "tags": [
            "type": "array", "items": ["type": "string"],
            "description": "They take the place of the ones before. At most 500 characters together.",
        ],
        "visibility": [
            "type": "string", "enum": ["public", "unlisted", "private"],
            "description": "Unlisted and private take a date away, since only a public video can have one.",
        ],
        "when": [
            "type": "string",
            "description": """
                `now`, or the date and time the video goes public, such as 2030-01-31T18:00, in the Mac's time zone unless it \
                ends with one, such as Z or +05:00. A date makes the video public.
                """,
        ],
        "thumbnail": [
            "type": "string",
            "description": "The absolute path of a picture in the video's folder. Empty for none, with which YouTube picks one.",
        ],
        "thumbnail_moment": [
            "type": "number",
            "description": """
                In place of `thumbnail`: the moment of the video, in seconds, that is drawn as the thumbnail. It stays the same \
                when the video changes later.
                """,
        ],
        "playlists": [
            "type": "array", "items": ["type": "string"],
            "description": """
                IDs or titles of the channel's playlists from get_post_options. They take the place of the ones before. An empty \
                list for none.
                """,
        ],
        "category": [
            "type": "string",
            "description": "The ID or title of a category from get_post_options. Empty leaves it to YouTube.",
        ],
        "made_for_kids": ["type": "boolean", "description": "Whether the video is made for kids."],
        "tell_subscribers": [
            "type": "boolean", "description": "Whether subscribers are told of the video when it is public.",
        ],
        "altered": [
            "type": "boolean", "description": "Whether the video has altered or synthetic content that seems real.",
        ],
        "paid_promotion": ["type": "boolean", "description": "Whether the video has paid promotion."],
        "embedding": ["type": "boolean", "description": "Whether other sites can embed the video."],
        "licence": ["type": "string", "enum": ["youtube", "creativeCommon"]],
    ]

    init(_ arguments: Arguments) throws {
        form.title = try arguments.optional("title")
        form.description = try arguments.optional("description")
        form.tags = try arguments.optional("tags").map { (tags: [String]) in tags.flatMap(FormValues.tags) }
        let visibility: Visibility? = try arguments.optional("visibility")
        form.visibility = visibility
        form.when = try arguments.optional("when").map(Self.when)
        hidesDate = form.when?.date != nil && visibility != nil && visibility != .public
        form.madeForKids = try arguments.optional("made_for_kids")
        form.tellSubscribers = try arguments.optional("tell_subscribers")
        form.altered = try arguments.optional("altered")
        form.paidPromotion = try arguments.optional("paid_promotion")
        form.embedding = try arguments.optional("embedding")
        form.licence = try arguments.optional("licence")
        playlists = try arguments.optional("playlists")
        category = try arguments.optional("category")
        thumbnail = try arguments.optional("thumbnail")
        moment = try arguments.optional("thumbnail_moment")
        if thumbnail != nil, moment != nil {
            throw ToolProblem(message: "Give `thumbnail` or `thumbnail_moment`, not both.")
        }
    }

    /// Whether the video is to have no thumbnail.
    var emptiesThumbnail: Bool { thumbnail?.isBlank == true }

    func checkDate() throws {
        if hidesDate { throw ToolProblem(message: "Only a public video can have a date, so `when` does not go with `visibility`.") }
        if let date = form.when?.date, date <= .now { throw ToolProblem(message: "The time given as `when` has passed.") }
    }

    /// With the playlists and the category YouTube has by these names, and the thumbnail as a file of the video.
    @MainActor
    func lookedUp(for video: Video, on channel: String, _ model: AppModel) async throws -> GivenFields {
        var found = self
        if let playlists {
            let there =
                try await playlists.isEmpty
                ? [] : AgentTools.reading(model.channels.existing(channel)) { try await model.channels.readPlaylists(of: channel) }
            found.form.choose(
                try playlists.map { try Self.found($0, in: there, "playlist", id: \.id, title: \.title) }, of: channel)
        }
        if let category {
            if category.isBlank {
                found.form.category = .leftToYouTube
            } else {
                let there = try await AgentTools.reading(model.channels.existing(channel)) {
                    try await model.channels.readCategories(for: channel)
                }
                found.form.category = .id(try Self.found(category, in: there, "category", id: \.id, title: \.title).id)
            }
        }
        // Last, since it makes a file.
        found.form.thumbnail = try await picture(for: video)
        return found
    }

    /// Sets the given fields in a form and leaves the others as they are.
    func set(in other: inout Form) {
        func set<Value>(_ field: WritableKeyPath<Form, Value?>) {
            if let value = form[keyPath: field] { other[keyPath: field] = value }
        }
        set(\.title)
        set(\.description)
        set(\.tags)
        set(\.visibility)
        set(\.when)
        set(\.thumbnail)
        if emptiesThumbnail { other.thumbnail = nil }
        set(\.playlists)
        set(\.playlistsOf)
        set(\.category)
        set(\.madeForKids)
        set(\.tellSubscribers)
        set(\.altered)
        set(\.paidPromotion)
        set(\.embedding)
        set(\.licence)
    }

    private static func found<Option>(
        _ text: String, in options: [Option], _ what: String, id: (Option) -> String, title: (Option) -> String
    ) throws -> Option {
        if let option = options.first(where: { id($0) == text }) { return option }
        let named = options.filter { title($0).caseInsensitiveCompare(text) == .orderedSame }
        if named.count > 1 {
            throw ToolProblem(message: "Several options are called \"\(text)\". Give the ID of the \(what).")
        }
        guard let option = named.first else {
            throw ToolProblem(message: "There is no \(what) \"\(text)\". get_post_options gives the ones there are.")
        }
        return option
    }

    /// The path of the thumbnail in the video's folder.
    @MainActor
    private func picture(for video: Video) async throws -> String? {
        do {
            if let moment { return try await Thumbnail.moment(moment, of: video) }
            guard let thumbnail, !emptiesThumbnail else { return nil }
            guard thumbnail.hasPrefix("/") else { throw Styles.Problem.notAPicture }
            return try await Thumbnail.take(URL(filePath: thumbnail), for: video)
        } catch Styles.Problem.notAPicture {
            throw ToolProblem(message: "\"\(thumbnail ?? "")\" is not the absolute path of a picture that can be read.")
        }
    }

    private static func when(_ text: String) throws -> When {
        if text == "now" { return .now }
        let reader = DateFormatter()
        reader.locale = Locale(identifier: "en_US_POSIX")
        let date = ["yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd'T'HH:mm:ss"].flatMap { [$0, $0 + "XXXXX"] }.lazy.compactMap { format in
            reader.dateFormat = format
            return reader.date(from: text)
        }.first
        guard let date else {
            throw ToolProblem(message: "`when` cannot be \"\(text)\". It is `now` or a date and time such as 2030-01-31T18:00.")
        }
        return .at(date)
    }
}

extension AgentTools {
    /// Says for which channel YouTube did not answer.
    static func reading<Answer: Sendable>(_ channel: Channel, _ read: () async throws -> Answer) async throws -> Answer {
        do {
            return try await read()
        } catch YouTubeProblem.signInLost {
            throw signInLost(channel)
        } catch let problem as YouTubeProblem {
            throw ToolProblem(message: "YouTube could not be asked: \(problem.localizedDescription)")
        }
    }

    static func signInLost(_ channel: Channel) -> ToolProblem {
        ToolProblem(message: "The user has to sign in to the channel \"\(channel.name)\" again in Nitrate first.")
    }

    /// Ends what is said of a problem with what did not happen because of it.
    static func refusing<Answer>(_ nothing: String, _ work: () async throws -> Answer) async throws -> Answer {
        do {
            return try await work()
        } catch let problem as ToolProblem {
            throw ToolProblem(message: "\(problem.message) \(nothing)")
        }
    }
}
