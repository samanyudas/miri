import Foundation

/// A modifier key in the engine's chord syntax.
public enum ChordModifier: String, CaseIterable, Comparable, Sendable {
    case control = "ctrl"
    case option = "alt"
    case command = "cmd"
    case shift = "shift"
    case function = "fn"

    /// The engine's side-specific names match either side of the same key, so they count as the generic modifier.
    static func parse(_ name: String) -> ChordModifier? {
        switch name.lowercased() {
        case "ctrl", "lctrl", "rctrl": .control
        case "alt", "lalt", "ralt": .option
        case "cmd", "lcmd", "rcmd": .command
        case "shift", "lshift", "rshift": .shift
        case "fn": .function
        default: nil
        }
    }

    private var sortOrder: Int {
        switch self {
        case .control: 0
        case .option: 1
        case .command: 2
        case .shift: 3
        case .function: 4
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.sortOrder < rhs.sortOrder
    }
}

/// A key press with its modifiers, such as `ctrl+alt-leftarrow`.
public struct Chord: Hashable, Sendable, CustomStringConvertible {
    public let modifiers: Set<ChordModifier>
    /// The engine's key name, such as `h`, `leftarrow`, or `equal`.
    public let key: String

    public init(_ modifiers: Set<ChordModifier>, _ key: String) {
        self.modifiers = modifiers
        self.key = key
    }

    /// Reads a chord in the engine's syntax to find which chords a file already uses.
    ///
    /// This is deliberately more lenient than the engine. It ignores case, so it reads `Ctrl-H` as `ctrl-h` where
    /// the engine rejects the modifier (`vendor/paneru/crates/paneru-engine/src/config.rs`, `parse_modifiers`) and
    /// finds no key named `H` (`keycode_for_key_name`). A near miss therefore still counts as taking its chord, and
    /// Miri adds no second binding for it.
    /// Returns `nil` for text that names no single chord, such as an empty key or an unknown modifier.
    init?(engineText: String) {
        guard let exact = Chord(exactEngineText: engineText) else { return nil }
        self.init(exact.modifiers, Self.keyAliases[exact.key] ?? exact.key)
    }

    /// Like `init(engineText:)`, but keeps a printed character such as `=` as written, because only the keyboard
    /// layout says which key it names. `KeyLayout.conflicts` compares chords read this way.
    init?(exactEngineText engineText: String) {
        guard let (modifierNames, key) = EngineKey.split(engineText), !key.isEmpty else { return nil }
        var modifiers = Set<ChordModifier>()
        for name in modifierNames {
            guard let modifier = ChordModifier.parse(name) else { return nil }
            modifiers.insert(modifier)
        }
        self.init(modifiers, key.lowercased())
    }

    /// The engine's syntax, with modifiers in a fixed order.
    public var description: String {
        let names = modifiers.sorted().map(\.rawValue).joined(separator: "+")
        return names.isEmpty ? key : "\(names)-\(key)"
    }

    /// On a US layout the engine also accepts a key's printed character, so both spellings name the same key.
    private static let keyAliases = [
        "=": "equal", "[": "leftbracket", "]": "rightbracket", ";": "semicolon", "'": "quote", ",": "comma",
        ".": "period", "/": "slash", "\\": "backslash", "`": "grave",
    ]
}

enum BindingInspection {
    case usable(droppedBindingIssue: ConfigurationIssue?)
    case rejected(ConfigurationIssue)

    var issue: ConfigurationIssue? {
        switch self {
        case .usable(let issue): issue
        case .rejected(let issue): issue
        }
    }
}

/// One action in Miri's default shortcut set and the engine command that performs it.
struct DefaultBinding: Sendable {
    /// The action's name in the keybinding reference, in the current locale.
    let action: String
    /// The localization resource for `action`, so search can resolve its title in every shipped language.
    let titleResource: LocalizedStringResource
    /// The engine's `[bindings]` key, which the engine splits on `_` into its command words.
    let command: String
    let chords: [Chord]
    /// The `miri.default_bindings_version` that first offered this default. Later versions add only newer rows.
    /// A row with no chords lists an action that Settings offers without a default shortcut.
    let version: Int

    init(_ titleResource: LocalizedStringResource, _ command: String, _ chords: Chord..., version: Int = 1) {
        self.action = String(localized: titleResource)
        self.titleResource = titleResource
        self.command = command
        self.chords = chords
        self.version = version
    }

