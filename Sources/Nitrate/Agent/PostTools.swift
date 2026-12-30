import Foundation
import MCP

/// The tools for the form of a video and for its posts on YouTube.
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
                and title, for update_post, post_video and update_on_youtube.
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
            input: input(GivenFields.schema.merging(["video": video]) { $1 }, required: ["video"])
        ) { arguments, _ in
            try await refusing("Nothing was changed.") {
                let video = try arguments.video(model.library)
                guard let channel = video.owner.channel else { throw ToolProblem(message: FormProblem.noChannel.forAgents) }
                if video.status == .posted {
                    throw ToolProblem(
                        message: "The video is posted already. update_on_youtube changes it there, and post_video posts it again.")
                }
                if model.library.isUploading(video.id) {
                    throw ToolProblem(
                        message: "The video is being uploaded. Its form can be changed once the user has cancelled the upload.")
                }
                let given = try GivenFields(arguments)
                try given.checkDate()
                let fields = try await given.lookedUp(for: video, on: channel, model)
                try checkStillSame(video, model)
                try model.library.setForm(video.id, fields.set)
                return .json(FormAnswer(try arguments.video(model.library), model))
            }
        }
    }

    static func postVideo(_ model: AppModel) -> AgentTool {
        AgentTool(
            name: "post_video",
            description: """
                Posts a video's current version to YouTube, on the channel it is for, and gives its link. Only for when the user \
                has asked for it. The upload goes into the line at once, without a question to the user in the app. The fields \
                given here are set in the video's form first, and the others are taken as they are in the form. A video that is \
                posted already goes up again as a new upload with its own link; its form then starts with what the last post had. \
                A finished video whose shape does not fit the kind the user wants is made again as a second video, with `from` \
                of create_video, and the user checks that one before it is posted. The call waits until YouTube has the video, \
                which takes longer than the video lasts, and longer still when other jobs come first. When the call breaks off, \
                the upload goes on, and get_video tells how it went. The thumbnail and the playlists are sent after that, and \
                get_video names what of them did not get through.
                """,
            input: input(GivenFields.schema.merging(["video": video]) { $1 }, required: ["video"])
        ) { arguments, progress in
            let (id, job) = try await refusing("Nothing was posted.") {
                let video = try arguments.video(model.library)
                let given = try GivenFields(arguments)
                var changed = video
                changed.form = video.startedForm
                given.set(in: &changed.form)
                let values = changed.formValues(on: video.owner.channel.flatMap(model.channels.channel))
                let problems = model.line.problems(of: video, with: values) + (given.hidesDate ? [.dateNotPublic] : [])
                guard problems.isEmpty, let channel = video.owner.channel else { throw refusal(problems) }
                let fields = try await given.lookedUp(for: video, on: channel, model)
                return (video.id, try post(video, with: fields, model))
            }
            switch await outcome(of: job, model, progress) {
            case .done:
                guard let post = model.library.video(id)?.posts.last else {
                    throw ToolProblem(message: "The video was posted, but it does not exist in Nitrate any more.")
                }
                return .json(PostAnswer(post))
            case .failed(let reason): throw ToolProblem(message: "The video was not posted. \(reason)")
            case .cancelled:
                throw ToolProblem(
                    message: "The upload was cancelled: the user cancelled it in Nitrate, deleted the video or removed its "
                        + "channel. The video was not posted.")
            }
        }
    }

    static func updateOnYouTube(_ model: AppModel) -> AgentTool {
        struct Now: Encodable {
            let post: PostAnswer
            let settings: FormAnswer
        }
        var fields = GivenFields.schema
        fields["tell_subscribers"] = nil
        fields["thumbnail"] = [
            "type": "string",
            "description": "The absolute path of a picture in the video's folder. It can be replaced, but not taken away.",
        ]
        fields["when"] = [
            "type": "string",
            "description": """
                `now`, or the date and time the video goes public, such as 2030-01-31T18:00, in the Mac's time zone unless it \
                ends with one, such as Z or +05:00. A date makes the video public then, and is only taken while the video has \
                never been public.
                """,
        ]
        fields["video"] = video
        fields["post"] = [
            "type": "string", "description": "The link or ID of one of the video's posts. Without it the newest one is changed.",
        ]
        return AgentTool(
            name: "update_on_youtube",
            description: """
                Changes the given fields of a posted video on YouTube at once, leaves the others as they are there, and gives the \
                post as it is on YouTube then. Only for when the user has asked for it. Whether subscribers are told can only be \
                chosen when a video is posted. The video itself does not change; post_video posts it again with a new link.
                """,
            input: input(fields, required: ["video"])
        ) { arguments, _ in
            let (video, post, changes) = try await refusing("Nothing was changed.") {
                let video = try arguments.video(model.library)
                let post = try arguments.post(of: video)
                let channel = try model.channels.existing(post.channel)
                if channel.status == .needsSignIn { throw signInLost(channel) }
                let given = try GivenFields(arguments)
                if given.form.tellSubscribers != nil {
                    throw ToolProblem(message: "Whether subscribers are told can only be chosen when a video is posted.")
                }
                if given.emptiesThumbnail {
                    throw ToolProblem(message: "The thumbnail of a posted video can be replaced, but not taken away.")
                }
                try given.checkDate()
                return (video.id, post, try await given.lookedUp(for: video, on: post.channel, model).form)
            }
            /// The form of this post, when the user has it open.
            var open: PostedForm? { model.postedForm?.post?.id == post.id ? model.postedForm : nil }
            do {
                let remote = try await model.postEditor.send(changes, to: post, of: video)
                await open?.show(remote, afterSending: changes, to: post)
                let now = try model.library.existing(video)
                return .json(
                    Now(
                        post: PostAnswer(now.posts.first { $0.id == post.id } ?? post),
                        settings: FormAnswer(remote.values, folder: now.folder)))
            } catch {
                await open?.read()
                switch error {
                case YouTubeProblem.signInLost:
                    let channel = try model.channels.existing(post.channel)
                    throw ToolProblem(message: "\(signInLost(channel).message) Give the changes again after that.")
                case let error as NotPostable: throw ToolProblem(message: "\(refusal(error.problems).message) Nothing was changed.")
                case let error as NotSent where error.partly:
                    throw ToolProblem(message: "Some of the changes are on YouTube, but not all. \(error.reason)")
                case is ToolProblem: throw error
                default: throw ToolProblem(message: "\(error.localizedDescription) Nothing was changed.")
                }
            }
        }
    }

    /// Sets the fields in the video's form and puts its upload into the line. When that fails the form is as it was.
    private static func post(_ video: Video, with fields: GivenFields, _ model: AppModel) throws -> UUID {
        try checkStillSame(video, model)
        let before = try model.library.existing(video.id).form
        do {
            try model.library.setForm(video.id, fields.set)
            let now = try model.library.existing(video.id)
            let values = now.formValues(on: now.owner.channel.flatMap(model.channels.channel))
            return try model.line.upload(video.id, form: values).id
        } catch {
            try? model.library.update(video.id) { $0.form = before }
            throw (error as? NotPostable).map { refusal($0.problems) } ?? ToolProblem(message: error.localizedDescription)
        }
    }

    private static func refusal(_ problems: [FormProblem]) -> ToolProblem {
        ToolProblem(message: problems.map(\.forAgents).joined(separator: " "))
    }

    /// The user can have moved or posted the video while something was read or drawn.
    private static func checkStillSame(_ video: Video, _ model: AppModel) throws {
        guard let now = model.library.video(video.id), now.owner == video.owner, now.posts.count == video.posts.count,
            !model.library.isUploading(video.id)
        else { throw ToolProblem(message: "The video was moved, posted or deleted in the meantime.") }
    }
}

extension Arguments {
    /// The post that the argument `post` names with its link or ID, or the newest one.
    fileprivate func post(of video: Video) throws -> Post {
        guard let newest = video.posts.last else {
            throw ToolProblem(message: "The video is not posted yet. update_post changes its form.")
        }
        let given: String? = try optional("post")
        let link = given.flatMap(URLComponents.init(string:))
        let names = [given, link?.queryItems?.first { $0.name == "v" }?.value, link?.path.split(separator: "/").last.map(String.init)]
        guard let post = given == nil ? newest : video.posts.first(where: { names.contains($0.id) }) else {
            throw ToolProblem(message: "The video has no post \"\(given ?? "")\". get_video gives the ones it has.")
        }
        if post.deleted { throw ToolProblem(message: "\(post.link) does not exist on YouTube any more.") }
        return post
    }
}
