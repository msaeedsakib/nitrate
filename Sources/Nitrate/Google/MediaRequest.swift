import Foundation
import MCP
import UniformTypeIdentifiers

/// Something a model of Google's is asked to make.
struct MediaRequest: Sendable {
    /// A file the model gets with the text.
    struct Input: Sendable {
        /// `image`, `video` or `audio`.
        let type: String
        let mimeType: String
        let data: Data
    }

    let model: String
    let text: String
    var inputs: [Input] = []
    /// What comes back, `response_format` in the Interactions API.
    var format: [String: Value]
    /// `generation_config` there.
    var settings: Value?
}

extension MediaRequest.Input {
    /// Google takes requests of up to 100 MB, and a file gets a third larger on the way.
    private static let largest = 70_000_000

    /// Reads a picture or a clip.
    @concurrent
    static func read(_ file: URL, as kind: UTType) async throws -> Self {
        let type = UTType(filenameExtension: file.pathExtension)
        guard let type, type.conforms(to: kind), let mimeType = type.preferredMIMEType else {
            throw ToolProblem(message: "\(file.path) is not a \(kind == .image ? "picture" : "clip"). Nothing was made.")
        }
        guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= largest else {
            throw ToolProblem(message: "\(file.path) is larger than 70 MB, which is more than Google takes. Nothing was made.")
        }
        return try Self(
            type: kind == .image ? "image" : "video",
            mimeType: type == .quickTimeMovie ? "video/mov" : mimeType, data: Data(contentsOf: file))
    }
}

extension Data {
    /// How the name of a picture, clip or sound in one of the formats Google gives ends.
    var mediaEnding: String? {
        func holds(_ text: String, at start: Int) -> Bool { dropFirst(start).starts(with: Data(text.utf8)) }
        if holds("PNG", at: 1) { return "png" }
        if starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
        if holds("RIFF", at: 0) { return holds("WAVE", at: 8) ? "wav" : holds("WEBP", at: 8) ? "webp" : nil }
        if holds("ftyp", at: 4) { return "mp4" }
        // An MP3 begins with its title and so on, or with the first of its frames.
        if holds("ID3", at: 0) || starts(with: [0xFF, 0xFB]) || starts(with: [0xFF, 0xF3]) { return "mp3" }
        return nil
    }
}
