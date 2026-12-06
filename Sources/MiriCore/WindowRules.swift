import Foundation

/// A user-configured rule under `[windows.miri-rule-*]` that controls placement or background opening
/// for an app or a specific kind of window.
public struct WindowRule: Identifiable, Equatable, Sendable {
    public enum Placement: String, Equatable, Sendable, CaseIterable {
        case float
        /// Keeps ordinary windows tiled, overriding broader `.float` rules.
        ///
        /// When paired with `.allWindows` (`title = ".*"` and no narrowing window-kind matcher),
        /// Paneru still lets auto-floating helper windows (non-resizable, above-ordinary, or
        /// mounted disk images) float instead of tiling them as ghost strip columns.
        /// A kind-specific rule (`.identifier`, `.subrole`, `role`, or non-wildcard `title`)
        /// force-tiles even fixed-size or auto-floating windows.
        case keepTiled
    }

    public enum Matcher: Equatable, Sendable {
        /// Matches every window of the rule's app (`title = ".*"`).
        case allWindows
        /// Matches windows reporting this exact `AXIdentifier` (`identifier = "..."`, `title = ".*"`).
        case identifier(String)
        /// Matches windows reporting this exact `AXSubrole` (`subrole = "..."`, `title = ".*"`).
        case subrole(String)
        /// Matches windows with this exact static title (`title = "^<escaped>$"`).
        case exactTitle(String)
        /// Matches windows whose title contains this substring (`title = "<escaped>"`).
        case titleContains(String)

        /// Number of narrowing window-kind criteria beyond `bundle_id`, matching Paneru's `WindowParams::specificity`.
        public var kindSpecificity: Int {
            switch self {
            case .allWindows: 0
            case .identifier, .subrole, .exactTitle, .titleContains: 1
            }
        }
    }

    /// The display a rule sends its windows to, stored as `display` in a `[windows.*]` rule. The engine places a matching
    /// window there when it opens and that display is connected, and again after a display change under the `rules`
    /// display layout policy.
    public enum DisplayTarget: Equatable, Hashable, Sendable {
        /// The Mac's own screen (`"built-in"`).
        case builtIn
        /// Any display that is not the built-in screen (`"external"`).
        case external
        /// The display that holds the menu bar (`"main"`).
        case main
        /// A display whose UUID or name matches, ignoring case.
        case named(String)

        /// Reads a `display` value. Returns `nil` for an empty or blank value.
        public init?(tomlValue: String) {
            let trimmed = tomlValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            switch trimmed.lowercased() {
            case "built-in", "builtin": self = .builtIn
            case "external": self = .external
            case "main", "primary": self = .main
            default: self = .named(trimmed)
            }
        }

        /// The value written to `display` in `config.toml`.
        public var tomlValue: String {
            switch self {
            case .builtIn: "built-in"
            case .external: "external"
            case .main: "main"
            case .named(let name): name
            }
        }

        /// Builds selectable display options from connected displays, ordered left to right.
        /// Displays with a unique name use that name; displays sharing a model name get
        /// numbered labels and save their UUID so Paneru can distinguish them. When `preserving`
        /// already matches a connected display by UUID or name (case-insensitively), that row
        /// keeps `preserving` as its target so unplugging a twin monitor never creates duplicate rows.
        public static func connectedOptions(
            from displays: [ConnectedDisplay],
            preserving saved: WindowRule.DisplayTarget? = nil
        ) -> [DisplayTargetOption] {
            let sorted = displays.sorted { lhs, rhs in
                if lhs.minX != rhs.minX { return lhs.minX < rhs.minX }
                if lhs.minY != rhs.minY { return lhs.minY < rhs.minY }
                return lhs.id < rhs.id
            }
            var counts: [String: Int] = [:]
            for display in sorted {
                counts[display.name.lowercased(), default: 0] += 1
            }
            let savedName: String? =
                if case .named(let value) = saved { value } else { nil }
            var seenIndex: [String: Int] = [:]
            var options: [DisplayTargetOption] = []
            for display in sorted {
                let key = display.name.lowercased()
                let isDuplicate = (counts[key] ?? 0) > 1
                let label: String
                if isDuplicate {
                    let ordinal = seenIndex[key, default: 0] + 1
                    seenIndex[key] = ordinal
                    label = "\(display.name) (\(ordinal))"
                } else {
                    label = display.name
                }
                let matchesSavedUUID =
                    savedName.flatMap { savedVal in
                        display.uuid?.caseInsensitiveCompare(savedVal) == .orderedSame
                    } ?? false
                let matchesSavedName =
                    !isDuplicate
                    && (savedName.map { display.name.caseInsensitiveCompare($0) == .orderedSame } ?? false)
                if let saved, matchesSavedUUID || matchesSavedName {
                    options.append(DisplayTargetOption(target: saved, label: label))
                } else if isDuplicate {
                    if let uuid = display.uuid?.trimmingCharacters(in: .whitespacesAndNewlines), !uuid.isEmpty {
                        options.append(DisplayTargetOption(target: .named(uuid), label: label))
                    } else if !options.contains(where: { $0.target == .named(display.name) }) {
                        options.append(DisplayTargetOption(target: .named(display.name), label: display.name))
                    }
                } else {
                    options.append(DisplayTargetOption(target: .named(display.name), label: label))
                }
            }
            return options
        }

