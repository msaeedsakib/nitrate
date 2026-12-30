import Foundation

/// Why Google AI Studio did not do what was asked, in Google's own words when it gave some.
struct GoogleProblem: LocalizedError {
    let reason: String
    /// Whether Google turned the request or its key down. Otherwise it could not be reached or had trouble of its own.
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

    private func answer<Answer: Decodable>(to request: URLRequest, as type: Answer.Type) async throws -> Answer {
        var request = request
        request.setValue(key(), forHTTPHeaderField: "x-goog-api-key")
        do {
            let (data, response) = try await Self.session.data(for: request)
            let status = (response as! HTTPURLResponse).statusCode
            guard status == 200 else {
                let given = try? JSONDecoder().decode(Failure.self, from: data).error.message
                throw GoogleProblem(
                    reason: given ?? HTTPURLResponse.localizedString(forStatusCode: status),
                    refused: [400, 401, 403].contains(status))
            }
            return try JSONDecoder().decode(type, from: data)
        } catch let problem as GoogleProblem {
            throw problem
        } catch {
            try Task.checkCancellation()
            throw GoogleProblem(reason: error.localizedDescription, refused: false)
        }
    }
}
