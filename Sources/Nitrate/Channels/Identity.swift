import Foundation

/// What a channel is about and what its videos are like.
struct Identity: Hashable, Codable, Sendable {
    var about = ""
    var styles: [StyleChoice] = []
    var vibe = ""
    /// The code of a `Language`.
    var language = "en"
    /// Without one the agent chooses.
    var voice: VoiceChoice?
    /// Without one the agent asks.
    var usualKind: Kind?
    var anythingElse = ""
    /// The names of files in `channels/` in the app's data.
    var pictures: [String] = []

    /// Takes over what changed in the saved identity, except in the fields that were edited here.
    mutating func follow(from before: Identity, to now: Identity) {
        func take<Value: Equatable>(_ field: WritableKeyPath<Identity, Value>) {
            if self[keyPath: field] == before[keyPath: field] { self[keyPath: field] = now[keyPath: field] }
        }
        take(\.about)
        take(\.styles)
        take(\.vibe)
        take(\.language)
        take(\.voice)
        take(\.usualKind)
        take(\.anythingElse)
        take(\.pictures)
    }
}

enum VoiceChoice: Hashable, Codable, Sendable {
    /// One of Google's or the user's own.
    case voice(id: String, name: String)
    case noVoice
}

enum IdentityProblem: LocalizedError {
    case noAbout, noLanguage

    var errorDescription: String? {
        switch self {
        case .noAbout: "Fill in About to save this channel’s identity."
        case .noLanguage: "Choose a language."
        }
    }
}

/// A language from the Mac's list, without those that only differ by country.
struct Language: Identifiable, Sendable {
    /// Its code, such as `en`.
    let id: String
    /// In English, as the rest of the app.
    let name: String

    static let all: [Language] = {
        let english = Locale(identifier: "en")
        let codes = Set(
            Locale.availableIdentifiers.filter { Locale(identifier: $0).region == nil }
                .map { Locale.identifier(.bcp47, from: $0) })
        return codes.compactMap { code in english.localizedString(forIdentifier: code).map { Language(id: code, name: $0) } }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }()

    /// By its name or code, in any capitals.
    static func named(_ text: String) -> Language? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return all.first { [$0.id, $0.name].contains { $0.caseInsensitiveCompare(text) == .orderedSame } }
    }
}
