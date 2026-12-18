import Foundation

/// Minimal MessagePack codec covering the subset used by Paneru's Mach wire protocol (`paneru-types::wire`).
public enum MessagePackValue: Equatable, Sendable {
    public struct MapEntry: Equatable, Sendable {
        public var key: MessagePackValue
        public var value: MessagePackValue

        public init(_ key: MessagePackValue, _ value: MessagePackValue) {
            self.key = key
            self.value = value
        }
    }

    case `nil`
    case bool(Bool)
    case int(Int64)
    case uint(UInt64)
    case double(Double)
    case string(String)
    case binary(Data)
    case array([MessagePackValue])
    case map([MapEntry])

    public subscript(key: String) -> MessagePackValue? {
        guard case .map(let entries) = self else { return nil }
        for entry in entries {
            if case .string(let name) = entry.key, name == key {
                return entry.value
            }
        }
        return nil
    }
}

public enum MessagePackError: Error, Equatable, Sendable {
    case unexpectedEOF
    case invalidUTF8
    case unsupportedFormat(UInt8)
    case nestingTooDeep
    case trailingBytes(Int)
    case nonFiniteFloat
    case nonStringMapKey
}

public enum MessagePack {
    private static let maxDepth = 64

    public static func encode(_ value: MessagePackValue) -> Data {
        var out = Data()
        encode(value, into: &out)
        return out
    }

    public static func decode(_ data: Data) throws -> MessagePackValue {
        var cursor = Cursor(bytes: Array(data))
        let value = try cursor.decodeValue(depth: 0)
        if cursor.remaining > 0 {
            throw MessagePackError.trailingBytes(cursor.remaining)
        }
        return value
    }

    /// Serializes a MessagePack value directly into UTF-8 JSON bytes without Foundation `NSNumber` bridging quirks.
    public static func jsonData(from value: MessagePackValue) throws -> Data {
        var out = Data()
        try writeJSON(value, into: &out)
        return out
    }

    private static func encode(_ value: MessagePackValue, into out: inout Data) {
        switch value {
        case .nil:
            out.append(0xC0)
        case .bool(false):
            out.append(0xC2)
        case .bool(true):
            out.append(0xC3)
        case .int(let number):
            if number >= 0 {
                encode(.uint(UInt64(number)), into: &out)
            } else if number >= -32 {
                out.append(UInt8(bitPattern: Int8(number)))
            } else if number >= Int64(Int8.min) {
                out.append(0xD0)
                out.append(UInt8(bitPattern: Int8(number)))
            } else if number >= Int64(Int16.min) {
                out.append(0xD1)
                appendBigEndian(Int16(number), into: &out)
            } else if number >= Int64(Int32.min) {
                out.append(0xD2)
                appendBigEndian(Int32(number), into: &out)
            } else {
                out.append(0xD3)
                appendBigEndian(number, into: &out)
            }
        case .uint(let number):
            if number <= 0x7F {
                out.append(UInt8(number))
            } else if number <= UInt64(UInt8.max) {
                out.append(0xCC)
                out.append(UInt8(number))
            } else if number <= UInt64(UInt16.max) {
                out.append(0xCD)
                appendBigEndian(UInt16(number), into: &out)
            } else if number <= UInt64(UInt32.max) {
                out.append(0xCE)
                appendBigEndian(UInt32(number), into: &out)
            } else {
                out.append(0xCF)
                appendBigEndian(number, into: &out)
            }
        case .double(let number):
            out.append(0xCB)
            appendBigEndian(number.bitPattern, into: &out)
        case .string(let text):
            let utf8 = Array(text.utf8)
            let count = utf8.count
            if count <= 31 {
                out.append(0xA0 | UInt8(count))
            } else if count <= Int(UInt8.max) {
                out.append(0xD9)
                out.append(UInt8(count))
            } else if count <= Int(UInt16.max) {
                out.append(0xDA)
                appendBigEndian(UInt16(count), into: &out)
            } else {
                out.append(0xDB)
                appendBigEndian(UInt32(count), into: &out)
            }
            out.append(contentsOf: utf8)
        case .binary(let bytes):
            let count = bytes.count
            if count <= Int(UInt8.max) {
                out.append(0xC4)
                out.append(UInt8(count))
            } else if count <= Int(UInt16.max) {
                out.append(0xC5)
                appendBigEndian(UInt16(count), into: &out)
            } else {
                out.append(0xC6)
                appendBigEndian(UInt32(count), into: &out)
            }
            out.append(bytes)
        case .array(let items):
            let count = items.count
            if count <= 15 {
                out.append(0x90 | UInt8(count))
            } else if count <= Int(UInt16.max) {
                out.append(0xDC)
                appendBigEndian(UInt16(count), into: &out)
            } else {
                out.append(0xDD)
                appendBigEndian(UInt32(count), into: &out)
            }
            for item in items {
                encode(item, into: &out)
            }
        case .map(let entries):
            let count = entries.count
            if count <= 15 {
                out.append(0x80 | UInt8(count))
            } else if count <= Int(UInt16.max) {
                out.append(0xDE)
                appendBigEndian(UInt16(count), into: &out)
            } else {
                out.append(0xDF)
                appendBigEndian(UInt32(count), into: &out)
            }
            for entry in entries {
                encode(entry.key, into: &out)
                encode(entry.value, into: &out)
            }
        }
    }

