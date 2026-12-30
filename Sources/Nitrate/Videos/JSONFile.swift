import Foundation

/// The app's data files. Each is an object that carries the number of its format next to its own fields.
enum JSONFile {
    /// Goes up when files change in a way that older ones have to be brought up to date for, which `read` then does.
    private static let format = 1

    struct NewerFormat: Error {}

    static func read<T: Decodable>(_ type: T.Type, from file: URL) throws -> T {
        let data = try Data(contentsOf: file)
        let decoder = JSONDecoder()
        guard try decoder.decode(Stamp.self, from: data).format <= format else { throw NewerFormat() }
        return try decoder.decode(type, from: data)
    }

    static func write(_ value: some Encodable, to file: URL) throws {
        try encoder.encode(Stamped(value: value)).write(to: file, options: .atomic)
    }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    private struct Stamp: Codable {
        var format = JSONFile.format
    }

    private struct Stamped<Value: Encodable>: Encodable {
        let value: Value

        func encode(to encoder: any Encoder) throws {
            try value.encode(to: encoder)
            try Stamp().encode(to: encoder)
        }
    }
}
