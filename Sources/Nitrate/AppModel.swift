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
    var page = Page.allVideos

    init(places: Places) {
        self.places = places
        library = Library(folder: places.videos)
    }
}