    private static func appendBigEndian<T: FixedWidthInteger>(_ value: T, into out: inout Data) {
        var be = value.bigEndian
        withUnsafeBytes(of: &be) { bytes in
            out.append(contentsOf: bytes)
        }
    }

    private static func writeJSON(_ value: MessagePackValue, into out: inout Data) throws {
        switch value {
        case .nil:
            out.append(contentsOf: "null".utf8)
        case .bool(let flag):
            out.append(contentsOf: (flag ? "true" : "false").utf8)
        case .int(let number):
            out.append(contentsOf: String(number).utf8)
        case .uint(let number):
            out.append(contentsOf: String(number).utf8)
        case .double(let number):
            guard number.isFinite else { throw MessagePackError.nonFiniteFloat }
            out.append(contentsOf: String(number).utf8)
        case .string(let text):
            writeJSONString(text, into: &out)
        case .binary(let bytes):
            out.append(0x5B)  // '['
            for (index, byte) in bytes.enumerated() {
                if index > 0 { out.append(0x2C) }
                out.append(contentsOf: String(byte).utf8)
            }
            out.append(0x5D)  // ']'
        case .array(let items):
            out.append(0x5B)  // '['
            for (index, item) in items.enumerated() {
                if index > 0 { out.append(0x2C) }
                try writeJSON(item, into: &out)
            }
            out.append(0x5D)  // ']'
        case .map(let entries):
            out.append(0x7B)  // '{'
            for (index, entry) in entries.enumerated() {
                guard case .string(let name) = entry.key else {
                    throw MessagePackError.nonStringMapKey
                }
                if index > 0 { out.append(0x2C) }
                writeJSONString(name, into: &out)
                out.append(0x3A)  // ':'
                try writeJSON(entry.value, into: &out)
            }
            out.append(0x7D)  // '}'
        }
    }

    private static func writeJSONString(_ text: String, into out: inout Data) {
        out.append(0x22)  // '"'
        for byte in text.utf8 {
            switch byte {
            case 0x22: out.append(contentsOf: "\\\"".utf8)
            case 0x5C: out.append(contentsOf: "\\\\".utf8)
            case 0x08: out.append(contentsOf: "\\b".utf8)
            case 0x0C: out.append(contentsOf: "\\f".utf8)
            case 0x0A: out.append(contentsOf: "\\n".utf8)
            case 0x0D: out.append(contentsOf: "\\r".utf8)
            case 0x09: out.append(contentsOf: "\\t".utf8)
            case 0x00...0x1F:
                let hex = "0123456789abcdef"
                let hi = hex.utf8[hex.utf8.index(hex.utf8.startIndex, offsetBy: Int(byte >> 4))]
                let lo = hex.utf8[hex.utf8.index(hex.utf8.startIndex, offsetBy: Int(byte & 0x0F))]
                out.append(contentsOf: [0x5C, 0x75, 0x30, 0x30, hi, lo])  // \u00XX
            default:
                out.append(byte)
            }
        }
        out.append(0x22)  // '"'
    }

    private struct Cursor {
        let bytes: [UInt8]
        var offset = 0

        var remaining: Int { bytes.count - offset }

        mutating func readByte() throws -> UInt8 {
            guard offset < bytes.count else { throw MessagePackError.unexpectedEOF }
            let b = bytes[offset]
            offset += 1
            return b
        }

