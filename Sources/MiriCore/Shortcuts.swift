import Foundation

/// An action whose shortcuts the Shortcuts settings page edits.
public enum ShortcutAction: Hashable, Sendable {
    /// An engine command in the engine's own spelling, from `EngineCommand.canonical`.
    case engine(command: String)
    /// Stop window manager, which Miri registers itself from `[miri].stop_shortcut`.
    case stop
    case findWindow
    /// Shortcut cheat sheet toggle, which Miri registers itself from `[miri].cheat_sheet_shortcut`.
    case cheatSheet

    /// Miri's actions in the keybinding reference's order, then app actions.
    public static let editable: [ShortcutAction] =
        DefaultBinding.table.map { .engine(command: EngineCommand.canonical($0.command) ?? $0.command) }
        + [.findWindow, .cheatSheet, .stop]

    /// Cycle preset widths forward, which the Layout settings page names below the width presets.
    public static let cyclePresetWidths = ShortcutAction.engine(
        command: EngineCommand.canonical("window_resize") ?? "window_resize_grow")

    static let applicationActions: [ShortcutAction] = ApplicationShortcut.allCases.map {
        switch $0 {
        case .stop: .stop
        case .findWindow: .findWindow
        case .cheatSheet: .cheatSheet
        }
    }

    private var applicationShortcut: ApplicationShortcut? {
        switch self {
        case .engine: nil
        case .stop: .stop
        case .findWindow: .findWindow
        case .cheatSheet: .cheatSheet
        }
    }

    var applicationKey: String? { applicationShortcut?.configKey }

    var defaultApplicationChords: [Chord] { applicationShortcut?.defaultChords ?? [] }

    private static let findWindowTitle = LocalizedStringResource("Find a window")
    private static let cheatSheetTitle = LocalizedStringResource("Shortcut cheat sheet")
    private static let stopTitleResource = LocalizedStringResource("Stop window manager")

    public var title: String {
        switch self {
        case .engine(let command): DefaultBinding.row(for: command)?.action ?? command
        case .stop: String(localized: Self.stopTitleResource)
        case .findWindow: String(localized: Self.findWindowTitle)
        case .cheatSheet: String(localized: Self.cheatSheetTitle)
        }
    }

    var titleResource: LocalizedStringResource? {
        switch self {
        case .engine(let command): DefaultBinding.row(for: command)?.titleResource
        case .stop: Self.stopTitleResource
        case .findWindow: Self.findWindowTitle
        case .cheatSheet: Self.cheatSheetTitle
        }
    }
}

/// The binding that owns a shortcut: a listed action or an unlisted `[bindings]` key.
public enum ShortcutOwner: Hashable, Sendable {
    case action(ShortcutAction)
    case other(String)

    public var title: String {
        switch self {
        case .action(let action): action.title
        case .other(let key): key
        }
    }

    public var action: ShortcutAction? {
        if case .action(let action) = self { action } else { nil }
    }
}

/// Why Miri refused to add a shortcut. The file stays unchanged.
public enum ShortcutRejection: Error, Equatable, Sendable {
    case usedBy(ShortcutOwner)
    case alreadyAssigned
}

/// A default shortcut that an action lacks after an upgrade, because another binding holds it.
public struct KeptDefault: Hashable, Sendable {
    public let action: ShortcutAction
    /// The chords the action kept, which can be none.
    public let kept: [Chord]
    public let wanted: Chord
    public let owner: ShortcutOwner
}

public enum ShortcutEdit: Equatable, Sendable {
    case add(Chord, to: ShortcutAction)
    case remove(Chord, from: ShortcutAction)
    case move(Chord, from: ShortcutAction, to: ShortcutAction)
    case addExclusion(bundleID: String, for: Chord)
    case removeExclusion(bundleID: String, for: Chord)
    case resetToDefaults
}

/// The shortcuts a configuration file assigns, and edits to them that keep every other byte of the file.
///
/// Engine actions live in `[bindings]`, under any key the engine reads as the action's command. Stop lives in
/// `[miri].stop_shortcut`, where an absent key means ⌃⌥Q and an empty array means no shortcut. A chord the engine
/// drops, such as one with an unknown key, does not count, because it presses nothing.
public struct Shortcuts: Sendable {
    /// A binding for an engine command Miri does not list, which the page shows without editing.
    public struct OtherBinding: Hashable, Sendable {
        public let key: String
        public let chords: [Chord]
    }

    let document: TOMLDocument
    let layout: KeyLayout
    /// The file's `[bindings]` keys for each listed command, sorted, so edits go to the spelling the user wrote.
    private let keysByCommand: [String: [String]]
    public let others: [OtherBinding]

