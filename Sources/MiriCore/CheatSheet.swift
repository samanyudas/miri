import Foundation

/// Active modifier keys held alongside Control-Option while the cheat sheet is shown in hold mode.
public struct CheatSheetActiveModifiers: Equatable, Hashable, Sendable {
    public var shift = false
    public var command = false

    /// True when the user is holding Shift and/or Command on top of Control-Option to highlight that modifier layer.
    public var hasExtraModifiers: Bool { shift || command }

    /// The full modifier set represented by holding Control-Option plus any active Shift or Command keys.
    public var chordModifiers: Set<ChordModifier> {
        var modifiers: Set<ChordModifier> = [.control, .option]
        if shift { modifiers.insert(.shift) }
        if command { modifiers.insert(.command) }
        return modifiers
    }

    /// Formatted modifier glyphs in macOS menu order, e.g. `⌃⌥`, `⌃⌥⇧`, `⌃⌥⌘`, or `⌃⌥⇧⌘`.
    public var label: String {
        KeyLayout.label(for: chordModifiers)
    }
}

/// One or more key labels that share the exact same modifier set on a single cheat sheet row.
public struct CheatSheetChordGroup: Equatable, Hashable, Sendable {
    public let modifiers: Set<ChordModifier>
    /// Formatted modifier glyphs in macOS order, e.g. `⌃⌥` or `⌃⌥⇧⌘`. Empty when a chord has no modifiers.
    public let modifierLabel: String
    /// Layout-aware key labels in binding order, e.g. `["←", "H", "A"]` or `["1-9"]`.
    public let keyLabels: [String]
}

/// One row in the shortcut cheat sheet.
public struct CheatSheetEntry: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let chordGroups: [CheatSheetChordGroup]

    /// True when at least one active chord group on this row uses the exact modifier layer held by the user.
    public func matches(activeHoldModifiers: CheatSheetActiveModifiers) -> Bool {
        let target = activeHoldModifiers.chordModifiers
        return chordGroups.contains { $0.modifiers == target }
    }
}

/// One titled category inside a cheat sheet column.
public struct CheatSheetSection: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let entries: [CheatSheetEntry]
}

/// One vertical column of sections in the cheat sheet HUD.
public struct CheatSheetColumn: Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let sections: [CheatSheetSection]
}

/// Pure, UI-free presentation model for the on-demand shortcut cheat sheet HUD.
///
/// Reflects live configured shortcuts, hides per-app excluded chords for the frontmost app, omits unbound actions,
/// condenses uniform numbered bindings, such as `Jump to column 1`..`9`, into one row, and groups directional aliases
/// that share a modifier set so modifiers are shown once per row.
public struct CheatSheetLayout: Equatable, Sendable {
    public let columns: [CheatSheetColumn]

    public static let empty = CheatSheetLayout(columns: [])

    public var isEmpty: Bool { columns.isEmpty }

    /// Builds a cheat sheet snapshot from `shortcuts`, formatted for `layout` and filtered for `frontmostBundleID`.
    public static func build(
        shortcuts: Shortcuts,
        layout: KeyLayout,
        frontmostBundleID: String?
    ) -> CheatSheetLayout {
        let builtColumns: [CheatSheetColumn] = columnSpecs.compactMap { columnSpec in
            let sections: [CheatSheetSection] = columnSpec.sections.compactMap { sectionSpec in
                let entries = buildEntries(
                    for: sectionSpec.items,
                    shortcuts: shortcuts,
                    layout: layout,
                    frontmostBundleID: frontmostBundleID)
                guard !entries.isEmpty else { return nil }
                return CheatSheetSection(
                    id: sectionSpec.id,
                    title: String(localized: sectionSpec.title),
                    entries: entries)
            }
            guard !sections.isEmpty else { return nil }
            return CheatSheetColumn(id: columnSpec.id, sections: sections)
        }
        return CheatSheetLayout(columns: builtColumns)
    }

    // MARK: - Section catalog

    private enum SectionItem {
        case action(ShortcutAction)
        /// Nine actions, one for each digit, whose commands are `prefix` and the digit.
        case numbered(prefix: String, id: String, title: LocalizedStringResource)
    }

    private struct SectionSpec {
        let id: String
        let title: LocalizedStringResource
        let items: [SectionItem]
    }

    private struct ColumnSpec {
        let id: String
        let sections: [SectionSpec]
    }

