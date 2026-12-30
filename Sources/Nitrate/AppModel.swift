import Foundation

/// A page of the window.
enum Page: Hashable, Codable, Sendable {
    case allVideos
    case other
    case channel(String)
    case channels
    case styles
    case connectAgent
    case newVideo(channel: String?)
    case video(UUID)
    case form(UUID)
}

/// The page the window shows and the parts of the app.
@MainActor @Observable
final class AppModel {
    let places: Places
    let library: Library
    let styles: Styles
    let pictures: Pictures
    let line: JobLine
    let agentServer: AgentServer
    let models: Models
    let media: MediaMaker
    var page = Page.allVideos
    var editor: Editor?
    /// Why the last edits could not be written.
    var notSaved: String?
    /// The user's files that could not be copied into a video, until its page is left.
    var notCopied: [UUID: [(file: URL, reason: String)]] = [:]

    init(places: Places) {
        self.places = places
        library = Library(places: places)
        styles = Styles(places: places, library: library)
        pictures = Pictures(places: places, library: library)
        line = JobLine(places: places, library: library)
        agentServer = AgentServer(port: places.port)
        models = Models(places: places)
        media = MediaMaker(places: places, google: models.google, library: library)
        library.gone.append { [weak self] id in
            if self?.page == .video(id) || self?.page == .form(id) { self?.page = .allVideos }
        }
        library.leaving.append { [weak self] id in await self?.line.cancelAll(of: id) }
        library.gone.append { [weak self] id in Task { await self?.line.cancelAll(of: id) } }
        library.beforeTakingIn.append { [weak self] id in
            if self?.editor?.video == id { self?.editor?.session?.save() }
        }
        library.takenIn.append { [weak self] id in
            if self?.editor?.video == id { self?.editor?.takeVersion() }
        }
        line.beforeCloning = { [weak self] id in
            if self?.editor?.video == id { try self?.editor?.session?.write() }
        }
    }
}
