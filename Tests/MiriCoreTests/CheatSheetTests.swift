import Foundation
import Testing

@testable import MiriCore

@MainActor struct CheatSheetTests {
    private let us = KeyLayout(inputSourceID: "com.apple.keylayout.US")!

    private func defaultShortcuts() throws -> Shortcuts {
        let doc = try DefaultBinding.adding(to: try TOMLDocument(""), layout: us)
        return Shortcuts(document: doc, layout: us)
    }

    @Test func catalogCoversEveryEditableActionWithoutDuplicates() {
        let cataloged = CheatSheetLayout.catalogedActions
        #expect(Set(cataloged).count == cataloged.count)
        #expect(Set(cataloged) == Set(ShortcutAction.editable))
    }

    @Test func defaultBindingsCondenseNumberedJumpsAndDirectionalAliasesIntoThreeColumns() throws {
        let shortcuts = try defaultShortcuts()
        let sheet = CheatSheetLayout.build(shortcuts: shortcuts, layout: us, frontmostBundleID: nil)

        #expect(sheet.columns.map(\.id) == ["navigation_displays", "move_stacks", "size_app"])
        #expect(sheet.columns[0].sections.map(\.id) == ["navigation", "displays"])
        #expect(sheet.columns[1].sections.map(\.id) == ["move", "stacks_floating"])
        #expect(sheet.columns[2].sections.map(\.id) == ["size", "desktops", "app"])

        let navigation = try #require(sheet.columns[0].sections.first { $0.id == "navigation" })
        // 4 directional focus actions + 1 condensed Jump to column 1-9 row + the overview; unbound actions omitted.
        #expect(navigation.entries.count == 6)
        #expect(navigation.entries.last?.id == "overview")
        let focusLeft = try #require(navigation.entries.first { $0.id == "window_focus_west" })
        #expect(
            focusLeft.chordGroups == [
                CheatSheetChordGroup(
                    modifiers: [.control, .option], modifierLabel: "⌃⌥", keyLabels: ["←", "H", "A"])
            ])
        let jump19 = try #require(navigation.entries.first { $0.id == "jump_to_column_1_9" })
        #expect(jump19.title == "Jump to column 1-9")
        #expect(
            jump19.chordGroups == [
                CheatSheetChordGroup(modifiers: [.control, .option], modifierLabel: "⌃⌥", keyLabels: ["1-9"])
            ])
        #expect(!navigation.entries.contains { $0.id == "window_focus_1" })
        #expect(!navigation.entries.contains { $0.id == "window_focus_first" })

        let move = try #require(sheet.columns[1].sections.first { $0.id == "move" })
        let moveFirst = try #require(move.entries.first { $0.id == "window_swap_first" })
        #expect(
            moveFirst.chordGroups == [
                CheatSheetChordGroup(
                    modifiers: [.control, .option, .shift, .command], modifierLabel: "⌃⌥⇧⌘",
                    keyLabels: ["←", "H", "A"])
            ])

        // The actions without a default shortcut stay out.
        let desktops = try #require(sheet.columns[2].sections.first { $0.id == "desktops" })
        #expect(desktops.entries.map(\.title) == ["Previous desktop", "Next desktop", "Jump to desktop 1-9"])
        #expect(desktops.entries.allSatisfy { $0.chordGroups.map(\.modifierLabel) == ["⌃⌥⌘"] })
        #expect(desktops.entries.flatMap(\.chordGroups).map(\.keyLabels) == [["["], ["]"], ["1-9"]])

        let appSection = try #require(sheet.columns[2].sections.first { $0.id == "app" })
        #expect(appSection.entries.map(\.id) == ["app_cheat_sheet", "app_stop"])
        let toggle = try #require(appSection.entries.first { $0.id == "app_cheat_sheet" })
        #expect(
            toggle.chordGroups == [
                CheatSheetChordGroup(modifiers: [.control, .option], modifierLabel: "⌃⌥", keyLabels: ["/"])
            ])
        let stop = try #require(appSection.entries.first { $0.id == "app_stop" })
        #expect(
            stop.chordGroups == [
                CheatSheetChordGroup(modifiers: [.control, .option], modifierLabel: "⌃⌥", keyLabels: ["Q"])
            ])
    }

    @Test func unevenOrPartiallyExcludedNumberedJumpsExpandToActiveIndividualRows() throws {
        var doc = try DefaultBinding.adding(to: try TOMLDocument(""), layout: us)
        // Remove Jump to column 3 so 1..9 is no longer uniform.
        doc = try Shortcuts(document: doc, layout: us).removing(
            Chord([.control, .option], "3"), from: .engine(command: "window_focus_3"))
        let missingThree = CheatSheetLayout.build(
            shortcuts: Shortcuts(document: doc, layout: us), layout: us, frontmostBundleID: nil)
        let navMissingThree = try #require(missingThree.columns[0].sections.first { $0.id == "navigation" })
        #expect(!navMissingThree.entries.contains { $0.id == "jump_to_column_1_9" })
        #expect(navMissingThree.entries.contains { $0.id == "window_focus_1" })
        #expect(!navMissingThree.entries.contains { $0.id == "window_focus_3" })
        #expect(navMissingThree.entries.contains { $0.id == "window_focus_9" })

        // Excluding ctrl+alt-1 for one app hides Jump to column 1 and expands 2..9 for that app only.
        var fullDoc = try DefaultBinding.adding(to: try TOMLDocument(""), layout: us)
        fullDoc = try Shortcuts(document: fullDoc, layout: us).addingExclusion(
            "com.mitchellh.ghostty", for: Chord([.control, .option], "1"))
        let fullShortcuts = Shortcuts(document: fullDoc, layout: us)

        let forGhostty = CheatSheetLayout.build(
            shortcuts: fullShortcuts, layout: us, frontmostBundleID: "com.mitchellh.ghostty")
        let ghosttyNav = try #require(forGhostty.columns[0].sections.first { $0.id == "navigation" })
        #expect(!ghosttyNav.entries.contains { $0.id == "jump_to_column_1_9" })
        #expect(!ghosttyNav.entries.contains { $0.id == "window_focus_1" })
        #expect(ghosttyNav.entries.contains { $0.id == "window_focus_2" })
        #expect(ghosttyNav.entries.contains { $0.id == "window_focus_9" })

        let forSafari = CheatSheetLayout.build(
            shortcuts: fullShortcuts, layout: us, frontmostBundleID: "com.apple.Safari")
        let safariNav = try #require(forSafari.columns[0].sections.first { $0.id == "navigation" })
        #expect(safariNav.entries.contains { $0.id == "jump_to_column_1_9" })
    }

    @Test func hidesExcludedChordsForFrontmostAppAndOmitsActionsWithZeroActiveChords() throws {
        var doc = try DefaultBinding.adding(to: try TOMLDocument(""), layout: us)
        let ghostty = "com.mitchellh.ghostty"
        doc = try Shortcuts(document: doc, layout: us).addingExclusion(ghostty, for: Chord([.control, .option], "h"))
        doc = try Shortcuts(document: doc, layout: us).addingExclusion(ghostty, for: Chord([.control, .option], "a"))
        doc = try Shortcuts(document: doc, layout: us).addingExclusion(ghostty, for: Chord([.control, .option], "c"))
        doc = try Shortcuts(document: doc, layout: us).addingExclusion(
            ghostty, for: DefaultBinding.cheatSheetChord)
        let shortcuts = Shortcuts(document: doc, layout: us)

        let inGhostty = CheatSheetLayout.build(shortcuts: shortcuts, layout: us, frontmostBundleID: ghostty)
        let focusLeft = try #require(
            inGhostty.columns.flatMap(\.sections).flatMap(\.entries).first { $0.id == "window_focus_west" })
        #expect(focusLeft.chordGroups.count == 1)
        #expect(focusLeft.chordGroups[0].keyLabels == ["←"])
        #expect(!inGhostty.columns.flatMap(\.sections).flatMap(\.entries).contains { $0.id == "window_center" })
        #expect(!inGhostty.columns.flatMap(\.sections).flatMap(\.entries).contains { $0.id == "app_cheat_sheet" })

        let inSafari = CheatSheetLayout.build(shortcuts: shortcuts, layout: us, frontmostBundleID: "com.apple.Safari")
        let safariFocusLeft = try #require(
            inSafari.columns.flatMap(\.sections).flatMap(\.entries).first { $0.id == "window_focus_west" })
        #expect(safariFocusLeft.chordGroups[0].keyLabels == ["←", "H", "A"])
        #expect(inSafari.columns.flatMap(\.sections).flatMap(\.entries).contains { $0.id == "window_center" })
        #expect(inSafari.columns.flatMap(\.sections).flatMap(\.entries).contains { $0.id == "app_cheat_sheet" })
    }

    @Test func groupsDistinctModifierSetsSeparatelyWhilePreservingOrder() throws {
        let doc = try TOMLDocument(
            """
            [bindings]
            window_focus_west = ["ctrl+alt-leftarrow", "ctrl+alt-h", "cmd+shift-a", "ctrl+alt-a"]
            [miri]
            stop_shortcut = []
            cheat_sheet_shortcut = []
            """)
        let sheet = CheatSheetLayout.build(
            shortcuts: Shortcuts(document: doc, layout: us), layout: us, frontmostBundleID: nil)
        let entry = try #require(sheet.columns.first?.sections.first?.entries.first)
        #expect(
            entry.chordGroups == [
                CheatSheetChordGroup(
                    modifiers: [.control, .option], modifierLabel: "⌃⌥", keyLabels: ["←", "H", "A"]),
                CheatSheetChordGroup(modifiers: [.shift, .command], modifierLabel: "⇧⌘", keyLabels: ["A"]),
            ])
    }

    @Test func usesKeyboardLayoutAwareKeyLabels() throws {
        let french = try #require(KeyLayout(inputSourceID: "com.apple.keylayout.French"))
        let doc = try TOMLDocument(
            """
            [bindings]
            window_step_shrink = "ctrl+alt-minus"
            [miri]
            stop_shortcut = []
            cheat_sheet_shortcut = []
            """)
        let sheet = CheatSheetLayout.build(
            shortcuts: Shortcuts(document: doc, layout: french), layout: french, frontmostBundleID: nil)
        let entry = try #require(sheet.columns.first?.sections.first?.entries.first)
        #expect(
            entry.chordGroups == [
                CheatSheetChordGroup(modifiers: [.control, .option], modifierLabel: "⌃⌥", keyLabels: [")"])
            ])
    }

    @Test func activeHoldModifiersMatchingHelperDistinguishesModifierLayers() throws {
        let sheet = CheatSheetLayout.build(shortcuts: try defaultShortcuts(), layout: us, frontmostBundleID: nil)
        let allEntries = sheet.columns.flatMap(\.sections).flatMap(\.entries)

        let focusLeft = try #require(allEntries.first { $0.id == "window_focus_west" })
        let moveLeft = try #require(allEntries.first { $0.id == "window_swap_west" })
        let focusDisplayLeft = try #require(allEntries.first { $0.id == "window_focusdisplay_west" })
        let moveFirst = try #require(allEntries.first { $0.id == "window_swap_first" })

        let plain = CheatSheetActiveModifiers(shift: false, command: false)
        let shiftOnly = CheatSheetActiveModifiers(shift: true, command: false)
        let cmdOnly = CheatSheetActiveModifiers(shift: false, command: true)
        let shiftCmd = CheatSheetActiveModifiers(shift: true, command: true)

        #expect(!plain.hasExtraModifiers)
        #expect(shiftOnly.hasExtraModifiers)
        #expect(cmdOnly.hasExtraModifiers)
        #expect(shiftCmd.hasExtraModifiers)
        #expect(plain.label == "⌃⌥")
        #expect(shiftOnly.label == "⌃⌥⇧")
        #expect(cmdOnly.label == "⌃⌥⌘")
        #expect(shiftCmd.label == "⌃⌥⇧⌘")

        #expect(focusLeft.matches(activeHoldModifiers: plain))
        #expect(!focusLeft.matches(activeHoldModifiers: shiftOnly))

        #expect(moveLeft.matches(activeHoldModifiers: shiftOnly))
        #expect(!moveLeft.matches(activeHoldModifiers: plain))
        #expect(!moveLeft.matches(activeHoldModifiers: shiftCmd))

        #expect(focusDisplayLeft.matches(activeHoldModifiers: cmdOnly))
        #expect(!focusDisplayLeft.matches(activeHoldModifiers: shiftCmd))

        #expect(moveFirst.matches(activeHoldModifiers: shiftCmd))
        #expect(!moveFirst.matches(activeHoldModifiers: shiftOnly))
        #expect(!moveFirst.matches(activeHoldModifiers: cmdOnly))
    }

    @Test func omitsEmptySectionsAndColumnsAndOverriddenApplicationShortcuts() throws {
        let emptyDoc = try TOMLDocument("[miri]\nstop_shortcut = []\ncheat_sheet_shortcut = []\n")
        let emptySheet = CheatSheetLayout.build(
            shortcuts: Shortcuts(document: emptyDoc, layout: us), layout: us, frontmostBundleID: nil)
        #expect(emptySheet.isEmpty)
        #expect(emptySheet.columns.isEmpty)

        // Engine binding takes ctrl+alt-slash over Shortcut cheat sheet, so the overridden app row is hidden.
        let overrideDoc = try TOMLDocument(
            """
            [bindings]
            window_center = "ctrl+alt-slash"
            [miri]
            stop_shortcut = []
            """)
        let overrideSheet = CheatSheetLayout.build(
            shortcuts: Shortcuts(document: overrideDoc, layout: us), layout: us, frontmostBundleID: nil)
        let entries = overrideSheet.columns.flatMap(\.sections).flatMap(\.entries)
        #expect(entries.map(\.id) == ["window_center"])
    }

    @Test func stateMachineEnforcesPauseVoiceOverHoldAndToggleInvariants() {
        var machine = CheatSheetStateMachine()

        // Paused blocks both toggle and hold triggers.
        let togglePaused = machine.toggle(isEngineRunning: false)
        #expect(!togglePaused)
        #expect(!machine.isVisible)
        let holdPaused = machine.handleHoldEvent(
            visible: true, shift: false, command: false,
            isEngineRunning: false, holdEnabled: true, isVoiceOverEnabled: false)
        #expect(!holdPaused)
        #expect(!machine.isVisible)

        // VoiceOver blocks hold-⌃⌥ but keeps ⌃⌥/ toggle working.
        let holdVoiceOver = machine.handleHoldEvent(
            visible: true, shift: false, command: false,
            isEngineRunning: true, holdEnabled: true, isVoiceOverEnabled: true)
        #expect(!holdVoiceOver)
        #expect(!machine.isVisible)
        let toggleOpened = machine.toggle(isEngineRunning: true)
        #expect(toggleOpened)
        #expect(machine.mode == .toggle)
        #expect(machine.needsToggleDismissHandlers)
        #expect(!machine.ignoresMouseEvents)

        // Hold visible=false never closes an explicit toggle session.
        let holdOffDuringToggle = machine.handleHoldEvent(
            visible: false, shift: false, command: false,
            isEngineRunning: true, holdEnabled: true, isVoiceOverEnabled: false)
        #expect(!holdOffDuringToggle)
        #expect(machine.mode == .toggle)

        // Second toggle dismisses cleanly.
        let toggleClosed = machine.toggle(isEngineRunning: true)
        #expect(toggleClosed)
        #expect(!machine.isVisible)
        #expect(!machine.needsToggleDismissHandlers)

        // Disabling cheat_sheet_hold blocks hold trigger.
        let holdDisabled = machine.handleHoldEvent(
            visible: true, shift: false, command: false,
            isEngineRunning: true, holdEnabled: false, isVoiceOverEnabled: false)
        #expect(!holdDisabled)
        #expect(!machine.isVisible)

        // Hold opens, updates Shift/Command in-place, and closes immediately on visible=false.
        let holdOpened = machine.handleHoldEvent(
            visible: true, shift: false, command: false,
            isEngineRunning: true, holdEnabled: true, isVoiceOverEnabled: false)
        #expect(holdOpened)
        #expect(machine.mode == .hold(CheatSheetActiveModifiers(shift: false, command: false)))
        #expect(!machine.needsToggleDismissHandlers)
        #expect(machine.ignoresMouseEvents)

        let holdShift = machine.handleHoldEvent(
            visible: true, shift: true, command: false,
            isEngineRunning: true, holdEnabled: true, isVoiceOverEnabled: false)
        #expect(holdShift)
        #expect(machine.mode == .hold(CheatSheetActiveModifiers(shift: true, command: false)))

        let holdReleased = machine.handleHoldEvent(
            visible: false, shift: false, command: false,
            isEngineRunning: true, holdEnabled: true, isVoiceOverEnabled: false)
        #expect(holdReleased)
        #expect(!machine.isVisible)

        // Engine stopping dismisses toggle mode immediately; turning VoiceOver on dismisses hold mode immediately.
        let reopenedToggle = machine.toggle(isEngineRunning: true)
        #expect(reopenedToggle)
        let stoppedDismissed = machine.sync(isEngineRunning: false, holdEnabled: true, isVoiceOverEnabled: false)
        #expect(stoppedDismissed)
        #expect(!machine.isVisible)

        let holdCmd = machine.handleHoldEvent(
            visible: true, shift: false, command: true,
            isEngineRunning: true, holdEnabled: true, isVoiceOverEnabled: false)
        #expect(holdCmd)
        let voDismissed = machine.sync(isEngineRunning: true, holdEnabled: true, isVoiceOverEnabled: true)
        #expect(voDismissed)
        #expect(!machine.isVisible)

        // Pressing toggle while in hold mode deterministically transitions to toggle regardless of event ordering.
        // Ordering A: hold -> toggle() -> hold(visible: false) stays in toggle.
        let holdBeforeToggle = machine.handleHoldEvent(
            visible: true, shift: false, command: false,
            isEngineRunning: true, holdEnabled: true, isVoiceOverEnabled: false)
        #expect(holdBeforeToggle)
        let promotedToToggle = machine.toggle(isEngineRunning: true)
        #expect(promotedToToggle)
        #expect(machine.mode == .toggle)
        #expect(machine.needsToggleDismissHandlers)
        let lateHoldRelease = machine.handleHoldEvent(
            visible: false, shift: false, command: false,
            isEngineRunning: true, holdEnabled: true, isVoiceOverEnabled: false)
        #expect(!lateHoldRelease)
        #expect(machine.mode == .toggle)
        _ = machine.dismiss()

        // Ordering B: hold -> hold(visible: false) -> toggle() also lands in toggle.
        let holdBeforeRelease = machine.handleHoldEvent(
            visible: true, shift: false, command: false,
            isEngineRunning: true, holdEnabled: true, isVoiceOverEnabled: false)
        #expect(holdBeforeRelease)
        let earlyHoldRelease = machine.handleHoldEvent(
            visible: false, shift: false, command: false,
            isEngineRunning: true, holdEnabled: true, isVoiceOverEnabled: false)
        #expect(earlyHoldRelease)
        let toggledAfterRelease = machine.toggle(isEngineRunning: true)
        #expect(toggledAfterRelease)
        #expect(machine.mode == .toggle)
        _ = machine.dismiss()

        // Recording a shortcut suppresses hold events and dismisses any active hold sheet immediately.
        let holdWhileRecording = machine.handleHoldEvent(
            visible: true, shift: false, command: false,
            isEngineRunning: true, holdEnabled: true, isVoiceOverEnabled: false,
            isRecordingShortcut: true)
        #expect(!holdWhileRecording)
        #expect(!machine.isVisible)

        let activeHold = machine.handleHoldEvent(
            visible: true, shift: false, command: false,
            isEngineRunning: true, holdEnabled: true, isVoiceOverEnabled: false,
            isRecordingShortcut: false)
        #expect(activeHold)
        #expect(machine.isVisible)
        let dismissedByRecording = machine.sync(
            isEngineRunning: true, holdEnabled: true, isVoiceOverEnabled: false,
            isRecordingShortcut: true)
        #expect(dismissedByRecording)
        #expect(!machine.isVisible)
    }
}
