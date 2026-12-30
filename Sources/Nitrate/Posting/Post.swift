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
    /// Whether it was public before it got its present values.
    private var wasPublic = false

    init(id: String, channel: String, values: FormValues) {
        (self.id, self.channel, self.values) = (id, channel, values)
    }

    var link: URL { URL(string: "https://youtu.be/")!.appending(path: id) }
    /// Whether it was public at any time. YouTube takes a date only until then.
    var everPublic: Bool { wasPublic || values.visibility == .public && (values.when.date ?? .distantPast) <= .now }
    /// Its date, while that is still ahead.
    var goesPublic: Date? { values.when.date.flatMap { $0 > .now ? $0 : nil } }

    /// Puts what YouTube has now in place of the values. A date that is still ahead shows that it never was public, also when
    /// an earlier one has passed that was moved on YouTube.
    mutating func take(_ new: FormValues) {
        wasPublic = everPublic && (new.when.date ?? .distantPast) <= .now
        values = new
    }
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
