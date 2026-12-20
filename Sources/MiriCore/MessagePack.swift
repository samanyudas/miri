import Darwin
import Foundation

/// Minimal MessagePack codec covering the subset used by Paneru's Mach wire protocol (`paneru-types::wire`).
enum MessagePackValue: Equatable, Sendable {
    struct MapEntry: Equatable, Sendable {
        var key: MessagePackValue
        var value: MessagePackValue

        init(_ key: MessagePackValue, _ value: MessagePackValue) {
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

    subscript(key: String) -> MessagePackValue? {
        guard case .map(let entries) = self else { return nil }
        for entry in entries {
            if case .string(let name) = entry.key, name == key {
                return entry.value
            }
        }
        return nil
    }
}

enum MessagePackError: Error, Equatable, Sendable {
    case unexpectedEOF
    case invalidUTF8
    case unsupportedFormat(UInt8)
    case nestingTooDeep
    case trailingBytes(Int)
    case nonFiniteFloat
    case nonStringMapKey
}

enum MessagePackDecodeError: Error, Equatable, Sendable {
    enum Expected: Equatable, Sendable {
        case bool
        case integer
        case string
        case map
        case array
    }

    case typeMismatch(expected: Expected, marker: UInt8)
    case integerOutOfRange
    case missingField(String)
}

enum MessagePack {
    static let maxDepth = 64

    static func encode(_ value: MessagePackValue) -> Data {
        var out = Data()
        encode(value, into: &out)
        return out
    }

    static func decode(_ data: Data) throws -> MessagePackValue {
        try data.withUnsafeBytes { raw in
            var reader = MessagePackReader(raw)
            let value = try reader.decodeValue(depth: 0)
            if reader.remaining > 0 {
                throw MessagePackError.trailingBytes(reader.remaining)
            }
            return value
        }
    }

    /// Serializes a MessagePack value directly into UTF-8 JSON bytes without Foundation `NSNumber` bridging quirks.
    static func jsonData(from value: MessagePackValue) throws -> Data {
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
            out.append(UInt8(ascii: "["))
            for (index, byte) in bytes.enumerated() {
                if index > 0 { out.append(UInt8(ascii: ",")) }
                out.append(contentsOf: String(byte).utf8)
            }
            out.append(UInt8(ascii: "]"))
        case .array(let items):
            out.append(UInt8(ascii: "["))
            for (index, item) in items.enumerated() {
                if index > 0 { out.append(UInt8(ascii: ",")) }
                try writeJSON(item, into: &out)
            }
            out.append(UInt8(ascii: "]"))
        case .map(let entries):
            out.append(UInt8(ascii: "{"))
            for (index, entry) in entries.enumerated() {
                guard case .string(let name) = entry.key else {
                    throw MessagePackError.nonStringMapKey
                }
                if index > 0 { out.append(UInt8(ascii: ",")) }
                writeJSONString(name, into: &out)
                out.append(UInt8(ascii: ":"))
                try writeJSON(entry.value, into: &out)
            }
            out.append(UInt8(ascii: "}"))
        }
    }

    private static func writeJSONString(_ text: String, into out: inout Data) {
        out.append(UInt8(ascii: "\""))
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "\""): out.append(contentsOf: "\\\"".utf8)
            case UInt8(ascii: "\\"): out.append(contentsOf: "\\\\".utf8)
            case 0x08: out.append(contentsOf: "\\b".utf8)
            case 0x0C: out.append(contentsOf: "\\f".utf8)
            case 0x0A: out.append(contentsOf: "\\n".utf8)
            case 0x0D: out.append(contentsOf: "\\r".utf8)
            case 0x09: out.append(contentsOf: "\\t".utf8)
            case 0x00...0x1F:
                let hex = "0123456789abcdef"
                let hi = hex.utf8[hex.utf8.index(hex.utf8.startIndex, offsetBy: Int(byte >> 4))]
                let lo = hex.utf8[hex.utf8.index(hex.utf8.startIndex, offsetBy: Int(byte & 0x0F))]
                out.append(contentsOf: [
                    UInt8(ascii: "\\"), UInt8(ascii: "u"), UInt8(ascii: "0"), UInt8(ascii: "0"), hi, lo,
                ])
            default:
                out.append(byte)
            }
        }
        out.append(UInt8(ascii: "\""))
    }
}