        /// Returns a human-readable label for a saved `.named` target, resolving a connected display's UUID
        /// back to its display name (with ordinal when several displays share a model name).
        public static func displayLabel(for saved: String, among displays: [ConnectedDisplay]) -> String {
            let sorted = displays.sorted { lhs, rhs in
                if lhs.minX != rhs.minX { return lhs.minX < rhs.minX }
                if lhs.minY != rhs.minY { return lhs.minY < rhs.minY }
                return lhs.id < rhs.id
            }
            var counts: [String: Int] = [:]
            for display in sorted {
                counts[display.name.lowercased(), default: 0] += 1
            }
            var seenIndex: [String: Int] = [:]
            for display in sorted {
                let key = display.name.lowercased()
                let isDuplicate = (counts[key] ?? 0) > 1
                let label: String
                if isDuplicate {
                    let ordinal = seenIndex[key, default: 0] + 1
                    seenIndex[key] = ordinal
                    label = "\(display.name) (\(ordinal))"
                } else {
                    label = display.name
                }
                if let uuid = display.uuid, uuid.caseInsensitiveCompare(saved) == .orderedSame {
                    return label
                }
            }
            return saved
        }
    }

    /// Full matcher fields preserved for hand-written `[windows.*]` rules so preview matches Paneru's exact semantics.
    public struct RawMatch: Equatable, Sendable {
        public let role: String?
        public let subrole: String?
        public let identifier: String?
        public let titlePattern: String

        public var isWildcardTitle: Bool {
            titlePattern == ".*" || titlePattern == "^.*$" || titlePattern.isEmpty
        }

        public var kindSpecificity: Int {
            (identifier != nil ? 1 : 0)
                + (role != nil ? 1 : 0)
                + (subrole != nil ? 1 : 0)
                + (isWildcardTitle ? 0 : 1)
        }

        public func matches(_ window: OpenWindowSnapshot) -> Bool {
            if let role {
                guard let actual = window.role, WindowRule.utf8Equals(actual, role) else { return false }
            }
            if let subrole {
                guard let actual = window.subrole, WindowRule.utf8Equals(actual, subrole) else { return false }
            }
            if let identifier {
                guard let actual = window.identifier, !actual.isEmpty,
                    WindowRule.utf8Equals(actual, identifier)
                else { return false }
            }
            if titlePattern.isEmpty { return true }
            if titlePattern == "^.*$" { return !window.title.contains("\n") }
            return window.title.range(
                of: Self.icuPattern(fromRustRegex: titlePattern),
                options: .regularExpression
            ) != nil
        }

