import Foundation

/// A parsed TOML value. Date and time values keep their source text, because Miri never interprets them.
enum TOMLValue: Equatable, Sendable {
    case string(String)
    case integer(Int64)
    case float(Double)
    case boolean(Bool)
    case dateTime(String)
    case array([TOMLValue])
    case table([String: TOMLValue])

    subscript(key: String) -> TOMLValue? {
        if case .table(let entries) = self { entries[key] } else { nil }
    }

    /// Encodes the value as TOML source text. Tables encode as inline tables.
    var encoded: String {
        switch self {
        case .string(let value): TOMLValue.quote(value)
        case .integer(let value): String(value)
        case .float(let value):
            if value.isNaN {
                "nan"
            } else if value.isInfinite {
                value < 0 ? "-inf" : "inf"
            } else if value == value.rounded(), abs(value) < 1e15 {
                String(format: "%.1f", value)  // Not interface text
            } else {
                "\(value)"
            }
        case .boolean(let value): value ? "true" : "false"
        case .dateTime(let value): value
        case .array(let values): "[" + values.map(\.encoded).joined(separator: ", ") + "]"
        case .table(let entries):
            entries.isEmpty
                ? "{}"
                : "{ "
                    + entries.sorted { $0.key < $1.key }.map { "\(TOMLValue.encodeKey($0.key)) = \($0.value.encoded)" }
                    .joined(separator: ", ") + " }"
        }
    }

    static func quote(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\t": result += "\\t"
            case "\r": result += "\\r"
            case _ where scalar.value < 0x20 || scalar.value == 0x7F:
                result += String(format: "\\u%04X", scalar.value)  // Not interface text
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }

    static func encodeKey(_ key: String) -> String {
        let bare = !key.isEmpty && key.unicodeScalars.allSatisfy(TOMLParser.isBareKey)
        return bare ? key : quote(key)
    }

    /// Value equality that treats two NaN floats as equal when self-verifying a TOML edit.
    func matchesEdited(_ other: TOMLValue) -> Bool {
        switch (self, other) {
        case (.float(let lhs), .float(let rhs)):
            (lhs.isNaN && rhs.isNaN) || lhs == rhs
        case (.array(let lhs), .array(let rhs)):
            lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { $0.matchesEdited($1) }
        case (.table(let lhs), .table(let rhs)):
            lhs.count == rhs.count && lhs.allSatisfy { key, value in rhs[key]?.matchesEdited(value) == true }
        default:
            self == other
        }
    }
}

/// A syntax or semantic error, with the one-based line where it occurred.
public struct TOMLError: Error, Equatable, Sendable, CustomStringConvertible {
    public let line: Int
    public let message: String

    public var description: String { String(localized: "Line \(line): \(message)") }
}

/// A TOML document that remembers where each statement is, so Miri can change one value without touching the rest.
struct TOMLDocument: Sendable {
    /// One `key = value` statement and its position, as offsets into the document's Unicode scalars.
    struct Assignment: Sendable {
        let table: [String]
        let key: [String]
        let inTableArray: Bool
        let value: Range<Int>
        /// Offset just past the statement's final newline, or the end of the document.
        let lineEnd: Int
        /// Offset of the first character on the statement's first line.
        let lineStart: Int
    }

    struct Header: Sendable {
        let path: [String]
        let isArray: Bool
        let lineStart: Int
        let lineEnd: Int
    }

    let text: String
    let root: TOMLValue
    let assignments: [Assignment]
    let headers: [Header]
    /// Table paths created implicitly by a subtable header (for example `swipe` from `[swipe.gesture]`)
    /// that have no `[header]` of their own yet and may still gain one in valid TOML.
    let implicitTables: Set<[String]>

    init(_ text: String) throws(TOMLError) {
        var parser = TOMLParser(text)
        try parser.parse()
        self.text = text
        root = parser.root.value
        assignments = parser.assignments
        headers = parser.headers
        implicitTables = parser.root.implicitTablePaths()
    }

