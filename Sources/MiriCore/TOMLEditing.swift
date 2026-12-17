/// Why Miri refused to change a TOML document.
enum TOMLEditError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The key exists, but in a form Miri does not rewrite, such as an inline table or a dotted key in a parent table.
    case notEditable(path: String)
    /// The edited text did not read back with the requested value. Miri keeps the original file.
    case verificationFailed(path: String)

    var description: String {
        switch self {
        case .notEditable(let path):
            String(
                localized:
                    "Miri cannot change \(path) because the file defines it in a form Miri does not rewrite. Edit it by hand."
            )
        case .verificationFailed(let path):
            String(localized: "Miri could not change \(path) safely, so the file was left unchanged.")
        }
    }
}

extension TOMLDocument {
    /// Returns a copy with one value set, keeping every other byte of the file, including comments and ordering.
    func setting(_ value: TOMLValue, table: [String], key: String) throws -> TOMLDocument {
        let path = (table + [key]).map(TOMLValue.encodeKey).joined(separator: ".")
        let result: TOMLDocument
        if let assignment = editableAssignment(table: table, key: key) {
            result = try TOMLDocument(replacing(assignment.value, with: value.encoded))
        } else if self.value(at: table + [key]) != nil {
            throw TOMLEditError.notEditable(path: path)
        } else if let offset = insertionOffset(for: table) {
            result = try TOMLDocument(inserting("\(TOMLValue.encodeKey(key)) = \(value.encoded)\n", at: offset))
        } else if table.isEmpty || (self.value(at: table) != nil && !implicitTables.contains(table)) {
            throw TOMLEditError.notEditable(path: path)
        } else {
            let header = table.map(TOMLValue.encodeKey).joined(separator: ".")
            let hasContent = text.unicodeScalars.count > contentStart
            var suffix = !hasContent || text.hasSuffix("\n") ? "" : "\n"
            if hasContent { suffix += "\n" }
            let edited = text + suffix + "[\(header)]\n\(TOMLValue.encodeKey(key)) = \(value.encoded)\n"
            // A parent defined inline, such as `swipe = { sensitivity = 0.5 }`, cannot gain a `[swipe.gesture]` header.
            do {
                result = try TOMLDocument(edited)
            } catch {
                throw TOMLEditError.notEditable(path: path)
            }
        }
        guard let actual = result.value(at: table + [key]), actual.matchesEdited(value) else {
            throw TOMLEditError.verificationFailed(path: path)
        }
        return result
    }

    /// Returns a copy without the key's statement line. A missing key leaves the document unchanged.
    func removing(table: [String], key: String) throws -> TOMLDocument {
        guard let assignment = editableAssignment(table: table, key: key) else {
            guard value(at: table + [key]) == nil else {
                throw TOMLEditError.notEditable(path: (table + [key]).map(TOMLValue.encodeKey).joined(separator: "."))
            }
            return self
        }
        var scalars = Array(text.unicodeScalars)
        scalars.removeSubrange(assignment.lineStart..<assignment.lineEnd)
        return try TOMLDocument(String(String.UnicodeScalarView(scalars)))
    }

    /// Direct subtable names under `parent` in TOML header order, followed by any inline or dotted subtables sorted by name.
    func subtableNames(in parent: [String]) -> [String] {
        guard case .table(let entries) = value(at: parent) else { return [] }
        let depth = parent.count
        var seen: Set<String> = []
        var names: [String] = []
        for header in headers
        where !header.isArray && header.path.count == depth + 1 && header.path.starts(with: parent) {
            let name = header.path[depth]
            if case .table = entries[name], seen.insert(name).inserted {
                names.append(name)
            }
        }
        for name in entries.keys.sorted() {
            if case .table = entries[name], seen.insert(name).inserted {
                names.append(name)
            }
        }
        return names
    }

    /// Returns a copy without a `[table]` section (its header and assignments). A missing table leaves the document unchanged.
    func removingTable(_ table: [String]) throws -> TOMLDocument {
        let path = table.map(TOMLValue.encodeKey).joined(separator: ".")
        guard let range = sectionScalarRange(for: table) else {
            guard value(at: table) == nil else {
                throw TOMLEditError.notEditable(path: path)
            }
            return self
        }
        var start = range.lowerBound
        var end = range.upperBound
        var scalars = Array(text.unicodeScalars)
        // Trim one separator blank line so adding and removing a section leaves no extra blank lines.
        if end < scalars.count, scalars[end] == "\n" {
            end += 1
        } else if end + 1 < scalars.count, scalars[end] == "\r", scalars[end + 1] == "\n" {
            end += 2
        } else if start >= 3, scalars[start - 3] == "\n", scalars[start - 2] == "\r", scalars[start - 1] == "\n" {
            start -= 2
        } else if start >= 2, scalars[start - 1] == "\n", scalars[start - 2] == "\n" {
            start -= 1
        }
        scalars.removeSubrange(start..<end)
        let result = try TOMLDocument(String(String.UnicodeScalarView(scalars)))
        guard result.value(at: table) == nil else { throw TOMLEditError.verificationFailed(path: path) }
        return result
    }