    /// The accepted defaults from `decisions/keybinding reference.md` that the pinned engine can perform.
    ///
    /// The reference also lists actions this table leaves unbound, because the engine has no command for them or
    /// the action is app-owned or deferred to v2. `decisions/keybinding reference.md` names each one and the reason.
    static let table: [DefaultBinding] =
        [
            DefaultBinding(
                LocalizedStringResource("Focus column left"), "window_focus_west", ctrlAlt("leftarrow"), ctrlAlt("h"),
                ctrlAlt("a")),
            DefaultBinding(
                LocalizedStringResource("Focus column right"), "window_focus_east", ctrlAlt("rightarrow"),
                ctrlAlt("l"),
                ctrlAlt("d")),
            DefaultBinding(
                LocalizedStringResource("Focus window above within column"), "window_focus_north", ctrlAlt("uparrow"),
                ctrlAlt("k"),
                ctrlAlt("w")),
            DefaultBinding(
                LocalizedStringResource("Focus window below within column"), "window_focus_south", ctrlAlt("downarrow"),
                ctrlAlt("j"),
                ctrlAlt("s")),
            DefaultBinding(
                LocalizedStringResource("Focus display left"), "window_focusdisplay_west",
                ctrlAlt("leftarrow", .command),
                ctrlAlt("h", .command), ctrlAlt("a", .command), version: 5),
            DefaultBinding(
                LocalizedStringResource("Focus display right"), "window_focusdisplay_east",
                ctrlAlt("rightarrow", .command),
                ctrlAlt("l", .command), ctrlAlt("d", .command), version: 5),
            DefaultBinding(
                LocalizedStringResource("Focus display above"), "window_focusdisplay_north",
                ctrlAlt("uparrow", .command),
                ctrlAlt("k", .command), ctrlAlt("w", .command), version: 2),
            DefaultBinding(
                LocalizedStringResource("Focus display below"), "window_focusdisplay_south",
                ctrlAlt("downarrow", .command),
                ctrlAlt("j", .command), ctrlAlt("s", .command), version: 2),
        ]
        + (1...9).map {
            DefaultBinding(LocalizedStringResource("Jump to column \($0)"), "window_focus_\($0)", ctrlAlt("\($0)"))
        }
        + [
            DefaultBinding(
                LocalizedStringResource("Move column left"), "window_swap_west", ctrlAlt("leftarrow", .shift),
                ctrlAlt("h", .shift),
                ctrlAlt("a", .shift)),
            DefaultBinding(
                LocalizedStringResource("Move column right"), "window_swap_east", ctrlAlt("rightarrow", .shift),
                ctrlAlt("l", .shift),
                ctrlAlt("d", .shift)),
            DefaultBinding(
                LocalizedStringResource("Move window up within column"), "window_swap_north",
                ctrlAlt("uparrow", .shift),
                ctrlAlt("k", .shift),
                ctrlAlt("w", .shift)),
            DefaultBinding(
                LocalizedStringResource("Move window down within column"), "window_swap_south",
                ctrlAlt("downarrow", .shift),
                ctrlAlt("j", .shift), ctrlAlt("s", .shift)),
            DefaultBinding(
                LocalizedStringResource("Move column to first position"), "window_swap_first",
                ctrlAlt("leftarrow", .command, .shift),
                ctrlAlt("h", .command, .shift), ctrlAlt("a", .command, .shift), version: 6),
            DefaultBinding(
                LocalizedStringResource("Move column to last position"), "window_swap_last",
                ctrlAlt("rightarrow", .command, .shift),
                ctrlAlt("l", .command, .shift), ctrlAlt("d", .command, .shift), version: 6),
            DefaultBinding(
                LocalizedStringResource("Move column to display above"), "window_movedisplay_north",
                ctrlAlt("uparrow", .command, .shift),
                ctrlAlt("k", .command, .shift), ctrlAlt("w", .command, .shift), version: 2),
            DefaultBinding(
                LocalizedStringResource("Move column to display below"), "window_movedisplay_south",
                ctrlAlt("downarrow", .command, .shift),
                ctrlAlt("j", .command, .shift), ctrlAlt("s", .command, .shift), version: 2),
            DefaultBinding(
                LocalizedStringResource("Send column to next display"), "window_nextdisplay", ctrlAlt("n")),
            DefaultBinding(LocalizedStringResource("Cycle preset widths forward"), "window_resize", ctrlAlt("r")),
            DefaultBinding(LocalizedStringResource("Cycle preset widths backward"), "window_resize_shrink"),
            // Version 1 offered this as `window_fullwidth`, which the engine still reads as `window_maximize`.
            DefaultBinding(LocalizedStringResource("Maximize or restore window"), "window_maximize", ctrlAlt("f")),
            DefaultBinding(LocalizedStringResource("Centre column"), "window_center", ctrlAlt("c")),
            DefaultBinding(
                LocalizedStringResource("Make column wider"), "window_step_grow", ctrlAlt("equal"), version: 2),
            DefaultBinding(
                LocalizedStringResource("Make column narrower"), "window_step_shrink", ctrlAlt("minus"), version: 2),
            DefaultBinding(
                LocalizedStringResource("Make window taller"), "window_vertical_step_grow", ctrlAlt("equal", .shift),
                version: 2),
            DefaultBinding(
                LocalizedStringResource("Make window shorter"), "window_vertical_step_shrink", ctrlAlt("minus", .shift),
                version: 2),
            DefaultBinding(
                LocalizedStringResource("Equalize window heights within column"), "window_equalize", ctrlAlt("0")),
            DefaultBinding(LocalizedStringResource("Equalize column widths"), "window_balance"),
            DefaultBinding(
                LocalizedStringResource("Stack focused window into left column"), "window_stack_west",
                ctrlAlt("leftbracket")),
            DefaultBinding(
                LocalizedStringResource("Stack focused window into right column"), "window_stack_east",
                ctrlAlt("rightbracket")),
            DefaultBinding(
                LocalizedStringResource("Pop focused window out to right"), "window_unstack_east",
                ctrlAlt("rightbracket", .shift)),
            DefaultBinding(
                LocalizedStringResource("Pop focused window out to left"), "window_unstack_west",
                ctrlAlt("leftbracket", .shift)),
            DefaultBinding(LocalizedStringResource("Float or unfloat focused window"), "window_manage", ctrlAlt("t")),
            DefaultBinding(
                LocalizedStringResource("Bring floating windows to front"), "window_raise_floating",
                ctrlAlt("f", .shift), version: 7),
            DefaultBinding(LocalizedStringResource("Focus tiled window"), "window_focus_managed"),
            DefaultBinding(LocalizedStringResource("Focus floating window"), "window_focus_unmanaged"),
            DefaultBinding(LocalizedStringResource("Focus first column"), "window_focus_first"),
            DefaultBinding(LocalizedStringResource("Focus last column"), "window_focus_last"),
            DefaultBinding(LocalizedStringResource("Focus previous window"), "window_focus_previous"),
            DefaultBinding(LocalizedStringResource("Focus back"), "window_focus_back"),
            DefaultBinding(LocalizedStringResource("Focus forward"), "window_focus_forward"),
            DefaultBinding(
                LocalizedStringResource("Move column to display left"), "window_movedisplay_west", version: 2),
            DefaultBinding(
                LocalizedStringResource("Move column to display right"), "window_movedisplay_east", version: 2),
        ]

