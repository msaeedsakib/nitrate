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

    // MARK: Interactions

    /// Has something made and waits for it.
    func make(_ request: MediaRequest) async throws -> Data {
        guard let result = try await result(of: send(request, inBackground: false)) else {
            throw GoogleProblem(reason: "Google did not finish it.", refused: true)
        }
        return result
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
        // Google can take minutes for an answer.
        var call = URLRequest(url: address.appending(path: "v1beta/interactions"), timeoutInterval: 300)
        call.httpMethod = "POST"
        call.setValue("application/json", forHTTPHeaderField: "Content-Type")
        call.httpBody = try JSONEncoder().encode(InteractionBody(request, inBackground: inBackground))
        return try await answer(to: call, as: Interaction.self)
    }

    /// The first picture, clip or sound of an answer, or nothing when it is not finished.
    private func result(of interaction: Interaction) async throws -> Data? {
        switch interaction.status {
        case "in_progress", "queued": return nil
        case "completed": break
        default:
            let reasons = (interaction.errors ?? []).compactMap(\.message)
            throw GoogleProblem(
                reason: reasons.isEmpty
                    ? "Google ended with the status \"\(interaction.status)\" and gave no reason." : reasons.joined(separator: " "),
                refused: true)
        }
        let content = (interaction.steps ?? []).flatMap(\.content)
        for part in content {
            if let data = part.data { return data }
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
        var mime_type: String?
        var data: Data?
    }

    let model: String
    let input: [Part]
    let response_format: [String: Value]
    let generation_config: Value?
    let background: Bool

    init(_ request: MediaRequest, inBackground: Bool) {
        model = request.model
        input = request.inputs.map { Part(type: $0.type, mime_type: $0.mimeType, data: $0.data) }
            + [Part(type: "text", text: request.text)]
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
        let data: Data?
        let uri: String?
    }

    struct Fault: Decodable {
        let message: String?
    }

    let id: String
    let status: String
    let steps: [Step]?
    let errors: [Fault]?
}
