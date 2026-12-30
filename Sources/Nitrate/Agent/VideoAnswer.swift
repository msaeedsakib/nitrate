import Foundation

/// A video as the agent sees it.
struct VideoAnswer: Encodable {
    let id: UUID
    let name: String
    let `for`: String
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
    /// The current version, when it is asked for.
    let contents: Contents?

    @MainActor
    init(_ video: Video, _ model: AppModel, contents: Contents? = nil) {
        id = video.id
        name = video.name
        `for` = video.owner.forAgents
        kind = video.kind
        shape = video.shape
        request = video.request
        style = video.style.map { StyleAnswer(model.styles.resolve($0), model.styles) }
        noStyle = style == nil ? "No style is set. The choice is yours." : nil
        status = video.status.title
        length = model.pictures.length(of: video)
        created = video.created.formatted(Date.ISO8601FormatStyle(timeZone: .current))
        files = video.files.map { video.folder.appending(path: "files/\($0)").path }
        let media = video.folder.appending(path: "media")
        self.media = ((try? FileManager.default.contentsOfDirectory(atPath: media.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted()
            .map { media.appending(path: $0).path }
        self.contents = contents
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

extension Owner {
    var forAgents: String {
        switch self {
        case .other: "Other"
        case .channel(let id): id
        }
    }
}