    private static func numberedActions(_ prefix: String) -> [ShortcutAction] {
        (1...9).map { .engine(command: "\(prefix)\($0)") }
    }

    private static let columnSpecs: [ColumnSpec] = [
        ColumnSpec(
            id: "navigation_displays",
            sections: [
                SectionSpec(
                    id: "navigation",
                    title: LocalizedStringResource("Navigation"),
                    items: [
                        .action(.engine(command: "window_focus_west")),
                        .action(.engine(command: "window_focus_east")),
                        .action(.engine(command: "window_focus_north")),
                        .action(.engine(command: "window_focus_south")),
                        .numbered(
                            prefix: "window_focus_", id: "jump_to_column_1_9",
                            title: LocalizedStringResource("Jump to column 1-9")),
                        .action(.engine(command: "overview")),
                        .action(.engine(command: "window_focus_first")),
                        .action(.engine(command: "window_focus_last")),
                        .action(.engine(command: "window_focus_previous")),
                        .action(.engine(command: "window_focus_back")),
                        .action(.engine(command: "window_focus_forward")),
                        .action(.engine(command: "window_focus_managed")),
                        .action(.engine(command: "window_focus_unmanaged")),
                    ]
                ),
                SectionSpec(
                    id: "displays",
                    title: LocalizedStringResource("Displays"),
                    items: [
                        .action(.engine(command: "window_focusdisplay_west")),
                        .action(.engine(command: "window_focusdisplay_east")),
                        .action(.engine(command: "window_focusdisplay_north")),
                        .action(.engine(command: "window_focusdisplay_south")),
                        .action(.engine(command: "window_movedisplay_west")),
                        .action(.engine(command: "window_movedisplay_east")),
                        .action(.engine(command: "window_movedisplay_north")),
                        .action(.engine(command: "window_movedisplay_south")),
                        .action(.engine(command: "window_nextdisplay")),
                    ]
                ),
            ]
        ),
        ColumnSpec(
            id: "move_stacks",
            sections: [
                SectionSpec(
                    id: "move",
                    title: LocalizedStringResource("Move"),
                    items: [
                        .action(.engine(command: "window_swap_west")),
                        .action(.engine(command: "window_swap_east")),
                        .action(.engine(command: "window_swap_north")),
                        .action(.engine(command: "window_swap_south")),
                        .action(.engine(command: "window_swap_first")),
                        .action(.engine(command: "window_swap_last")),
                    ]
                ),
                SectionSpec(
                    id: "stacks_floating",
                    title: LocalizedStringResource("Stacks & floating"),
                    items: [
                        .action(.engine(command: "window_stack_west")),
                        .action(.engine(command: "window_stack_east")),
                        .action(.engine(command: "window_unstack_west")),
                        .action(.engine(command: "window_unstack_east")),
                        .action(.engine(command: "window_manage")),
                        .action(.engine(command: "window_raise_floating")),
                    ]
                ),
            ]
        ),
        ColumnSpec(
            id: "size_app",
            sections: [
                SectionSpec(
                    id: "size",
                    title: LocalizedStringResource("Size"),
                    items: [
                        .action(.cyclePresetWidths),
                        .action(.engine(command: "window_resize_shrink")),
                        .action(.engine(command: "window_maximize")),
                        .action(.engine(command: "window_center")),
                        .action(.engine(command: "window_step_grow")),
                        .action(.engine(command: "window_step_shrink")),
                        .action(.engine(command: "window_vertical_step_grow")),
                        .action(.engine(command: "window_vertical_step_shrink")),
                        .action(.engine(command: "window_equalize")),
                        .action(.engine(command: "window_balance")),
                    ]
                ),
                SectionSpec(
                    id: "desktops",
                    title: LocalizedStringResource("Desktops"),
                    items: [
                        .action(.engine(command: "window_virtual_west")),
                        .action(.engine(command: "window_virtual_east")),
                        .numbered(
                            prefix: "window_virtualnum_", id: "jump_to_desktop_1_9",
                            title: LocalizedStringResource("Jump to desktop 1-9")),
                        .action(.engine(command: "window_virtualadd")),
                        .action(.engine(command: "window_virtualclose")),
                        .action(.engine(command: "window_virtualmove_west")),
                        .action(.engine(command: "window_virtualmove_east")),
                        .numbered(
                            prefix: "window_virtualmovenum_", id: "move_window_to_desktop_1_9",
                            title: LocalizedStringResource("Move window to desktop 1-9")),
                        .action(.engine(command: "window_virtualsend_west")),
                        .action(.engine(command: "window_virtualsend_east")),
                        .numbered(
                            prefix: "window_virtualsendnum_", id: "send_window_to_desktop_1_9",
                            title: LocalizedStringResource("Send window to desktop 1-9")),
                    ]
                ),
                SectionSpec(
                    id: "app",
                    title: LocalizedStringResource("App"),
                    items: [
                        .action(.findWindow),
                        .action(.cheatSheet),
                        .action(.stop),
                    ]
                ),
            ]
        ),
    ]