    func value(at path: [String]) -> TOMLValue? {
        path.reduce(Optional(root)) { $0?[$1] }
    }
}

/// Builds TOML documents while tracking which tables were defined by headers, dotted keys, or inline tables.
struct TOMLParser {
    final class Table {
        enum Origin { case implicit, header, dotted }
        var origin: Origin
        var entries: [String: Entry] = [:]

        init(_ origin: Origin) { self.origin = origin }

        var value: TOMLValue {
            .table(
                entries.mapValues { entry in
                    switch entry {
                    case .value(let value): value
                    case .table(let table): table.value
                    case .tableArray(let tables): .array(tables.map(\.value))
                    }
                })
        }

        func implicitTablePaths(prefix: [String] = []) -> Set<[String]> {
            var paths: Set<[String]> = []
            for (key, entry) in entries {
                if case .table(let child) = entry {
                    let path = prefix + [key]
                    if child.origin == .implicit {
                        paths.insert(path)
                    }
                    paths.formUnion(child.implicitTablePaths(prefix: path))
                }
            }
            return paths
        }
    }

    enum Entry {
        case value(TOMLValue)
        case table(Table)
        case tableArray([Table])
    }

    private let scalars: [Unicode.Scalar]
    private var index = 0
    private var line = 1
    let root = Table(.header)
    private var current: Table
    private var currentPath: [String] = []
    private var currentIsArray = false
    private(set) var assignments: [TOMLDocument.Assignment] = []
    private(set) var headers: [TOMLDocument.Header] = []

    init(_ text: String) {
        scalars = Array(text.unicodeScalars)
        current = root
    }

