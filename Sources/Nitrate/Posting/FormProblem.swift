import Foundation

/// What keeps a video from being posted.
enum FormProblem: Sendable {
    case notMade, channelRemoved
    case noTitle, titleTooLong, titleSymbols
    case descriptionTooLong, descriptionSymbols
    case tagsTooLong
    case datePassed, dateNotPublic

    var text: String {
        switch self {
        case .notMade: "Your agent needs to make the video before you can post it."
        case .channelRemoved: "This channel was removed. Reconnect it to post this video."
        case .noTitle: "Enter a title."
        case .titleTooLong: "Keep the title to 100 characters or fewer."
        case .titleSymbols: "Remove any < or > characters from the title."
        case .descriptionTooLong: "Keep the description to 5,000 characters or fewer."
        case .descriptionSymbols: "Remove any < or > characters from the description."
        case .tagsTooLong: "Keep all tags together to 500 characters or fewer."
        case .datePassed: "That time has passed. Choose a future date and time or select Now."
        case .dateNotPublic: "Only public videos can be scheduled."
        }
    }
}

/// How YouTube counts: in characters of Unicode, so that a simple emoji is one.
extension FormValues {
    var titleLeft: Int { 100 - title.unicodeScalars.count }
    var descriptionLeft: Int { 5000 - description.unicodeScalars.count }
    var tagsLeft: Int { 500 - Self.count(tags) }

    /// With the commas between them, and the quotation marks YouTube puts around a tag with a space in it.
    static func count(_ tags: [String]) -> Int {
        tags.reduce(max(tags.count - 1, 0)) { $0 + $1.unicodeScalars.count + ($1.contains(" ") ? 2 : 0) }
    }

    func problems(now: Date) -> [FormProblem] {
        func hasSymbols(_ text: String) -> Bool { text.unicodeScalars.contains { $0 == "<" || $0 == ">" } }
        var problems: [FormProblem] = []
        if title.isBlank { problems.append(.noTitle) }
        if titleLeft < 0 { problems.append(.titleTooLong) }
        if hasSymbols(title) { problems.append(.titleSymbols) }
        if descriptionLeft < 0 { problems.append(.descriptionTooLong) }
        if hasSymbols(description) { problems.append(.descriptionSymbols) }
        if tagsLeft < 0 { problems.append(.tagsTooLong) }
        if let date = when.date {
            if date <= now { problems.append(.datePassed) }
            if visibility != .public { problems.append(.dateNotPublic) }
        }
        return problems
    }
}

extension Video {
    /// Playlists the channel no longer has are left out.
    func formValues(on channel: Channel?) -> FormValues {
        var values = form.values(last: channel?.lastUpload)
        if let there = channel?.playlists {
            values.playlists = values.playlists.compactMap { chosen in there.first { $0.id == chosen.id } }
        }
        return values
    }

    /// Everything that keeps the video from being posted to its channel. One that needs sign-in does not, since the upload
    /// waits for it.
    func formProblems(on channel: Channel?, now: Date = .now) -> [FormProblem] {
        var problems: [FormProblem] = []
        if current == nil { problems.append(.notMade) }
        if channel == nil || channel?.status == .removed { problems.append(.channelRemoved) }
        return problems + formValues(on: channel).problems(now: now)
    }
}

extension Kind {
    /// Whether YouTube treats a Short of this length, in seconds, as a normal video. One of exactly 3 minutes is still a Short.
    func isTooLong(_ length: Double) -> Bool {
        self == .short && length > 180 + Frames.tolerance
    }
}
