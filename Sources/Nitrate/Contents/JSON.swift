/// JSON of which it is not known yet whether it has the right fields.
enum JSON: Equatable, Decodable {
    case object([String: JSON]), list([JSON]), text(String), number(Double), bool(Bool), null

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() {
            self = .null
        } else if let bool = try? value.decode(Bool.self) {
            self = .bool(bool)
        } else if let number = try? value.decode(Double.self) {
            self = .number(number)
        } else if let text = try? value.decode(String.self) {
            self = .text(text)
        } else if let list = try? value.decode([JSON].self) {
            self = .list(list)
        } else {
            self = .object(try value.decode([String: JSON].self))
        }
    }

    /// The field of an object. `null` is as good as missing.
    subscript(field: String) -> JSON? {
        guard case .object(let fields) = self, let value = fields[field], value != .null else { return nil }
        return value
    }

    var text: String? {
        if case .text(let text) = self { text } else { nil }
    }

    var controlValue: ControlValue? {
        switch self {
        case .text(let text): .text(text)
        case .number(let number): .number(number)
        default: nil
        }
    }
}