    init(document: TOMLDocument, layout: KeyLayout = .positional) {
        self.layout = layout
        self.document = document
        var keysByCommand: [String: [String]] = [:]
        var others: [OtherBinding] = []
        let entries: [String: TOMLValue] =
            if case .table(let entries) = document.value(at: ["bindings"]) { entries } else { [:] }
        for key in entries.keys.sorted() {
            guard let command = EngineCommand.canonical(key) else { continue }
            if DefaultBinding.row(for: command) != nil {
                keysByCommand[command, default: []].append(key)
            } else if let chords = Self.chords(in: entries[key], layout: layout), !chords.isEmpty {
                others.append(OtherBinding(key: key, chords: chords))
            }
        }
        self.keysByCommand = keysByCommand
        self.others = others
    }

    public func chords(for action: ShortcutAction) -> [Chord] {
        switch action {
        case .engine(let command):
            (keysByCommand[command] ?? []).flatMap {
                Self.chords(in: document.value(at: ["bindings", $0]), layout: layout) ?? []
            }
        case .stop, .findWindow, .cheatSheet:
            action.applicationKey.flatMap { document.value(at: ["miri", $0]) }.map {
                Self.chords(in: $0, layout: layout) ?? []
            } ?? action.defaultApplicationChords
        }
    }

    public func owner(of chord: Chord) -> ShortcutOwner? {
        for action in ShortcutAction.editable {
            if chords(for: action).contains(where: { layout.conflicts($0, chord) }) {
                return .action(action)
            }
        }
        if let other = others.first(where: { $0.chords.contains { layout.conflicts($0, chord) } }) {
            return .other(other.key)
        }
        return nil
    }

    public func rejection(adding chord: Chord, to action: ShortcutAction) -> ShortcutRejection? {
        if chords(for: action).contains(where: { layout.conflicts($0, chord) }) { return .alreadyAssigned }
        for other in ShortcutAction.editable where other != action {
            if chords(for: other).contains(where: { layout.conflicts($0, chord) }) { return .usedBy(.action(other)) }
        }
        if let other = others.first(where: { $0.chords.contains { layout.conflicts($0, chord) } }) {
            return .usedBy(.other(other.key))
        }
        return nil
    }

    func applying(_ edit: ShortcutEdit) throws -> TOMLDocument {
        switch edit {
        case .add(let chord, let action):
            return try adding(chord, to: action)
        case .remove(let chord, let action):
            return try removing(chord, from: action)
        case .move(let chord, let owner, let action):
            return try moving(chord, from: owner, to: action)
        case .addExclusion(let bundleID, let chord):
            return try addingExclusion(bundleID, for: chord)
        case .removeExclusion(let bundleID, let chord):
            return try removingExclusion(bundleID, for: chord)
        case .resetToDefaults:
            return try resettingToDefaults()
        }
    }

    func moving(_ chord: Chord, from owner: ShortcutAction, to action: ShortcutAction) throws -> TOMLDocument {
        var cleaned = document
        // The owner can spell the same keys another way, such as `ctrl+alt-[` for `ctrl+alt-leftbracket`.
        for existing in chords(for: owner) where layout.conflicts(existing, chord) {
            cleaned = try Shortcuts(document: cleaned, layout: layout).removing(existing, from: owner)
        }
        return try Shortcuts(document: cleaned, layout: layout).adding(chord, to: action)
    }

    func adding(_ chord: Chord, to action: ShortcutAction) throws -> TOMLDocument {
        if let rejection = rejection(adding: chord, to: action) { throw rejection }
        switch action {
        case .engine(let command):
            guard let key = keysByCommand[command]?.first else {
                return try document.setting(
                    .string(chord.description), table: ["bindings"],
                    key: DefaultBinding.row(for: command)?.command ?? command)
            }
            let texts = DefaultBinding.shortcutTexts(in: document.value(at: ["bindings", key])) + [chord.description]
            return try document.setting(DefaultBinding.encodedTexts(texts), table: ["bindings"], key: key)
        case .stop, .findWindow, .cheatSheet:
            guard let key = action.applicationKey else { return document }
            let texts = chords(for: action).map(\.description) + [chord.description]
            return try document.setting(DefaultBinding.encodedTexts(texts), table: ["miri"], key: key)
        }
    }

    /// Prefix of `[windows.<name>]` rules Miri writes for per-shortcut app exceptions.
    static let exceptionRulePrefix = "miri-shortcut-exception-"

    /// Bundle identifiers of apps excluded from `chord`, sorted.
    public func excludedApps(for chord: Chord) -> [String] {
        guard case .table(let windows) = document.value(at: ["windows"]) else { return [] }
        var excluded: Set<String> = []
        for (name, entry) in windows where name.hasPrefix(Self.exceptionRulePrefix) {
            guard case .string(let bundleID) = entry["bundle_id"],
                let chords = Self.chords(in: entry["bindings_passthrough"], layout: layout),
                chords.contains(where: { layout.conflicts($0, chord) })
            else { continue }
            excluded.insert(bundleID)
        }
        return excluded.sorted()
    }