    static let currentVersion = (table.map(\.version) + changed.map(\.version)).max() ?? 0

    /// Defaults that `version` removed, with the command whose current default replaces each one. `offered` is the
    /// version that first wrote the retired default, so Miri can tell a binding the user deleted from one it never
    /// wrote.
    static let retired: [(command: String, replacement: String, chords: [Chord], offered: Int, version: Int)] = [
        ("window_grow", "window_step_grow", [ctrlAlt("equal")], 1, 2),
        ("window_shrink", "window_step_shrink", [ctrlAlt("minus")], 1, 2),
        ("window_vertical_grow", "window_vertical_step_grow", [ctrlAlt("equal", .shift)], 1, 2),
        ("window_vertical_shrink", "window_vertical_step_shrink", [ctrlAlt("minus", .shift)], 1, 2),
        ("window_focus_first", "window_focusdisplay_west", [ctrlAlt("leftarrow", .command)], 1, 4),
        ("window_focusdisplay_west", "window_focusdisplay_west", [ctrlAlt("a", .command)], 2, 4),
        ("window_focus_last", "window_focusdisplay_east", [ctrlAlt("rightarrow", .command)], 1, 4),
        ("window_focusdisplay_east", "window_focusdisplay_east", [ctrlAlt("d", .command)], 2, 4),
        ("window_swap_first", "window_swap_first", [ctrlAlt("leftarrow", .command, .shift)], 1, 4),
        ("window_movedisplay_west", "window_swap_first", [ctrlAlt("a", .command, .shift)], 2, 4),
        ("window_swap_last", "window_swap_last", [ctrlAlt("rightarrow", .command, .shift)], 1, 4),
        ("window_movedisplay_east", "window_swap_last", [ctrlAlt("d", .command, .shift)], 2, 4),
        (
            "window_focusedge_west", "window_focusdisplay_west",
            [ctrlAlt("leftarrow", .command), ctrlAlt("h", .command), ctrlAlt("a", .command)], 4, 5
        ),
        (
            "window_focusedge_east", "window_focusdisplay_east",
            [ctrlAlt("rightarrow", .command), ctrlAlt("l", .command), ctrlAlt("d", .command)], 4, 5
        ),
        (
            "window_moveedge_west", "window_swap_first",
            [ctrlAlt("leftarrow", .command, .shift), ctrlAlt("h", .command, .shift), ctrlAlt("a", .command, .shift)],
            4, 6
        ),
        (
            "window_moveedge_east", "window_swap_last",
            [ctrlAlt("rightarrow", .command, .shift), ctrlAlt("l", .command, .shift), ctrlAlt("d", .command, .shift)],
            4, 6
        ),
        // Version 5 left each edge-focus action listed with an empty value. Version 6 stops listing the action.
        ("window_focusedge_west", "window_focusdisplay_west", [], 5, 6),
        ("window_focusedge_east", "window_focusdisplay_east", [], 5, 6),
    ]

