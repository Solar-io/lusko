// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Ported from the pre-fork Lusko at
// `Sources/LuskoKit/Config/JSONValue.swift`, renamed with the `Lusko` prefix
// because everything of ours in this single-module app shares a namespace with
// 658 files of theirs.

import Foundation

/// A loss-preserving JSON tree.
///
/// The requirement it serves: a key a NEWER Lusko wrote must not be silently
/// truncated by an OLDER one. Every model in this directory keeps the keys it
/// did not recognise and writes them back out untouched. Same rule applies to
/// keys a human or an agent typed that we do not know about yet — dropping them
/// on the next save is data loss, just a slower kind.
///
/// Integers are a distinct case from doubles on purpose: collapsing `520` into
/// `Double` and back is a round trip that USUALLY survives and occasionally
/// does not, and "usually" is not a property you want in a file people edit.
enum LuskoJSONValue: Codable, Equatable, Sendable, Hashable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([LuskoJSONValue])
    case object([String: LuskoJSONValue])

    // MARK: - Codable

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()

        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([LuskoJSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: LuskoJSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "value is not valid JSON"
            )
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:            try container.encodeNil()
        case .bool(let v):     try container.encode(v)
        case .int(let v):      try container.encode(v)
        case .double(let v):   try container.encode(v)
        case .string(let v):   try container.encode(v)
        case .array(let v):    try container.encode(v)
        case .object(let v):   try container.encode(v)
        }
    }

    // MARK: - Typed access
    //
    // Deliberately non-throwing and nil-returning: config is user-editable, so
    // a wrong type is an everyday event that must degrade to "use the default",
    // never to a crash.

    var boolValue: Bool? {
        if case .bool(let v) = self { return v }
        return nil
    }

    var intValue: Int? {
        switch self {
        case .int(let v):    return v
        case .double(let v): return Int(exactly: v.rounded())
        default:             return nil
        }
    }

    var doubleValue: Double? {
        switch self {
        case .double(let v): return v
        case .int(let v):    return Double(v)
        default:             return nil
        }
    }

    var stringValue: String? {
        if case .string(let v) = self { return v }
        return nil
    }

    var arrayValue: [LuskoJSONValue]? {
        if case .array(let v) = self { return v }
        return nil
    }

    var objectValue: [String: LuskoJSONValue]? {
        if case .object(let v) = self { return v }
        return nil
    }

    subscript(key: String) -> LuskoJSONValue? {
        objectValue?[key]
    }
}

// MARK: - Bridging to and from Codable models

extension LuskoJSONValue {
    /// Encodes any `Encodable` into a tree, so a feature can hand the store a
    /// typed value and the store can keep it without knowing the type.
    static func encoding(
        _ value: some Encodable,
        using encoder: JSONEncoder = LuskoJSONValue.canonicalEncoder()
    ) throws -> LuskoJSONValue {
        let data = try encoder.encode(value)
        return try JSONDecoder().decode(LuskoJSONValue.self, from: data)
    }

    /// The inverse.
    func decoded<T: Decodable>(
        as type: T.Type,
        using decoder: JSONDecoder = JSONDecoder()
    ) throws -> T {
        let data = try LuskoJSONValue.canonicalEncoder().encode(self)
        return try decoder.decode(type, from: data)
    }

    /// One encoder configuration for the whole app: pretty-printed with sorted
    /// keys, so the file diffs cleanly and a byte comparison is a meaningful
    /// test rather than a test of dictionary iteration order.
    static func canonicalEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

// MARK: - Literals, for readable tests and defaults

extension LuskoJSONValue: ExpressibleByStringLiteral {
    init(stringLiteral value: String) { self = .string(value) }
}

extension LuskoJSONValue: ExpressibleByIntegerLiteral {
    init(integerLiteral value: Int) { self = .int(value) }
}

extension LuskoJSONValue: ExpressibleByBooleanLiteral {
    init(booleanLiteral value: Bool) { self = .bool(value) }
}

extension LuskoJSONValue: ExpressibleByFloatLiteral {
    init(floatLiteral value: Double) { self = .double(value) }
}
