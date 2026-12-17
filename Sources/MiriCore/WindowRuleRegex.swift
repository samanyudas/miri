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

    /// Escapes Rust `regex` metacharacters, including `]`, so literal titles round-trip through `literalFromRegex`
    /// and match identically in Paneru's Rust `regex` engine.
    static func regexEscaped(_ literal: String) -> String {
        let metacharacters: Set<Unicode.Scalar> = [
            "\\", ".", "+", "*", "?", "(", ")", "|", "[", "]", "{", "}", "^", "$",
        ]
        var result = String.UnicodeScalarView()
        for scalar in literal.unicodeScalars {
            if metacharacters.contains(scalar) {
                result.append("\\")
            }
            result.append(scalar)
        }
        return String(result)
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
        // Standalone `]` outside `[...]` is a literal character in Rust `regex`, so legacy patterns saved before
        // `regexEscaped` escaped `]` still decode cleanly as literal titles while `[` stays a metacharacter.
        let metacharacters: Set<Unicode.Scalar> = [
            "^", "$", ".", "*", "+", "?", "(", ")", "[", "{", "}", "|",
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
    /// Linear-time Thompson NFA for the safe ASCII subset of Rust `regex` syntax.
    /// Returns `nil` when a pattern uses syntax outside this verified subset or exceeds the state budget,
    /// so `certainMatch` stays conservatively unknown rather than diverging from Paneru's Rust `regex` engine
    /// or risking backtracking in a backtracking NFA like Foundation's ICU engine.
    static func safeSimpleRegexMatch(fromRustRegex pattern: String, title: String) -> Bool? {
        guard let nfa = SimpleRustRegexNFA.compile(pattern) else { return nil }
        return nfa.matches(title)
    }
}

private struct SimpleRustRegexNFA {
    private static let maxStates = 512
    private static let maxRepetitionBound = 64
    private static let maxGroupDepth = 32

    private enum State {
        case match
        case epsilon(Int?)
        case split(Int, Int)
        case startAnchor(Int?)
        case endAnchor(Int?)
        case anyNonNewline(Int?)
        case literal(Unicode.Scalar, Int?)
        case charClass([ClosedRange<UInt32>], Int?)

        func shifted(by delta: Int) -> State {
            switch self {
            case .match: .match
            case .epsilon(let next): .epsilon(next.map { $0 + delta })
            case .split(let a, let b): .split(a + delta, b + delta)
            case .startAnchor(let next): .startAnchor(next.map { $0 + delta })
            case .endAnchor(let next): .endAnchor(next.map { $0 + delta })
            case .anyNonNewline(let next): .anyNonNewline(next.map { $0 + delta })
            case .literal(let scalar, let next): .literal(scalar, next.map { $0 + delta })
            case .charClass(let ranges, let next): .charClass(ranges, next.map { $0 + delta })
            }
        }
    }

    private struct Fragment {
        let entry: Int
        let exit: Int
        let range: Range<Int>
    }

    private let states: [State]
    private let start: Int

    static func compile(_ pattern: String) -> SimpleRustRegexNFA? {
        let scalars = Array(pattern.unicodeScalars)
        guard !scalars.isEmpty, scalars.allSatisfy({ (0x20...0x7E).contains($0.value) }) else {
            return nil
        }
        var compiler = Compiler(scalars: scalars)
        return compiler.compile()
    }

    func matches(_ title: String) -> Bool {
        let input = Array(title.unicodeScalars)
        let len = input.count
        var visited = [Int](repeating: 0, count: states.count)
        var generation = 1
        var current: [Int] = []
        var next: [Int] = []
        var stack: [Int] = []
        current.reserveCapacity(min(states.count, 32))
        next.reserveCapacity(min(states.count, 32))
        stack.reserveCapacity(min(states.count, 32))

        func addClosure(from initial: Int, pos: Int, into list: inout [Int]) -> Bool {
            stack.append(initial)
            var matched = false
            while let id = stack.popLast() {
                if visited[id] == generation { continue }
                visited[id] = generation
                switch states[id] {
                case .match:
                    matched = true
                case .epsilon(let target):
                    if let target { stack.append(target) }
                case .split(let a, let b):
                    stack.append(b)
                    stack.append(a)
                case .startAnchor(let target):
                    if pos == 0, let target { stack.append(target) }
                case .endAnchor(let target):
                    if pos == len, let target { stack.append(target) }
                case .anyNonNewline, .literal, .charClass:
                    list.append(id)
                }
            }
            return matched
        }

        if addClosure(from: start, pos: 0, into: &current) {
            return true
        }
        for pos in 0..<len {
            let scalar = input[pos]
            let nextPos = pos + 1
            next.removeAll(keepingCapacity: true)
            generation += 1
            var matched = false
            for id in current {
                switch states[id] {
                case .anyNonNewline(let target):
                    if scalar != "\n", let target, addClosure(from: target, pos: nextPos, into: &next) {
                        matched = true
                    }
                case .literal(let expected, let target):
                    if scalar == expected, let target, addClosure(from: target, pos: nextPos, into: &next) {
                        matched = true
                    }
                case .charClass(let ranges, let target):
                    let value = scalar.value
                    if ranges.contains(where: { $0.contains(value) }), let target,
                        addClosure(from: target, pos: nextPos, into: &next)
                    {
                        matched = true
                    }
                case .match, .epsilon, .split, .startAnchor, .endAnchor:
                    break
                }
            }
            if addClosure(from: start, pos: nextPos, into: &next) {
                matched = true
            }
            if matched { return true }
            swap(&current, &next)
        }
        return false
    }

    private struct Compiler {
        let scalars: [Unicode.Scalar]
        var index = 0
        var depth = 0
        var states: [State] = []

        mutating func compile() -> SimpleRustRegexNFA? {
            guard let root = parseAlternation(), index == scalars.count else { return nil }
            guard let matchState = add(.match) else { return nil }
            patchExit(root.exit, to: matchState)
            return SimpleRustRegexNFA(states: states, start: root.entry)
        }

        private mutating func add(_ state: State) -> Int? {
            guard states.count < SimpleRustRegexNFA.maxStates else { return nil }
            let id = states.count
            states.append(state)
            return id
        }

        private mutating func patchExit(_ id: Int, to target: Int) {
            switch states[id] {
            case .epsilon: states[id] = .epsilon(target)
            case .startAnchor: states[id] = .startAnchor(target)
            case .endAnchor: states[id] = .endAnchor(target)
            case .anyNonNewline: states[id] = .anyNonNewline(target)
            case .literal(let scalar, _): states[id] = .literal(scalar, target)
            case .charClass(let ranges, _): states[id] = .charClass(ranges, target)
            case .match, .split: break
            }
        }

        private mutating func emptyFragment() -> Fragment? {
            guard let id = add(.epsilon(nil)) else { return nil }
            return Fragment(entry: id, exit: id, range: id..<(id + 1))
        }

        private mutating func concat(_ lhs: Fragment, _ rhs: Fragment) -> Fragment {
            patchExit(lhs.exit, to: rhs.entry)
            return Fragment(entry: lhs.entry, exit: rhs.exit, range: lhs.range.lowerBound..<rhs.range.upperBound)
        }

        private mutating func clone(_ template: Fragment) -> Fragment? {
            guard states.count + template.range.count <= SimpleRustRegexNFA.maxStates else { return nil }
            let base = states.count
            let delta = base - template.range.lowerBound
            for state in states[template.range] {
                states.append(state.shifted(by: delta))
            }
            return Fragment(
                entry: template.entry + delta,
                exit: template.exit + delta,
                range: base..<states.count)
        }

        private mutating func makeZeroOrMore(_ frag: Fragment) -> Fragment? {
            guard let exit = add(.epsilon(nil)), let entry = add(.split(frag.entry, exit)) else { return nil }
            patchExit(frag.exit, to: entry)
            return Fragment(entry: entry, exit: exit, range: frag.range.lowerBound..<states.count)
        }

        private mutating func makeOneOrMore(_ frag: Fragment) -> Fragment? {
            guard let exit = add(.epsilon(nil)), let loop = add(.split(frag.entry, exit)) else { return nil }
            patchExit(frag.exit, to: loop)
            return Fragment(entry: frag.entry, exit: exit, range: frag.range.lowerBound..<states.count)
        }

        private mutating func makeOptional(_ frag: Fragment) -> Fragment? {
            guard let exit = add(.epsilon(nil)), let entry = add(.split(frag.entry, exit)) else { return nil }
            patchExit(frag.exit, to: exit)
            return Fragment(entry: entry, exit: exit, range: frag.range.lowerBound..<states.count)
        }

        private mutating func parseAlternation() -> Fragment? {
            let startOffset = states.count
            guard var current = parseConcat() else { return nil }
            while index < scalars.count, scalars[index] == "|" {
                index += 1
                guard let rhs = parseConcat(),
                    let entry = add(.split(current.entry, rhs.entry)),
                    let exit = add(.epsilon(nil))
                else { return nil }
                patchExit(current.exit, to: exit)
                patchExit(rhs.exit, to: exit)
                current = Fragment(entry: entry, exit: exit, range: startOffset..<states.count)
            }
            return current
        }

        private mutating func parseConcat() -> Fragment? {
            var current: Fragment?
            while index < scalars.count {
                let scalar = scalars[index]
                if scalar == ")" || scalar == "|" { break }
                guard let piece = parseQuantified() else { return nil }
                current = current.map { concat($0, piece) } ?? piece
            }
            return current ?? emptyFragment()
        }

        private mutating func parseQuantified() -> Fragment? {
            guard let (atom, quantifiable) = parseAtom() else { return nil }
            guard index < scalars.count else { return atom }
            let scalar = scalars[index]
            switch scalar {
            case "*":
                guard quantifiable else { return nil }
                index += 1
                consumeOptionalLazyModifier()
                return makeZeroOrMore(atom)
            case "+":
                guard quantifiable else { return nil }
                index += 1
                consumeOptionalLazyModifier()
                return makeOneOrMore(atom)
            case "?":
                guard quantifiable else { return nil }
                index += 1
                consumeOptionalLazyModifier()
                return makeOptional(atom)
            case "{":
                guard quantifiable, let (lower, upper) = parseExactRepetition() else { return nil }
                consumeOptionalLazyModifier()
                return applyRepetition(atom, lower: lower, upper: upper)
            default:
                return atom
            }
        }

        private mutating func consumeOptionalLazyModifier() {
            if index < scalars.count, scalars[index] == "?" {
                index += 1
            }
        }

        private mutating func applyRepetition(_ template: Fragment, lower: Int, upper: Int?) -> Fragment? {
            if let upper {
                if lower == 0 && upper == 0 {
                    states.removeSubrange(template.range)
                    return emptyFragment()
                }
                var copies: [Fragment] = [template]
                copies.reserveCapacity(upper)
                for _ in 1..<upper {
                    guard let copy = clone(template) else { return nil }
                    copies.append(copy)
                }
                var pieces: [Fragment] = []
                pieces.reserveCapacity(upper)
                for (offset, copy) in copies.enumerated() {
                    if offset < lower {
                        pieces.append(copy)
                    } else {
                        guard let optional = makeOptional(copy) else { return nil }
                        pieces.append(optional)
                    }
                }
                var result = pieces[0]
                for piece in pieces.dropFirst() {
                    result = concat(result, piece)
                }
                return Fragment(entry: result.entry, exit: result.exit, range: template.range.lowerBound..<states.count)
            }
            if lower == 0 {
                return makeZeroOrMore(template)
            }
            var copies: [Fragment] = [template]
            copies.reserveCapacity(lower)
            for _ in 1..<lower {
                guard let copy = clone(template) else { return nil }
                copies.append(copy)
            }
            guard let tail = makeOneOrMore(copies[lower - 1]) else { return nil }
            if lower == 1 {
                return Fragment(entry: tail.entry, exit: tail.exit, range: template.range.lowerBound..<states.count)
            }
            var result = copies[0]
            for piece in copies[1..<(lower - 1)] {
                result = concat(result, piece)
            }
            let combined = concat(result, tail)
            return Fragment(entry: combined.entry, exit: combined.exit, range: template.range.lowerBound..<states.count)
        }

        private mutating func parseAtom() -> (Fragment, Bool)? {
            guard index < scalars.count else { return nil }
            let scalar = scalars[index]
            switch scalar {
            case "*", "+", "?", "{", "}", ")", "|":
                return nil
            case "\\":
                guard index + 1 < scalars.count else { return nil }
                let escaped = scalars[index + 1]
                guard WindowRule.isSafeRustLiteralPunctuationEscape(escaped) else { return nil }
                index += 2
                guard let id = add(.literal(escaped, nil)) else { return nil }
                return (Fragment(entry: id, exit: id, range: id..<(id + 1)), true)
            case "[":
                guard let ranges = parseSimpleASCIIClass(),
                    let id = add(.charClass(ranges, nil))
                else { return nil }
                return (Fragment(entry: id, exit: id, range: id..<(id + 1)), true)
            case "(":
                guard depth < SimpleRustRegexNFA.maxGroupDepth else { return nil }
                if index + 1 < scalars.count, scalars[index + 1] == "?" { return nil }
                index += 1
                depth += 1
                guard let inner = parseAlternation(), index < scalars.count, scalars[index] == ")" else { return nil }
                depth -= 1
                index += 1
                return (inner, true)
            case "^":
                index += 1
                guard let id = add(.startAnchor(nil)) else { return nil }
                return (Fragment(entry: id, exit: id, range: id..<(id + 1)), false)
            case "$":
                index += 1
                guard let id = add(.endAnchor(nil)) else { return nil }
                return (Fragment(entry: id, exit: id, range: id..<(id + 1)), false)
            case ".":
                index += 1
                guard let id = add(.anyNonNewline(nil)) else { return nil }
                return (Fragment(entry: id, exit: id, range: id..<(id + 1)), true)
            default:
                index += 1
                guard let id = add(.literal(scalar, nil)) else { return nil }
                return (Fragment(entry: id, exit: id, range: id..<(id + 1)), true)
            }
        }

        private mutating func parseSimpleASCIIClass() -> [ClosedRange<UInt32>]? {
            let start = index
            index += 1
            guard index < scalars.count else { return nil }
            // Reject negated classes (`[^...]`) and empty/immediate `]` classes (`[]...]`).
            if scalars[index] == "^" || scalars[index] == "]" { return nil }
            var ranges: [ClosedRange<UInt32>] = []
            var prevScalar: Unicode.Scalar?
            var justFinishedRange = false
            while index < scalars.count {
                let scalar = scalars[index]
                if scalar == "]" {
                    index += 1
                    return ranges
                }
                if scalar == "[" { return nil }
                if (scalar == "&" || scalar == "~") && index + 1 < scalars.count && scalars[index + 1] == scalar {
                    return nil
                }
                if scalar == "-" {
                    if index + 1 < scalars.count && scalars[index + 1] == "-" { return nil }
                    let atStart = index == start + 1
                    let atEnd = index + 1 < scalars.count && scalars[index + 1] == "]"
                    if atStart || atEnd {
                        if justFinishedRange { return nil }
                        ranges.append(scalar.value...scalar.value)
                        prevScalar = nil
                        justFinishedRange = false
                        index += 1
                        continue
                    }
                    guard !justFinishedRange, let lower = prevScalar else { return nil }
                    guard let (upper, nextIndex) = parseClassAtom(at: index + 1), lower.value <= upper.value else {
                        return nil
                    }
                    ranges.removeLast()
                    ranges.append(lower.value...upper.value)
                    prevScalar = nil
                    justFinishedRange = true
                    index = nextIndex
                    continue
                }
                guard let (atom, nextIndex) = parseClassAtom(at: index) else { return nil }
                ranges.append(atom.value...atom.value)
                prevScalar = atom
                justFinishedRange = false
                index = nextIndex
            }
            return nil
        }

        private func parseClassAtom(at pos: Int) -> (Unicode.Scalar, Int)? {
            guard pos < scalars.count else { return nil }
            let scalar = scalars[pos]
            if scalar == "\\" {
                guard pos + 1 < scalars.count else { return nil }
                let escaped = scalars[pos + 1]
                guard WindowRule.isSafeRustLiteralPunctuationEscape(escaped) else { return nil }
                return (escaped, pos + 2)
            }
            if scalar == "[" || scalar == "]" || scalar == "-" { return nil }
            if (scalar == "&" || scalar == "~") && pos + 1 < scalars.count && scalars[pos + 1] == scalar {
                return nil
            }
            return (scalar, pos + 1)
        }

        private mutating func parseExactRepetition() -> (lower: Int, upper: Int?)? {
            var pos = index + 1
            var lowerDigits = ""
            var upperDigits = ""
            var sawComma = false
            while pos < scalars.count {
                let s = scalars[pos]
                if s == "}" {
                    guard !lowerDigits.isEmpty,
                        let lower = Int(lowerDigits),
                        lower <= SimpleRustRegexNFA.maxRepetitionBound
                    else { return nil }
                    let upper: Int?
                    if !sawComma {
                        upper = lower
                    } else if upperDigits.isEmpty {
                        upper = nil
                    } else {
                        guard let parsed = Int(upperDigits),
                            parsed <= SimpleRustRegexNFA.maxRepetitionBound,
                            lower <= parsed
                        else { return nil }
                        upper = parsed
                    }
                    index = pos + 1
                    return (lower, upper)
                }
                if s == "," {
                    guard !sawComma, !lowerDigits.isEmpty else { return nil }
                    sawComma = true
                } else if (0x30...0x39).contains(s.value) {
                    if sawComma {
                        guard upperDigits.count < 3 else { return nil }
                        upperDigits.unicodeScalars.append(s)
                    } else {
                        guard lowerDigits.count < 3 else { return nil }
                        lowerDigits.unicodeScalars.append(s)
                    }
                } else {
                    return nil
                }
                pos += 1
            }
            return nil
        }
    }
}
