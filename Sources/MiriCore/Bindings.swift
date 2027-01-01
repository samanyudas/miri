import Foundation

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
    /// the action is app-owned or postponed. `decisions/keybinding reference.md` names each one and the reason.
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
                ctrlAlt("h", .command), ctrlAlt("a", .command)),
            DefaultBinding(
                LocalizedStringResource("Focus display right"), "window_focusdisplay_east",
                ctrlAlt("rightarrow", .command),
                ctrlAlt("l", .command), ctrlAlt("d", .command)),
            DefaultBinding(
                LocalizedStringResource("Focus display above"), "window_focusdisplay_north",
                ctrlAlt("uparrow", .command),
                ctrlAlt("k", .command), ctrlAlt("w", .command)),
            DefaultBinding(
                LocalizedStringResource("Focus display below"), "window_focusdisplay_south",
                ctrlAlt("downarrow", .command),
                ctrlAlt("j", .command), ctrlAlt("s", .command)),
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
                ctrlAlt("h", .command, .shift), ctrlAlt("a", .command, .shift)),
            DefaultBinding(
                LocalizedStringResource("Move column to last position"), "window_swap_last",
                ctrlAlt("rightarrow", .command, .shift),
                ctrlAlt("l", .command, .shift), ctrlAlt("d", .command, .shift)),
            DefaultBinding(
                LocalizedStringResource("Move column to display above"), "window_movedisplay_north",
                ctrlAlt("uparrow", .command, .shift),
                ctrlAlt("k", .command, .shift), ctrlAlt("w", .command, .shift)),
            DefaultBinding(
                LocalizedStringResource("Move column to display below"), "window_movedisplay_south",
                ctrlAlt("downarrow", .command, .shift),
                ctrlAlt("j", .command, .shift), ctrlAlt("s", .command, .shift)),
            DefaultBinding(
                LocalizedStringResource("Send column to next display"), "window_nextdisplay", ctrlAlt("n")),
            DefaultBinding(LocalizedStringResource("Cycle preset widths forward"), "window_resize", ctrlAlt("r")),
            DefaultBinding(LocalizedStringResource("Cycle preset widths backward"), "window_resize_shrink"),
            // Version 1 offered this as `window_fullwidth`, which the engine still reads as `window_maximize`.
            DefaultBinding(LocalizedStringResource("Maximize or restore window"), "window_maximize", ctrlAlt("f")),
            DefaultBinding(LocalizedStringResource("Center column"), "window_center", ctrlAlt("c")),
            DefaultBinding(
                LocalizedStringResource("Make column wider"), "window_step_grow", ctrlAlt("equal")),
            DefaultBinding(
                LocalizedStringResource("Make column narrower"), "window_step_shrink", ctrlAlt("minus")),
            DefaultBinding(
                LocalizedStringResource("Make window taller"), "window_vertical_step_grow", ctrlAlt("equal", .shift)),
            DefaultBinding(
                LocalizedStringResource("Make window shorter"), "window_vertical_step_shrink",
                ctrlAlt("minus", .shift)),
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
            DefaultBinding(
                LocalizedStringResource("Open or close window overview"), "overview", ctrlAlt("o"), version: 8),
            DefaultBinding(LocalizedStringResource("Focus tiled window"), "window_focus_managed"),
            DefaultBinding(LocalizedStringResource("Focus floating window"), "window_focus_unmanaged"),
            DefaultBinding(LocalizedStringResource("Focus first column"), "window_focus_first"),
            DefaultBinding(LocalizedStringResource("Focus last column"), "window_focus_last"),
            DefaultBinding(LocalizedStringResource("Focus previous window"), "window_focus_previous"),
            DefaultBinding(LocalizedStringResource("Focus back"), "window_focus_back"),
            DefaultBinding(LocalizedStringResource("Focus forward"), "window_focus_forward"),
            DefaultBinding(
                LocalizedStringResource("Move column to display left"), "window_movedisplay_west"),
            DefaultBinding(
                LocalizedStringResource("Move column to display right"), "window_movedisplay_east"),
            DefaultBinding(
                LocalizedStringResource("Previous desktop"), "window_virtual_west", ctrlAlt("leftbracket", .command),
                version: 9),
            DefaultBinding(
                LocalizedStringResource("Next desktop"), "window_virtual_east", ctrlAlt("rightbracket", .command),
                version: 9),
        ]
        + (1...9).map {
            DefaultBinding(
                LocalizedStringResource("Jump to desktop \($0)"), "window_virtualnum_\($0)", ctrlAlt("\($0)", .command),
                version: 9)
        }
        + [
            DefaultBinding(LocalizedStringResource("Add desktop"), "window_virtualadd"),
            DefaultBinding(LocalizedStringResource("Close desktop"), "window_virtualclose"),
            DefaultBinding(LocalizedStringResource("Move window to previous desktop"), "window_virtualmove_west"),
            DefaultBinding(LocalizedStringResource("Move window to next desktop"), "window_virtualmove_east"),
        ]
        + (1...9).map {
            DefaultBinding(LocalizedStringResource("Move window to desktop \($0)"), "window_virtualmovenum_\($0)")
        }
        + [
            DefaultBinding(LocalizedStringResource("Send window to previous desktop"), "window_virtualsend_west"),
            DefaultBinding(LocalizedStringResource("Send window to next desktop"), "window_virtualsend_east"),
        ]
        + (1...9).map {
            DefaultBinding(LocalizedStringResource("Send window to desktop \($0)"), "window_virtualsendnum_\($0)")
        }

    static let currentVersion = table.map(\.version).max() ?? 0

    /// Settings reports each chord of an action first offered in this version or later that another binding holds.
    /// `v0.1.0` shipped at version 7; earlier defaults are already present on every released install.
    static let reportsHeldChordsSince = 7

    /// The default Stop window manager shortcut, used when `[miri].stop_shortcut` is absent. Miri owns Stop instead of
    /// the engine, because the engine's `quit` makes Miri restart the engine (miri#25).
    static let stopChord = ctrlAlt("q")

    /// The default Shortcut cheat sheet toggle shortcut, used when `[miri].cheat_sheet_shortcut` is absent.
    static let cheatSheetChord = ctrlAlt("slash")

    private static func ctrlAlt(_ key: String, _ extra: ChordModifier...) -> Chord {
        Chord(Set([.control, .option] + extra), key)
    }

    /// Adds each default newer than the recorded version whose engine command has no binding, with its free chords.
    ///
    /// A user binding is never changed. A default is offered once, so a binding the user deletes stays deleted.
    /// When the file defines `[bindings]` or `[miri]` in a form Miri does not rewrite, such as an inline table, Miri
    /// leaves the file as it is and records no version, so it offers the defaults again if the user converts the table.
    static func adding(to document: TOMLDocument, layout: KeyLayout = .positional) throws -> TOMLDocument {
        do {
            return try addingEditable(to: document, layout: layout)
        } catch TOMLEditError.notEditable {
            return document
        }
    }

    static let bindingsTable = ["bindings"]
    static let versionKey = "default_bindings_version"
    static let versionPath = ["miri", versionKey]

    private static let rowsByCanonicalCommand: [String: DefaultBinding] = Dictionary(
        table.compactMap { row in EngineCommand.canonical(row.command).map { ($0, row) } },
        uniquingKeysWith: { first, _ in first })

    static func row(for command: String) -> DefaultBinding? {
        rowsByCanonicalCommand[command]
    }

    /// Legacy Paneru commands that cover the same job as a current default. An unversioned file that already binds
    /// one skips adding the replacement default so old and new actions do not duplicate the same job.
    private static let unversionedPredecessors: [String: [String]] = [
        "window_step_grow": ["window_grow"],
        "window_step_shrink": ["window_shrink"],
        "window_vertical_step_grow": ["window_vertical_grow"],
        "window_vertical_step_shrink": ["window_vertical_shrink"],
        "window_focusdisplay_west": ["window_focus_first", "window_focusedge_west"],
        "window_focusdisplay_east": ["window_focus_last", "window_focusedge_east"],
        "window_swap_first": ["window_movedisplay_west", "window_moveedge_west"],
        "window_swap_last": ["window_movedisplay_east", "window_moveedge_east"],
    ]

    private static func addingEditable(to document: TOMLDocument, layout: KeyLayout) throws -> TOMLDocument {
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
        let existing = result.value(at: bindingsTable)
        var taken = takenChords(in: result, layout: layout)
        // Only the file's own bindings count, so two default rows for one engine command both get written.
        let bound = Set(boundCommands(in: existing))
        for row in table
        where row.version > offered && !bound.contains(EngineCommand.canonical(row.command) ?? row.command) {
            if offered == 0,
                let predecessors = unversionedPredecessors[row.command],
                predecessors.contains(where: { bound.contains(EngineCommand.canonical($0) ?? $0) })
            {
                continue
            }
            let free = row.chords.filter { chord in !taken.contains { layout.conflicts($0, chord) } }
            guard !free.isEmpty else { continue }
            taken += free
            result = try result.setting(encoded(free), table: bindingsTable, key: row.command)
        }
        return try result.setting(.integer(Int64(currentVersion)), table: ["miri"], key: versionKey)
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
            if case .table(let entries) = document.value(at: bindingsTable) {
                entries.values.flatMap { parsedChords(in: $0, layout: layout) }
            } else {
                []
            }
        let appChords = ShortcutAction.applicationActions.flatMap { action -> [Chord] in
            guard let key = action.applicationKey, let value = document.value(at: ["miri", key]) else {
                return action.defaultApplicationChords
            }
            return parsedChords(in: value, layout: layout)
        }
        return bindings + appChords
    }

    /// Each bound command in the engine's own spelling, so that an alias such as `window_resize` counts as
    /// `window_grow`. A key the engine rejects keeps its own spelling.
    private static func boundCommands(in bindings: TOMLValue?) -> [String] {
        guard case .table(let entries) = bindings else { return [] }
        return entries.keys.map { EngineCommand.canonical($0) ?? $0 }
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
