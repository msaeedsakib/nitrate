import Foundation
import Network
import Synchronization

/// A small HTTP server that only programs on this Mac reach. Every connection is answered on its own.
public final class HTTPListener: Sendable {
    public typealias Handler = @Sendable (Request) async -> Response

    private let port: UInt16?
    private let handler: Handler
    private let listener = Mutex<NWListener?>(nil)

    /// Takes a free port when none is given.
    public init(port: UInt16?, handler: @escaping Handler) {
        self.port = port
        self.handler = handler
    }

    /// Gives the port once requests are taken, and throws a `POSIXError` when it cannot be had.
    public func start() async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port.flatMap(NWEndpoint.Port.init) ?? .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [handler] connection in
            Task {
                var connection = Connection(connection)
                await connection.answer(with: handler)
            }
        }
        self.listener.withLock { $0 = listener }
        let (states, continuation) = AsyncStream.makeStream(of: NWListener.State.self)
        listener.stateUpdateHandler = { continuation.yield($0) }
        listener.start(queue: .global())
        for await state in states {
            switch state {
            case .ready:
                return listener.port!.rawValue
            case .failed(.posix(let code)), .waiting(.posix(let code)):
                listener.cancel()
                throw POSIXError(code)
            case .failed(let error), .waiting(let error):
                listener.cancel()
                throw error
            case .cancelled:
                throw CancellationError()
            default:
                continue
            }
        }
        throw CancellationError()
    }

    /// Takes no new connections. Those that are open go on until the other side closes them.
    public func stop() {
        listener.withLock { listener in
            listener?.cancel()
            listener = nil
        }
    }
}

/// One connection, whose requests are answered one after the other.
private struct Connection {
    private struct Unreadable: Error {}

    private let connection: NWConnection
    private var received = Data()

    init(_ connection: NWConnection) {
        self.connection = connection
    }

    mutating func answer(with handler: HTTPListener.Handler) async {
        connection.start(queue: .global())
        defer { connection.cancel() }
        do {
            while let request = try await next() {
                try await send(handler(request))
                if request.headers["connection"]?.lowercased() == "close" { return }
            }
        } catch is Unreadable {
            try? await send(Response(status: 400))
        } catch {
            // After a normal end the other side would take half an answer for a whole one. When what was sent is still on its
            // way, macOS can lose the break, and the other side waits for ever.
            try? await Task.sleep(for: .milliseconds(20))
            connection.forceCancel()
        }
    }

    private mutating func next() async throws -> Request? {
        let end = Data("\r\n\r\n".utf8)
        while received.range(of: end) == nil {
            guard received.count < 1 << 16 else { throw Unreadable() }
            guard try await receive() else { return nil }
        }
        let head = received.range(of: end)!
        let lines = String(decoding: received[..<head.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let words = lines[0].split(separator: " ")
        guard words.count == 3, let target = URLComponents(string: String(words[1])) else { throw Unreadable() }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { throw Unreadable() }
            let (name, value) = (parts[0].lowercased(), parts[1].trimmingCharacters(in: .whitespaces))
            headers[name] = headers[name].map { "\($0), \(value)" } ?? value
        }
        guard headers["transfer-encoding"] == nil, let length = Int(headers["content-length"] ?? "0"), length >= 0 else {
            throw Unreadable()
        }
        received = Data(received[head.upperBound...])
        while received.count < length {
            guard try await receive() else { return nil }
        }
        let body = Data(received.prefix(length))
        received = Data(received.dropFirst(length))
        return Request(
            method: String(words[0]), path: target.path,
            query: Dictionary((target.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 }, headers: headers, body: body)
    }

    /// Whether there was anything more to receive.
    private mutating func receive() async throws -> Bool {
        let data = try await withCheckedThrowingContinuation { (done: CheckedContinuation<Data?, any Error>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, _, error in
                if let error { done.resume(throwing: error) } else { done.resume(returning: data) }
            }
        }
        guard let data else { return false }
        received.append(data)
        return true
    }

    private func send(_ response: Response) async throws {
        var headers = response.headers
        switch response.body {
        case .whole(let body):
            headers["Content-Length"] = "\(body.count)"
            try await send(head(response.status, headers) + body)
        case .parts(let parts):
            headers["Transfer-Encoding"] = "chunked"
            try await send(head(response.status, headers))
            for try await part in parts where !part.isEmpty {
                try await send(Data("\(String(part.count, radix: 16))\r\n".utf8) + part + Data("\r\n".utf8))
            }
            try await send(Data("0\r\n\r\n".utf8))
        }
    }

    private func head(_ status: Int, _ headers: [String: String]) -> Data {
        Data("HTTP/1.1 \(status) \r\n\(headers.map { "\($0): \($1)\r\n" }.joined())\r\n".utf8)
    }

    private func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            })
        }
    }
}