    /// Defaults whose chords changed in `version`. Version 3 makes `[` mean left and `]` mean right (miri#92).
    /// Version 4 gives every directional action the same chords on the arrow keys, HJKL, and WASD (miri#79).
    static let changed: [(command: String, from: [Chord], to: [Chord], version: Int)] =
        [
            ("window_stack_west", [ctrlAlt("rightbracket")], [ctrlAlt("leftbracket")], 3),
            ("window_stack_east", [ctrlAlt("leftbracket")], [ctrlAlt("rightbracket")], 3),
        ]
        + [
            ("window_focus_west", ["a"]), ("window_focus_east", ["d"]), ("window_focus_north", ["w"]),
            ("window_focus_south", ["s"]), ("window_swap_west", ["a"]), ("window_swap_east", ["d"]),
            ("window_swap_north", ["w"]), ("window_swap_south", ["s"]),
            ("window_focusdisplay_north", ["uparrow", "k"]), ("window_focusdisplay_south", ["downarrow", "j"]),
            ("window_movedisplay_north", ["uparrow", "k"]), ("window_movedisplay_south", ["downarrow", "j"]),
        ].compactMap { command, added in
            guard let to = table.first(where: { $0.command == command })?.chords else { return nil }
            return (command, to.filter { !added.contains($0.key) }, to, 4)
        }

    /// Settings reports each chord of an action first offered in this version or later that another binding holds.
    /// Earlier versions added an action's free chords without a report, and their files keep that behavior.
    static let reportsHeldChordsSince = 4

    /// The default Stop window manager shortcut, used when `[miri].stop_shortcut` is absent. Miri owns Stop instead of
    /// the engine, because the engine's `quit` makes Miri restart the engine (miri#25).
    static let stopChord = ctrlAlt("q")

    private static func ctrlAlt(_ key: String, _ extra: ChordModifier...) -> Chord {
        Chord(Set([.control, .option] + extra), key)
    }

    /// Adds each default newer than the recorded version whose engine command has no binding, with its free chords.
    ///
    /// A user binding is never changed. Miri changes only a retired or changed default that still has the exact value
    /// Miri wrote, and keeps a retired default whose replacement the file already binds. A default is offered once, so
    /// a binding the user deletes stays deleted.
    /// When the file defines `[bindings]` or `[miri]` in a form Miri does not rewrite, such as an inline table, Miri
    /// leaves the file as it is and records no version, so it offers the defaults again if the user converts the table.
    static func adding(to document: TOMLDocument, layout: KeyLayout = .positional) throws -> TOMLDocument {
        do {
            return try addingEditable(to: document, layout: layout)
        } catch TOMLEditError.notEditable {
            return document
        }
    }

