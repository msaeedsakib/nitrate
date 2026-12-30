import Foundation
import MCP

/// The tools for the form of a video.
extension AgentTools {
    static func getPostOptions(_ model: AppModel) -> AgentTool {
        struct Options: Encodable {
            let playlists: [Playlist]
            let categories: [Category]
        }
        return AgentTool(
            name: "get_post_options",
            description: """
                Gives the playlists a channel has on YouTube now and the categories YouTube has for its videos, each with its ID \
                and title, for update_post.
                """,
            input: input(["channel": channel], required: ["channel"])
        ) { arguments, _ in
            let channel = try arguments.channel(model.channels)
            return .json(
                try await reading(channel) {
                    Options(
                        playlists: try await model.channels.readPlaylists(of: channel.id),
                        categories: try await model.channels.readCategories(for: channel.id))
                })
        }
    }

    static func updatePost(_ model: AppModel) -> AgentTool {
        AgentTool(
            name: "update_post",
            description: """
                Changes the given fields of the form a channel video is posted to YouTube with, leaves the others as they are, \
                and gives the whole form. `notYet` in it says what still keeps the video from being posted. It works before the \
                video is made too, but not while it is being uploaded or once it is posted. It does not post anything.
                """,
            input: input(
                [
                    "video": video,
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
                            `now`, or the date and time the video goes public, such as 2030-01-31T18:00, in the Mac's time zone \
                            unless it ends with one, such as Z or +05:00. A date makes the video public.
                            """,
                    ],
                    "thumbnail": [
                        "type": "string",
                        "description": """
                            The absolute path of a picture in the video's folder. Empty for none, with which YouTube picks one.
                            """,
                    ],
                    "thumbnail_moment": [
                        "type": "number",
                        "description": """
                            In place of `thumbnail`: the moment of the video, in seconds, that is drawn as the thumbnail. It \
                            stays the same when the video changes later.
                            """,
                    ],
                    "playlists": [
                        "type": "array", "items": ["type": "string"],
                        "description": """
                            IDs or titles of the channel's playlists from get_post_options. They take the place of the ones \
                            before. An empty list for none.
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
                        "type": "boolean",
                        "description": "Whether the video has altered or synthetic content that seems real.",
                    ],
                    "paid_promotion": ["type": "boolean", "description": "Whether the video has paid promotion."],
                    "embedding": ["type": "boolean", "description": "Whether other sites can embed the video."],
                    "licence": ["type": "string", "enum": ["youtube", "creativeCommon"]],
                ], required: ["video"])
        ) { arguments, _ in
            let video = try arguments.video(model.library)
            guard let id = video.owner.channel else {
                throw refusal("The video is for \"Other\", which has no form. update_video gives it to a channel.")
            }
            if video.status == .posted { throw refusal("The video is posted already.") }
            if model.library.isUploading(video.id) {
                throw refusal("The video is being uploaded. Its form can be changed once the user has cancelled the upload.")
            }

            let title: String? = try arguments.optional("title")
            let description: String? = try arguments.optional("description")
            let tags: [String]? = try arguments.optional("tags")
            let visibility: Visibility? = try arguments.optional("visibility")
            let when = try arguments.optional("when").map(when)
            let path: String? = try arguments.optional("thumbnail")
            let moment: Double? = try arguments.optional("thumbnail_moment")
            let playlistNames: [String]? = try arguments.optional("playlists")
            let categoryName: String? = try arguments.optional("category")
            let madeForKids: Bool? = try arguments.optional("made_for_kids")
            let tellSubscribers: Bool? = try arguments.optional("tell_subscribers")
            let altered: Bool? = try arguments.optional("altered")
            let paidPromotion: Bool? = try arguments.optional("paid_promotion")
            let embedding: Bool? = try arguments.optional("embedding")
            let licence: Licence? = try arguments.optional("licence")
            if let visibility, visibility != .public, when?.date != nil {
                throw refusal("Only a public video can have a date, so `when` does not go with \(visibility.rawValue).")
            }
            if path != nil, moment != nil {
                throw refusal("Give `thumbnail` or `thumbnail_moment`, not both.")
            }

            var playlists: [Playlist]?
            if let playlistNames {
                let there =
                    try await playlistNames.isEmpty
                    ? [] : reading(model.channels.existing(id)) { try await model.channels.readPlaylists(of: id) }
                playlists = try playlistNames.map { try found($0, in: there, "playlist", id: \.id, title: \.title) }
            }
            var category: CategoryChoice?
            if let categoryName {
                if categoryName.isBlank {
                    category = .leftToYouTube
                } else {
                    let there = try await reading(model.channels.existing(id)) {
                        try await model.channels.readCategories(for: id)
                    }
                    category = .id(try found(categoryName, in: there, "category", id: \.id, title: \.title).id)
                }
            }
            // Last, since it makes a file.
            let thumbnail = try await thumbnail(path, moment, of: video)

            // The user can have moved or posted it in the meantime.
            guard let now = model.library.video(video.id), now.owner == video.owner, now.status != .posted,
                !model.library.isUploading(video.id)
            else {
                throw refusal("The video was moved, posted or deleted in the meantime.")
            }
            try model.library.setForm(video.id) { form in
                if let title { form.title = title }
                if let description { form.description = description }
                if let tags { form.tags = tags.flatMap(FormValues.tags) }
                if let visibility { form.visibility = visibility }
                if let when { form.when = when }
                if let thumbnail { form.thumbnail = thumbnail }
                if let playlists { form.choose(playlists, of: id) }
                if let category { form.category = category }
                if let madeForKids { form.madeForKids = madeForKids }
                if let tellSubscribers { form.tellSubscribers = tellSubscribers }
                if let altered { form.altered = altered }
                if let paidPromotion { form.paidPromotion = paidPromotion }
                if let embedding { form.embedding = embedding }
                if let licence { form.licence = licence }
            }
            return .json(FormAnswer(try arguments.video(model.library), model))
        }
    }

    private static func refusal(_ why: String) -> ToolProblem {
        ToolProblem(message: "\(why) Nothing was changed.")
    }

    /// Says for which channel YouTube did not answer.
    private static func reading<Answer: Sendable>(
        _ channel: Channel, _ read: () async throws -> Answer
    ) async throws -> Answer {
        do {
            return try await read()
        } catch YouTubeProblem.signInLost {
            throw refusal("The user has to sign in to the channel \"\(channel.name)\" again in Nitrate first.")
        } catch let problem as YouTubeProblem {
            throw refusal("YouTube could not be asked: \(problem.localizedDescription)")
        }
    }

    private static func found<Option>(
        _ text: String, in options: [Option], _ what: String, id: (Option) -> String, title: (Option) -> String
    ) throws -> Option {
        if let option = options.first(where: { id($0) == text }) { return option }
        let named = options.filter { title($0).caseInsensitiveCompare(text) == .orderedSame }
        if named.count > 1 { throw refusal("Several options are called \"\(text)\". Give the ID of the \(what).") }
        guard let option = named.first else {
            throw refusal("There is no \(what) \"\(text)\". get_post_options gives the ones there are.")
        }
        return option
    }

    /// The path in the video's folder, or `.some(nil)` for none. Nothing when neither was given.
    private static func thumbnail(_ path: String?, _ moment: Double?, of video: Video) async throws -> String?? {
        do {
            if let moment { return try await Thumbnail.moment(moment, of: video) }
            guard let path else { return nil }
            if path.isBlank { return .some(nil) }
            guard path.hasPrefix("/") else { throw Styles.Problem.notAPicture }
            return try await Thumbnail.take(URL(filePath: path), for: video)
        } catch Styles.Problem.notAPicture {
            throw refusal("\"\(path ?? "")\" is not the absolute path of a picture that can be read.")
        } catch let problem as ToolProblem {
            throw refusal(problem.message)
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
            throw refusal("`when` cannot be \"\(text)\". It is `now` or a date and time such as 2030-01-31T18:00.")
        }
        if date <= .now { throw refusal("The time \"\(text)\" has passed.") }
        return .at(date)
    }
}
