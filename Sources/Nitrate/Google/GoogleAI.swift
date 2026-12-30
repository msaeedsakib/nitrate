import Foundation
import MCP

/// Why Google AI Studio did not do what was asked, in Google's own words when it gave some.
struct GoogleProblem: LocalizedError {
    let reason: String
    /// Whether Google turned the request or its key down, or gave up what it was making. Otherwise it could not be reached or
    /// had trouble of its own.
    let refused: Bool

    var errorDescription: String? { reason }
}

/// A voice for voice-overs.
struct Voice: Encodable {
    let id: String
    let name: String
    /// Whether the user made it.
    let own: Bool
}

/// The calls to Google AI Studio. The key goes into a header and never into an address, so that it is in no log.
final class GoogleAI: Sendable {
    // The shared session would write its requests to disk, and the key with them.
    private static let session = URLSession(configuration: .ephemeral)
    private let address: URL
    private let key: @Sendable () -> String?

    private struct Failure: Decodable {
        struct Details: Decodable { var message: String }
        var error: Details
    }

    init(address: URL, key: @escaping @Sendable () -> String?) {
        self.address = address
        self.key = key
    }

    /// The names of all models, in the order Google lists them.
    func models() async throws -> [String] {
        struct Page: Decodable {
            struct Model: Decodable { var name: String }
            var models: [Model]?
            var nextPageToken: String?
        }
        var names: [String] = []
        var next: String?
        repeat {
            var query = [URLQueryItem(name: "pageSize", value: "1000")]
            if let next { query.append(URLQueryItem(name: "pageToken", value: next)) }
            let url = address.appending(path: "v1beta/models").appending(queryItems: query)
            let page = try await answer(to: URLRequest(url: url, timeoutInterval: 20), as: Page.self)
            names += (page.models ?? []).map { $0.name.replacing(/^models\//, with: "") }
            next = page.nextPageToken
        } while next?.isEmpty == false
        return names
    }

    // MARK: Voices

    /// All voices, the user's own first. That is the order Google lists them in.
    func voices() async throws -> [Voice] {
        struct Page: Decodable {
            struct Listed: Decodable {
                var id: String
                var display_name: String?
                var type: String
            }
            var voices: [Listed]?
            var next_page_token: String?
        }
        var voices: [Voice] = []
        var next: String?
        repeat {
            var query = [URLQueryItem(name: "page_size", value: "1000")]
            if let next { query.append(URLQueryItem(name: "page_token", value: next)) }
            let url = address.appending(path: "v1beta/voices").appending(queryItems: query)
            let page = try await answer(to: URLRequest(url: url), as: Page.self)
            voices += (page.voices ?? []).map { Voice(id: $0.id, name: $0.display_name ?? $0.id, own: $0.type != "prebuilt") }
            next = page.next_page_token
        } while next?.isEmpty == false
        return voices
    }

    /// Makes a voice from a description. It stays in the user's Google account.
    func makeVoice(_ name: String, description: String, with model: String) async throws -> Voice {
        struct Order: Encodable {
            struct Prompt: Encodable { let input: String }
            struct Wanted: Encodable {
                let type = "prompted"
                let model: String
                let display_name: String
                let prompted: Prompt
            }
            let store = true
            let voice: Wanted
        }
        struct Made: Decodable { var id: String }
        let order = Order(voice: .init(model: model, display_name: name, prompted: .init(input: description)))
        let made = try await answer(to: call("voices", with: order), as: Made.self)
        return Voice(id: made.id, name: name, own: true)
    }

    // MARK: Interactions

    /// The words of a sound with the times Google gives them.
    func words(in sound: MediaRequest.Input, with model: String) async throws -> [Word] {
        let request = MediaRequest(
            model: model, inputs: [sound],
            settings: ["transcription_config": ["mode": ["type": "verbatim", "timestamp_granularities": ["word"]]]])
        let content = try await content(of: send(request, inBackground: false)) ?? []
        let words = content.flatMap { $0.annotations ?? [] }.compactMap(\.word)
        guard !words.isEmpty || content.allSatisfy({ $0.text?.isBlank != false }) else {
            throw GoogleProblem(reason: "Google gave the words without their times.", refused: true)
        }
        return words
    }

    /// Has something made and waits for it.
    func make(_ request: MediaRequest) async throws -> Data {
        guard let result = try await result(of: send(request, inBackground: false)) else {
            throw GoogleProblem(reason: "Google did not finish it.", refused: true)
        }
        return result
    }

    /// Has something written that answers with a text.
    func write(_ request: MediaRequest) async throws -> String {
        guard let content = try await content(of: send(request, inBackground: false)) else {
            throw GoogleProblem(reason: "Google did not finish it.", refused: true)
        }
        return content.compactMap(\.text).joined()
    }

    /// Has something made in the background and gives the ID to ask for it with.
    func begin(_ request: MediaRequest) async throws -> String {
        try await send(request, inBackground: true).id
    }

    /// What was made in the background, or nothing while Google is still at it.
    func fetch(_ id: String) async throws -> Data? {
        let url = address.appending(path: "v1beta/interactions/\(id)")
        return try await result(of: answer(to: URLRequest(url: url), as: Interaction.self))
    }

    private func send(_ request: MediaRequest, inBackground: Bool) async throws -> Interaction {
        try await answer(
            to: call("interactions", with: InteractionBody(request, inBackground: inBackground)), as: Interaction.self)
    }

    private func call(_ path: String, with body: some Encodable) throws -> URLRequest {
        // Google can take minutes for an answer.
        var call = URLRequest(url: address.appending(path: "v1beta/\(path)"), timeoutInterval: 300)
        call.httpMethod = "POST"
        call.setValue("application/json", forHTTPHeaderField: "Content-Type")
        call.httpBody = try JSONEncoder().encode(body)
        return call
    }

    /// What the model gave, or nothing when it is not finished.
    private func content(of interaction: Interaction) throws -> [Interaction.Part]? {
        switch interaction.status {
        case "in_progress", "queued": return nil
        case "completed": return (interaction.steps ?? []).flatMap(\.content)
        default:
            let reasons = (interaction.errors ?? []).compactMap(\.message)
            throw GoogleProblem(
                reason: reasons.isEmpty
                    ? "Google ended with the status \"\(interaction.status)\" and gave no reason." : reasons.joined(separator: " "),
                refused: true)
        }
    }

    /// The first picture, clip or sound of an answer, or nothing when it is not finished.
    private func result(of interaction: Interaction) async throws -> Data? {
        guard let content = try content(of: interaction) else { return nil }
        for part in content {
            if let file = part.file { return file }
            if let file = part.uri?.firstMatch(of: /files\/([\w-]+)/)?.1 { return try await download(String(file)) }
        }
        // A model that does not want to make something says so.
        let text = content.compactMap(\.text).joined(separator: " ")
        throw GoogleProblem(reason: text.isEmpty ? "Google finished without giving a file." : text, refused: true)
    }

    /// A file that Google keeps, or nothing while it is not ready there.
    private func download(_ file: String) async throws -> Data? {
        struct File: Decodable { var state: String }
        let place = address.appending(path: "v1beta/files/\(file)")
        switch try await answer(to: URLRequest(url: place), as: File.self).state {
        case "ACTIVE":
            let download = address.appending(path: "v1beta/files/\(file):download")
                .appending(queryItems: [URLQueryItem(name: "alt", value: "media")])
            return try await data(for: URLRequest(url: download))
        case "FAILED": throw GoogleProblem(reason: "Google could not make a file of the result.", refused: true)
        default: return nil
        }
    }

    // MARK: Requests

    private func answer<Answer: Decodable>(to request: URLRequest, as type: Answer.Type) async throws -> Answer {
        let data = try await data(for: request)
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw GoogleProblem(reason: error.localizedDescription, refused: false)
        }
    }

    private func data(for request: URLRequest) async throws -> Data {
        var request = request
        request.setValue(key(), forHTTPHeaderField: "x-goog-api-key")
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await Self.session.data(for: request)
        } catch {
            try Task.checkCancellation()
            throw GoogleProblem(reason: error.localizedDescription, refused: false)
        }
        let status = (response as! HTTPURLResponse).statusCode
        guard status == 200 else {
            let given = try? JSONDecoder().decode(Failure.self, from: data).error.message
            throw GoogleProblem(
                reason: given ?? HTTPURLResponse.localizedString(forStatusCode: status),
                refused: [400, 401, 403, 404].contains(status))
        }
        return data
    }
}