    private static func addingEditable(to document: TOMLDocument, layout: KeyLayout) throws -> TOMLDocument {
        let versionPath = ["miri", "default_bindings_version"]
        let offered: Int
        switch document.value(at: versionPath) {
        case nil: offered = 0
        case .integer(let version): offered = Int(clamping: version)
        default:
            throw ConfigurationIssue.invalidValue(
                key: "miri.default_bindings_version",
                message: String(localized: "miri.default_bindings_version must be a whole number."))
        }
        guard offered < currentVersion else { return document }

        var result = document
        let unwanted = replacementsToSkip(in: document, offered: offered)
        let retiring = retired.filter { old in
            offered >= old.offered && old.version > offered
                && document.value(at: ["bindings", old.command]) == encoded(old.chords)
        }
        // A replacement that the file still binds gets no default, so the retired default keeps its chords working.
        let staying = Set(
            boundCommands(in: document.value(at: ["bindings"]), excluding: Set(retiring.map(\.command))))
        for old in retiring
        where old.chords.isEmpty || !staying.contains(EngineCommand.canonical(old.replacement) ?? old.replacement) {
            result = try result.removing(table: ["bindings"], key: old.command)
        }
        result = try changing(in: result, offered: offered, layout: layout)
        let existing = result.value(at: ["bindings"])
        var taken = takenChords(in: result, layout: layout)
        // Only the file's own bindings count, so two default rows for one engine command both get written.
        let bound = Set(boundCommands(in: existing))
        for row in table
        where row.version > offered && !bound.contains(EngineCommand.canonical(row.command) ?? row.command) {
            guard !unwanted.contains(row.command) else { continue }
            let free = row.chords.filter { chord in !taken.contains { layout.conflicts($0, chord) } }
            guard !free.isEmpty else { continue }
            taken += free
            result = try result.setting(encoded(free), table: ["bindings"], key: row.command)
        }
        return try result.setting(.integer(Int64(currentVersion)), table: ["miri"], key: "default_bindings_version")
    }

    /// The replacements for retired defaults that Miri must not add.
    ///
    /// In a recorded version, a replacement is skipped when the user deleted or emptied every retired default it
    /// replaces that Miri had written. A file with no recorded version keeps its bindings, so a replacement is skipped while any
    /// binding it replaces remains, because the two would split the same chords between old and new actions.
    private static func replacementsToSkip(in document: TOMLDocument, offered: Int) -> Set<String> {
        let bound = Set(boundCommands(in: document.value(at: ["bindings"])))
        let pending = Dictionary(grouping: retired.filter { $0.version > offered }, by: \.replacement)
        return Set(
            pending.filter { _, olds in
                if offered == 0 {
                    return olds.contains { bound.contains(EngineCommand.canonical($0.command) ?? $0.command) }
                }
                let written = olds.filter { $0.offered <= offered }
                return !written.isEmpty
                    && written.allSatisfy { [nil, .array([])].contains(document.value(at: ["bindings", $0.command])) }
            }.keys)
    }

    /// Gives each `changed` default newer than `offered` its new chords, but only while the binding still has the
    /// exact value Miri wrote and every chord the change adds is free. Otherwise the binding keeps its value, and
    /// `keptChanges` finds it.
    private static func changing(in document: TOMLDocument, offered: Int, layout: KeyLayout) throws -> TOMLDocument {
        var changes = changed.filter { change in
            offered >= 1 && change.version > offered
                && document.value(at: ["bindings", change.command]) == encoded(change.from)
        }
        // A change whose new chord another binding holds keeps its old chords, which can block another change in turn.
        while true {
            var others = document
            for change in changes { others = try others.removing(table: ["bindings"], key: change.command) }
            let taken = takenChords(in: others, layout: layout)
            let blocked = Set(
                changes.filter { change in
                    added(by: change).contains { chord in taken.contains { layout.conflicts($0, chord) } }
                }.map(\.command))
            guard !blocked.isEmpty else { break }
            changes.removeAll { blocked.contains($0.command) }
        }
        var result = document
        for change in changes {
            result = try result.setting(encoded(change.to), table: ["bindings"], key: change.command)
        }
        return result
    }

    /// The `changed` defaults that `document` records as offered but that still have the exact value Miri wrote
    /// before the change, with the chords the change would have added.
    static func keptChanges(in document: TOMLDocument) -> [(command: String, kept: [Chord], wanted: [Chord])] {
        guard case .integer(let offered) = document.value(at: ["miri", "default_bindings_version"]) else { return [] }
        return changed.filter { change in
            change.version <= offered && document.value(at: ["bindings", change.command]) == encoded(change.from)
        }.map { ($0.command, $0.from, added(by: $0)) }
    }