        mutating func readBytes(_ count: Int) throws -> ArraySlice<UInt8> {
            guard count >= 0, count <= remaining else { throw MessagePackError.unexpectedEOF }
            let slice = bytes[offset..<(offset + count)]
            offset += count
            return slice
        }

        mutating func readBigEndian<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
            let size = MemoryLayout<T>.size
            let slice = try readBytes(size)
            var raw: T = 0
            for byte in slice {
                raw = (raw << 8) | T(truncatingIfNeeded: byte)
            }
            return raw
        }

        mutating func readString(_ count: Int) throws -> String {
            let slice = try readBytes(count)
            guard let text = String(bytes: slice, encoding: .utf8) else {
                throw MessagePackError.invalidUTF8
            }
            return text
        }

        mutating func decodeValue(depth: Int) throws -> MessagePackValue {
            guard depth < MessagePack.maxDepth else { throw MessagePackError.nestingTooDeep }
            let marker = try readByte()
            switch marker {
            case 0x00...0x7F:
                return .uint(UInt64(marker))
            case 0x80...0x8F:
                return try decodeMap(count: Int(marker & 0x0F), depth: depth + 1)
            case 0x90...0x9F:
                return try decodeArray(count: Int(marker & 0x0F), depth: depth + 1)
            case 0xA0...0xBF:
                return .string(try readString(Int(marker & 0x1F)))
            case 0xC0:
                return .nil
            case 0xC2:
                return .bool(false)
            case 0xC3:
                return .bool(true)
            case 0xC4:
                return .binary(Data(try readBytes(Int(try readByte()))))
            case 0xC5:
                return .binary(Data(try readBytes(Int(try readBigEndian(UInt16.self)))))
            case 0xC6:
                return .binary(Data(try readBytes(Int(try readBigEndian(UInt32.self)))))
            case 0xCA:
                let bits = try readBigEndian(UInt32.self)
                return .double(Double(Float(bitPattern: bits)))
            case 0xCB:
                let bits = try readBigEndian(UInt64.self)
                return .double(Double(bitPattern: bits))
            case 0xCC:
                return .uint(UInt64(try readByte()))
            case 0xCD:
                return .uint(UInt64(try readBigEndian(UInt16.self)))
            case 0xCE:
                return .uint(UInt64(try readBigEndian(UInt32.self)))
            case 0xCF:
                return .uint(try readBigEndian(UInt64.self))
            case 0xD0:
                return .int(Int64(Int8(bitPattern: try readByte())))
            case 0xD1:
                return .int(Int64(Int16(bitPattern: try readBigEndian(UInt16.self))))
            case 0xD2:
                return .int(Int64(Int32(bitPattern: try readBigEndian(UInt32.self))))
            case 0xD3:
                return .int(Int64(bitPattern: try readBigEndian(UInt64.self)))
            case 0xD9:
                return .string(try readString(Int(try readByte())))
            case 0xDA:
                return .string(try readString(Int(try readBigEndian(UInt16.self))))
            case 0xDB:
                return .string(try readString(Int(try readBigEndian(UInt32.self))))
            case 0xDC:
                return try decodeArray(count: Int(try readBigEndian(UInt16.self)), depth: depth + 1)
            case 0xDD:
                return try decodeArray(count: Int(try readBigEndian(UInt32.self)), depth: depth + 1)
            case 0xDE:
                return try decodeMap(count: Int(try readBigEndian(UInt16.self)), depth: depth + 1)
            case 0xDF:
                return try decodeMap(count: Int(try readBigEndian(UInt32.self)), depth: depth + 1)
            case 0xE0...0xFF:
                return .int(Int64(Int8(bitPattern: marker)))
            default:
                throw MessagePackError.unsupportedFormat(marker)
            }
        }

        private mutating func decodeArray(count: Int, depth: Int) throws -> MessagePackValue {
            guard count >= 0, count <= remaining else { throw MessagePackError.unexpectedEOF }
            var items: [MessagePackValue] = []
            items.reserveCapacity(min(count, 1024))
            for _ in 0..<count {
                items.append(try decodeValue(depth: depth))
            }
            return .array(items)
        }

        private mutating func decodeMap(count: Int, depth: Int) throws -> MessagePackValue {
            guard count >= 0, count <= remaining / 2 else { throw MessagePackError.unexpectedEOF }
            var entries: [MessagePackValue.MapEntry] = []
            entries.reserveCapacity(min(count, 256))
            for _ in 0..<count {
                let key = try decodeValue(depth: depth)
                let val = try decodeValue(depth: depth)
                entries.append(.init(key, val))
            }
            return .map(entries)
        }
    }
}