    /// Every action placed in the cheat sheet catalog, exposed for unit tests verifying parity with `ShortcutAction.editable`.
    static let catalogedActions: [ShortcutAction] = columnSpecs.flatMap { column in
        column.sections.flatMap { section in
            section.items.flatMap { item -> [ShortcutAction] in
                switch item {
                case .action(let action): [action]
                case .numbered(let prefix, _, _): numberedActions(prefix)
                }
            }
        }
    }

    // MARK: - Entry construction

    private static func buildEntries(
        for items: [SectionItem],
        shortcuts: Shortcuts,
        layout: KeyLayout,
        frontmostBundleID: String?
    ) -> [CheatSheetEntry] {
        var entries: [CheatSheetEntry] = []
        for item in items {
            switch item {
            case .action(let action):
                if let entry = buildEntry(
                    for: action, shortcuts: shortcuts, layout: layout, frontmostBundleID: frontmostBundleID)
                {
                    entries.append(entry)
                }
            case .numbered(let prefix, let id, let title):
                entries.append(
                    contentsOf: buildNumberedEntries(
                        actions: numberedActions(prefix), id: id, title: title, shortcuts: shortcuts, layout: layout,
                        frontmostBundleID: frontmostBundleID))
            }
        }
        return entries
    }

    private static func buildNumberedEntries(
        actions: [ShortcutAction],
        id: String,
        title: LocalizedStringResource,
        shortcuts: Shortcuts,
        layout: KeyLayout,
        frontmostBundleID: String?
    ) -> [CheatSheetEntry] {
        let perDigit = actions.enumerated().map { index, action in
            (
                digit: index + 1,
                action: action,
                chords: activeChords(for: action, shortcuts: shortcuts, frontmostBundleID: frontmostBundleID)
            )
        }
        if let firstChord = perDigit.first?.chords.first,
            perDigit.allSatisfy({ entry in
                entry.chords.count == 1
                    && entry.chords[0].modifiers == firstChord.modifiers
                    && layout.conflicts(entry.chords[0], Chord(firstChord.modifiers, "\(entry.digit)"))
            })
        {
            let modifiers = firstChord.modifiers
            return [
                CheatSheetEntry(
                    id: id,
                    title: String(localized: title),
                    chordGroups: [
                        CheatSheetChordGroup(
                            modifiers: modifiers,
                            modifierLabel: KeyLayout.label(for: modifiers),
                            keyLabels: ["1-9"])
                    ])
            ]
        }
        return perDigit.compactMap { entry in
            guard !entry.chords.isEmpty else { return nil }
            return CheatSheetEntry(
                id: entryID(for: entry.action),
                title: entry.action.title,
                chordGroups: groupChords(entry.chords, layout: layout))
        }
    }

    private static func buildEntry(
        for action: ShortcutAction,
        shortcuts: Shortcuts,
        layout: KeyLayout,
        frontmostBundleID: String?
    ) -> CheatSheetEntry? {
        let chords = activeChords(for: action, shortcuts: shortcuts, frontmostBundleID: frontmostBundleID)
        guard !chords.isEmpty else { return nil }
        return CheatSheetEntry(
            id: entryID(for: action),
            title: action.title,
            chordGroups: groupChords(chords, layout: layout))
    }

    private static func activeChords(
        for action: ShortcutAction,
        shortcuts: Shortcuts,
        frontmostBundleID: String?
    ) -> [Chord] {
        let candidates: [Chord] =
            switch action {
            case .engine: shortcuts.chords(for: action)
            case .stop, .findWindow, .cheatSheet: shortcuts.chordsToRegister(for: action)
            }
        guard let frontmostBundleID, !frontmostBundleID.isEmpty else { return candidates }
        return candidates.filter { chord in
            !shortcuts.excludedApps(for: chord).contains(frontmostBundleID)
        }
    }