/// Zero-copy, single-pass streaming MessagePack reader over a raw byte buffer.
/// Validates bounds, UTF-8, nesting depth, and wire types without building an intermediate AST.
struct MessagePackReader {
    let buffer: UnsafeRawBufferPointer
    var offset = 0

    var remaining: Int { buffer.count - offset }

    init(_ buffer: UnsafeRawBufferPointer) {
        self.buffer = buffer
    }

    @inline(__always)
    static func isSupportedMarker(_ marker: UInt8) -> Bool {
        switch marker {
        case 0xC1, 0xC7...0xC9, 0xD4...0xD8:
            return false
        default:
            return true
        }
    }

    @inline(__always)
    static func isStringMarker(_ marker: UInt8) -> Bool {
        switch marker {
        case 0xA0...0xBF, 0xD9, 0xDA, 0xDB:
            return true
        default:
            return false
        }
    }

    @inline(__always)
    static func isMapMarker(_ marker: UInt8) -> Bool {
        switch marker {
        case 0x80...0x8F, 0xDE, 0xDF:
            return true
        default:
            return false
        }
    }

    @inline(__always)
    static func equalsASCII(_ slice: UnsafeRawBufferPointer, _ literal: StaticString) -> Bool {
        guard slice.count == literal.utf8CodeUnitCount else { return false }
        if slice.isEmpty { return true }
        guard let base = slice.baseAddress else { return false }
        return memcmp(base, literal.utf8Start, slice.count) == 0
    }

    static func isValidUTF8(_ slice: UnsafeRawBufferPointer) -> Bool {
        let count = slice.count
        var index = 0
        while index + 8 <= count {
            let word = slice.loadUnaligned(fromByteOffset: index, as: UInt64.self)
            if (word & 0x8080_8080_8080_8080) != 0 {
                return isValidUTF8Slow(slice, from: index)
            }
            index += 8
        }
        while index < count {
            if slice[index] >= 0x80 {
                return isValidUTF8Slow(slice, from: index)
            }
            index += 1
        }
        return true
    }

    private static func isValidUTF8Slow(_ slice: UnsafeRawBufferPointer, from start: Int) -> Bool {
        var decoder = UTF8()
        var iterator = slice[start...].makeIterator()
        while true {
            switch decoder.decode(&iterator) {
            case .scalarValue:
                continue
            case .emptyInput:
                return true
            case .error:
                return false
            }
        }
    }

    @inline(__always)
    func peekByte() throws -> UInt8 {
        guard offset < buffer.count else { throw MessagePackError.unexpectedEOF }
        return buffer[offset]
    }

    @inline(__always)
    mutating func readByte() throws -> UInt8 {
        guard offset < buffer.count else { throw MessagePackError.unexpectedEOF }
        let byte = buffer[offset]
        offset += 1
        return byte
    }

    @inline(__always)
    mutating func consumeNilIfPresent() throws -> Bool {
        guard try peekByte() == 0xC0 else { return false }
        offset += 1
        return true
    }

    @inline(__always)
    mutating func readSlice(_ count: Int) throws -> UnsafeRawBufferPointer {
        guard count >= 0, count <= remaining else { throw MessagePackError.unexpectedEOF }
        let start = offset
        offset += count
        return UnsafeRawBufferPointer(rebasing: buffer[start..<offset])
    }

    @inline(__always)
    mutating func readUInt16BE() throws -> UInt16 {
        guard remaining >= 2 else { throw MessagePackError.unexpectedEOF }
        let raw = buffer.loadUnaligned(fromByteOffset: offset, as: UInt16.self)
        offset += 2
        return UInt16(bigEndian: raw)
    }

    @inline(__always)
    mutating func readUInt32BE() throws -> UInt32 {
        guard remaining >= 4 else { throw MessagePackError.unexpectedEOF }
        let raw = buffer.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
        offset += 4
        return UInt32(bigEndian: raw)
    }

    @inline(__always)
    mutating func readUInt64BE() throws -> UInt64 {
        guard remaining >= 8 else { throw MessagePackError.unexpectedEOF }
        let raw = buffer.loadUnaligned(fromByteOffset: offset, as: UInt64.self)
        offset += 8
        return UInt64(bigEndian: raw)
    }

