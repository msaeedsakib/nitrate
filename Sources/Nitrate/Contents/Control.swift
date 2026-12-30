import Foundation

/// Something the user can change without the agent.
struct Control: Hashable, Sendable {
    enum Kind: String, Codable {
        case text, number, color, choice, file
    }

    var name: String
    /// What the user reads.
    var label: String
    var type: Kind
    var value: ControlValue
    var min: Double?
    var max: Double?
    var options: [String]?

    func takes(_ value: ControlValue) -> Bool {
        switch (type, value) {
        case (.text, .text): true
        case (.number, .number(let number)): number >= min ?? .infinity && number <= max ?? -.infinity
        case (.color, .text(let color)): color.isColor
        case (.choice, .text(let option)): options?.contains(option) == true
        case (.file, .text(let path)): path.hasPrefix("/")
        default: false
        }
    }
}

extension Control: Codable {
    private enum CodingKeys: CodingKey {
        case name, label, type, value, min, max, options
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        name = try fields.decode(String.self, forKey: .name)
        label = try fields.decodeIfPresent(String.self, forKey: .label) ?? name
        type = try fields.decode(Kind.self, forKey: .type)
        value = try fields.decode(ControlValue.self, forKey: .value)
        min = try fields.decodeIfPresent(Double.self, forKey: .min)
        max = try fields.decodeIfPresent(Double.self, forKey: .max)
        options = try fields.decodeIfPresent([String].self, forKey: .options)
    }

    func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(name, forKey: .name)
        try fields.encodeIfPresent(label == name ? nil : label, forKey: .label)
        try fields.encode(type, forKey: .type)
        try fields.encode(value, forKey: .value)
        try fields.encodeIfPresent(min, forKey: .min)
        try fields.encodeIfPresent(max, forKey: .max)
        try fields.encodeIfPresent(options, forKey: .options)
    }
}

extension String {
    /// Whether it is a colour written as `#rrggbb`.
    var isColor: Bool { wholeMatch(of: /#[0-9a-fA-F]{6}/) != nil }
}

/// What a control is set to:a number for a number, and text for everything else.
enum ControlValue: Hashable, Codable, Sendable {
    case text(String)
    case number(Double)

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let number = try? value.decode(Double.self) {
            self = .number(number)
        } else {
            self = .text(try value.decode(String.self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .text(let text): try value.encode(text)
        case .number(let number): try value.encode(number)
        }
    }
}
