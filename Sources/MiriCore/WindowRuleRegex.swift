import Foundation

extension WindowRule {
    /// Exact UTF-8 code-unit equality mirroring Rust `regex` byte matching (no Unicode canonical normalization).
    static func utf8Equals(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.elementsEqual(rhs.utf8)
    }

    /// Exact UTF-8 code-unit substring search mirroring Rust `regex` literal substring matching.
    static func utf8Contains(_ haystack: String, _ needle: String) -> Bool {
        guard !needle.isEmpty else { return true }
        return Data(haystack.utf8).range(of: Data(needle.utf8)) != nil
    }

    static func regexEscaped(_ literal: String) -> String {
        NSRegularExpression.escapedPattern(for: literal)
    }

    static func regexUnescaped(_ pattern: String) -> String {
        var result = ""
        var escaped = false
        for char in pattern {
            if escaped {
                result.append(char)
                escaped = false
            } else if char == "\\" {
                escaped = true
            } else {
                result.append(char)
            }
        }
        if escaped { result.append("\\") }
        return result
    }

    /// Matches `regex-syntax`'s `is_escapeable_character` punctuation set (excluding `\<` and `\>`
    /// word-boundary assertions) so literal escapes are recognized without altering Rust semantics.
    static func isSafeRustLiteralPunctuationEscape(_ scalar: Unicode.Scalar) -> Bool {
        if scalar == "<" || scalar == ">" {
            return false
        }
        let v = scalar.value
        return (0x21...0x2F).contains(v)
            || (0x3A...0x40).contains(v)
            || (0x5B...0x60).contains(v)
            || (0x7B...0x7E).contains(v)
    }

    static func literalFromRegex(_ pattern: String) -> String? {
        let metacharacters: Set<Unicode.Scalar> = [
            "^", "$", ".", "*", "+", "?", "(", ")", "[", "]", "{", "}", "|",
        ]
        var result = String.UnicodeScalarView()
        let scalars = pattern.unicodeScalars
        var index = scalars.startIndex
        while index < scalars.endIndex {
            let scalar = scalars[index]
            if scalar == "\\" {
                let next = scalars.index(after: index)
                guard next < scalars.endIndex else { return nil }
                let escaped = scalars[next]
                guard isSafeRustLiteralPunctuationEscape(escaped) else { return nil }
                result.append(escaped)
                index = scalars.index(after: next)
            } else if metacharacters.contains(scalar) {
                return nil
            } else {
                result.append(scalar)
                index = scalars.index(after: index)
            }
        }
        return String(result)
    }
}

