import Foundation
import MCP

extension AgentTools {
    static func listVideos(_ model: AppModel) -> AgentTool {
        struct Listed: Encodable {
            let name: String
            let id: UUID
            let `for`: String
            let channelName: String?
            let kind: Kind?
            let shape: Shape
            let status: String
            let length: Double?
            let day: String
        }
        let statuses = Status.allCases.map(\.title)
        return AgentTool(
            name: "list_videos",
            description: """
                Lists the videos in Nitrate, newest first: each one's name, ID, who it is for, which is "Other" or the ID of a \
                channel with its name, kind and shape, status, length in seconds once it is made, and the day it was created.
                """,
            input: input([
                "for": [
                    "type": "string",
                    "description": """
                        Only the videos for this: the ID, handle or name of a channel, also of a removed one, or "Other" for \
                        videos without a channel.
                        """,
                ],
                "status": [
                    "type": "string", "enum": .array(statuses.map { .string($0) }),
                    "description": "Only the videos with this status.",
                ],
            ])
        ) { arguments, _ in
            let owner = try arguments.owner("for", model.channels, removedToo: true)
            let status: String? = try arguments.optional("status")
            if let status, !statuses.contains(status) {
                throw ToolProblem(message: "There is no status \"\(status)\". A video is \(statuses.formatted(.list(type: .or))).")
            }
            let day = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()
            return .json(
                model.library.videos
                    .filter { (owner == nil || $0.owner == owner) && (status == nil || $0.status.title == status) }
                    .map {
                        Listed(
                            name: $0.name, id: $0.id, for: $0.owner.forAgents,
                            channelName: $0.owner == .other ? nil : model.channels.name(of: $0.owner), kind: $0.kind,
                            shape: $0.shape, status: $0.status.title, length: model.pictures.length(of: $0),
                            day: $0.created.formatted(day))
                    })
        }
    }

    static func getVideo(_ model: AppModel) -> AgentTool {
        AgentTool(
            name: "get_video",
            description: """
                Gives a video's fields, the paths of its files and media, the names of the clips and music that are still being \
                made, its style, the contents of its current version with the user's edits, the files it was saved as, and its \
                jobs: those that wait or run, and a failed one. A job's `reason` says why it failed or what it waits for. A save \
                or an upload that is neither among them nor done was cancelled. A channel video comes with the channel's \
                identity; the user's request wins over it. It also has a form with its settings for YouTube, and `notYet` in it \
                says what still keeps the video from being posted. That of a posted video is for posting it again. \
                `posts` has every link the video got on YouTube, and `missing` in it the thumbnail or a playlist that did not \
                get through. The files and media are write-protected: save a changed file under a new name.
                """,
            input: input(["video": video], required: ["video"])
        ) { arguments, _ in
            let video = try arguments.video(model.library)
            return .json(VideoAnswer(video, model, contents: try model.library.currentFolder(video.id).map(Contents.read)))
        }
    }