    @inline(__always)
    mutating func readBool() throws -> Bool {
        let marker = try readByte()
        switch marker {
        case 0xC2:
            return false
        case 0xC3:
            return true
        default:
            if !Self.isSupportedMarker(marker) {
                throw MessagePackError.unsupportedFormat(marker)
            }
            throw MessagePackDecodeError.typeMismatch(expected: .bool, marker: marker)
        }
    }

    @inline(__always)
    mutating func readInteger<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
        let marker = try readByte()
        let converted: T?
        switch marker {
        case 0x00...0x7F:
            converted = T(exactly: marker)
        case 0xCC:
            converted = T(exactly: try readByte())
        case 0xCD:
            converted = T(exactly: try readUInt16BE())
        case 0xCE:
            converted = T(exactly: try readUInt32BE())
        case 0xCF:
            converted = T(exactly: try readUInt64BE())
        case 0xD0:
            converted = T(exactly: Int8(bitPattern: try readByte()))
        case 0xD1:
            converted = T(exactly: Int16(bitPattern: try readUInt16BE()))
        case 0xD2:
            converted = T(exactly: Int32(bitPattern: try readUInt32BE()))
        case 0xD3:
            converted = T(exactly: Int64(bitPattern: try readUInt64BE()))
        case 0xE0...0xFF:
            converted = T(exactly: Int8(bitPattern: marker))
        default:
            if !Self.isSupportedMarker(marker) {
                throw MessagePackError.unsupportedFormat(marker)
            }
            throw MessagePackDecodeError.typeMismatch(expected: .integer, marker: marker)
        }
        guard let value = converted else {
            throw MessagePackDecodeError.integerOutOfRange
        }
        return value
    }

    /// Reads the raw UTF-8 byte slice of a MessagePack string without allocating a `String`.
    /// Callers that do not match the slice against a known ASCII key MUST validate it with `Self.isValidUTF8`.
    @inline(__always)
    mutating func readStringSlice() throws -> UnsafeRawBufferPointer {
        let marker = try readByte()
        let length: Int
        switch marker {
        case 0xA0...0xBF:
            length = Int(marker & 0x1F)
        case 0xD9:
            length = Int(try readByte())
        case 0xDA:
            length = Int(try readUInt16BE())
        case 0xDB:
            length = Int(try readUInt32BE())
        default:
            if !Self.isSupportedMarker(marker) {
                throw MessagePackError.unsupportedFormat(marker)
            }
            throw MessagePackDecodeError.typeMismatch(expected: .string, marker: marker)
        }
        return try readSlice(length)
    }

    /// Reads a map key as a raw byte slice, throwing `MessagePackError.nonStringMapKey` if the key is valid
    /// MessagePack of a non-string type (while surfacing framing errors like `unsupportedFormat` or `unexpectedEOF`).
    @inline(__always)
    mutating func readMapKeySlice(depth: Int) throws -> UnsafeRawBufferPointer {
        guard depth < MessagePack.maxDepth else { throw MessagePackError.nestingTooDeep }
        let marker = try peekByte()
        if Self.isStringMarker(marker) {
            return try readStringSlice()
        }
        try skipValue(depth: depth, requireJSONCompatible: false)
        throw MessagePackError.nonStringMapKey
    }

    /// Reads a map key as a raw byte slice when it is a string, or skips it and returns `nil` when it is another
    /// valid MessagePack type (matching `MessagePackValue.subscript(key:)` on outer envelopes).
    @inline(__always)
    mutating func readOptionalStringKeySlice(depth: Int) throws -> UnsafeRawBufferPointer? {
        guard depth < MessagePack.maxDepth else { throw MessagePackError.nestingTooDeep }
        let marker = try peekByte()
        if Self.isStringMarker(marker) {
            return try readStringSlice()
        }
        try skipValue(depth: depth, requireJSONCompatible: false)
        return nil
    }

    @inline(__always)
    mutating func readString() throws -> String {
        let slice = try readStringSlice()
        if slice.isEmpty { return "" }
        guard Self.isValidUTF8(slice) else {
            throw MessagePackError.invalidUTF8
        }
        return String(decoding: slice, as: UTF8.self)
    }

    @inline(__always)
    mutating func readMapCount(depth: Int) throws -> Int {
        guard depth < MessagePack.maxDepth else { throw MessagePackError.nestingTooDeep }
        let marker = try readByte()
        let count: Int
        switch marker {
        case 0x80...0x8F:
            count = Int(marker & 0x0F)
        case 0xDE:
            count = Int(try readUInt16BE())
        case 0xDF:
            count = Int(try readUInt32BE())
        default:
            if !Self.isSupportedMarker(marker) {
                throw MessagePackError.unsupportedFormat(marker)
            }
            throw MessagePackDecodeError.typeMismatch(expected: .map, marker: marker)
        }
        guard count >= 0, count <= remaining / 2 else { throw MessagePackError.unexpectedEOF }
        return count
    }

    @inline(__always)
    mutating func readArrayCount(depth: Int) throws -> Int {
        guard depth < MessagePack.maxDepth else { throw MessagePackError.nestingTooDeep }
        let marker = try readByte()
        let count: Int
        switch marker {
        case 0x90...0x9F:
            count = Int(marker & 0x0F)
        case 0xDC:
            count = Int(try readUInt16BE())
        case 0xDD:
            count = Int(try readUInt32BE())
        default:
            if !Self.isSupportedMarker(marker) {
                throw MessagePackError.unsupportedFormat(marker)
            }
            throw MessagePackDecodeError.typeMismatch(expected: .array, marker: marker)
        }
        guard count >= 0, count <= remaining else { throw MessagePackError.unexpectedEOF }
        return count
    }

    /// Skips a single MessagePack value in-place while validating framing, UTF-8, nesting depth, and (optionally)
    /// JSON compatibility (string map keys and finite floats).
    mutating func skipValue(depth: Int, requireJSONCompatible: Bool) throws {
        guard depth < MessagePack.maxDepth else { throw MessagePackError.nestingTooDeep }
        let marker = try readByte()
        switch marker {
        case 0x00...0x7F, 0xC0, 0xC2, 0xC3, 0xE0...0xFF:
            return
        case 0x80...0x8F:
            try skipMapBody(count: Int(marker & 0x0F), depth: depth + 1, requireJSONCompatible: requireJSONCompatible)
        case 0x90...0x9F:
            try skipArrayBody(count: Int(marker & 0x0F), depth: depth + 1, requireJSONCompatible: requireJSONCompatible)
        case 0xA0...0xBF:
            let slice = try readSlice(Int(marker & 0x1F))
            guard Self.isValidUTF8(slice) else { throw MessagePackError.invalidUTF8 }
        case 0xC4:
            _ = try readSlice(Int(try readByte()))
        case 0xC5:
            _ = try readSlice(Int(try readUInt16BE()))
        case 0xC6:
            _ = try readSlice(Int(try readUInt32BE()))
        case 0xCA:
            let bits = try readUInt32BE()
            if requireJSONCompatible, (bits & 0x7F80_0000) == 0x7F80_0000 {
                throw MessagePackError.nonFiniteFloat
            }
        case 0xCB:
            let bits = try readUInt64BE()
            if requireJSONCompatible, (bits & 0x7FF0_0000_0000_0000) == 0x7FF0_0000_0000_0000 {
                throw MessagePackError.nonFiniteFloat
            }
        case 0xCC, 0xD0:
            _ = try readByte()
        case 0xCD, 0xD1:
            _ = try readUInt16BE()
        case 0xCE, 0xD2:
            _ = try readUInt32BE()
        case 0xCF, 0xD3:
            _ = try readUInt64BE()
        case 0xD9:
            let slice = try readSlice(Int(try readByte()))
            guard Self.isValidUTF8(slice) else { throw MessagePackError.invalidUTF8 }
        case 0xDA:
            let slice = try readSlice(Int(try readUInt16BE()))
            guard Self.isValidUTF8(slice) else { throw MessagePackError.invalidUTF8 }
        case 0xDB:
            let slice = try readSlice(Int(try readUInt32BE()))
            guard Self.isValidUTF8(slice) else { throw MessagePackError.invalidUTF8 }
        case 0xDC:
            try skipArrayBody(
                count: Int(try readUInt16BE()), depth: depth + 1, requireJSONCompatible: requireJSONCompatible)
        case 0xDD:
            try skipArrayBody(
                count: Int(try readUInt32BE()), depth: depth + 1, requireJSONCompatible: requireJSONCompatible)
        case 0xDE:
            try skipMapBody(
                count: Int(try readUInt16BE()), depth: depth + 1, requireJSONCompatible: requireJSONCompatible)
        case 0xDF:
            try skipMapBody(
                count: Int(try readUInt32BE()), depth: depth + 1, requireJSONCompatible: requireJSONCompatible)
        default:
            throw MessagePackError.unsupportedFormat(marker)
        }
    }

    private mutating func skipArrayBody(count: Int, depth: Int, requireJSONCompatible: Bool) throws {
        guard count >= 0, count <= remaining else { throw MessagePackError.unexpectedEOF }
        for _ in 0..<count {
            try skipValue(depth: depth, requireJSONCompatible: requireJSONCompatible)
        }
    }

    private mutating func skipMapBody(count: Int, depth: Int, requireJSONCompatible: Bool) throws {
        guard count >= 0, count <= remaining / 2 else { throw MessagePackError.unexpectedEOF }
        for _ in 0..<count {
            if requireJSONCompatible {
                let key = try readMapKeySlice(depth: depth)
                guard Self.isValidUTF8(key) else { throw MessagePackError.invalidUTF8 }
            } else {
                try skipValue(depth: depth, requireJSONCompatible: false)
            }
            try skipValue(depth: depth, requireJSONCompatible: requireJSONCompatible)
        }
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
            return .string(try decodeStringBytes(Int(marker & 0x1F)))
        case 0xC0:
            return .nil
        case 0xC2:
            return .bool(false)
        case 0xC3:
            return .bool(true)
        case 0xC4:
            return .binary(Data(try readSlice(Int(try readByte()))))
        case 0xC5:
            return .binary(Data(try readSlice(Int(try readUInt16BE()))))
        case 0xC6:
            return .binary(Data(try readSlice(Int(try readUInt32BE()))))
        case 0xCA:
            let bits = try readUInt32BE()
            return .double(Double(Float(bitPattern: bits)))
        case 0xCB:
            let bits = try readUInt64BE()
            return .double(Double(bitPattern: bits))
        case 0xCC:
            return .uint(UInt64(try readByte()))
        case 0xCD:
            return .uint(UInt64(try readUInt16BE()))
        case 0xCE:
            return .uint(UInt64(try readUInt32BE()))
        case 0xCF:
            return .uint(try readUInt64BE())
        case 0xD0:
            return .int(Int64(Int8(bitPattern: try readByte())))
        case 0xD1:
            return .int(Int64(Int16(bitPattern: try readUInt16BE())))
        case 0xD2:
            return .int(Int64(Int32(bitPattern: try readUInt32BE())))
        case 0xD3:
            return .int(Int64(bitPattern: try readUInt64BE()))
        case 0xD9:
            return .string(try decodeStringBytes(Int(try readByte())))
        case 0xDA:
            return .string(try decodeStringBytes(Int(try readUInt16BE())))
        case 0xDB:
            return .string(try decodeStringBytes(Int(try readUInt32BE())))
        case 0xDC:
            return try decodeArray(count: Int(try readUInt16BE()), depth: depth + 1)
        case 0xDD:
            return try decodeArray(count: Int(try readUInt32BE()), depth: depth + 1)
        case 0xDE:
            return try decodeMap(count: Int(try readUInt16BE()), depth: depth + 1)
        case 0xDF:
            return try decodeMap(count: Int(try readUInt32BE()), depth: depth + 1)
        case 0xE0...0xFF:
            return .int(Int64(Int8(bitPattern: marker)))
        default:
            throw MessagePackError.unsupportedFormat(marker)
        }
    }

    private mutating func decodeStringBytes(_ count: Int) throws -> String {
        let slice = try readSlice(count)
        if slice.isEmpty { return "" }
        guard Self.isValidUTF8(slice) else {
            throw MessagePackError.invalidUTF8
        }
        return String(decoding: slice, as: UTF8.self)
    }

    private mutating func decodeArray(count: Int, depth: Int) throws -> MessagePackValue {
        guard count >= 0, count <= remaining else { throw MessagePackError.unexpectedEOF }
        var items: [MessagePackValue] = []
        items.reserveCapacity(min(count, 1_024))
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