extension WindowRule.RawMatch {
    /// Translates the safe ASCII subset of Rust `regex` syntax into an equivalent ICU pattern, or returns `nil`
    /// when a construct can diverge between Rust `regex` and Foundation's ICU engine.
    static func safeSimpleICUPattern(fromRustRegex pattern: String, title: String) -> String? {
        let scalars = Array(pattern.unicodeScalars)
        guard !scalars.isEmpty, scalars.allSatisfy({ (0x20...0x7E).contains($0.value) }) else {
            return nil
        }
        var result = String.UnicodeScalarView()
        var index = 0
        var parenDepth = 0
        var canQuantify = false
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar == "\\" {
                guard index + 1 < scalars.count else { return nil }
                let escaped = scalars[index + 1]
                guard WindowRule.isSafeRustLiteralPunctuationEscape(escaped) else { return nil }
                appendICULiteral(escaped, inClass: false, to: &result)
                index += 2
                canQuantify = true
                continue
            }
            if scalar == "[" {
                guard let classEnd = parseSimpleASCIIClass(scalars: scalars, start: index, into: &result) else {
                    return nil
                }
                index = classEnd + 1
                canQuantify = true
                continue
            }
            if scalar == "]" || scalar == "}" {
                return nil
            }
            if scalar == "(" {
                if index + 1 < scalars.count && scalars[index + 1] == "?" {
                    return nil
                }
                parenDepth += 1
                result.append(scalar)
                index += 1
                canQuantify = false
                continue
            }
            if scalar == ")" {
                guard parenDepth > 0 else { return nil }
                parenDepth -= 1
                result.append(scalar)
                index += 1
                canQuantify = true
                continue
            }
            if scalar == "*" || scalar == "+" || scalar == "?" {
                guard canQuantify else { return nil }
                result.append(scalar)
                index += 1
                if index < scalars.count && scalars[index] == "?" {
                    result.append("?")
                    index += 1
                }
                canQuantify = false
                continue
            }
            if scalar == "{" {
                guard canQuantify,
                    let repeatEnd = parseExactRepetition(scalars: scalars, start: index, into: &result)
                else {
                    return nil
                }
                index = repeatEnd + 1
                if index < scalars.count && scalars[index] == "?" {
                    result.append("?")
                    index += 1
                }
                canQuantify = false
                continue
            }
            if scalar == "^" {
                result.append("\\")
                result.append("A")
                index += 1
                canQuantify = false
                continue
            }
            if scalar == "$" {
                result.append("\\")
                result.append("z")
                index += 1
                canQuantify = false
                continue
            }
            if scalar == "|" {
                result.append(scalar)
                index += 1
                canQuantify = false
                continue
            }
            if scalar == "." {
                guard title.unicodeScalars.allSatisfy({ $0.value <= 0xFFFF }) else { return nil }
                result.append(scalar)
                index += 1
                canQuantify = true
                continue
            }
            result.append(scalar)
            index += 1
            canQuantify = true
        }
        guard parenDepth == 0 else { return nil }
        return String(result)
    }

    private static func parseSimpleASCIIClass(
        scalars: [Unicode.Scalar],
        start: Int,
        into result: inout String.UnicodeScalarView
    ) -> Int? {
        var index = start + 1
        guard index < scalars.count else { return nil }
        // Reject negated classes (`[^...]`) and empty/immediate `]` classes (`[]...]`).
        if scalars[index] == "^" || scalars[index] == "]" {
            return nil
        }
        result.append("[")
        var prevScalar: Unicode.Scalar?
        var justFinishedRange = false
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar == "]" {
                result.append("]")
                return index
            }
            if scalar == "[" {
                return nil
            }
            if (scalar == "&" || scalar == "~") && index + 1 < scalars.count && scalars[index + 1] == scalar {
                return nil
            }
            if scalar == "-" {
                if index + 1 < scalars.count && scalars[index + 1] == "-" {
                    return nil
                }
                let atStart = index == start + 1
                let atEnd = index + 1 < scalars.count && scalars[index + 1] == "]"
                if atStart || atEnd {
                    if justFinishedRange { return nil }
                    appendICULiteral("-", inClass: true, to: &result)
                    prevScalar = nil
                    justFinishedRange = false
                    index += 1
                    continue
                }
                guard !justFinishedRange, let lower = prevScalar else { return nil }
                guard let (upper, nextIndex) = parseClassAtom(scalars: scalars, index: index + 1) else {
                    return nil
                }
                guard lower.value <= upper.value else { return nil }
                result.append("-")
                appendICULiteral(upper, inClass: true, to: &result)
                prevScalar = nil
                justFinishedRange = true
                index = nextIndex
                continue
            }
            guard let (atom, nextIndex) = parseClassAtom(scalars: scalars, index: index) else {
                return nil
            }
            appendICULiteral(atom, inClass: true, to: &result)
            prevScalar = atom
            justFinishedRange = false
            index = nextIndex
        }
        return nil
    }

    private static func parseClassAtom(scalars: [Unicode.Scalar], index: Int) -> (Unicode.Scalar, Int)? {
        guard index < scalars.count else { return nil }
        let scalar = scalars[index]
        if scalar == "\\" {
            guard index + 1 < scalars.count else { return nil }
            let escaped = scalars[index + 1]
            guard WindowRule.isSafeRustLiteralPunctuationEscape(escaped) else { return nil }
            return (escaped, index + 2)
        }
        if scalar == "[" || scalar == "]" || scalar == "-" {
            return nil
        }
        if (scalar == "&" || scalar == "~") && index + 1 < scalars.count && scalars[index + 1] == scalar {
            return nil
        }
        return (scalar, index + 1)
    }

    private static func parseExactRepetition(
        scalars: [Unicode.Scalar],
        start: Int,
        into result: inout String.UnicodeScalarView
    ) -> Int? {
        var index = start + 1
        var lowerDigits = ""
        var upperDigits = ""
        var sawComma = false
        while index < scalars.count {
            let s = scalars[index]
            if s == "}" {
                guard !lowerDigits.isEmpty else { return nil }
                guard let lower = Int(lowerDigits), lower <= 1000 else { return nil }
                if sawComma && !upperDigits.isEmpty {
                    guard let upper = Int(upperDigits), upper <= 1000, lower <= upper else { return nil }
                }
                for pos in start...index {
                    result.append(scalars[pos])
                }
                return index
            }
            if s == "," {
                guard !sawComma, !lowerDigits.isEmpty else { return nil }
                sawComma = true
            } else if (0x30...0x39).contains(s.value) {
                if sawComma {
                    guard upperDigits.count < 4 else { return nil }
                    upperDigits.unicodeScalars.append(s)
                } else {
                    guard lowerDigits.count < 4 else { return nil }
                    lowerDigits.unicodeScalars.append(s)
                }
            } else {
                return nil
            }
            index += 1
        }
        return nil
    }

    private static func appendICULiteral(
        _ scalar: Unicode.Scalar,
        inClass: Bool,
        to result: inout String.UnicodeScalarView
    ) {
        let icuMeta: Set<Unicode.Scalar> =
            inClass
            ? ["\\", "]", "[", "-", "^", "&", "~", ":", ".", "="]
            : ["\\", ".", "+", "*", "?", "(", ")", "|", "[", "]", "{", "}", "^", "$"]
        if icuMeta.contains(scalar) {
            result.append("\\")
        }
        result.append(scalar)
    }
}