/// A request to the Interactions API.
private struct InteractionBody: Encodable {
    struct Part: Encodable {
        let type: String
        var text: String?
        var annotations: [[String: String]]?
        var mime_type: String?
        var data: Data?
        var content: [Part]?
    }

    let model: String
    let input: [Part]
    let response_format: [String: Value]?
    let generation_config: Value?
    let background: Bool

    init(_ request: MediaRequest, inBackground: Bool) {
        model = request.model
        let mood = request.mood.map { [["type": "speech_metadata", "style": $0]] }
        let parts = request.inputs.map { Part(type: $0.type, mime_type: $0.mimeType, data: $0.data) }
            + (request.text.map { [Part(type: "text", text: $0, annotations: mood)] } ?? [])
        // Google's docs give a mood only within a step.
        input = mood == nil ? parts : [Part(type: "user_input", content: parts)]
        response_format = request.format
        generation_config = request.settings
        background = inBackground
    }
}

/// An answer of the Interactions API, with what the model gave.
private struct Interaction: Decodable {
    struct Step: Decodable {
        let content: [Part]

        private enum CodingKeys: CodingKey {
            case type, content
        }

        /// The other steps are the model's thoughts and what it was sent.
        init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            let isOutput = try values.decode(String.self, forKey: .type) == "model_output"
            content = isOutput ? try values.decodeIfPresent([Part].self, forKey: .content) ?? [] : []
        }
    }

    struct Part: Decodable {
        let text: String?
        let annotations: [Annotation]?
        let mime_type: String?
        let sample_rate: Int?
        let channels: Int?
        let data: Data?
        let uri: String?

        /// The data as a file. A sound can come as bare samples, which only its type says.
        var file: Data? {
            guard let data, let type = mime_type?.lowercased(), type.hasPrefix("audio/l16") else { return data }
            let rate = sample_rate ?? type.firstMatch(of: /rate=(\d+)/).flatMap { Int($0.1) } ?? 24000
            return .wav(data, rate: rate, channels: channels ?? 1)
        }
    }

    struct Annotation: Decodable {
        let type: String
        let text: String?
        let start_offset: String?
        let end_offset: String?

        /// Times come as `1.25s`.
        var word: Word? {
            guard type == "word_info", let text, let start = start_offset.flatMap({ Double($0.dropLast()) }),
                let end = end_offset.flatMap({ Double($0.dropLast()) })
            else { return nil }
            return Word(text: text, start: start, end: end)
        }
    }

    struct Fault: Decodable {
        let message: String?
    }

    let id: String
    let status: String
    let steps: [Step]?
    let errors: [Fault]?
}
