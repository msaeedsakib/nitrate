import Foundation
import Synchronization

/// A release of the app on GitHub.
struct Release: Equatable, Sendable {
    struct Zip: Equatable, Sendable {
        let address: URL
        let size: Int
    }

    let version: Version
    let notes: String
    /// Nothing when the release came without one.
    let zip: Zip?
}

/// The app's public releases on GitHub, which are read without signing in.
struct Releases: Sendable {
    fileprivate struct Refusal: LocalizedError {
        let errorDescription: String?

        init(_ status: Int, _ given: String? = nil) {
            errorDescription = given ?? HTTPURLResponse.localizedString(forStatusCode: status)
        }
    }

    private struct Failure: Decodable {
        let message: String
    }

    private struct Answer: Decodable {
        struct Asset: Decodable {
            let name: String
            let size: Int
            let browser_download_url: URL
        }

        let tag_name: String
        let body: String?
        let assets: [Asset]
    }

    // The shared session could give an answer it has kept.
    private static let session = URLSession(configuration: .ephemeral)
    let address: URL

    /// The newest one, or nothing while there is none.
    func newest() async throws -> Release? {
        let latest = address.appending(path: "repos/msaeedsakib/nitrate/releases/latest")
        var request = URLRequest(url: latest, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await Self.session.data(for: request)
        let status = (response as! HTTPURLResponse).statusCode
        if status == 404 { return nil }
        guard status == 200 else { throw Refusal(status, try? JSONDecoder().decode(Failure.self, from: data).message) }
        let answer = try JSONDecoder().decode(Answer.self, from: data)
        guard let version = Version(answer.tag_name) else { throw CocoaError(.coderReadCorrupt) }
        let zip = answer.assets.first { $0.name == "Nitrate-\(version).zip" }
        return Release(
            version: version, notes: (answer.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            zip: zip.map { .init(address: $0.browser_download_url, size: $0.size) })
    }

    /// Writes it straight into a file: a download task of macOS leaves its own file behind when it is cancelled.
    func download(_ zip: Release.Zip, to file: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try Data().write(to: file)
        let task = Self.session.dataTask(with: zip.address)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done in
                do {
                    task.delegate = Receiver(
                        file: try FileHandle(forWritingTo: file), size: zip.size, progress: progress, done: done)
                    task.resume()
                } catch {
                    done.resume(throwing: error)
                }
            }
        } onCancel: {
            task.cancel()
        }
    }
}

/// Takes the parts of a file as they arrive.
private final class Receiver: NSObject, URLSessionDataDelegate {
    private struct State {
        var received = 0
        var problem: (any Error)?
    }

    private let state = Mutex(State())
    private let file: FileHandle
    private let size: Int
    private let progress: @Sendable (Double) -> Void
    private let done: CheckedContinuation<Void, any Error>

    init(
        file: FileHandle, size: Int, progress: @escaping @Sendable (Double) -> Void, done: CheckedContinuation<Void, any Error>
    ) {
        self.file = file
        self.size = size
        self.progress = progress
        self.done = done
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse
    ) async -> URLSession.ResponseDisposition {
        let status = (response as! HTTPURLResponse).statusCode
        guard status != 200 else { return .allow }
        state.withLock { $0.problem = Releases.Refusal(status) }
        return .cancel
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            try file.write(contentsOf: data)
            let received = state.withLock { state in
                state.received += data.count
                return state.received
            }
            progress(Double(received) / Double(max(size, received)))
        } catch {
            state.withLock { $0.problem = error }
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        try? file.close()
        let (received, problem) = state.withLock { ($0.received, $0.problem) }
        if let problem = problem ?? error {
            done.resume(throwing: problem)
        } else if received != size {
            done.resume(throwing: POSIXError(.ECONNRESET))
        } else {
            done.resume()
        }
    }
}
