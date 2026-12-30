import Foundation

/// A video as the agent sees it.
struct VideoAnswer: Encodable {
    let id: UUID
    let name: String
    let `for`: String
    let channel: ChannelAnswer?
    let kind: Kind?
    let shape: Shape
    let request: String
    let style: StyleAnswer?
    /// Said in place of a style.
    let noStyle: String?
    let status: String
    let length: Double?
    let created: String
    let files: [String]
    let media: [String]
    /// The names of the clips and music that are still being made.
    let making: [String]
    let saved: [SavedAnswer]
    let jobs: [JobAnswer]
    /// Only a channel video has one.
    let form: FormAnswer?
    /// Newest first.
    let posts: [PostAnswer]
    /// The current version, when it is asked for.
    let contents: Contents?

    @MainActor
    init(_ video: Video, _ model: AppModel, contents: Contents? = nil) {
        id = video.id
        name = video.name
        `for` = video.owner.forAgents
        channel = ChannelAnswer(video.owner, model)
        kind = video.kind
        shape = video.shape
        request = video.request
        style = video.style.map { StyleAnswer(model.styles.resolve($0), model.styles) }
        noStyle = style == nil ? "No style is set. The choice is yours." : nil
        status = video.status.title
        length = model.pictures.length(of: video)
        created = video.created.forAgents
        files = video.files.map { video.folder.appending(path: "files/\($0)").path }
        let media = video.folder.appending(path: "media")
        self.media = ((try? FileManager.default.contentsOfDirectory(atPath: media.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted()
            .map { media.appending(path: $0).path }
        making = model.media.jobs.filter { $0.video == video.id }.map(\.name)
        saved = video.saved.map { SavedAnswer(path: $0.place.path, date: $0.date.forAgents) }
        jobs = model.line.jobs.filter { $0.video == video.id }.map(JobAnswer.init)
        form = video.owner == .other ? nil : FormAnswer(video, model)
        posts = video.posts.reversed().map(PostAnswer.init)
        self.contents = contents
    }
}

/// The settings a video has for YouTube, also those nobody has set.
struct FormAnswer: Encodable {
    let title: String
    let description: String
    let tags: [String]
    let visibility: Visibility
    /// `now`, or a date and time.
    let when: String
    /// Without one YouTube picks a picture.
    let thumbnail: String?
    let playlists: [Playlist]
    /// YouTube's ID, or empty when it is left to YouTube.
    let category: String
    let madeForKids: Bool
    let tellSubscribers: Bool
    let altered: Bool
    let paidPromotion: Bool
    let embedding: Bool
    let licence: Licence
    /// What still keeps the video from being posted.
    let notYet: [String]?

    @MainActor
    init(_ video: Video, _ model: AppModel) {
        let values = video.formValues(on: video.owner.channel.flatMap(model.channels.channel))
        self.init(values, folder: video.folder, notYet: model.line.problems(of: video, with: values).map(\.forAgents))
    }

    init(_ values: FormValues, folder: URL, notYet: [String]? = nil) {
        title = values.title
        description = values.description
        tags = values.tags
        visibility = values.visibility
        when = values.when.date?.forAgents ?? "now"
        thumbnail = values.thumbnail.map { folder.appending(path: $0).path }
        playlists = values.playlists
        category = if case .id(let id) = values.category { id } else { "" }
        madeForKids = values.madeForKids
        tellSubscribers = values.tellSubscribers
        altered = values.altered
        paidPromotion = values.paidPromotion
        embedding = values.embedding
        licence = values.licence
        self.notYet = notYet
    }
}

/// One time the video was put on YouTube.
struct PostAnswer: Encodable {
    struct Missing: Encodable {
        /// `thumbnail` or `playlist`.
        let part: String
        let playlist: Playlist?
        let reason: String
    }

    let link: String
    let posted: String
    /// Only while it is still ahead.
    let goesPublic: String?
    /// Whether YouTube no longer has it.
    let deleted: Bool
    /// What did not get through. The user can try it again in the app.
    let missing: [Missing]

    init(_ post: Post) {
        link = post.link.absoluteString
        posted = post.posted.forAgents
        goesPublic = post.goesPublic?.forAgents
        deleted = post.deleted
        missing = post.undone.map {
            switch $0.part {
            case .thumbnail: Missing(part: "thumbnail", playlist: nil, reason: $0.reason)
            case .playlist(let playlist): Missing(part: "playlist", playlist: playlist, reason: $0.reason)
            }
        }
    }
}

/// The channel of a video, with its identity and what that counts for.
struct ChannelAnswer: Encodable {
    let id: String
    let name: String
    let identity: IdentityAnswer?
    let about: String

    /// Nothing for "Other".
    @MainActor
    init?(_ owner: Owner, _ model: AppModel) {
        guard let channel = owner.channel else { return nil }
        id = channel
        name = model.channels.name(of: owner)
        identity = model.channels.identity(of: owner).map { IdentityAnswer($0, model) }
        about =
            identity == nil
            ? "This channel has no identity. The user's request alone counts."
            : "The user's request wins over the channel's identity."
    }
}

struct SavedAnswer: Encodable {
    let path: String
    let date: String
}

struct JobAnswer: Encodable {
    let type: JobType
    let state: JobState
    /// The share that is done, from 0 to 1.
    let progress: Double
    let path: String?
    let reason: String?

    init(_ job: Job) {
        type = job.type
        state = job.state
        progress = job.progress
        path = job.place?.path
        reason =
            switch job.waitsFor {
            case .internet: "Waits for the internet, then goes on by itself."
            case .signIn: "Waits until the user signs in to its channel again, then goes on by itself."
            case nil: job.reason
            }
    }
}

struct StyleAnswer: Encodable {
    let name: String
    /// Typed text has none.
    let line: String?
    let picture: String?

    @MainActor
    init(_ style: Style, _ styles: Styles) {
        name = style.name
        line = style.line.isEmpty ? nil : style.line
        picture = styles.picture(style)?.path
    }
}

extension Date {
    fileprivate var forAgents: String { formatted(Date.ISO8601FormatStyle(timeZone: .current)) }
}

extension Owner {
    /// As the tools give and take it.
    var forAgents: String { channel ?? "Other" }
}
