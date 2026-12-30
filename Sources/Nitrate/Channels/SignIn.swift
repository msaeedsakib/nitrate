import CryptoKit
import Foundation
import LocalHTTP

/// Why no channel was connected.
enum ConnectProblem: LocalizedError {
    case noClient
    case denied
    case incomplete
    case noChannel
    case notStarted(String)
    case notKept(String)
    /// Google's own reason.
    case google(String)

    var errorDescription: String? {
        switch self {
        case .noClient: "To connect a YouTube channel, enter the client ID and secret from your Google Cloud project."
        case .denied: "You didn’t give Nitrate access to YouTube. No channel was added."
        case .incomplete: "Google didn’t finish signing you in. Please try again."
        case .noChannel: "This Google account has no YouTube channel. Try another account."
        case .notStarted(let reason): "Couldn’t start sign-in. \(reason)"
        case .notKept(let reason): "Couldn’t save the sign-in in Keychain. \(reason)"
        case .google(let reason): reason
        }
    }
}

extension YouTube {
    /// Has the user sign in at Google's page, and waits until the browser comes back from there to a port of this Mac.
    func signIn(with client: GoogleClient, open: @MainActor (URL) -> Void) async throws -> Tokens {
        let state = Self.random()
        let verifier = Self.random()
        let (answers, continuation) = AsyncStream.makeStream(of: Result<String, ConnectProblem>.self)
        let listener = HTTPListener(port: nil) { request in
            guard request.method == "GET", request.path.isEmpty || request.path == "/" else { return Response(status: 404) }
            guard request.query["state"] == state else {
                return Self.page(400, "Nitrate couldn’t match this sign-in to the one you started. Please try again.")
            }
            if let code = request.query["code"] {
                continuation.yield(.success(code))
            } else if let error = request.query["error"] {
                continuation.yield(.failure(error == "access_denied" ? .denied : .google(error)))
            } else {
                continuation.yield(.failure(.incomplete))
            }
            return Self.page(200, "You can close this tab and go back to Nitrate.")
        }
        defer { listener.stop() }
        let port: UInt16
        do {
            port = try await listener.start()
        } catch {
            try Task.checkCancellation()
            throw ConnectProblem.notStarted(error.localizedDescription)
        }
        let back = "http://127.0.0.1:\(port)"
        try Task.checkCancellation()
        await open(signInPage.appending(queryItems: [
            URLQueryItem(name: "client_id", value: client.id),
            URLQueryItem(name: "redirect_uri", value: back),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "https://www.googleapis.com/auth/youtube"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            // Without these two Google gives a lasting sign-in only the first time.
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent select_account"),
        ]))
        guard let answer = await answers.first(where: { _ in true }) else { throw CancellationError() }
        return try await tokens(for: answer.get(), verifier: verifier, back: back, client: client)
    }

    private static func random() -> String {
        base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }

    /// What the browser shows when it comes back.
    private static func page(_ status: Int, _ text: String) -> Response {
        let page = """
            <!doctype html>
            <html lang="en">
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width">
            <title>Return to Nitrate</title>
            <style>
            :root { color-scheme: light dark; font: 17px/1.5 system-ui; }
            body { display: grid; place-content: center; min-height: 100vh; margin: 0; text-align: center; }
            h1 { font-size: 28px; margin: 0 0 8px; }
            p { margin: 0; opacity: 0.7; }
            </style>
            <h1>Return to Nitrate</h1>
            <p>\(text)</p>
            </html>
            """
        return Response(
            status: status, headers: ["Content-Type": "text/html; charset=utf-8", "Connection": "close"],
            body: .whole(Data(page.utf8)))
    }
}