        private static func icuPattern(fromRustRegex pattern: String) -> String {
            let scalars = Array(pattern.unicodeScalars)
            var result = String.UnicodeScalarView()
            var classStack: [Bool] = []
            var flagStack: [(multiline: Bool, extended: Bool)] = [(false, false)]
            var index = 0
            while index < scalars.count {
                let scalar = scalars[index]
                if !classStack.isEmpty {
                    let topIndex = classStack.count - 1
                    if scalar == "\\" {
                        result.append(scalar)
                        index += 1
                        if index < scalars.count {
                            result.append(scalars[index])
                            index += 1
                        }
                        classStack[topIndex] = false
                        continue
                    }
                    if scalar == "[", index + 1 < scalars.count, scalars[index + 1] == ":" {
                        var closeIndex = index + 2
                        while closeIndex + 1 < scalars.count {
                            if scalars[closeIndex] == ":" && scalars[closeIndex + 1] == "]" {
                                for pos in index...(closeIndex + 1) {
                                    result.append(scalars[pos])
                                }
                                index = closeIndex + 2
                                classStack[topIndex] = false
                                break
                            }
                            closeIndex += 1
                        }
                        if classStack[topIndex] == false && index > closeIndex {
                            continue
                        }
                    }
                    if scalar == "[" {
                        result.append(scalar)
                        classStack[topIndex] = false
                        classStack.append(true)
                        index += 1
                        continue
                    }
                    if classStack[topIndex] && scalar == "^" {
                        result.append(scalar)
                        index += 1
                        continue
                    }
                    if scalar == "]" && !classStack[topIndex] {
                        result.append(scalar)
                        classStack.removeLast()
                        index += 1
                        continue
                    }
                    result.append(scalar)
                    classStack[topIndex] = false
                    index += 1
                    continue
                }

                if scalar == "\\" {
                    result.append(scalar)
                    index += 1
                    if index < scalars.count {
                        result.append(scalars[index])
                        index += 1
                    }
                    continue
                }
                if flagStack.last?.extended == true && scalar == "#" {
                    while index < scalars.count {
                        let c = scalars[index]
                        result.append(c)
                        index += 1
                        if c == "\n" { break }
                    }
                    continue
                }
                if scalar == "[" {
                    result.append(scalar)
                    classStack.append(true)
                    index += 1
                    continue
                }
                if scalar == "(" {
                    if index + 1 < scalars.count && scalars[index + 1] == "?" {
                        if let parsed = parseInlineFlagGroup(scalars: scalars, start: index, base: flagStack.last!) {
                            for pos in index...parsed.endIndex {
                                result.append(scalars[pos])
                            }
                            if parsed.isScoped {
                                flagStack.append(parsed.flags)
                            } else {
                                flagStack[flagStack.count - 1] = parsed.flags
                            }
                            index = parsed.endIndex + 1
                            continue
                        }
                    }
                    result.append(scalar)
                    flagStack.append(flagStack.last!)
                    index += 1
                    continue
                }
                if scalar == ")" {
                    if flagStack.count > 1 {
                        flagStack.removeLast()
                    }
                    result.append(scalar)
                    index += 1
                    continue
                }
                if scalar == "$" {
                    if flagStack.last?.multiline == true {
                        result.append(scalar)
                    } else {
                        result.append("\\")
                        result.append("z")
                    }
                    index += 1
                    continue
                }
                result.append(scalar)
                index += 1
            }
            return String(result)
        }

        private static func parseInlineFlagGroup(
            scalars: [UnicodeScalar],
            start: Int,
            base: (multiline: Bool, extended: Bool)
        ) -> (flags: (multiline: Bool, extended: Bool), endIndex: Int, isScoped: Bool)? {
            var cursor = start + 2
            var multiline = base.multiline
            var extended = base.extended
            var negated = false
            while cursor < scalars.count {
                let s = scalars[cursor]
                if s == ")" {
                    return ((multiline, extended), cursor, false)
                }
                if s == ":" {
                    return ((multiline, extended), cursor, true)
                }
                if s == "-" {
                    negated = true
                } else if s == "m" {
                    multiline = !negated
                } else if s == "x" {
                    extended = !negated
                } else if s == "i" || s == "s" || s == "U" || s == "u" || s == "R" {
                    // Valid Rust regex flag that does not change multiline/extended mode.
                } else {
                    return nil
                }
                cursor += 1
            }
            return nil
        }
    }

    /// Table key under `[windows.<id>]`, e.g. `"miri-rule-1"`.
    public var id: String
    public var bundleID: String
    public var matcher: Matcher
    public var placement: Placement?
    public var openInBackground: Bool
    /// The display the engine places matching windows on. `nil` means any display.
    public var display: DisplayTarget?
    /// Present for hand-written rules parsed from `config.toml` so preview preserves `role` and regex `title`.
    var rawMatch: RawMatch?
    /// Existing `role` preserved when editing a Miri-managed rule whose literal `matcher` stays intact.
    var preservedRole: String?

    public init(
        id: String = "",
        bundleID: String,
        matcher: Matcher,
        placement: Placement? = .float,
        openInBackground: Bool = false,
        display: DisplayTarget? = nil
    ) {
        self.id = id
        self.bundleID = bundleID
        self.matcher = matcher
        self.placement = placement
        self.openInBackground = openInBackground
        self.display = display
        self.rawMatch = nil
        self.preservedRole = nil
    }