    private static func added(by change: (command: String, from: [Chord], to: [Chord], version: Int)) -> [Chord] {
        change.to.filter { !change.from.contains($0) }
    }

    static func encoded(_ chords: [Chord]) -> TOMLValue {
        encodedTexts(chords.map(\.description))
    }

    static func encodedTexts(_ texts: [String]) -> TOMLValue {
        texts.count == 1 ? .string(texts[0]) : .array(texts.map(TOMLValue.string))
    }

    static func shortcutTexts(in value: TOMLValue?) -> [String] {
        switch value {
        case .string(let text): [text]
        case .array(let items): items.compactMap { if case .string(let text) = $0 { text } else { nil } }
        default: []
        }
    }

    static func validateShortcutTexts(in value: TOMLValue, path: String) throws(ConfigurationIssue) -> [String] {
        let items: [TOMLValue] = if case .array(let items) = value { items } else { [value] }
        var texts: [String] = []
        for item in items {
            guard case .string(let text) = item else {
                throw .invalidValue(
                    key: path,
                    message: String(localized: "\(path) must be a shortcut string or an array of shortcut strings."))
            }
            texts.append(text)
        }
        return texts
    }

    /// The chords that already belong to an engine or app action.
    private static func takenChords(in document: TOMLDocument, layout: KeyLayout) -> [Chord] {
        let bindings: [Chord] =
            if case .table(let entries) = document.value(at: ["bindings"]) {
                entries.values.flatMap { parsedChords(in: $0, layout: layout) }
            } else {
                []
            }
        let appChords = ShortcutAction.applicationActions.flatMap {
            applicationChords(for: $0, in: document, layout: layout)
        }
        return bindings + appChords
    }

    private static func applicationChords(
        for action: ShortcutAction, in document: TOMLDocument, layout: KeyLayout
    ) -> [Chord] {
        guard let key = action.applicationKey else { return [] }
        guard let value = document.value(at: ["miri", key]) else { return action.defaultApplicationChords }
        return parsedChords(in: value, layout: layout)
    }

    /// Each bound command in the engine's own spelling, so that an alias such as `window_resize` counts as
    /// `window_grow`. A key the engine rejects keeps its own spelling.
    private static func boundCommands(in bindings: TOMLValue?, excluding keys: Set<String> = []) -> [String] {
        guard case .table(let entries) = bindings else { return [] }
        return entries.keys.filter { !keys.contains($0) }.map { EngineCommand.canonical($0) ?? $0 }
    }

    static func inspect(in document: TOMLDocument, layout: KeyLayout = .positional) -> BindingInspection {
        guard let bindings = document.value(at: ["bindings"]) else { return .usable(droppedBindingIssue: nil) }
        guard case .table(let entries) = bindings else {
            return .rejected(
                .invalidValue(key: "bindings", message: String(localized: "bindings must be a table of shortcuts.")))
        }
        var droppedBindingIssue: ConfigurationIssue?
        for (command, value) in entries.sorted(by: { $0.key < $1.key }) {
            let path = "bindings.\(command)"
            let texts: [String]
            do {
                texts = try validateShortcutTexts(in: value, path: path)
            } catch {
                return .rejected(error)
            }
            if !texts.isEmpty && EngineCommand.canonical(command) == nil {
                droppedBindingIssue =
                    droppedBindingIssue
                    ?? .invalidValue(
                        key: path, message: String(localized: "\(path) names a command the engine does not know."))
            }
            for text in texts {
                guard let problem = EngineKey.problem(in: text, layout: layout) else { continue }
                let issue = ConfigurationIssue.invalidValue(key: path, message: "\(path): \(problem.message)")
                switch problem {
                case .unknownKey: droppedBindingIssue = droppedBindingIssue ?? issue
                case .extraDash, .invalidModifier: return .rejected(issue)
                }
            }
        }
        return .usable(droppedBindingIssue: droppedBindingIssue)
    }

    /// A printed character such as `]` names whichever key types it in `layout`, so it keeps its spelling there.
    /// Only a character the layout cannot resolve falls back to its US key name.
    private static func parsedChords(in value: TOMLValue?, layout: KeyLayout) -> [Chord] {
        shortcutTexts(in: value).compactMap { text in
            guard let exact = Chord(exactEngineText: text) else { return nil }
            return layout.keyCode(for: exact.key) == nil ? Chord(engineText: text) : exact
        }
    }
}
