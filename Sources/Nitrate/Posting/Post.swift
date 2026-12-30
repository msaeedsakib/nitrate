import Foundation

/// A video as it was put on YouTube.
struct Post: Hashable, Codable, Identifiable, Sendable {
    /// YouTube's.
    let id: String
    /// The ID of the channel it went to.
    let channel: String
    /// When YouTube had the whole video.
    var posted = Date.now
    var values: FormValues
    var undone: [Undone] = []
    /// Whether YouTube no longer has it.
    var deleted = false

    var link: URL { URL(string: "https://youtu.be/")!.appending(path: id) }
    /// Its date, while that is still ahead.
    var goesPublic: Date? { values.when.date.flatMap { $0 > .now ? $0 : nil } }
}

/// A part of a post that did not get through.
struct Undone: Hashable, Codable, Sendable {
    enum Part: Hashable, Codable, Sendable {
        case thumbnail
        case playlist(Playlist)

        /// A playlist is the same one after it got another title.
        func isSame(as other: Part) -> Bool {
            switch (self, other) {
            case (.thumbnail, .thumbnail): true
            case (.playlist(let one), .playlist(let two)): one.id == two.id
            default: false
            }
        }
    }

    var part: Part
    var reason: String
}