    /// Swaps two `[table]` sections in place, keeping comments, extra keys, and surrounding sections intact.
    func swappingTables(_ first: [String], _ second: [String]) throws -> TOMLDocument {
        guard first != second,
            let firstRange = sectionScalarRange(for: first),
            let secondRange = sectionScalarRange(for: second)
        else { return self }
        let (earlier, later) =
            firstRange.lowerBound <= secondRange.lowerBound ? (firstRange, secondRange) : (secondRange, firstRange)
        guard earlier.upperBound <= later.lowerBound else { return self }
        var scalars = Array(text.unicodeScalars)
        var earlierSlice = Array(scalars[earlier])
        var laterSlice = Array(scalars[later])
        // Ensure a section moved earlier from EOF without a trailing newline stays separated from the next header,
        // preserving CRLF line endings as a two-scalar unit so removing a trailing newline never leaves a bare `\r`.
        let earlierNewline = Self.trailingNewline(of: earlierSlice)
        let laterNewline = Self.trailingNewline(of: laterSlice)
        if !earlierNewline.isEmpty && laterNewline.isEmpty {
            laterSlice.append(contentsOf: earlierNewline)
            earlierSlice.removeLast(earlierNewline.count)
        } else if earlierNewline.isEmpty && !laterNewline.isEmpty {
            earlierSlice.append(contentsOf: laterNewline)
            laterSlice.removeLast(laterNewline.count)
        }
        scalars.replaceSubrange(later, with: earlierSlice)
        scalars.replaceSubrange(earlier, with: laterSlice)
        return try TOMLDocument(String(String.UnicodeScalarView(scalars)))
    }

    private static func trailingNewline(of scalars: [Unicode.Scalar]) -> [Unicode.Scalar] {
        guard scalars.last == "\n" else { return [] }
        if scalars.count >= 2, scalars[scalars.count - 2] == "\r" {
            return ["\r", "\n"]
        }
        return ["\n"]
    }

    func sectionScalarRange(for table: [String]) -> Range<Int>? {
        guard let header = headers.first(where: { $0.path == table && !$0.isArray }) else { return nil }
        let nextHeaderStart = headers.first { $0.lineStart > header.lineStart }?.lineStart ?? Int.max
        let sectionAssignments = assignments.filter {
            $0.table == table && !$0.inTableArray && $0.lineStart >= header.lineEnd && $0.lineEnd <= nextHeaderStart
        }
        let end = sectionAssignments.last?.lineEnd ?? header.lineEnd
        return header.lineStart..<end
    }

    private func editableAssignment(table: [String], key: String) -> Assignment? {
        assignments.first { $0.table == table && $0.key == [key] && !$0.inTableArray }
    }

    private var contentStart: Int {
        text.unicodeScalars.first == "\u{FEFF}" ? 1 : 0
    }

    /// The offset just after the last statement of a table that has its own `[header]`.
    private func insertionOffset(for table: [String]) -> Int? {
        if table.isEmpty {
            let firstHeader = headers.first?.lineEnd ?? Int.max
            let rootStatements = assignments.filter { $0.table.isEmpty && $0.lineEnd <= firstHeader }
            return rootStatements.last?.lineEnd ?? (headers.isEmpty ? text.unicodeScalars.count : contentStart)
        }
        guard let header = headers.first(where: { $0.path == table && !$0.isArray }) else { return nil }
        let statements = assignments.filter { $0.table == table && !$0.inTableArray && $0.lineEnd > header.lineEnd }
        let nextHeader = headers.first { $0.lineEnd > header.lineEnd }?.lineEnd ?? Int.max
        return statements.last { $0.lineEnd < nextHeader }?.lineEnd ?? header.lineEnd
    }

    private func replacing(_ range: Range<Int>, with replacement: String) -> String {
        var scalars = Array(text.unicodeScalars)
        scalars.replaceSubrange(range, with: replacement.unicodeScalars)
        return String(String.UnicodeScalarView(scalars))
    }

    private func inserting(_ line: String, at offset: Int) -> String {
        var scalars = Array(text.unicodeScalars)
        let needsNewline = offset > contentStart && scalars[offset - 1] != "\n"
        scalars.insert(contentsOf: ((needsNewline ? "\n" : "") + line).unicodeScalars, at: offset)
        return String(String.UnicodeScalarView(scalars))
    }
}