    /// Total specificity matching Paneru's `WindowParams::specificity`.
    public var specificity: Int {
        let kind = rawMatch?.kindSpecificity ?? (matcher.kindSpecificity + (preservedRole != nil ? 1 : 0))
        return (bundleID.isEmpty ? 0 : 1) + kind
    }

    /// Whether this rule narrows to a specific kind of window (`identifier`, `role`, `subrole`, or non-wildcard `title`)
    /// rather than matching all windows of an app or globally, mirroring Paneru's `WindowParams::targets_window_kind`.
    /// Only kind-specific `.keepTiled` (`floating = false`) rules force-tile auto-floating helper windows
    /// (non-resizable, above-ordinary, or mounted disk images).
    public var targetsWindowKind: Bool {
        let kind = rawMatch?.kindSpecificity ?? (matcher.kindSpecificity + (preservedRole != nil ? 1 : 0))
        return kind > 0
    }

    /// Whether this rule matches `window`, mirroring Paneru's `Config::find_window_properties`.
    public func matches(_ window: OpenWindowSnapshot) -> Bool {
        if !bundleID.isEmpty && !Self.utf8Equals(window.bundleID, bundleID) { return false }
        if let rawMatch {
            return rawMatch.matches(window)
        }
        if let preservedRole {
            guard let actualRole = window.role, Self.utf8Equals(actualRole, preservedRole) else { return false }
        }
        switch matcher {
        case .allWindows:
            return true
        case .identifier(let expected):
            return !expected.isEmpty && window.identifier.map { Self.utf8Equals($0, expected) } == true
        case .subrole(let expected):
            return !expected.isEmpty && window.subrole.map { Self.utf8Equals($0, expected) } == true
        case .exactTitle(let expected):
            return Self.utf8Equals(window.title, expected)
        case .titleContains(let needle):
            return !needle.isEmpty && Self.utf8Contains(window.title, needle)
        }
    }

    /// Exact UTF-8 code-unit equality mirroring Rust `regex` byte matching (no Unicode canonical normalization).
    static func utf8Equals(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.elementsEqual(rhs.utf8)
    }

    /// Exact UTF-8 code-unit substring search mirroring Rust `regex` literal substring matching.
    static func utf8Contains(_ haystack: String, _ needle: String) -> Bool {
        guard !needle.isEmpty else { return true }
        return Data(haystack.utf8).range(of: Data(needle.utf8)) != nil
    }