    /// Groups chords sharing the exact same modifier set, preserving first-seen modifier order and key order.
    private static func groupChords(_ chords: [Chord], layout: KeyLayout) -> [CheatSheetChordGroup] {
        var order: [Set<ChordModifier>] = []
        var keysByModifiers: [Set<ChordModifier>: [String]] = [:]
        for chord in chords {
            if keysByModifiers[chord.modifiers] == nil {
                order.append(chord.modifiers)
                keysByModifiers[chord.modifiers] = []
            }
            let keyLabel = layout.keyLabel(for: chord.key)
            if keysByModifiers[chord.modifiers]?.contains(keyLabel) != true {
                keysByModifiers[chord.modifiers, default: []].append(keyLabel)
            }
        }
        return order.compactMap { modifiers in
            guard let labels = keysByModifiers[modifiers], !labels.isEmpty else { return nil }
            return CheatSheetChordGroup(
                modifiers: modifiers,
                modifierLabel: KeyLayout.label(for: modifiers),
                keyLabels: labels)
        }
    }

    private static func entryID(for action: ShortcutAction) -> String {
        switch action {
        case .engine(let command): command
        case .stop: "app_stop"
        case .findWindow: "app_find_window"
        case .cheatSheet: "app_cheat_sheet"
        }
    }
}

/// Active presentation mode of the shortcut cheat sheet HUD.
public enum CheatSheetPresentationMode: Equatable, Sendable {
    case hold(CheatSheetActiveModifiers)
    case toggle
}

/// Pure, deterministic state machine governing hold-`⌃⌥` and toggle (`⌃⌥/`) cheat sheet lifecycle transitions.
public struct CheatSheetStateMachine: Equatable, Sendable {
    public private(set) var mode: CheatSheetPresentationMode?

    public init(mode: CheatSheetPresentationMode? = nil) {
        self.mode = mode
    }

    public var isVisible: Bool { mode != nil }
    public var needsToggleDismissHandlers: Bool { mode == .toggle }
    public var ignoresMouseEvents: Bool {
        if case .hold = mode { return true }
        return false
    }

    /// Handles the toggle shortcut (`⌃⌥/`). Returns whether visibility or mode changed.
    @discardableResult
    public mutating func toggle(isEngineRunning: Bool) -> Bool {
        let previous = mode
        guard isEngineRunning else {
            mode = nil
            return mode != previous
        }
        mode = mode == .toggle ? nil : .toggle
        return mode != previous
    }

    /// Handles an engine `cheat_sheet_hold` event. Returns whether visibility or active modifiers changed.
    @discardableResult
    public mutating func handleHoldEvent(
        visible: Bool,
        shift: Bool,
        command: Bool,
        isEngineRunning: Bool,
        holdEnabled: Bool,
        isVoiceOverEnabled: Bool,
        isRecordingShortcut: Bool = false
    ) -> Bool {
        let previous = mode
        guard visible else {
            if case .hold = mode {
                mode = nil
            }
            return mode != previous
        }
        guard isEngineRunning, holdEnabled, !isVoiceOverEnabled, !isRecordingShortcut else {
            return false
        }
        if case .toggle = mode {
            return false
        }
        mode = .hold(CheatSheetActiveModifiers(shift: shift, command: command))
        return mode != previous
    }

    /// Reconciles live state when engine running state, `cheat_sheet_hold`, VoiceOver, or shortcut recording changes.
    @discardableResult
    public mutating func sync(
        isEngineRunning: Bool,
        holdEnabled: Bool,
        isVoiceOverEnabled: Bool,
        isRecordingShortcut: Bool = false
    ) -> Bool {
        let previous = mode
        guard isEngineRunning else {
            mode = nil
            return mode != previous
        }
        if case .hold = mode, !holdEnabled || isVoiceOverEnabled || isRecordingShortcut {
            mode = nil
        }
        return mode != previous
    }

    /// Dismisses any visible sheet. Returns whether it was previously open.
    @discardableResult
    public mutating func dismiss() -> Bool {
        let wasVisible = mode != nil
        mode = nil
        return wasVisible
    }
}
