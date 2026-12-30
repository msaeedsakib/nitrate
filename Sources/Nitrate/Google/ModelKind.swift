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
        guard words.contains(where: model.contains) else { return false }
        guard self == .writing else { return true }
        let others = Self.allCases.filter { $0 != .writing }.flatMap(\.words) + ["embedding", "live", "audio", "robotics"]
        return !others.contains(where: model.contains)
    }

    /// The one with the highest version number that is not a preview, and the first of those with the same number.
    func newest(of models: [String]) -> String? {
        models
            .filter { includes($0) && !$0.contains("preview") && !$0.contains("exp") }
            .map { (name: $0, version: Self.version(of: $0)) }
            .max { $0.version.lexicographicallyPrecedes($1.version) }?
            .name
    }

    /// The parts of the first number in a name, without zeros at the end, so that 3.0 is the same as 3.
    private static func version(of model: String) -> [Int] {
        var parts = model.firstMatch(of: /\d+(\.\d+)*/)?.output.0.split(separator: ".").map { Int($0) ?? 0 } ?? []
        while parts.last == 0 { parts.removeLast() }
        return parts
    }
}
