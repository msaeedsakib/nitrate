import Foundation

/// Raw values are YouTube's.
enum Visibility: String, Codable, CaseIterable, Sendable {
    case `public`, unlisted, `private`
}

/// When a video goes public.
enum When: Hashable, Codable, Sendable {
    case now
    case at(Date)

    var date: Date? {
        if case .at(let date) = self { date } else { nil }
    }
}

enum CategoryChoice: Hashable, Codable, Sendable {
    case leftToYouTube
    /// YouTube's.
    case id(String)
}

/// Raw values are YouTube's.
enum Licence: String, Codable, CaseIterable, Sendable {
    case youtube, creativeCommon
}

struct Playlist: Hashable, Codable, Identifiable, Sendable {
    /// YouTube's.
    let id: String
    var title: String
}

/// What the user or the agent set for posting a video. A field that is `nil` was not set, which is not the same as one that
/// was emptied.
struct Form: Hashable, Codable, Sendable {
    var title: String?
    var description: String?
    var tags: [String]?
    /// Only a public video can have a date.
    var visibility: Visibility? {
        didSet { if let visibility, visibility != .public, when?.date != nil { when = .now } }
    }
    /// A date makes the video public.
    var when: When? {
        didSet { if when?.date != nil { visibility = .public } }
    }
    /// A path in the video's folder.
    var thumbnail: String?
    var playlists: [Playlist]?
    /// The ID of the channel the playlists were chosen for.
    var playlistsOf: String?
    var category: CategoryChoice?
    var madeForKids: Bool?
    var tellSubscribers: Bool?
    var altered: Bool?
    var paidPromotion: Bool?
    var embedding: Bool?
    var licence: Licence?

    /// Fills in what was not set from the last upload of the channel, or with what a form starts with. What belongs to one
    /// video alone never comes from another.
    func values(last: FormValues?) -> FormValues {
        let start = FormValues()
        let last = last ?? start
        return FormValues(
            title: title ?? start.title, description: description ?? start.description, tags: tags ?? start.tags,
            visibility: visibility ?? last.visibility, when: when ?? start.when, thumbnail: thumbnail ?? start.thumbnail,
            playlists: playlists ?? last.playlists, category: category ?? last.category,
            madeForKids: madeForKids ?? last.madeForKids, tellSubscribers: tellSubscribers ?? last.tellSubscribers,
            altered: altered ?? last.altered, paidPromotion: paidPromotion ?? last.paidPromotion,
            embedding: embedding ?? last.embedding, licence: licence ?? last.licence)
    }
}

/// A form with every field filled in. It starts as a video on a channel without uploads does.
struct FormValues: Hashable, Codable, Sendable {
    var title = ""
    var description = ""
    var tags: [String] = []
    var visibility = Visibility.public
    var when = When.now
    /// Without one YouTube picks a picture.
    var thumbnail: String?
    var playlists: [Playlist] = []
    var category = CategoryChoice.leftToYouTube
    var madeForKids = false
    var tellSubscribers = true
    var altered = false
    var paidPromotion = false
    var embedding = true
    var licence = Licence.youtube
}

extension Library {
    /// Changes what is set for posting a video, and writes it to disk at once.
    func setForm(_ id: UUID, _ change: (inout Form) throws -> Void) throws {
        try update(id) { try change(&$0.form) }
    }
}
