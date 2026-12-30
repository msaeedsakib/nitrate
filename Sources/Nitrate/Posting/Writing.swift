import Foundation
import MCP

/// A text of the form that the writing model can write again.
enum WrittenField: String, Sendable {
    case title, description, tags

    func text(in values: FormValues) -> WrittenText {
        switch self {
        case .title: .title(values.title)
        case .description: .description(values.description)
        case .tags: .tags(values.tags)
        }
    }
}

enum WrittenText: Sendable {
    case title(String), description(String), tags([String])

    fileprivate var plain: String {
        switch self {
        case .title(let text), .description(let text): text
        case .tags(let tags): tags.joined(separator: ", ")
        }
    }

    func put(into form: inout Form) {
        switch self {
        case .title(let text): form.title = text
        case .description(let text): form.description = text
        case .tags(let tags): form.tags = tags
        }
    }

    /// The limits of YouTube it breaks.
    fileprivate var problems: [FormProblem] {
        var form = Form(title: "Without a title there would be one more.")
        put(into: &form)
        return form.values(last: nil).problems(now: .now)
    }
}

/// Has the writing model write a text of the form again.
@MainActor
enum Writing {
    private enum Problem: LocalizedError {
        case empty, limits

        var errorDescription: String? {
            switch self {
            case .empty: "Google didn’t return any text. Your text hasn’t changed."
            case .limits: "The second try still didn’t meet YouTube’s limits. Your text hasn’t changed."
            }
        }
    }

    /// The model is one for writing. An answer that breaks a limit is asked for once more.
    static func write(
        _ field: WrittenField, for video: Video, _ identity: Identity?, with model: String, by google: GoogleAI
    ) async throws -> WrittenText {
        guard let current = video.current else { throw Library.Problem.noSuchVideo }
        let version = video.versionFolder(current)
        let contents = try Contents.read(version)
        let times = Times(contents)
        let (sheet, _) = try await Look.sheet(
            folder: version, contents: contents, scene: nil, moments: (0..<4).map { (Double($0) + 0.5) / 4 * times.length })
        let captions = ShownCaption.all(in: contents, times).map(\.text)
        var request = MediaRequest(
            model: model, text: order(field, video.request, captions, identity),
            inputs: [MediaRequest.Input(type: "image", mimeType: "image/jpeg", data: try sheet.file(as: .jpeg))],
            format: format(field))

        let first = try await answer(to: request, field, google)
        if first.problems.isEmpty { return first }
        request.text! += """


            Your last answer broke a limit. \(first.problems.map(\.text).joined(separator: " ")) This was the answer:
            \(first.plain)
            """
        let second = try await answer(to: request, field, google)
        guard second.problems.isEmpty else { throw Problem.limits }
        return second
    }

    private static func order(_ field: WrittenField, _ request: String, _ captions: [String], _ identity: Identity?) -> String {
        let limits =
            switch field {
            case .title: "It has at most 100 characters, on one line, and neither < nor >."
            case .description: "It has at most 5,000 characters and neither < nor >."
            case .tags: "All tags together have at most 500 characters, and no tag has a comma in it."
            }
        let language = identity.map { Language.named($0.language)?.name ?? $0.language }
        let parts = [
            ("What the video's maker asked for", request),
            ("What the channel is about", identity?.about),
            ("How the channel's videos should feel", identity?.vibe),
            ("What every video of the channel should or should not do", identity?.anythingElse),
            ("The video's captions", captions.joined(separator: "\n")),
        ].compactMap { name, text in text.flatMap { $0.isBlank ? nil : "\(name):\n\($0)" } }
        return """
            Write the \(field.rawValue) of a video for YouTube. \(limits) \
            \(language.map { "Write in \($0)." } ?? "Write in the language of the captions.") \
            The picture shows four moments of the video, each marked with its time.

            \(parts.joined(separator: "\n\n"))
            """
    }

    /// With this Google answers with nothing but the text.
    private static func format(_ field: WrittenField) -> [String: Value] {
        let text: Value = field == .tags ? ["type": "array", "items": ["type": "string"]] : ["type": "string"]
        return [
            "type": "text", "mime_type": "application/json",
            "schema": [
                "type": "object", "properties": [field.rawValue: text], "required": [.string(field.rawValue)],
            ],
        ]
    }

    private static func answer(
        to request: MediaRequest, _ field: WrittenField, _ google: GoogleAI
    ) async throws -> WrittenText {
        let data = Data(try await google.write(request).utf8)
        if data.isEmpty { throw Problem.empty }
        func read<Text: Decodable>(_ type: Text.Type) throws -> Text? {
            try JSONDecoder().decode([String: Text].self, from: data)[field.rawValue]
        }
        func text() throws -> String { try read(String.self)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        let written: WrittenText =
            switch field {
            case .title: .title(try text().replacing(/\s*\n\s*/, with: " "))
            case .description: .description(try text())
            case .tags: .tags(FormValues.tags(in: try read([String].self)?.joined(separator: ",") ?? ""))
            }
        if written.plain.isBlank { throw Problem.empty }
        return written
    }
}
