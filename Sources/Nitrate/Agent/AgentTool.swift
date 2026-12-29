import CoreGraphics
import Foundation
import MCP
import Synchronization

/// Something an agent can have the app do.
struct AgentTool: Sendable {
    let name: String
    let description: String
    /// The JSON schema of the arguments.
    let input: Value
    let run: @MainActor @Sendable (Arguments, ToolProgress) async throws -> ToolAnswer
}

/// What the agent gave with a call. The type that is asked for says what an argument has to be.
struct Arguments: Sendable {
    let values: [String: Value]

    func required<Wanted: Decodable>(_ name: String) throws -> Wanted {
        guard let value: Wanted = try optional(name) else { throw ToolProblem(message: "The argument \"\(name)\" is missing.") }
        return value
    }

    /// `null` is as good as missing.
    func optional<Wanted: Decodable>(_ name: String) throws -> Wanted? {
        guard let value = values[name], !value.isNull else { return nil }
        let json = try JSONEncoder.forAgents.encode(value)
        do {
            return try JSONDecoder().decode(Wanted.self, from: json)
        } catch {
            throw ToolProblem(message: "The argument \"\(name)\" cannot be \(String(decoding: json, as: UTF8.self)).")
        }
    }
}

enum ToolAnswer: Sendable {
    case text(String)
    case json(any Encodable & Sendable)
    /// A picture and what is said with it.
    case picture(CGImage, String)
}

/// Why a tool did not do what it was asked, in words for the agent.
struct ToolProblem: LocalizedError {
    let message: String

    var errorDescription: String? { message }
}

/// How far a call is, from 0 to 1, and what it is doing. The server passes on what was reported last.
final class ToolProgress: Sendable {
    private let reported = Mutex<(done: Double, message: String?)>((0, nil))

    var last: (done: Double, message: String?) { reported.withLock { $0 } }

    func report(_ done: Double, _ message: String) {
        reported.withLock { $0 = (done, message) }
    }
}

extension JSONEncoder {
    static var forAgents: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}
