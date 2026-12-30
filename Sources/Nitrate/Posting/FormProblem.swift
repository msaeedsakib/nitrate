import Foundation

/// What keeps a video from being posted.
enum FormProblem: Sendable {
    case notMade, noChannel, channelRemoved, queued
    case noTitle, titleTooLong, titleSymbols
    case descriptionTooLong, descriptionSymbols
    case tagsTooLong
    case datePassed, dateNotPublic

    var text: String {
        switch self {
        case .notMade: "Your agent needs to make the video before you can post it."
        case .noChannel: "Choose a channel to post this video to YouTube."
        case .channelRemoved: "This channel was removed. Reconnect it to post this video."
        case .queued: "This video is already in the upload queue."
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

    var forAgents: String {
        switch self {
        case .notMade: "The video is not made yet."
        case .noChannel: "The video is for \"Other\", which has no form. update_video gives it to a channel."
        case .channelRemoved: "The video's channel was removed from Nitrate. The user can connect it again."
        case .queued: "The video already has an upload in the line."
        default: text
        }
    }
}

/// A video could not be posted, with everything that is wrong.
struct NotPostable: LocalizedError {
    let problems: [FormProblem]

    var errorDescription: String? { problems.map(\.text).joined(separator: "\n") }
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

extension Form {
    /// What is wrong with a post once this is laid over its values. A date that was there before can have passed since.
    func problems(over base: FormValues) -> [FormProblem] {
        values(over: base).problems(now: .now).filter { $0 != .datePassed || when != nil }
    }
}

extension Video {
    /// The form as it was set. While nothing was set in that of a posted video, it has everything the newest post has.
    var startedForm: Form {
        guard form == Form(), let last = posts.last else { return form }
        return Form(again: last)
    }

    /// Playlists the channel no longer has are left out.
    func formValues(on channel: Channel?) -> FormValues {
        var values = startedForm.values(last: channel?.lastUpload)
        if let there = channel?.playlists {
            values.playlists = values.playlists.compactMap { chosen in there.first { $0.id == chosen.id } }
        }
        return values
    }
}

extension Kind {
    /// Whether YouTube treats a Short of this length, in seconds, as a normal video. One of exactly 3 minutes is still a Short.
    func isTooLong(_ length: Double) -> Bool {
        self == .short && length > 180 + Frames.tolerance
    }
}