    /// Regular expression pattern written to `title` in `config.toml`.
    var titleRegexPattern: String {
        switch matcher {
        case .allWindows, .identifier, .subrole: ".*"
        case .exactTitle(let title): "^\(Self.regexEscaped(title))$"
        case .titleContains(let needle): Self.regexEscaped(needle)
        }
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
                let v = escaped.value
                let isAsciiPunctuation =
                    (0x21...0x2F).contains(v)
                    || (0x3A...0x40).contains(v)
                    || (0x5B...0x60).contains(v)
                    || (0x7B...0x7E).contains(v)
                guard isAsciiPunctuation else { return nil }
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

/// A connected physical display as Settings inspects it for window display rules.
public struct ConnectedDisplay: Equatable, Sendable {
    public let name: String
    public let uuid: String?
    public let minX: Double
    public let minY: Double
    public let id: UInt32

    public init(name: String, uuid: String?, minX: Double = 0, minY: Double = 0, id: UInt32 = 0) {
        self.name = name
        self.uuid = uuid
        self.minX = minX
        self.minY = minY
        self.id = id
    }
}

/// One selectable display option in Settings > Window Rules.
public struct DisplayTargetOption: Equatable, Hashable, Sendable {
    public let target: WindowRule.DisplayTarget
    public let label: String

    public init(target: WindowRule.DisplayTarget, label: String) {
        self.target = target
        self.label = label
    }
}

/// Snapshot of an open window used to suggest rules and preview which open windows a rule will affect.
public struct OpenWindowSnapshot: Identifiable, Equatable, Sendable {
    public let id: UInt32
    public let pid: pid_t
    public let bundleID: String
    public let appName: String
    public let title: String
    public let role: String?
    public let subrole: String?
    public let identifier: String?
    public let isFloating: Bool
    /// Whether Paneru automatically floats this window absent any rule (non-resizable, above-ordinary, or mounted DMG).
    public let autoFloats: Bool
    /// Whether Paneru currently tracks a manual tile override against a floating/auto-float rule.
    public let manualOverride: Bool?
    /// Whether `isFloating` reflects live placement from the running engine (false in stopped-engine AX fallback).
    public let hasLivePlacement: Bool

    public init(
        id: UInt32,
        pid: pid_t,
        bundleID: String,
        appName: String,
        title: String,
        role: String? = nil,
        subrole: String? = nil,
        identifier: String? = nil,
        isFloating: Bool = false,
        autoFloats: Bool = false,
        manualOverride: Bool? = nil,
        hasLivePlacement: Bool = true
    ) {
        self.id = id
        self.pid = pid
        self.bundleID = bundleID
        self.appName = appName
        self.title = title
        self.role = role
        self.subrole = subrole
        self.identifier = identifier
        self.isFloating = isFloating
        self.autoFloats = autoFloats
        self.manualOverride = manualOverride
        self.hasLivePlacement = hasLivePlacement
    }
}

/// Suggested matcher for a picked open window.
public enum WindowRuleSuggestion: Equatable, Sendable {
    /// Miri found a reliable matcher (preferring `AXIdentifier`, then distinctive `AXSubrole`, then static title).
    case reliable(WindowRule.Matcher)
    /// No reliable identifier, window type, or static title was available; offer All windows, Title contains, or Float once.
    case unreliable

    public static func suggest(for picked: OpenWindowSnapshot, among allWindows: [OpenWindowSnapshot])
        -> WindowRuleSuggestion
    {
        if let identifier = picked.identifier?.trimmingCharacters(in: .whitespacesAndNewlines),
            isStableIdentifier(identifier)
        {
            return .reliable(.identifier(identifier))
        }

        if let subrole = picked.subrole?.trimmingCharacters(in: .whitespacesAndNewlines),
            isDistinctiveSubrole(subrole)
        {
            return .reliable(.subrole(subrole))
        }

        let title = picked.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if isReliableStaticTitle(title, picked: picked, among: allWindows) {
            return .reliable(.exactTitle(title))
        }

        return .unreliable
    }

    static func isStableIdentifier(_ identifier: String) -> Bool {
        guard !identifier.isEmpty else { return false }
        // Reject pure numbers, UUID-like hex strings, and dynamic AppKit/window-instance IDs such as `_NS:12` or `NSWindow-4`.
        if identifier.allSatisfy(\.isNumber) { return false }
        if identifier.hasPrefix("_NS:") { return false }  // Not interface text
        if identifier.range(of: #"^(NSWindow|Window)[-_]?\d+$"#, options: .regularExpression) != nil { return false }
        if identifier.range(
            of: #"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#,
            options: .regularExpression
        ) != nil {
            return false
        }
        return true
    }

    static func isDistinctiveSubrole(_ subrole: String) -> Bool {
        guard !subrole.isEmpty else { return false }
        let generic: Set<String> = ["AXStandardWindow", "AXUnknown"]  // Not interface text
        return !generic.contains(subrole)
    }

    static func isReliableStaticTitle(
        _ title: String, picked: OpenWindowSnapshot, among allWindows: [OpenWindowSnapshot]
    ) -> Bool {
        guard !title.isEmpty, title.count <= 48 else { return false }
        let lower = title.lowercased()
        // Reject document-like titles: untitled docs, paths, file extensions, or title separators ("Doc - App").
        if lower.hasPrefix("untitled") { return false }
        if title.contains("/") || title.contains(" \u{2014} ") || title.contains(" - ") || title.contains(" \u{2013} ")
        {
            return false
        }
        if title.range(of: #"\.[A-Za-z0-9]{1,5}$"#, options: .regularExpression) != nil { return false }

        let siblings = allWindows.filter { $0.bundleID == picked.bundleID }
        if siblings.count > 1 {
            // Only suggest a static title if it actually separates this window kind from at least one sibling.
            return siblings.contains { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) != title }
        }
        return false
    }
}

/// Preview entry showing how saving a rule affects one matching open window.
/// `currentlyFloating` and `willFloat` are `nil` when the snapshot came from stopped-engine Accessibility fallback,
/// because window-level, mounted disk image, and saved override state cannot be observed reliably without the engine.
public struct WindowRulePreviewItem: Identifiable, Equatable, Sendable {
    public let window: OpenWindowSnapshot
    public let currentlyFloating: Bool?
    public let willFloat: Bool?

    public var id: UInt32 { window.id }
    public var willChange: Bool {
        guard let currentlyFloating, let willFloat else { return false }
        return currentlyFloating != willFloat
    }
}

/// Reads and edits `[windows.miri-rule-*]` rules in a `TOMLDocument` while preserving Settings order and
/// leaving hand-written rules and extra keys untouched.
public struct WindowRules: Sendable {
    public static let rulePrefix = "miri-rule-"

    /// All Miri-managed `[windows.miri-rule-*]` rules in file/Settings order.
    public let rules: [WindowRule]
    /// Every `[windows.*]` rule in file order (including hand-written rules), used for accurate precedence previews.
    public let allConfiguredRules: [WindowRule]
    private let document: TOMLDocument

    init(document: TOMLDocument) {
        self.document = document
        var managed: [WindowRule] = []
        var all: [WindowRule] = []
        var seen: Set<String> = []
        guard case .table(let windows) = document.value(at: ["windows"]) else {
            self.rules = []
            self.allConfiguredRules = []
            return
        }
        // Preserve TOML file order using the parsed section headers so equal-specificity ties match Settings order.
        let orderedNames = document.headers.compactMap { header -> String? in
            guard !header.isArray, header.path.count == 2, header.path[0] == "windows" else { return nil }
            return header.path[1]
        }
        let allNames = orderedNames + windows.keys.sorted().filter { !orderedNames.contains($0) }
        for name in allNames where seen.insert(name).inserted {
            guard case .table(let entry) = windows[name],
                let rule = Self.parse(id: name, entry: entry)
            else { continue }
            all.append(rule)
            if name.hasPrefix(Self.rulePrefix) {
                managed.append(rule)
            }
        }
        self.rules = managed
        self.allConfiguredRules = all
    }

    /// Returns the highest-precedence matching rule that sets a placement (`float` or `keepTiled`),
    /// using Paneru's specificity-first + file-order tie-breaking.
    public static func winningPlacementRule(for window: OpenWindowSnapshot, rules: [WindowRule])
        -> WindowRule?
    {
        let ordered = rules.enumerated()
            .filter { $0.element.matches(window) && $0.element.placement != nil }
            .sorted { lhs, rhs in
                if lhs.element.specificity != rhs.element.specificity {
                    return lhs.element.specificity > rhs.element.specificity
                }
                return lhs.offset < rhs.offset
            }
        return ordered.first?.element
    }

    /// Evaluates the effective placement (`float`, `keepTiled`, or `nil` = default) for `window`
    /// across `rules`, using Paneru's specificity-first + file-order tie-breaking.
    public static func effectivePlacement(for window: OpenWindowSnapshot, rules: [WindowRule])
        -> WindowRule.Placement?
    {
        winningPlacementRule(for: window, rules: rules)?.placement
    }

    /// Predicts whether Paneru floats `window` automatically under `rules`, mirroring `WindowProperties::floating()`.
    public static func effectiveFloating(for window: OpenWindowSnapshot, rules: [WindowRule]) -> Bool {
        guard let winner = winningPlacementRule(for: window, rules: rules),
            let placement = winner.placement
        else {
            return window.autoFloats
        }
        switch placement {
        case .float: return true
        case .keepTiled: return window.autoFloats && !winner.targetsWindowKind
        }
    }

    /// Resolves `candidate` with any preserved TOML matcher fields that `saving(_:)` keeps intact (such as `role`),
    /// without routing literal matchers like `.exactTitle` through regex matching.
    private static func effectiveCandidateForPreview(
        saving candidate: WindowRule,
        replacing oldRule: WindowRule?
    ) -> WindowRule {
        guard candidate.rawMatch == nil,
            let preservedRole = oldRule?.preservedRole ?? oldRule?.rawMatch?.role
        else {
            return candidate
        }
        var adjusted = candidate
        adjusted.preservedRole = preservedRole
        return adjusted
    }

    /// Lists every open window affected by saving `candidate` (the union of old and new matches when editing),
    /// resolving automatic placement against all configured Paneru rules in file order while preserving manual overrides.
    public static func preview(
        saving candidate: WindowRule,
        replacing existingID: String? = nil,
        in existingAllRules: [WindowRule],
        openWindows: [OpenWindowSnapshot]
    ) -> [WindowRulePreviewItem] {
        let oldRule = existingID.flatMap { id in existingAllRules.first(where: { $0.id == id }) }
        let effectiveCandidate = effectiveCandidateForPreview(saving: candidate, replacing: oldRule)
        var nextRules = existingAllRules
        if let existingID, let index = nextRules.firstIndex(where: { $0.id == existingID }) {
            nextRules[index] = effectiveCandidate
        } else {
            nextRules.append(effectiveCandidate)
        }
        return openWindows.filter { window in
            effectiveCandidate.matches(window) || (oldRule?.matches(window) ?? false)
        }.map { window in
            guard window.hasLivePlacement else {
                return WindowRulePreviewItem(
                    window: window,
                    currentlyFloating: nil,
                    willFloat: nil)
            }
            let beforeFloating = effectiveFloating(for: window, rules: existingAllRules)
            let afterFloating = effectiveFloating(for: window, rules: nextRules)
            // Preserve explicit manual overrides: either a TileOverride recorded by the engine,
            // or a live window whose floating state already differs from Paneru's automatic placement.
            let isManualOverride = window.manualOverride ?? (window.isFloating != beforeFloating)
            let willFloat = isManualOverride ? window.isFloating : afterFloating
            return WindowRulePreviewItem(
                window: window,
                currentlyFloating: window.isFloating,
                willFloat: willFloat)
        }
    }

    func saving(_ rule: WindowRule) throws -> TOMLDocument {
        var normalized = rule
        normalized.bundleID = normalized.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.id.isEmpty || !normalized.id.hasPrefix(Self.rulePrefix) {
            normalized.id = nextRuleID(existing: Set(rules.map(\.id)))
        }
        let table = ["windows", normalized.id]
        var result = document
        if normalized.bundleID.isEmpty {
            result = try result.removing(table: table, key: "bundle_id")
        } else {
            result = try result.setting(.string(normalized.bundleID), table: table, key: "bundle_id")
        }
        result = try result.setting(.string(normalized.titleRegexPattern), table: table, key: "title")
        switch normalized.matcher {
        case .identifier(let identifier):
            result = try result.setting(.string(identifier), table: table, key: "identifier")
            result = try result.removing(table: table, key: "subrole")
        case .subrole(let subrole):
            result = try result.setting(.string(subrole), table: table, key: "subrole")
            result = try result.removing(table: table, key: "identifier")
        case .allWindows, .exactTitle, .titleContains:
            result = try result.removing(table: table, key: "identifier")
            result = try result.removing(table: table, key: "subrole")
        }
        if let placement = normalized.placement {
            result = try result.setting(.boolean(placement == .float), table: table, key: "floating")
        } else {
            result = try result.removing(table: table, key: "floating")
        }
        if normalized.openInBackground {
            result = try result.setting(.boolean(true), table: table, key: "dont_focus")
        } else {
            result = try result.removing(table: table, key: "dont_focus")
        }
        if let display = normalized.display {
            result = try result.setting(.string(display.tomlValue), table: table, key: "display")
        } else {
            result = try result.removing(table: table, key: "display")
        }
        return result
    }

    func removing(id: String) throws -> TOMLDocument {
        guard id.hasPrefix(Self.rulePrefix) else { return document }
        return try document.removingTable(["windows", id])
    }

    func moving(id: String, offset: Int) throws -> TOMLDocument {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return document }
        let target = index + offset
        guard rules.indices.contains(target), index != target else { return document }
        // Swap only the two raw managed sections in place, keeping hand-written tables and extra keys intact.
        let firstID = rules[min(index, target)].id
        let secondID = rules[max(index, target)].id
        guard let firstRange = sectionScalarRange(for: ["windows", firstID], in: document),
            let secondRange = sectionScalarRange(for: ["windows", secondID], in: document),
            firstRange.upperBound <= secondRange.lowerBound
        else { return document }
        var scalars = Array(document.text.unicodeScalars)
        var firstSlice = Array(scalars[firstRange])
        var secondSlice = Array(scalars[secondRange])
        // Ensure a section moved earlier from EOF without a trailing newline stays separated from the next header.
        let firstHadTrailingNewline = firstSlice.last == "\n"
        let secondHadTrailingNewline = secondSlice.last == "\n"
        if firstHadTrailingNewline && !secondHadTrailingNewline {
            secondSlice.append("\n")
            firstSlice.removeLast()
        } else if !firstHadTrailingNewline && secondHadTrailingNewline {
            firstSlice.append("\n")
            secondSlice.removeLast()
        }
        scalars.replaceSubrange(secondRange, with: firstSlice)
        scalars.replaceSubrange(firstRange, with: secondSlice)
        return try TOMLDocument(String(String.UnicodeScalarView(scalars)))
    }

    private func sectionScalarRange(for table: [String], in doc: TOMLDocument) -> Range<Int>? {
        guard let header = doc.headers.first(where: { $0.path == table && !$0.isArray }) else { return nil }
        let nextHeaderStart = doc.headers.first { $0.lineStart > header.lineStart }?.lineStart ?? Int.max
        let sectionAssignments = doc.assignments.filter {
            $0.table == table && !$0.inTableArray && $0.lineStart >= header.lineEnd && $0.lineEnd <= nextHeaderStart
        }
        let end = sectionAssignments.last?.lineEnd ?? header.lineEnd
        return header.lineStart..<end
    }

    private func nextRuleID(existing: Set<String>) -> String {
        var index = 1
        while existing.contains("\(Self.rulePrefix)\(index)") {
            index += 1
        }
        return "\(Self.rulePrefix)\(index)"
    }

    private static func parse(id: String, entry: [String: TOMLValue]) -> WindowRule? {
        let bundleID: String
        if case .string(let value) = entry["bundle_id"] {
            bundleID = value
        } else {
            bundleID = ""
        }
        let matcher: WindowRule.Matcher
        let isLiteralTitlePattern: Bool
        if case .string(let identifier) = entry["identifier"], !identifier.isEmpty {
            matcher = .identifier(identifier)
            let rawTitle = if case .string(let t) = entry["title"] { t } else { ".*" }
            isLiteralTitlePattern = rawTitle == ".*" || rawTitle.isEmpty
        } else if case .string(let subrole) = entry["subrole"], !subrole.isEmpty {
            matcher = .subrole(subrole)
            let rawTitle = if case .string(let t) = entry["title"] { t } else { ".*" }
            isLiteralTitlePattern = rawTitle == ".*" || rawTitle.isEmpty
        } else if case .string(let title) = entry["title"], title != ".*", title != "^.*$", !title.isEmpty {
            let titleScalars = title.unicodeScalars
            if titleScalars.first == "^", titleScalars.last == "$", titleScalars.count >= 2 {
                let inner = String(titleScalars.dropFirst().dropLast())
                if let literal = WindowRule.literalFromRegex(inner) {
                    matcher = .exactTitle(literal)
                    isLiteralTitlePattern = true
                } else {
                    matcher = .exactTitle(WindowRule.regexUnescaped(inner))
                    isLiteralTitlePattern = false
                }
            } else if let literal = WindowRule.literalFromRegex(title) {
                matcher = .titleContains(literal)
                isLiteralTitlePattern = true
            } else {
                matcher = .titleContains(WindowRule.regexUnescaped(title))
                isLiteralTitlePattern = false
            }
        } else {
            matcher = .allWindows
            let rawTitle = if case .string(let t) = entry["title"] { t } else { ".*" }
            isLiteralTitlePattern = rawTitle == ".*" || rawTitle.isEmpty
        }
        let placement: WindowRule.Placement?
        if case .boolean(let floating) = entry["floating"] {
            placement = floating ? .float : .keepTiled
        } else {
            placement = nil
        }
        let openInBackground: Bool
        if case .boolean(let dontFocus) = entry["dont_focus"] {
            openInBackground = dontFocus
        } else {
            openInBackground = false
        }
        let display: WindowRule.DisplayTarget? =
            if case .string(let value) = entry["display"] { WindowRule.DisplayTarget(tomlValue: value) } else { nil }
        var rule = WindowRule(
            id: id,
            bundleID: bundleID,
            matcher: matcher,
            placement: placement,
            openInBackground: openInBackground,
            display: display)
        let rawRole: String? = if case .string(let v) = entry["role"] { v } else { nil }
        let rawSubrole: String? = if case .string(let v) = entry["subrole"] { v } else { nil }
        let rawIdentifier: String? = if case .string(let v) = entry["identifier"] { v } else { nil }
        let rawTitlePattern: String = if case .string(let v) = entry["title"] { v } else { ".*" }
        let rawMatch = WindowRule.RawMatch(
            role: rawRole, subrole: rawSubrole, identifier: rawIdentifier, titlePattern: rawTitlePattern)
        let hasNonRoleExtraMatcher =
            rawIdentifier == ""
            || rawSubrole == ""
            || (rawIdentifier != nil && rawSubrole != nil)
            || ((rawIdentifier != nil || rawSubrole != nil) && !rawMatch.isWildcardTitle)
            || !isLiteralTitlePattern
        if !id.hasPrefix(Self.rulePrefix) || hasNonRoleExtraMatcher {
            rule.rawMatch = rawMatch
        } else if let rawRole {
            rule.preservedRole = rawRole
        }
        return rule
    }
}

public enum WindowRuleEdit: Equatable, Sendable {
    case save(WindowRule)
    case remove(id: String)
    case move(id: String, offset: Int)
}
