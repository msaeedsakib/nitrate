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

/// One of YouTube's that a video can be given.
struct Category: Hashable, Codable, Identifiable, Sendable {
    let id: String
    let title: String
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

    mutating func choose(_ playlists: [Playlist], of channel: String?) {
        self.playlists = playlists
        playlistsOf = channel
    }

    /// Fills in what was not set from the last upload of the channel, or with what a form starts with. What belongs to one
    /// video alone never comes from another.
    func values(last: FormValues?) -> FormValues {
        let start = FormValues()
        var base = last ?? start
        (base.title, base.description, base.tags) = (start.title, start.description, start.tags)
        (base.when, base.thumbnail) = (start.when, start.thumbnail)
        return values(over: base)
    }

    /// Lays what was set over other values. A date does not stay with a video that is no longer public.
    func values(over base: FormValues) -> FormValues {
        var values = FormValues(
            title: title ?? base.title, description: description ?? base.description, tags: tags ?? base.tags,
            visibility: visibility ?? base.visibility, when: when ?? base.when, thumbnail: thumbnail ?? base.thumbnail,
            playlists: playlists ?? base.playlists, category: category ?? base.category,
            madeForKids: madeForKids ?? base.madeForKids, tellSubscribers: tellSubscribers ?? base.tellSubscribers,
            altered: altered ?? base.altered, paidPromotion: paidPromotion ?? base.paidPromotion,
            embedding: embedding ?? base.embedding, licence: licence ?? base.licence)
        if values.visibility != .public { values.when = .now }
        return values
    }

    /// Keeps only the fields that differ from these values.
    mutating func drop(sameAs base: FormValues) {
        func drop<Value: Equatable>(_ field: WritableKeyPath<Form, Value?>, _ value: Value) {
            if self[keyPath: field] == value { self[keyPath: field] = nil }
        }
        drop(\.title, base.title)
        drop(\.description, base.description)
        drop(\.tags, base.tags)
        drop(\.visibility, base.visibility)
        drop(\.when, base.when)
        if thumbnail == base.thumbnail { thumbnail = nil }
        if let playlists, Set(playlists.map(\.id)) == Set(base.playlists.map(\.id)) {
            (self.playlists, playlistsOf) = (nil, nil)
        }
        drop(\.category, base.category)
        drop(\.madeForKids, base.madeForKids)
        drop(\.tellSubscribers, base.tellSubscribers)
        drop(\.altered, base.altered)
        drop(\.paidPromotion, base.paidPromotion)
        drop(\.embedding, base.embedding)
        drop(\.licence, base.licence)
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

    /// The tags in a text that has commas between them.
    static func tags(in text: String) -> [String] {
        text.split { $0 == "," || $0.isNewline }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

extension Form {
    /// What posting a video again starts with.
    init(again last: Post) {
        let values = last.values
        self.init(
            title: values.title, description: values.description, tags: values.tags, visibility: values.visibility, when: .now,
            thumbnail: values.thumbnail, playlists: values.playlists, playlistsOf: last.channel, category: values.category,
            madeForKids: values.madeForKids, tellSubscribers: values.tellSubscribers, altered: values.altered,
            paidPromotion: values.paidPromotion, embedding: values.embedding, licence: values.licence)
    }
}

extension Library {
    /// Changes what is set for posting a video, and writes it to disk at once. While an upload is in the line it throws.
    func setForm(_ id: UUID, _ change: (inout Form) throws -> Void) throws {
        if isUploading(id) { throw Problem.uploading }
        try update(id) {
            $0.form = $0.startedForm
            try change(&$0.form)
        }
    }
}