    static func createVideo(_ model: AppModel) -> AgentTool {
        struct Created: Encodable {
            let video: VideoAnswer
            let folder: String
            let about: String
            let notCopied: [NotCopied]
        }
        return AgentTool(
            name: "create_video",
            description: """
                Creates a video, which starts as Not made yet, and gives it with its ID and the path of its working folder. A \
                video for a channel needs a kind and comes with the channel's identity; the user's request wins over it. An \
                "Other" video needs a shape. With `from` it starts from another video, which stays as it is. Files that could \
                not be copied are named with the reason.
                """,
            input: input(
                [
                    "name": ["type": "string", "description": "What the video is called in the app."],
                    "for": owner,
                    "kind": [
                        "type": "string", "enum": ["short", "normal"],
                        "description": """
                            Only for a channel video: a Short, 1080 × 1920, or a Normal video, 1920 × 1080. Without it the \
                            channel's usual kind is taken. If it has none, ask the user.
                            """,
                    ],
                    "shape": [
                        "type": "string", "enum": ["vertical", "horizontal"],
                        "description": "Only for an \"Other\" video: 1080 × 1920 or 1920 × 1080.",
                    ],
                    "request": request, "style": style,
                    "files": paths("Absolute paths of the user's files on this Mac, which are copied into the video."),
                    "from": [
                        "type": "string",
                        "description": """
                            The ID of a video to start from. The new one gets a copy of its request, style, files and media, and \
                            its current version in the working folder. A request or style given here is taken instead.
                            """,
                    ],
                ], required: ["name", "for"])
        ) { arguments, _ in
            let name = try arguments.optional("name") ?? ""
            let owner = try arguments.owner("for", model.channels)
            var kind: Kind? = try arguments.optional("kind")
            let givenShape: Shape? = try arguments.optional("shape")
            let style: String? = try arguments.optional("style")
            let request: String? = try arguments.optional("request")
            let files: [String] = try arguments.optional("files") ?? []
            let from = try arguments.optional("from").map(model.library.existing)

            var missing: [String] = []
            if name.isBlank { missing.append("name") }
            if owner == nil { missing.append("for") }
            if owner == .other, givenShape == nil { missing.append("shape") }
            if owner == nil, kind == nil, givenShape == nil { missing.append("kind or shape") }
            guard let owner, missing.isEmpty else {
                throw ToolProblem(message: "The video was not created. Missing: \(missing.joined(separator: ", ")).")
            }
            if let problem = problem(with: kind, givenShape, for: owner) {
                throw ToolProblem(message: "The video was not created. \(problem)")
            }
            kind = kind ?? model.channels.identity(of: owner)?.usualKind
            guard let shape = kind?.shape ?? givenShape else {
                throw ToolProblem(
                    message: "The video was not created. No kind was given, and the channel \"\(model.channels.name(of: owner))\" "
                        + "has no usual one. Ask the user whether it is a Short or a Normal video, then give `kind`.")
            }
            let id = try model.library.create(
                NewVideo(
                    name: name, owner: owner, kind: kind, shape: shape, request: request ?? from?.request ?? "",
                    style: style.map { choice(for: $0, model) } ?? from?.style)
            ).id
            let folder: URL
            do {
                folder = try model.library.startWork(id, from: from?.id)
            } catch {
                try? await model.library.delete(id)
                throw error
            }
            let added = await model.library.addFiles(files.map { URL(filePath: $0) }, to: id)
            let video = try model.library.existing(id)
            return .json(
                Created(
                    video: VideoAnswer(video, model), folder: folder.path, about: about(from, shape),
                    notCopied: added.failed.map(NotCopied.init)))
        }
    }

    /// What is in the working folder of a video that was made from another one or from nothing.
    private static func about(_ from: Video?, _ shape: Shape) -> String {
        guard let from, from.current != nil else { return emptyFolder }
        let about = "The working folder holds the current version of \"\(from.name)\". \(aboutEdits)"
        if from.shape == shape { return about }
        return about + " `width` and `height` were set to \(shape.width) and \(shape.height), since this video is "
            + "\(shape.rawValue). Nothing else was changed."
    }

    /// What is wrong when a kind or a shape is given that such a video does not take.
    private static func problem(with kind: Kind?, _ shape: Shape?, for owner: Owner) -> String? {
        if owner == .other { return kind == nil ? nil : "An \"Other\" video has no kind. Give `shape` instead." }
        return shape == nil ? nil : "The shape of a channel video comes from its kind. Give `kind` instead of `shape`."
    }