    static func isBareKey(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "A"..."Z", "a"..."z", "0"..."9", "_", "-": true
        default: false
        }
    }

    private var peek: Unicode.Scalar? { index < scalars.count ? scalars[index] : nil }

    private func peek(_ offset: Int) -> Unicode.Scalar? {
        index + offset < scalars.count ? scalars[index + offset] : nil
    }

    private func fail(_ message: String) -> TOMLError { TOMLError(line: line, message: message) }

    private func starts(with text: String) -> Bool {
        var offset = 0
        for scalar in text.unicodeScalars {
            guard peek(offset) == scalar else { return false }
            offset += 1
        }
        return true
    }

    private mutating func advance() {
        if scalars[index] == "\n" { line += 1 }
        index += 1
    }

    private mutating func skipSpaces() {
        while let scalar = peek, scalar == " " || scalar == "\t" { index += 1 }
    }

    private mutating func skipComment() throws(TOMLError) {
        guard peek == "#" else { return }
        while let scalar = peek, scalar != "\n" {
            if scalar == "\r", peek(1) == "\n" { break }
            try checkAllowed(scalar, inComment: true)
            index += 1
        }
    }

    private func checkAllowed(_ scalar: Unicode.Scalar, inComment: Bool) throws(TOMLError) {
        let control = scalar.value < 0x20 && scalar != "\t"
        if control || scalar.value == 0x7F {
            throw fail(
                inComment
                    ? String(localized: "Control characters are not allowed in comments.")
                    : String(localized: "Unexpected control character."))
        }
    }

    /// Consumes the end of a line: optional spaces and a comment, then a newline or the end of the document.
    private mutating func expectLineEnd() throws(TOMLError) {
        skipSpaces()
        try skipComment()
        switch peek {
        case nil: return
        case "\n": advance()
        case "\r" where peek(1) == "\n":
            index += 1
            advance()
        default: throw fail(String(localized: "Expected a newline after the value."))
        }
    }

    /// Skips spaces, newlines, and comments inside arrays and inline tables.
    private mutating func skipFiller() throws(TOMLError) {
        while true {
            skipSpaces()
            try skipComment()
            if peek == "\n" {
                advance()
            } else if peek == "\r", peek(1) == "\n" {
                index += 1
                advance()
            } else {
                return
            }
        }
    }

    mutating func parse() throws(TOMLError) {
        if peek == "\u{FEFF}" { index += 1 }
        while true {
            let lineStart = index
            skipSpaces()
            guard let scalar = peek else { return }
            switch scalar {
            case "#", "\n", "\r": try expectLineEnd()
            case "[": try parseHeader(lineStart: lineStart)
            default: try parseAssignment(lineStart: lineStart)
            }
        }
    }

    // MARK: Statements

    private mutating func parseHeader(lineStart: Int) throws(TOMLError) {
        index += 1
        let isArray = peek == "["
        if isArray { index += 1 }
        skipSpaces()
        let path = try parseKey()
        skipSpaces()
        guard peek == "]" else { throw fail(String(localized: "Expected ] to close the table header.")) }
        index += 1
        if isArray {
            guard peek == "]" else { throw fail(String(localized: "Expected ]] to close the array of tables header.")) }
            index += 1
        }
        let headerLine = line
        try expectLineEnd()
        do {
            current = try isArray ? appendTableArray(path) : defineTable(path)
        } catch {
            throw TOMLError(line: headerLine, message: error.message)
        }
        currentPath = path
        currentIsArray = isArray || path.indices.dropLast().contains { prefixIsTableArray(Array(path[...$0])) }
        headers.append(.init(path: path, isArray: isArray, lineStart: lineStart, lineEnd: index))
    }

    private func prefixIsTableArray(_ path: [String]) -> Bool {
        var table = root
        for (offset, key) in path.enumerated() {
            switch table.entries[key] {
            case .tableArray(let tables):
                if offset == path.count - 1 { return true }
                table = tables[tables.count - 1]
            case .table(let next): table = next
            default: return false
            }
        }
        return false
    }

    private func descend(_ path: ArraySlice<String>) throws(TOMLError) -> Table {
        var table = root
        for key in path {
            switch table.entries[key] {
            case nil:
                let next = Table(.implicit)
                table.entries[key] = .table(next)
                table = next
            case .table(let next):
                table = next
            case .tableArray(let tables): table = tables[tables.count - 1]
            case .value: throw fail(String(localized: "The key \(key) is already defined as a value."))
            }
        }
        return table
    }

    private func defineTable(_ path: [String]) throws(TOMLError) -> Table {
        let parent = try descend(path.dropLast())
        let name = path[path.count - 1]
        switch parent.entries[name] {
        case nil:
            let table = Table(.header)
            parent.entries[name] = .table(table)
            return table
        case .table(let table) where table.origin == .implicit:
            table.origin = .header
            return table
        case .table: throw fail(String(localized: "The table \(path.joined(separator: ".")) is defined twice."))
        case .tableArray, .value:
            throw fail(String(localized: "The key \(path.joined(separator: ".")) is already defined."))
        }
    }

    private func appendTableArray(_ path: [String]) throws(TOMLError) -> Table {
        let parent = try descend(path.dropLast())
        let name = path[path.count - 1]
        let table = Table(.header)
        switch parent.entries[name] {
        case nil: parent.entries[name] = .tableArray([table])
        case .tableArray(let tables): parent.entries[name] = .tableArray(tables + [table])
        default: throw fail(String(localized: "The key \(path.joined(separator: ".")) is already defined."))
        }
        return table
    }

    private mutating func parseAssignment(lineStart: Int) throws(TOMLError) {
        let statementLine = line
        let (key, value, range) = try parseKeyValue()
        do {
            try assign(value, to: key, in: current)
        } catch {
            throw TOMLError(line: statementLine, message: error.message)
        }
        try expectLineEnd()
        assignments.append(
            .init(
                table: currentPath, key: key, inTableArray: currentIsArray, value: range, lineEnd: index,
                lineStart: lineStart))
    }

    private mutating func parseKeyValue(allowFiller: Bool = false) throws(TOMLError) -> (
        [String], TOMLValue, Range<Int>
    ) {
        let key = try parseKey()
        if allowFiller { try skipFiller() } else { skipSpaces() }
        guard peek == "=" else {
            throw fail(String(localized: "Expected = after the key \(key.joined(separator: "."))."))
        }
        index += 1
        if allowFiller { try skipFiller() } else { skipSpaces() }
        let start = index
        let value = try parseValue()
        return (key, value, start..<index)
    }

    private func assign(_ value: TOMLValue, to key: [String], in table: Table) throws(TOMLError) {
        var target = table
        for name in key.dropLast() {
            switch target.entries[name] {
            case nil:
                let next = Table(.dotted)
                target.entries[name] = .table(next)
                target = next
            case .table(let next) where next.origin == .dotted || next.origin == .implicit:
                next.origin = .dotted
                target = next
            default:
                throw fail(
                    String(
                        localized: "Cannot add dotted key \(key.joined(separator: ".")) to an existing value or table.")
                )
            }
        }
        let name = key[key.count - 1]
        guard target.entries[name] == nil else {
            throw fail(String(localized: "The key \(key.joined(separator: ".")) is defined twice."))
        }
        target.entries[name] = .value(value)
    }

    // MARK: Keys

    private mutating func parseKey() throws(TOMLError) -> [String] {
        var parts = [try parseSimpleKey()]
        while true {
            let save = index
            skipSpaces()
            guard peek == "." else {
                index = save
                return parts
            }
            index += 1
            skipSpaces()
            parts.append(try parseSimpleKey())
        }
    }

    private mutating func parseSimpleKey() throws(TOMLError) -> String {
        switch peek {
        case "\"":
            if starts(with: "\"\"\"") { throw fail(String(localized: "Multi-line strings cannot be keys.")) }
            return try parseBasicString()
        case "'":
            if starts(with: "'''") { throw fail(String(localized: "Multi-line strings cannot be keys.")) }
            return try parseLiteralString()
        default:
            let start = index
            while let scalar = peek, TOMLParser.isBareKey(scalar) { index += 1 }
            guard index > start else { throw fail(String(localized: "Expected a key.")) }
            return String(String.UnicodeScalarView(scalars[start..<index]))
        }
    }

    // MARK: Values

    private mutating func parseValue() throws(TOMLError) -> TOMLValue {
        guard let scalar = peek else { throw fail(String(localized: "Expected a value.")) }
        switch scalar {
        case "\"":
            return .string(starts(with: "\"\"\"") ? try parseMultilineBasicString() : try parseBasicString())
        case "'":
            return .string(starts(with: "'''") ? try parseMultilineLiteralString() : try parseLiteralString())
        case "[": return try parseArray()
        case "{": return try parseInlineTable()
        default:
            if starts(with: "true") && !continuesToken(after: 4) {
                index += 4
                return .boolean(true)
            }
            if starts(with: "false") && !continuesToken(after: 5) {
                index += 5
                return .boolean(false)
            }
            return try parseNumberOrDate()
        }
    }

    private func continuesToken(after length: Int) -> Bool {
        guard let next = peek(length) else { return false }
        return TOMLParser.isBareKey(next) || next == "." || next == ":" || next == "+"
    }

    private mutating func parseArray() throws(TOMLError) -> TOMLValue {
        index += 1
        var values: [TOMLValue] = []
        while true {
            try skipFiller()
            if peek == "]" {
                index += 1
                return .array(values)
            }
            values.append(try parseValue())
            try skipFiller()
            switch peek {
            case ",": index += 1
            case "]":
                index += 1
                return .array(values)
            default: throw fail(String(localized: "Expected , or ] in the array."))
            }
        }
    }

    private mutating func parseInlineTable() throws(TOMLError) -> TOMLValue {
        index += 1
        let table = Table(.header)
        while true {
            try skipFiller()
            if peek == "}" {
                index += 1
                return table.value
            }
            let (key, value, _) = try parseKeyValue(allowFiller: true)
            try assign(value, to: key, in: table)
            try skipFiller()
            switch peek {
            case ",": index += 1
            case "}":
                index += 1
                return table.value
            default: throw fail(String(localized: "Expected , or } in the inline table."))
            }
        }
    }

    private mutating func parseBasicString() throws(TOMLError) -> String {
        index += 1
        var result = String.UnicodeScalarView()
        while true {
            guard let scalar = peek, scalar != "\n" else { throw fail(String(localized: "Unterminated string.")) }
            index += 1
            switch scalar {
            case "\"": return String(result)
            case "\\": result.append(try parseEscape())
            default:
                try checkAllowed(scalar, inComment: false)
                result.append(scalar)
            }
        }
    }

    private mutating func parseMultilineBasicString() throws(TOMLError) -> String {
        index += 3
        skipLeadingNewline()
        var result = String.UnicodeScalarView()
        while true {
            guard let scalar = peek else { throw fail(String(localized: "Unterminated multi-line string.")) }
            if starts(with: "\"\"\"") {
                index += 3
                // Up to two quotes may directly precede the closing delimiter.
                for _ in 0..<2 where peek == "\"" {
                    result.append("\"")
                    index += 1
                }
                return String(result)
            }
            if scalar == "\\" {
                index += 1
                if skipLineEndingBackslash() { continue }
                result.append(try parseEscape())
                continue
            }
            if scalar != "\n" && !(scalar == "\r" && peek(1) == "\n") { try checkAllowed(scalar, inComment: false) }
            result.append(scalar)
            advance()
        }
    }

    private mutating func skipLineEndingBackslash() -> Bool {
        var offset = 0
        while let scalar = peek(offset), scalar == " " || scalar == "\t" { offset += 1 }
        guard peek(offset) == "\n" || (peek(offset) == "\r" && peek(offset + 1) == "\n") else { return false }
        while let scalar = peek {
            if scalar == " " || scalar == "\t" || scalar == "\n" {
                advance()
            } else if scalar == "\r", peek(1) == "\n" {
                index += 1
                advance()
            } else {
                break
            }
        }
        return true
    }

    private mutating func skipLeadingNewline() {
        if peek == "\n" {
            advance()
        } else if peek == "\r", peek(1) == "\n" {
            index += 1
            advance()
        }
    }

    private mutating func parseEscape() throws(TOMLError) -> Unicode.Scalar {
        guard let scalar = peek else { throw fail(String(localized: "Unterminated escape sequence.")) }
        index += 1
        switch scalar {
        case "b": return "\u{08}"
        case "t": return "\t"
        case "n": return "\n"
        case "f": return "\u{0C}"
        case "r": return "\r"
        case "e": return "\u{1B}"
        case "\"": return "\""
        case "\\": return "\\"
        case "x", "u", "U":
            let length =
                switch scalar {
                case "x": 2
                case "u": 4
                default: 8
                }
            guard index + length <= scalars.count else { throw fail(String(localized: "Incomplete Unicode escape.")) }
            let digits = scalars[index..<index + length]
            index += length
            guard digits.allSatisfy(TOMLParser.isHexDigit),
                let code = UInt32(String(String.UnicodeScalarView(digits)), radix: 16),
                let result = Unicode.Scalar(code)
            else {
                let text = String(String.UnicodeScalarView(digits))
                throw fail(String(localized: "Invalid Unicode escape \\\(String(scalar))\(text)."))
            }
            return result
        default: throw fail(String(localized: "Invalid escape sequence \\\(String(scalar))."))
        }
    }

    private mutating func parseLiteralString() throws(TOMLError) -> String {
        index += 1
        let start = index
        while true {
            guard let scalar = peek, scalar != "\n" else { throw fail(String(localized: "Unterminated string.")) }
            if scalar == "'" { break }
            try checkAllowed(scalar, inComment: false)
            index += 1
        }
        let result = String(String.UnicodeScalarView(scalars[start..<index]))
        index += 1
        return result
    }

    private mutating func parseMultilineLiteralString() throws(TOMLError) -> String {
        index += 3
        skipLeadingNewline()
        var result = String.UnicodeScalarView()
        while true {
            guard let scalar = peek else { throw fail(String(localized: "Unterminated multi-line string.")) }
            if starts(with: "'''") {
                index += 3
                for _ in 0..<2 where peek == "'" {
                    result.append("'")
                    index += 1
                }
                return String(result)
            }
            if scalar != "\n" && !(scalar == "\r" && peek(1) == "\n") { try checkAllowed(scalar, inComment: false) }
            result.append(scalar)
            advance()
        }
    }

    private mutating func parseNumberOrDate() throws(TOMLError) -> TOMLValue {
        let start = index
        while let scalar = peek, TOMLParser.isBareKey(scalar) || "+.:".unicodeScalars.contains(scalar) {
            index += 1
        }
        // A space may separate the date and time of a date-time value.
        if peek == " ", let next = peek(1), ("0"..."9").contains(next), isDate(start..<index) {
            index += 1
            while let scalar = peek, TOMLParser.isBareKey(scalar) || "+.:".unicodeScalars.contains(scalar) {
                index += 1
            }
        }
        let token = String(String.UnicodeScalarView(scalars[start..<index]))
        guard !token.isEmpty else { throw fail(String(localized: "Expected a value.")) }
        if let value = TOMLParser.number(token) { return value }
        if TOMLParser.isDateTime(token) { return .dateTime(token) }
        throw fail(String(localized: "Invalid value \(token)."))
    }

    private func isDate(_ range: Range<Int>) -> Bool {
        let token = String(String.UnicodeScalarView(scalars[range]))
        return token.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) != nil
    }

    static func number(_ token: String) -> TOMLValue? {
        switch token {
        case "inf", "+inf": return .float(.infinity)
        case "-inf": return .float(-.infinity)
        case "nan", "+nan", "-nan": return .float(.nan)
        default: break
        }
        let bytes = Array(token.utf8)
        guard !bytes.isEmpty else { return nil }

        let underscore = UInt8(ascii: "_")

        if bytes.count >= 3, bytes[0] == UInt8(ascii: "0") {
            let radix: Int? =
                switch bytes[1] {
                case UInt8(ascii: "x"): 16
                case UInt8(ascii: "o"): 8
                case UInt8(ascii: "b"): 2
                default: nil
                }
            if let radix {
                guard Self.isValidDigitRun(bytes[2...], base: radix) else { return nil }
                let digits = String(decoding: bytes[2...].filter { $0 != underscore }, as: UTF8.self)
                return Int64(digits, radix: radix).map(TOMLValue.integer)
            }
        }

        // Decimal integer or float: [+-]?(?:0|[1-9](?:_?\d)*)(?:\.\d(?:_?\d)*)?(?:[eE][+-]?\d(?:_?\d)*)?
        var i = 0
        if bytes[i] == UInt8(ascii: "+") || bytes[i] == UInt8(ascii: "-") { i += 1 }
        guard i < bytes.count else { return nil }

        if bytes[i] == UInt8(ascii: "0") {
            i += 1
        } else if bytes[i] >= UInt8(ascii: "1") && bytes[i] <= UInt8(ascii: "9") {
            i += 1
            guard Self.consumeDecimalDigits(in: bytes, from: &i, requireLeadingDigit: false) else { return nil }
        } else {
            return nil
        }

        if i == bytes.count {
            let clean =
                bytes.contains(underscore) ? String(decoding: bytes.filter { $0 != underscore }, as: UTF8.self) : token
            return Int64(clean).map(TOMLValue.integer)
        }

        var isFloat = false
        if bytes[i] == UInt8(ascii: ".") {
            isFloat = true
            i += 1
            guard Self.consumeDecimalDigits(in: bytes, from: &i) else { return nil }
        }
        if i < bytes.count && (bytes[i] == UInt8(ascii: "e") || bytes[i] == UInt8(ascii: "E")) {
            isFloat = true
            i += 1
            if i < bytes.count && (bytes[i] == UInt8(ascii: "+") || bytes[i] == UInt8(ascii: "-")) { i += 1 }
            guard Self.consumeDecimalDigits(in: bytes, from: &i) else { return nil }
        }
        guard isFloat, i == bytes.count else { return nil }
        let clean =
            bytes.contains(underscore) ? String(decoding: bytes.filter { $0 != underscore }, as: UTF8.self) : token
        return Double(clean).map(TOMLValue.float)
    }

    private static func isDecimalDigit(_ byte: UInt8) -> Bool {
        byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9")
    }

    private static func consumeDecimalDigits(
        in bytes: [UInt8], from index: inout Int, requireLeadingDigit: Bool = true
    ) -> Bool {
        if requireLeadingDigit {
            guard index < bytes.count, isDecimalDigit(bytes[index]) else { return false }
            index += 1
        }
        while index < bytes.count {
            if isDecimalDigit(bytes[index]) {
                index += 1
            } else if bytes[index] == UInt8(ascii: "_") {
                guard index + 1 < bytes.count, isDecimalDigit(bytes[index + 1]) else { return false }
                index += 2
            } else {
                break
            }
        }
        return true
    }

    private static func isValidDigitRun(_ slice: ArraySlice<UInt8>, base: Int) -> Bool {
        func isDigit(_ b: UInt8) -> Bool {
            switch base {
            case 2: b == UInt8(ascii: "0") || b == UInt8(ascii: "1")
            case 8: b >= UInt8(ascii: "0") && b <= UInt8(ascii: "7")
            default:
                isDecimalDigit(b)
                    || (b >= UInt8(ascii: "A") && b <= UInt8(ascii: "F"))
                    || (b >= UInt8(ascii: "a") && b <= UInt8(ascii: "f"))
            }
        }
        guard let first = slice.first, isDigit(first) else { return false }
        var prevUnderscore = false
        for b in slice.dropFirst() {
            if b == UInt8(ascii: "_") {
                if prevUnderscore { return false }
                prevUnderscore = true
            } else if isDigit(b) {
                prevUnderscore = false
            } else {
                return false
            }
        }
        return !prevUnderscore
    }

    private static func isHexDigit(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "0"..."9", "A"..."F", "a"..."f": true
        default: false
        }
    }

    /// Accepts RFC 3339 dates and times with TOML 1.1 field ranges, including optional seconds.
    static func isDateTime(_ token: String) -> Bool {
        let time = /(\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?/
        if let match = token.wholeMatch(of: time) { return validTime(match.1, match.2, match.3 ?? "00") }
        let pattern =
            /(\d{4})-(\d{2})-(\d{2})(?:[Tt ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?(?:[zZ]|[+-](\d{2}):(\d{2}))?)?/
        guard let match = token.wholeMatch(of: pattern), let year = Int(match.1), let month = Int(match.2),
            let day = Int(match.3), (1...12).contains(month)
        else { return false }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]
        guard (1...days).contains(day) else { return false }
        if let hour = match.4, let minute = match.5, !validTime(hour, minute, match.6 ?? "00") {
            return false
        }
        if let hour = match.7.flatMap({ Int($0) }), let minute = match.8.flatMap({ Int($0) }) {
            return hour < 24 && minute < 60
        }
        return true
    }

    private static func validTime(_ hour: Substring, _ minute: Substring, _ second: Substring) -> Bool {
        guard let hour = Int(hour), let minute = Int(minute), let second = Int(second) else { return false }
        return hour < 24 && minute < 60 && second <= 60
    }
}
