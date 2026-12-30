import Foundation

/// What a model of Google's is for. The words in a model's name say it.
enum ModelKind: String, CaseIterable, Sendable {
    case writing, pictures, clips, voiceOver, music, wordTimes

    var title: String {
        switch self {
        case .writing: "Writing"
        case .pictures: "Pictures"
        case .clips: "Clips"
        case .voiceOver: "Voice-over"
        case .music: "Music"
        case .wordTimes: "Word timing"
        }
    }

    private var words: [String] {
        switch self {
        case .writing: ["gemini"]
        case .pictures: ["banana", "image"]
        case .clips: ["omni", "veo"]
        case .voiceOver: ["tts"]
        case .music: ["lyria"]
        case .wordTimes: ["transcribe"]
        }
    }

    func includes(_ model: String) -> Bool {
        guard words.contains(where: model.contains), !model.contains("live") else { return false }
        guard self == .writing else { return true }
        let others = Self.allCases.filter { $0 != .writing }.flatMap(\.words) + ["embedding", "audio", "robotics"]
        return !others.contains(where: model.contains)
    }

    /// The one with the highest version number that is not a preview, and the first of those with the same number. A number
    /// right after the word of the kind is the model's own. It goes before one elsewhere, which is that of a family.
    func newest(of models: [String]) -> String? {
        models
            .filter { includes($0) && !$0.contains("preview") && !$0.contains("exp") }
            .map { (name: $0, version: version(of: $0)) }
            .max { $0.version.lexicographicallyPrecedes($1.version) }?
            .name
    }

    /// Whether the number is the model's own, then its parts without zeros at the end, so that 3.0 is the same as 3.
    private func version(of model: String) -> [Int] {
        let own = words.lazy.compactMap { word in
            model.firstRange(of: "\(word)-").flatMap { model[$0.upperBound...].prefixMatch(of: /[1-9]\d*(\.\d+)*/)?.output.0 }
        }.first
        let number = own ?? model.firstMatch(of: /\d+(\.\d+)*/)?.output.0 ?? ""
        var parts = number.split(separator: ".").map { Int($0) ?? 0 }
        while parts.last == 0 { parts.removeLast() }
        return [own == nil ? 0 : 1] + parts
    }
}
