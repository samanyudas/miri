import Foundation

/// A user-configured rule under `[windows.miri-rule-*]` that controls placement or background opening
/// for an app or a specific kind of window.
public struct WindowRule: Identifiable, Equatable, Sendable {
    public enum Placement: String, Equatable, Sendable, CaseIterable {
        case float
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

    /// Table key under `[windows.<id>]`, e.g. `"miri-rule-1"`.
    public var id: String
    public var bundleID: String
    public var matcher: Matcher
    public var placement: Placement?
    public var openInBackground: Bool

    public init(
        id: String = "",
        bundleID: String,
        matcher: Matcher,
        placement: Placement? = .float,
        openInBackground: Bool = false
    ) {
        self.id = id
        self.bundleID = bundleID
        self.matcher = matcher
        self.placement = placement
        self.openInBackground = openInBackground
    }

    /// Total specificity matching Paneru's `WindowParams::specificity`.
    public var specificity: Int {
        (bundleID.isEmpty ? 0 : 1) + matcher.kindSpecificity
    }

    /// Whether this rule matches `window`, mirroring Paneru's `Config::find_window_properties`.
    public func matches(_ window: OpenWindowSnapshot) -> Bool {
        if !bundleID.isEmpty && window.bundleID != bundleID { return false }
        switch matcher {
        case .allWindows:
            return true
        case .identifier(let expected):
            return !expected.isEmpty && window.identifier == expected
        case .subrole(let expected):
            return !expected.isEmpty && window.subrole == expected
        case .exactTitle(let expected):
            return window.title == expected
        case .titleContains(let needle):
            return !needle.isEmpty && window.title.contains(needle)
        }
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

    public init(
        id: UInt32,
        pid: pid_t,
        bundleID: String,
        appName: String,
        title: String,
        role: String? = nil,
        subrole: String? = nil,
        identifier: String? = nil,
        isFloating: Bool = false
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
        // Reject document-like titles: untitled docs, paths, file extensions, or title separators ("Doc — App").
        if lower.hasPrefix("untitled") { return false }
        if title.contains("/") || title.contains(" — ") || title.contains(" - ") || title.contains(" – ") {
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
public struct WindowRulePreviewItem: Identifiable, Equatable, Sendable {
    public let window: OpenWindowSnapshot
    public let currentlyFloating: Bool
    public let willFloat: Bool

    public var id: UInt32 { window.id }
    public var willChange: Bool { currentlyFloating != willFloat }
}

/// Reads and edits `[windows.miri-rule-*]` rules in a `TOMLDocument` while preserving Settings order.
public struct WindowRules: Sendable {
    public static let rulePrefix = "miri-rule-"

    public let rules: [WindowRule]
    private let document: TOMLDocument

    init(document: TOMLDocument) {
        self.document = document
        var loaded: [WindowRule] = []
        var seen: Set<String> = []
        guard case .table(let windows) = document.value(at: ["windows"]) else {
            self.rules = []
            return
        }
        // Preserve TOML file order using the parsed section headers so equal-specificity ties match Settings order.
        let orderedNames = document.headers.compactMap { header -> String? in
            guard !header.isArray, header.path.count == 2, header.path[0] == "windows" else { return nil }
            return header.path[1]
        }
        let allNames = orderedNames + windows.keys.sorted().filter { !orderedNames.contains($0) }
        for name in allNames where name.hasPrefix(Self.rulePrefix) && seen.insert(name).inserted {
            guard case .table(let entry) = windows[name],
                let rule = Self.parse(id: name, entry: entry)
            else { continue }
            loaded.append(rule)
        }
        self.rules = loaded
    }

    /// Evaluates the effective placement (`true` = Float, `false` = Keep tiled, `nil` = default) for `window`
    /// across `rules`, using Paneru's specificity-first + Settings-order tie-breaking.
    public static func effectivePlacement(for window: OpenWindowSnapshot, rules: [WindowRule])
        -> WindowRule.Placement?
    {
        let ordered = rules.enumerated()
            .filter { $0.element.matches(window) }
            .sorted { lhs, rhs in
                if lhs.element.specificity != rhs.element.specificity {
                    return lhs.element.specificity > rhs.element.specificity
                }
                return lhs.offset < rhs.offset
            }
        return ordered.compactMap(\.element.placement).first
    }

    /// Lists every open window that matches `candidate` and whether saving `candidate` changes its placement.
    public static func preview(
        saving candidate: WindowRule,
        replacing existingID: String? = nil,
        in existingRules: [WindowRule],
        openWindows: [OpenWindowSnapshot]
    ) -> [WindowRulePreviewItem] {
        var nextRules = existingRules
        if let existingID, let index = nextRules.firstIndex(where: { $0.id == existingID }) {
            nextRules[index] = candidate
        } else {
            nextRules.append(candidate)
        }
        return openWindows.filter { candidate.matches($0) }.map { window in
            let nextPlacement = effectivePlacement(for: window, rules: nextRules)
            let willFloat =
                switch nextPlacement {
                case .float: true
                case .keepTiled: false
                case nil: window.isFloating
                }
            return WindowRulePreviewItem(
                window: window,
                currentlyFloating: window.isFloating,
                willFloat: willFloat)
        }
    }

    func saving(_ rule: WindowRule) throws -> TOMLDocument {
        var updated = rules
        var normalized = rule
        normalized.bundleID = normalized.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.id.isEmpty || !normalized.id.hasPrefix(Self.rulePrefix) {
            normalized.id = nextRuleID(existing: Set(updated.map(\.id)))
        }
        if let index = updated.firstIndex(where: { $0.id == normalized.id }) {
            updated[index] = normalized
        } else {
            updated.append(normalized)
        }
        return try rewriting(updated)
    }

    func removing(id: String) throws -> TOMLDocument {
        let updated = rules.filter { $0.id != id }
        return try rewriting(updated)
    }

    func moving(id: String, offset: Int) throws -> TOMLDocument {
        guard let index = rules.firstIndex(where: { $0.id == id }) else { return document }
        let target = index + offset
        guard rules.indices.contains(target) else { return document }
        var updated = rules
        let item = updated.remove(at: index)
        updated.insert(item, at: target)
        return try rewriting(updated)
    }

    private func rewriting(_ updated: [WindowRule]) throws -> TOMLDocument {
        var result = document
        // Remove all existing Miri-managed user rule tables first, then append in exact Settings order.
        if case .table(let windows) = result.value(at: ["windows"]) {
            for name in windows.keys.sorted() where name.hasPrefix(Self.rulePrefix) {
                result = try result.removingTable(["windows", name])
            }
        }
        for rule in updated {
            let table = ["windows", rule.id]
            if !rule.bundleID.isEmpty {
                result = try result.setting(.string(rule.bundleID), table: table, key: "bundle_id")
            }
            result = try result.setting(.string(rule.titleRegexPattern), table: table, key: "title")
            switch rule.matcher {
            case .identifier(let identifier):
                result = try result.setting(.string(identifier), table: table, key: "identifier")
            case .subrole(let subrole):
                result = try result.setting(.string(subrole), table: table, key: "subrole")
            case .allWindows, .exactTitle, .titleContains:
                break
            }
            if let placement = rule.placement {
                result = try result.setting(.boolean(placement == .float), table: table, key: "floating")
            }
            if rule.openInBackground {
                result = try result.setting(.boolean(true), table: table, key: "dont_focus")
            }
        }
        return result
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
        if case .string(let identifier) = entry["identifier"], !identifier.isEmpty {
            matcher = .identifier(identifier)
        } else if case .string(let subrole) = entry["subrole"], !subrole.isEmpty {
            matcher = .subrole(subrole)
        } else if case .string(let title) = entry["title"], title != ".*", title != "^.*$", !title.isEmpty {
            if title.hasPrefix("^"), title.hasSuffix("$"), title.count >= 2 {
                let inner = String(title.dropFirst().dropLast())
                matcher = .exactTitle(WindowRule.regexUnescaped(inner))
            } else {
                matcher = .titleContains(WindowRule.regexUnescaped(title))
            }
        } else {
            matcher = .allWindows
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
        return WindowRule(
            id: id,
            bundleID: bundleID,
            matcher: matcher,
            placement: placement,
            openInBackground: openInBackground)
    }
}

public enum WindowRuleEdit: Equatable, Sendable {
    case save(WindowRule)
    case remove(id: String)
    case move(id: String, offset: Int)
}