/// Wire encoding and decoding for Paneru's `Request`, `Response`, and `StateEvent` MessagePack messages.
enum PaneruWire {
    private static let queryTag = "Query"  // Not interface text
    private static let commandTag = "Command"  // Not interface text
    private static let subscribeTag = "Subscribe"  // Not interface text
    private static let stateTag = "State"  // Not interface text
    private static let errorTag = "Error"  // Not interface text

    struct EncodedRequest: Equatable, Sendable {
        let payload: Data
        let expectsReply: Bool
    }

    static func encodeRequest(arguments: [String]) throws -> EncodedRequest {
        if arguments == ["query", "state", "--json"] {
            return EncodedRequest(
                payload: MessagePack.encode(.map([.init(.string(queryTag), .string("state"))])),
                expectsReply: true)
        }
        if arguments.count == 5, arguments[0] == "send-cmd", arguments[1] == "window", arguments[3] == "id" {
            let operationKey: String
            switch arguments[2] {
            case "focus":
                operationKey = "focus_id"
            case "float":
                operationKey = "float_id"
            default:
                // Not interface text
                throw EngineClientError.transportFailed(
                    "Unsupported Mach request arguments: \(arguments.joined(separator: " "))")
            }
            let rawId = arguments[4]
            guard let id = Int32(rawId), id > 0 else {
                // Not interface text
                throw EngineClientError.transportFailed("Invalid window id: \(rawId)")
            }
            let payload = MessagePack.encode(
                .map([
                    .init(
                        .string(commandTag),
                        .map([.init(.string("window"), .map([.init(.string(operationKey), .int(Int64(id)))]))])
                    )
                ]))
            return EncodedRequest(payload: payload, expectsReply: false)
        }
        // Not interface text
        throw EngineClientError.transportFailed(
            "Unsupported Mach request arguments: \(arguments.joined(separator: " "))")
    }

    static let subscribePayload: Data = MessagePack.encode(.string(subscribeTag))

    static func decodeQueryStateJSON(_ payload: Data) throws -> Data {
        let root: MessagePackValue
        do {
            root = try MessagePack.decode(payload)
        } catch {
            // Not interface text
            throw EngineClientError.decodingFailed("Invalid MessagePack response: \(error)")
        }
        if case .string(let message) = root[errorTag] {
            throw EngineClientError.transportFailed(message)
        }
        guard let query = root[queryTag], let state = query[stateTag] else {
            // Not interface text
            throw EngineClientError.decodingFailed("Unexpected Mach response payload")
        }
        do {
            return try MessagePack.jsonData(from: state)
        } catch {
            // Not interface text
            throw EngineClientError.decodingFailed("Failed to convert state payload: \(error)")
        }
    }

    /// Flattens Paneru's externally tagged `StateEvent` (`{"window_focused": {...}}`) into
    /// `{"event": "window_focused", ...}`, matching `paneru_types::json::flatten_tag`.
    static func decodeSubscribeEventJSON(_ payload: Data) throws -> Data {
        let root: MessagePackValue
        do {
            root = try MessagePack.decode(payload)
        } catch {
            // Not interface text
            throw EngineClientError.decodingFailed("Invalid MessagePack event: \(error)")
        }
        let flattened: MessagePackValue
        switch root {
        case .string(let tag):
            flattened = .map([.init(.string("event"), .string(tag))])
        case .map(let entries) where entries.count == 1:
            guard case .string(let tag) = entries[0].key else {
                // Not interface text
                throw EngineClientError.decodingFailed("Non-string StateEvent tag")
            }
            if case .map(let fields) = entries[0].value {
                flattened = .map([.init(.string("event"), .string(tag))] + fields)
            } else {
                flattened = .map([.init(.string("event"), .string(tag)), .init(.string("value"), entries[0].value)])
            }
        default:
            // Not interface text
            throw EngineClientError.decodingFailed("Unexpected StateEvent wire shape")
        }
        do {
            return try MessagePack.jsonData(from: flattened)
        } catch {
            // Not interface text
            throw EngineClientError.decodingFailed("Failed to convert StateEvent payload: \(error)")
        }
    }
}