    static func updateVideo(_ model: AppModel) -> AgentTool {
        AgentTool(
            name: "update_video",
            description: """
                Changes the given fields of a video, leaves the others as they are, and gives all of its fields. Moved from \
                "Other" to a channel, a vertical video becomes a Short and a horizontal one a Normal video. Moved to "Other", \
                it has no kind and keeps its shape.
                """,
            input: input(
                [
                    "video": video,
                    "name": ["type": "string", "description": "What the video is called in the app. It cannot be empty."],
                    "for": owner,
                    "kind": [
                        "type": "string", "enum": ["short", "normal"],
                        "description": """
                            Only for a channel video: a Short, 1080 × 1920, or a Normal video, 1920 × 1080. It can only be \
                            changed while the video is Not made yet.
                            """,
                    ],
                    "shape": [
                        "type": "string", "enum": ["vertical", "horizontal"],
                        "description": """
                            Only for an "Other" video: 1080 × 1920 or 1920 × 1080. It can only be changed while the video is Not \
                            made yet.
                            """,
                    ],
                    "request": request, "style": style,
                ], required: ["video"])
        ) { arguments, _ in
            let video = try arguments.video(model.library)
            let name: String? = try arguments.optional("name")
            let owner = try arguments.owner("for", model.channels) ?? video.owner
            let kind: Kind? = try arguments.optional("kind")
            let shape: Shape? = try arguments.optional("shape")
            let request: String? = try arguments.optional("request")
            let style: String? = try arguments.optional("style")
            if name?.isBlank == true { throw ToolProblem(message: "The name cannot be empty. Nothing was changed.") }
            if let problem = problem(with: kind, shape, for: owner) {
                throw ToolProblem(message: "\(problem) Nothing was changed.")
            }
            do {
                try model.library.move(video.id, to: owner) {
                    if let name { $0.name = name }
                    if let kind { $0.kind = kind }
                    if let shape { $0.shape = shape }
                    if let request { $0.request = request }
                    if let style { $0.style = choice(for: style, model) }
                }
            } catch Library.Problem.fixedKindOrShape {
                throw ToolProblem(
                    message: "The kind and shape can only be changed while the video is Not made yet. Another shape is made as "
                        + "a second video. Nothing was changed.")
            } catch Library.Problem.cannotMove(let reason) {
                throw ToolProblem(message: "\(reason) Nothing was changed.")
            }
            return .json(VideoAnswer(try model.library.existing(video.id), model))
        }
    }

    static func addFiles(_ model: AppModel) -> AgentTool {
        struct Added: Encodable {
            let copies: [String]
            let notCopied: [NotCopied]
        }
        return AgentTool(
            name: "add_files",
            description: """
                Copies files on this Mac into a video. Gives the paths of the copies, and names each file that could not be \
                copied with the reason. A copy whose name is taken gets a number. The copies are write-protected: save a changed \
                file under a new name.
                """,
            input: input(
                ["video": video, "paths": paths("Absolute paths of files on this Mac.")], required: ["video", "paths"])
        ) { arguments, _ in
            let id = try arguments.video(model.library).id
            let paths: [String] = try arguments.required("paths")
            let added = await model.library.addFiles(paths.map { URL(filePath: $0) }, to: id)
            _ = try model.library.existing(id)
            return .json(Added(copies: added.copies.map(\.path), notCopied: added.failed.map(NotCopied.init)))
        }
    }

    private struct NotCopied: Encodable {
        let path: String
        let reason: String

        init(file: URL, reason: String) {
            path = file.path
            self.reason = reason
        }
    }

    // MARK: Arguments

    static let video: Value = ["type": "string", "description": "The video's ID."]
    private static let owner: Value = [
        "type": "string",
        "description": """
            Who the video is for: the ID, handle or name of a channel from list_channels, or "Other" for a video without a channel.
            """,
    ]
    private static let request: Value = ["type": "string", "description": "What the user wants, in their words."]
    private static let style: Value = [
        "type": "string",
        "description": "The name of a style from list_styles, or a text of its own. Empty for no style.",
    ]

    private static func paths(_ description: Value) -> Value {
        ["type": "array", "items": ["type": "string"], "description": description]
    }

    private static func choice(for style: String, _ model: AppModel) -> StyleChoice? {
        style.isBlank ? nil : model.styles.choice(for: style)
    }
}

extension Arguments {
    /// The video that the argument `video` names with its ID.
    @MainActor
    func video(_ library: Library) throws -> Video {
        try library.existing(required("video"))
    }

    /// "Other", or a channel by its ID, handle or name.
    @MainActor
    fileprivate func owner(_ name: String, _ channels: Channels, removedToo: Bool = false) throws -> Owner? {
        guard let owner: String = try optional(name) else { return nil }
        if owner.caseInsensitiveCompare("Other") == .orderedSame { return .other }
        return .channel(try channels.existing(owner, removedToo: removedToo).id)
    }
}

extension Library {
    /// The video, or an error in words for the agent.
    func existing(_ id: UUID) throws -> Video {
        guard let video = video(id) else {
            throw ToolProblem(message: "The video \(id) does not exist any more. list_videos gives the ones that do.")
        }
        return video
    }
}

extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
