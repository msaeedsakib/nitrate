/// A field that has a starting value when a file does not hold it, and is not written while it has that value.
protocol Omittable: Codable, Hashable {
    associatedtype Value: Codable
    var wrappedValue: Value { get set }
    /// The starting value.
    init()
}

/// Starts empty, or as 0.
@propertyWrapper
struct Omitted<Value: Blank>: Omittable {
    var wrappedValue = Value()
}

extension Omitted: Sendable where Value: Sendable {}

/// How loud something is. Starts as 1.
@propertyWrapper
struct Volume: Omittable, Sendable {
    var wrappedValue = 1.0
}

protocol Blank: Codable, Hashable {
    init()
}

extension Double: Blank {}
extension String: Blank {}
extension Array: Blank where Element: Codable & Hashable {}
extension Dictionary: Blank where Key: Codable, Value: Codable & Hashable {}

extension Omittable {
    init(from decoder: any Decoder) throws {
        self.init()
        wrappedValue = try decoder.singleValueContainer().decode(Value.self)
    }

    func encode(to encoder: any Encoder) throws {
        var field = encoder.singleValueContainer()
        try field.encode(wrappedValue)
    }
}

// The code Swift makes for `Codable` calls these two for every field that is `Omittable`.

extension KeyedDecodingContainer {
    func decode<Field: Omittable>(_ type: Field.Type, forKey key: Key) throws -> Field {
        try decodeIfPresent(type, forKey: key) ?? Field()
    }
}

extension KeyedEncodingContainer {
    mutating func encode<Field: Omittable>(_ field: Field, forKey key: Key) throws {
        try encodeIfPresent(field == Field() ? nil : field, forKey: key)
    }
}