    func addingExclusion(_ bundleID: String, for chord: Chord) throws -> TOMLDocument {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return document }
        let table = ["windows", Self.exceptionRulePrefix + trimmed]
        let existingTexts = DefaultBinding.shortcutTexts(in: document.value(at: table + ["bindings_passthrough"]))
        let existingChords = existingTexts.compactMap(Chord.init(exactEngineText:))
        if existingChords.contains(where: { layout.conflicts($0, chord) }) {
            return document
        }
        var result = document
        if result.value(at: table + ["title"]) != .string(".*") {
            result = try result.setting(.string(".*"), table: table, key: "title")
        }
        if result.value(at: table + ["bundle_id"]) != .string(trimmed) {
            result = try result.setting(.string(trimmed), table: table, key: "bundle_id")
        }
        let updated = existingTexts + [chord.description]
        return try result.setting(.array(updated.map(TOMLValue.string)), table: table, key: "bindings_passthrough")
    }

    func removingExclusion(_ bundleID: String, for chord: Chord) throws -> TOMLDocument {
        try Self.removingExclusion(bundleID, for: chord, from: document, layout: layout)
    }

    private static func removingExclusion(
        _ bundleID: String, for chord: Chord, from document: TOMLDocument, layout: KeyLayout
    ) throws -> TOMLDocument {
        var matchingTables: [String] = []
        if case .table(let windows) = document.value(at: ["windows"]) {
            for (name, entry) in windows.sorted(by: { $0.key < $1.key })
            where name.hasPrefix(Self.exceptionRulePrefix) {
                if name == Self.exceptionRulePrefix + bundleID
                    || entry["bundle_id"] == .string(bundleID)
                {
                    matchingTables.append(name)
                }
            }
        }
        if matchingTables.isEmpty {
            matchingTables = [Self.exceptionRulePrefix + bundleID]
        }
        var result = document
        for name in matchingTables {
            let table = ["windows", name]
            let existingTexts = DefaultBinding.shortcutTexts(in: result.value(at: table + ["bindings_passthrough"]))
            let kept = existingTexts.filter { text in
                guard let parsed = Chord(exactEngineText: text) else { return true }
                return !layout.conflicts(parsed, chord)
            }
            guard kept.count < existingTexts.count else { continue }
            if kept.isEmpty {
                result = try result.removingTable(table)
            } else {
                result = try result.setting(
                    .array(kept.map(TOMLValue.string)), table: table, key: "bindings_passthrough")
            }
        }
        return result
    }

    /// Removes `chord` from `action`, along with any per-shortcut app exceptions for `chord`.
    /// The last engine chord removes the key, and the last Stop chord leaves `stop_shortcut = []`,
    /// because an absent key means the default.
    func removing(_ chord: Chord, from action: ShortcutAction) throws -> TOMLDocument {
        var result = document
        switch action {
        case .engine(let command):
            for key in keysByCommand[command] ?? [] {
                let texts = DefaultBinding.shortcutTexts(in: result.value(at: ["bindings", key]))
                let kept = texts.filter { Chord(exactEngineText: $0) != chord }
                guard kept.count < texts.count else { continue }
                result =
                    kept.isEmpty
                    ? try result.removing(table: ["bindings"], key: key)
                    : try result.setting(DefaultBinding.encodedTexts(kept), table: ["bindings"], key: key)
            }
        case .stop, .findWindow, .cheatSheet:
            guard let key = action.applicationKey else { return result }
            let kept = chords(for: action).filter { $0 != chord }.map(\.description)
            result = try result.setting(
                kept.isEmpty ? .array([]) : DefaultBinding.encodedTexts(kept), table: ["miri"], key: key)
        }
        for bundleID in excludedApps(for: chord) {
            result = try Self.removingExclusion(bundleID, for: chord, from: result, layout: layout)
        }
        return result
    }

    /// Replaces `[bindings]` with exactly Miri's default set, clears per-shortcut app exceptions, restores the default
    /// Stop shortcut, and records the current defaults version, so a later upgrade offers only newer defaults.
    func resettingToDefaults() throws -> TOMLDocument {
        var result = document
        if case .table(let entries) = document.value(at: ["bindings"]) {
            for key in entries.keys.sorted() {
                result = try result.removing(table: ["bindings"], key: key)
            }
        } else if document.value(at: ["bindings"]) != nil {
            throw TOMLEditError.notEditable(path: "bindings")
        }
        if case .table(let windows) = result.value(at: ["windows"]) {
            for name in windows.keys.sorted() where name.hasPrefix(Self.exceptionRulePrefix) {
                result = try result.removingTable(["windows", name])
            }
        }
        for row in DefaultBinding.table where !row.chords.isEmpty {
            result = try result.setting(DefaultBinding.encoded(row.chords), table: ["bindings"], key: row.command)
        }
        for action in ShortcutAction.applicationActions {
            guard let key = action.applicationKey else { continue }
            result = try result.removing(table: ["miri"], key: key)
        }
        return try result.setting(
            .integer(Int64(DefaultBinding.currentVersion)), table: ["miri"], key: DefaultBinding.versionKey)
    }

    /// Each changed default that kept its old chords, and each chord of a version 4 or later action that
    /// another binding holds.
    func keptDefaults() -> [KeptDefault] {
        func owner(of chord: Chord, for action: ShortcutAction) -> ShortcutOwner? {
            guard case .usedBy(let owner) = rejection(adding: chord, to: action) else {
                return nil
            }
            return owner
        }
        let changes = DefaultBinding.keptChanges(in: document).compactMap { change -> KeptDefault? in
            let action = ShortcutAction.engine(command: EngineCommand.canonical(change.command) ?? change.command)
            return change.wanted.lazy.compactMap { chord in
                owner(of: chord, for: action).map {
                    KeptDefault(action: action, kept: change.kept, wanted: chord, owner: $0)
                }
            }.first
        }
        guard case .integer(let offered) = document.value(at: DefaultBinding.versionPath) else {
            return changes
        }
        let additions = DefaultBinding.table.filter {
            $0.version >= DefaultBinding.reportsHeldChordsSince && $0.version <= offered
        }.flatMap { row -> [KeptDefault] in
            let action = ShortcutAction.engine(command: EngineCommand.canonical(row.command) ?? row.command)
            let kept = chords(for: action)
            return row.chords.filter { chord in !kept.contains { layout.conflicts($0, chord) } }.compactMap { chord in
                owner(of: chord, for: action).map {
                    KeptDefault(action: action, kept: kept, wanted: chord, owner: $0)
                }
            }
        }
        return changes + additions
    }

    /// An engine binding takes the key press first, then Stop, then Find a window, then Shortcut cheat sheet.
    func chordsToRegister(for action: ShortcutAction) -> [Chord] {
        let engineChords =
            keysByCommand.values.joined().flatMap {
                Self.chords(in: document.value(at: ["bindings", $0]), layout: layout) ?? []
            }
            + others.flatMap(\.chords)
        let reserved: [Chord] =
            switch action {
            case .engine: []
            case .stop: engineChords
            case .findWindow: engineChords + chords(for: .stop)
            case .cheatSheet: engineChords + chords(for: .stop) + chords(for: .findWindow)
            }
        return chords(for: action).filter { chord in !reserved.contains { layout.conflicts($0, chord) } }
    }

    static func applicationShortcutIssue(
        _ action: ShortcutAction, in document: TOMLDocument, layout: KeyLayout = .positional
    ) -> ConfigurationIssue? {
        guard let name = action.applicationKey, let value = document.value(at: ["miri", name]) else { return nil }
        let key = "miri.\(name)"
        let texts: [String]
        do {
            texts = try DefaultBinding.validateShortcutTexts(in: value, path: key)
        } catch {
            return error
        }
        for text in texts {
            if let problem = EngineKey.problem(in: text, layout: layout) {
                return .invalidValue(key: key, message: "\(key): \(problem.message)")
            }
        }
        return nil
    }

    /// The chords a binding value names, skipping text the engine drops. Returns `nil` for a value that is not a
    /// string or an array of strings.
    private static func chords(in value: TOMLValue?, layout: KeyLayout) -> [Chord]? {
        switch value {
        case .string, .array:
            DefaultBinding.shortcutTexts(in: value)
                .filter { EngineKey.problem(in: $0, layout: layout) == nil }
                .compactMap(Chord.init(exactEngineText:))
        default: nil
        }
    }
}

/// Resolved Carbon hot-key identity for an application shortcut (`Stop` or `Find a Window`),
/// used to skip redundant `UnregisterEventHotKey` / `RegisterEventHotKey` calls when bindings stay unchanged.
public struct ApplicationShortcutRegistration: Equatable, Sendable {
    public let keyCode: UInt32
    public let modifiers: Set<ChordModifier>

    public init?(chord: Chord, layout: KeyLayout) {
        guard !chord.modifiers.contains(.function), let keyCode = layout.keyCode(for: chord.key) else { return nil }
        self.keyCode = UInt32(keyCode)
        self.modifiers = chord.modifiers
    }
}
