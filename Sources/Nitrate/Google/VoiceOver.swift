import Foundation
import MCP

/// A text spoken by one of the voices of Google or of the user.
enum VoiceOver {
    /// Gives the saved file. The voice is the ID of a `Voice`, the model one for voice-overs.
    @MainActor
    static func make(
        video: Video, name: String, text: String, voice: String?, language: String?, mood: String?, with model: String,
        by media: MediaMaker
    ) async throws -> URL {
        guard let voice, !voice.isBlank else {
            throw ToolProblem(
                message: "No voice was given. Choose one from list_voices and give its ID as `voice`. Nothing was made.")
        }
        var speech: [String: Value] = ["voice": .string(voice)]
        if let language, !language.isBlank { speech["language"] = .string(language) }
        let request = MediaRequest(
            model: model, text: text, mood: mood?.isBlank == true ? nil : mood, format: ["type": "audio"],
            settings: ["speech_config": [.object(speech)]])
        return try await media.make(request, name: name, for: video.id)
    }
}
