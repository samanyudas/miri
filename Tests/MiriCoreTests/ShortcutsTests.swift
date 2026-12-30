import Foundation
import Testing

@testable import MiriCore

@MainActor struct KeyLayoutTests {
    nonisolated private static let ids = ["US", "French", "German", "Dvorak"]

    private func layout(_ name: String) throws -> KeyLayout {
        try #require(KeyLayout(inputSourceID: "com.apple.keylayout.\(name)"))
    }

    @Test func azertyNamesKeysByTheirCharacters() throws {
        let azerty = try layout("French")
        #expect(azerty.name(for: 0) == "q")
        #expect(azerty.keyCode(for: "a") == 12)
        // The top row types symbols without Shift.
        #expect(azerty.name(for: 18) == "&")
        // The US equal position types "-", which would split the chord text, so Miri writes its position name.
        #expect(azerty.name(for: 24) == "equal")
        #expect(azerty.keyCode(for: "equal") == 24)
        // The engine's "minus" always means the US minus position, which types ")" on AZERTY.
        #expect(azerty.keyCode(for: "minus") == 27)
        #expect(azerty.name(for: 27) == ")")
        #expect(azerty.name(for: 22) == "§")
    }

    @Test func azertyDigitNamesPressTheTopRow() throws {
        let azerty = try layout("French")
        // Only the keypad types digits without Shift, and the digit names still press the top row.
        #expect(azerty.keyCode(for: "1") == 18)
        #expect(azerty.keyCode(for: "0") == 29)
        #expect(azerty.keyCode(for: "keypad1") == 83)
        #expect(azerty.name(for: 83) == "keypad1")
        #expect(azerty.conflicts(Chord([.control, .option], "1"), Chord([.control, .option], "&")))
        #expect(!azerty.conflicts(Chord([.control, .option], "1"), Chord([.control, .option], "keypad1")))
        // A character that only a keypad key types still names that key.
        #expect(azerty.keyCode(for: "*") == 67)
    }

    @Test func qwertzAndDvorakNameKeysByTheirCharacters() throws {
        let qwertz = try layout("German")
        #expect(qwertz.name(for: 16) == "z")
        #expect(qwertz.keyCode(for: "y") == 6)
        let dvorak = try layout("Dvorak")
        #expect(dvorak.name(for: 40) == "t")
        #expect(dvorak.keyCode(for: "h") == 38)
    }

    @Test func aKeyWhoseCharacterAnEarlierKeyTypesFallsBackToItsPosition() throws {
        // Keypad minus types "-", like the US minus key, which comes first in the engine's table.
        #expect(try layout("US").name(for: 78) == "keypadminus")
        #expect(try layout("US").name(for: 27) == "minus")
    }

    @Test(arguments: ids)
    func everyNamedKeyReadsBackAsTheSameKey(id: String) throws {
        let layout = try layout(id)
        for code in EngineKey.layoutKeys.map(\.code) {
            let name = try #require(layout.name(for: code), "code \(code)")
            #expect(layout.keyCode(for: name) == code, "\(id) \(name)")
        }
    }

    @Test func labelsFollowMacOSOrder() throws {
        let us = try layout("US")
        #expect(us.label(for: Chord([.control, .option], "leftarrow")) == "⌃⌥←")
        #expect(us.label(for: Chord([.shift, .option, .control], "h")) == "⌃⌥⇧H")
        #expect(us.label(for: Chord([.command, .shift, .option, .control], "rightarrow")) == "⌃⌥⇧⌘→")
        #expect(us.label(for: Chord([.control, .option], "equal")) == "⌃⌥=")
        #expect(us.label(for: Chord([.command], "space")) == "⌘Space")
        #expect(us.label(for: Chord([.control], "f2")) == "⌃F2")
        #expect(try layout("French").label(for: Chord([.control, .option], "minus")) == "⌃⌥)")
        #expect(try layout("French").label(for: Chord([.control, .option], "1")) == "⌃⌥&")
        #expect(try layout("French").label(for: Chord([.control, .option], "keypad1")) == "⌃⌥Keypad 1")
        #expect(KeyLayout.isolated("⌃⌥") == "\u{200E}⌃⌥\u{200E}")
    }

    @Test func chordsConflictWhenTheyPressTheSameKeys() throws {
        let us = try layout("US")
        #expect(us.conflicts(Chord([.control, .option], "="), Chord([.control, .option], "equal")))
        #expect(!us.conflicts(Chord([.control, .option], "="), Chord([.control, .option, .shift], "equal")))
        let azerty = try layout("French")
        #expect(!azerty.conflicts(Chord([.control], "="), Chord([.control], "equal")))
        #expect(azerty.conflicts(Chord([.control], "-"), Chord([.control], "equal")))
    }
}

@MainActor struct ShortcutsTests {
    private let us = KeyLayout(inputSourceID: "com.apple.keylayout.US")!
    private let focusWest = ShortcutAction.engine(command: "window_focus_west")
    private let resize = ShortcutAction.cyclePresetWidths

    private func shortcuts(_ text: String) throws -> Shortcuts {
        Shortcuts(document: try TOMLDocument(text), layout: us)
    }

    @Test func readsChordsUnderAnySpellingAndStopsDefault() throws {
        let file = try shortcuts(
            """
            [bindings]
            window_focus_west = ["ctrl+alt-leftarrow", "ctrl + alt - h"]
            window_grow = "ctrl+alt-r"
            window_virtual_2 = "ctrl+alt+cmd-2"
            """)
        #expect(
            file.chords(for: focusWest) == [Chord([.control, .option], "leftarrow"), Chord([.control, .option], "h")])
        #expect(file.chords(for: resize) == [Chord([.control, .option], "r")])
        #expect(file.chords(for: .stop) == [Chord([.control, .option], "q")])
        #expect(
            file.others == [
                Shortcuts.OtherBinding(key: "window_virtual_2", chords: [Chord([.control, .option, .command], "2")])
            ])
    }

    @Test func rejectsAChordAnotherActionUsesAndLeavesTheFileUnchanged() throws {
        let text = "[bindings]\nwindow_focus_west = \"ctrl+alt-h\"\nwindow_center = \"ctrl+alt-c\"\n"
        let file = try shortcuts(text)
        #expect(throws: ShortcutRejection.usedBy(.action(focusWest))) {
            try file.adding(Chord([.control, .option], "h"), to: .engine(command: "window_center"))
        }
        #expect(throws: ShortcutRejection.alreadyAssigned) {
            try file.adding(Chord([.control, .option], "h"), to: focusWest)
        }
        #expect(throws: ShortcutRejection.usedBy(.action(.stop))) {
            try file.adding(Chord([.control, .option], "q"), to: focusWest)
        }
        #expect(file.document.text == text)
    }

    @Test func aPrintedCharacterConflictsWithItsKeyName() throws {
        let file = try shortcuts("[bindings]\nwindow_step_grow = \"ctrl+alt-equal\"\n")
        #expect(throws: ShortcutRejection.usedBy(.action(.engine(command: "window_step_grow")))) {
            try file.adding(Chord([.control, .option], "="), to: focusWest)
        }
    }

    @Test func rejectsAChordACommandOutsideMirisListUses() throws {
        let file = try shortcuts("[bindings]\nwindow_virtual_2 = \"ctrl+alt+cmd-2\"\n")
        #expect(throws: ShortcutRejection.usedBy(.other("window_virtual_2"))) {
            try file.adding(Chord([.control, .option, .command], "2"), to: focusWest)
        }
    }

    @Test func aHyperKeyChordSavesAndReadsBackUnchanged() throws {
        let hyper: Set<ChordModifier> = [.control, .option, .shift, .command]
        let text = "[bindings]\nwindow_swap_first = \"ctrl+alt+cmd+shift-h\"\n"
        let file = try shortcuts(text)
        #expect(throws: ShortcutRejection.usedBy(.action(.engine(command: "window_swap_first")))) {
            try file.adding(Chord(hyper, "h"), to: focusWest)
        }
        let added = try file.adding(Chord(hyper, "u"), to: focusWest)
        #expect(added.text == text + "window_focus_west = \"ctrl+alt+cmd+shift-u\"\n")
        #expect(Shortcuts(document: added, layout: us).chords(for: focusWest) == [Chord(hyper, "u")])
        #expect(us.label(for: Chord(hyper, "u")) == "⌃⌥⇧⌘U")
    }

    @Test func addsToTheKeySpellingTheFileUses() throws {
        let file = try shortcuts("[bindings]\nwindow_grow = \"ctrl+alt-r\" # cycle\n")
        let result = try file.adding(Chord([.control, .option, .shift], "r"), to: resize)
        #expect(result.text == "[bindings]\nwindow_grow = [\"ctrl+alt-r\", \"ctrl+alt+shift-r\"] # cycle\n")
    }

    @Test func createsAnAbsentKeyWithMirisCommandName() throws {
        let file = try shortcuts("[options]\nfocus_follows_mouse = true\n")
        let result = try file.adding(Chord([.control, .option], "r"), to: resize)
        #expect(result.text == "[options]\nfocus_follows_mouse = true\n\n[bindings]\nwindow_resize = \"ctrl+alt-r\"\n")
    }

    @Test func addsAndRemovesStopShortcuts() throws {
        let added = try shortcuts("[miri]\ninner_gap = 8\n").adding(
            Chord([.control, .command], "s"), to: .stop)
        #expect(added.text == "[miri]\ninner_gap = 8\nstop_shortcut = [\"ctrl+alt-q\", \"ctrl+cmd-s\"]\n")
        let one = try Shortcuts(document: added).removing(Chord([.control, .option], "q"), from: .stop)
        #expect(one.text == "[miri]\ninner_gap = 8\nstop_shortcut = \"ctrl+cmd-s\"\n")
        let none = try Shortcuts(document: one).removing(Chord([.control, .command], "s"), from: .stop)
        #expect(none.text == "[miri]\ninner_gap = 8\nstop_shortcut = []\n")
        #expect(Shortcuts(document: none).chords(for: .stop) == [])
    }

    @Test func pickerShortcutPersistsAndResetsWithoutTakingTheStopShortcut() throws {
        let original = try shortcuts("[miri]\ninner_gap = 8\n")
        let chord = Chord([.control, .command], "p")
        #expect(original.chordsToRegister(for: .findWindow).isEmpty)
        #expect(original.rejection(adding: DefaultBinding.stopChord, to: .findWindow) == .usedBy(.action(.stop)))
        let added = try Shortcuts(document: original.adding(chord, to: .findWindow))
        #expect(added.chordsToRegister(for: .findWindow) == [chord])
        #expect(added.chordsToRegister(for: .stop) == [DefaultBinding.stopChord])
        let reset = try Shortcuts(document: added.resettingToDefaults())
        #expect(reset.chordsToRegister(for: .findWindow).isEmpty)
    }

    @Test func cheatSheetShortcutDefaultsToCtrlAltSlashAndFollowsPrecedence() throws {
        let original = try shortcuts("[miri]\ninner_gap = 8\n")
        #expect(original.chords(for: .cheatSheet) == [DefaultBinding.cheatSheetChord])
        #expect(original.chordsToRegister(for: .cheatSheet) == [DefaultBinding.cheatSheetChord])
        #expect(
            original.rejection(adding: DefaultBinding.cheatSheetChord, to: focusWest)
                == .usedBy(.action(.cheatSheet)))

        // Removing the default writes an empty array so it stays unbound across reloads.
        let unboundDoc = try original.removing(DefaultBinding.cheatSheetChord, from: .cheatSheet)
        #expect(unboundDoc.text.contains("cheat_sheet_shortcut = []\n"))
        #expect(Shortcuts(document: unboundDoc, layout: us).chords(for: .cheatSheet).isEmpty)

        // Resetting restores the default by removing the custom [miri].cheat_sheet_shortcut key.
        let resetDoc = try Shortcuts(document: unboundDoc, layout: us).resettingToDefaults()
        #expect(resetDoc.value(at: ["miri", "cheat_sheet_shortcut"]) == nil)
        #expect(Shortcuts(document: resetDoc, layout: us).chords(for: .cheatSheet) == [DefaultBinding.cheatSheetChord])

        // Precedence: engine > stop > findWindow > cheatSheet.
        let precedence = try shortcuts(
            """
            [bindings]
            window_center = "ctrl+alt-1"
            [miri]
            stop_shortcut = "ctrl+alt-2"
            find_window_shortcut = "ctrl+alt-3"
            cheat_sheet_shortcut = ["ctrl+alt-1", "ctrl+alt-2", "ctrl+alt-3", "ctrl+alt-slash"]
            """)
        #expect(precedence.chordsToRegister(for: .cheatSheet) == [DefaultBinding.cheatSheetChord])

        let badIssue = Shortcuts.applicationShortcutIssue(
            .cheatSheet, in: try TOMLDocument("[miri]\ncheat_sheet_shortcut = 42\n"))
        guard case .invalidValue(let key, _) = badIssue else {
            Issue.record("expected invalidValue for cheat_sheet_shortcut, got \(String(describing: badIssue))")
            return
        }
        #expect(key == "miri.cheat_sheet_shortcut")
    }

    @Test func removingTheLastChordRemovesTheKey() throws {
        let file = try shortcuts(
            "[bindings]\nwindow_focus_west = [\"ctrl+alt-leftarrow\", \"ctrl+alt-h\"]\nquit = \"f5\"\n")
        let one = try file.removing(Chord([.control, .option], "leftarrow"), from: focusWest)
        #expect(one.text == "[bindings]\nwindow_focus_west = \"ctrl+alt-h\"\nquit = \"f5\"\n")
        let none = try Shortcuts(document: one).removing(Chord([.control, .option], "h"), from: focusWest)
        #expect(none.text == "[bindings]\nquit = \"f5\"\n")
    }

    @Test func resetReplacesBindingsAndKeepsEverythingElse() throws {
        let original = """
            # My notes.
            [options]
            focus_follows_mouse = true # keep

            [bindings]
            # Custom set.
            window_grow = "ctrl+alt-g"
            window_focus_west = "cmd-h"

            [miri]
            stop_shortcut = []
            default_bindings_version = 1
            inner_gap = 12
            """
        let result = try shortcuts(original).resettingToDefaults()
        #expect(result.text.hasPrefix("# My notes.\n[options]\nfocus_follows_mouse = true # keep\n"))
        #expect(result.text.contains("# Custom set.\n"))
        #expect(result.value(at: ["miri", "inner_gap"]) == .integer(12))
        #expect(result.value(at: ["miri", "stop_shortcut"]) == nil)
        #expect(
            result.value(at: ["miri", "default_bindings_version"]) == .integer(Int64(DefaultBinding.currentVersion)))
        #expect(result.value(at: ["bindings", "window_grow"]) == nil)
        #expect(
            result.value(at: ["bindings", "window_focus_west"])
                == .array([.string("ctrl+alt-leftarrow"), .string("ctrl+alt-h"), .string("ctrl+alt-a")]))
        #expect(result.value(at: ["bindings", "window_resize"]) == .string("ctrl+alt-r"))
    }

    @Test func resetRefusesABindingsTableMiriCannotEdit() throws {
        let file = try shortcuts("bindings = { quit = \"f5\" }\n")
        #expect(throws: TOMLEditError.notEditable(path: "bindings.quit")) { try file.resettingToDefaults() }
    }

    @Test(arguments: [
        "stop_shortcut = 1",
        "stop_shortcut = [\"ctrl+alt-q\", true]",
        "stop_shortcut = \"ctrl+alt-lefarrow\"",
        "stop_shortcut = \"ctrl+alt-?\"",
        "stop_shortcut = [\"hyper-q\"]",
    ])
    func reportsAStopShortcutMiriCannotRead(line: String) throws {
        let issue = Shortcuts.applicationShortcutIssue(.stop, in: try TOMLDocument("[miri]\n\(line)\n"))
        guard case .invalidValue(let key, let text) = issue else {
            Issue.record("expected an invalid value, got \(String(describing: issue))")
            return
        }
        #expect(key == "miri.stop_shortcut")
        #expect(!text.isEmpty)
    }

    @Test func acceptsStopShortcutsMiriReads() throws {
        for line in [
            "stop_shortcut = []", "stop_shortcut = \"ctrl+cmd-s\"", "stop_shortcut = [\"ctrl+alt-q\", \"f5\"]",
        ] {
            #expect(
                Shortcuts.applicationShortcutIssue(.stop, in: try TOMLDocument("[miri]\n\(line)\n")) == nil, "\(line)")
        }
    }

    @Test func anEngineBindingOnAStopChordWins() throws {
        let file = try shortcuts(
            "[bindings]\nwindow_step_grow = \"ctrl+alt-=\"\n[miri]\nstop_shortcut = [\"ctrl+alt-equal\", \"ctrl+cmd-s\"]\n"
        )
        #expect(file.chordsToRegister(for: .stop) == [Chord([.control, .command], "s")])
    }

    @Test func findWindowYieldsToStopAndEngineBindings() throws {
        let file = try shortcuts(
            "[miri]\nstop_shortcut = \"ctrl+alt-q\"\nfind_window_shortcut = [\"ctrl+alt-q\", \"ctrl+alt-k\"]\n"
                + "[bindings]\nwindow_focus_west = \"ctrl+alt-k\"\n")
        #expect(file.chordsToRegister(for: .stop) == [Chord([.control, .option], "q")])
        #expect(file.chordsToRegister(for: .findWindow).isEmpty)
    }

    @Test func unknownCommandsAreIgnoredByOthersAndStopOwnership() throws {
        let file = try shortcuts("[bindings]\nwindow_missing = \"ctrl+alt-q\"\n")
        #expect(file.others.isEmpty)
        #expect(file.chordsToRegister(for: .stop) == [DefaultBinding.stopChord])
    }

    @Test func applyingMoveAndComputingKeptDefaultsDirectly() throws {
        let initial = try shortcuts(
            """
            [bindings]
            window_step_grow = "ctrl+alt-="
            window_center = "ctrl+alt+shift-f"
            [miri]
            default_bindings_version = \(DefaultBinding.currentVersion)
            """)
        let kept = initial.keptDefaults()
        #expect(
            kept == [
                KeptDefault(
                    action: .engine(command: "window_raise_floating"), kept: [],
                    wanted: Chord([.control, .option, .shift], "f"),
                    owner: .action(.engine(command: "window_center")))
            ])

        let movedDoc = try initial.applying(
            .move(
                Chord([.control, .option], "equal"), from: .engine(command: "window_step_grow"),
                to: .engine(command: "window_maximize")))
        let moved = Shortcuts(document: movedDoc, layout: us)
        #expect(moved.chords(for: .engine(command: "window_step_grow")).isEmpty)
        #expect(moved.chords(for: .engine(command: "window_maximize")) == [Chord([.control, .option], "equal")])
    }
}

@MainActor struct ShortcutStoreTests {
    private let temp: TempDirectory
    private var url: URL { temp.child("config.toml") }
    private let us = KeyLayout(inputSourceID: "com.apple.keylayout.US")!

    init() throws {
        temp = try TempDirectory(prefix: "miri-shortcuts")
    }

    private func store(_ original: String, layout: KeyLayout? = nil) throws -> ConfigurationStore {
        try original.write(to: url, atomically: true, encoding: .utf8)
        let store = ConfigurationStore(
            url: url, appBundleIdentifier: "io.github.samanyudas.miri", layout: layout ?? us)
        store.load(reduceMotion: false)
        return store
    }

    @Test func resetBacksUpTheFileFirst() throws {
        let store = try store(
            "[bindings]\nwindow_focus_west = \"cmd-h\"\n[miri]\ndefault_bindings_version = \(DefaultBinding.currentVersion)\n"
        )
        let before = try String(contentsOf: url, encoding: .utf8)
        try store.apply(.resetToDefaults)
        let backups = try FileManager.default.contentsOfDirectory(
            at: url.appendingPathExtension("backups"), includingPropertiesForKeys: nil)
        #expect(backups.count == 1)
        #expect(try String(contentsOf: try #require(backups.first), encoding: .utf8) == before)
        let after = try TOMLDocument(String(contentsOf: url, encoding: .utf8))
        #expect(
            after.value(at: ["bindings", "window_focus_west"])
                == .array([.string("ctrl+alt-leftarrow"), .string("ctrl+alt-h"), .string("ctrl+alt-a")]))
        #expect(store.shortcuts?.document.text == after.text)
    }

    @Test(arguments: [
        ("French", "window_step_shrink", ")"),
        ("Dvorak", "window_step_grow", "]"),
    ])
    func addingDefaultsLeavesStopTheKeyItsOtherSpellingNames(
        layoutName: String, conflictingCommand: String, stopKey: String
    ) throws {
        let layout = try #require(KeyLayout(inputSourceID: "com.apple.keylayout.\(layoutName)"))
        let store = try store(
            """
            [miri]
            stop_shortcut = "ctrl+alt-\(stopKey)"
            """, layout: layout)
        let document = try TOMLDocument(String(contentsOf: url, encoding: .utf8))
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", conflictingCommand]) == nil)
        #expect(document.value(at: ["bindings", "window_center"]) == .string("ctrl+alt-c"))
        #expect(store.stopChordsToRegister == [Chord([.control, .option], stopKey)])
    }

    @Test func aRejectedAddLeavesTheFileUnchanged() throws {
        let store = try store("")
        let before = try String(contentsOf: url, encoding: .utf8)
        #expect(throws: ShortcutRejection.usedBy(.action(.engine(command: "window_focus_west")))) {
            try store.apply(.add(Chord([.control, .option], "h"), to: .stop))
        }
        #expect(try String(contentsOf: url, encoding: .utf8) == before)
    }

    @Test func moveAtomicallyReassignsAConflictingChord() throws {
        let store = try store(
            "[bindings]\nwindow_step_grow = \"ctrl+alt-=\"\n[miri]\ndefault_bindings_version = \(DefaultBinding.currentVersion)\n"
        )
        let equal = Chord([.control, .option], "equal")
        let grow = ShortcutAction.engine(command: "window_step_grow")
        let center = ShortcutAction.engine(command: "window_center")
        try store.apply(.move(equal, from: grow, to: center))
        #expect(store.shortcuts?.chords(for: grow) == [])
        #expect(store.shortcuts?.chords(for: center).contains(equal) == true)
    }

    @Test func stopEditsUpdateTheChordsToRegister() throws {
        let store = try store("")
        #expect(store.stopChordsToRegister == [DefaultBinding.stopChord])
        try store.apply(.add(Chord([.control, .command], "s"), to: .stop))
        #expect(store.stopChordsToRegister == [DefaultBinding.stopChord, Chord([.control, .command], "s")])
        try store.apply(.remove(DefaultBinding.stopChord, from: .stop))
        try store.apply(.remove(Chord([.control, .command], "s"), from: .stop))
        #expect(store.stopChordsToRegister == [])
        store.load(reduceMotion: false)
        #expect(store.issue == nil)
        #expect(store.stopChordsToRegister == [])
    }

    @Test func anInvalidStopShortcutIsReportedAndKeepsThePreviousStopChords() throws {
        let store = try store("[miri]\nstop_shortcut = \"ctrl+cmd-s\"\n")
        #expect(store.stopChordsToRegister == [Chord([.control, .command], "s")])
        try "[miri]\nstop_shortcut = 5\n".write(to: url, atomically: true, encoding: .utf8)
        store.load(reduceMotion: false)
        guard case .invalidValue(let key, let message) = store.issue else {
            Issue.record("expected invalidValue, got \(String(describing: store.issue))")
            return
        }
        #expect(key == "miri.stop_shortcut")
        #expect(!message.isEmpty)
        #expect(store.stopChordsToRegister == [Chord([.control, .command], "s")])
        #expect(store.shortcuts == nil)
    }

    @Test func moveThrowsShortcutRejectionAndLeavesFileUntouchedWhenAnotherBindingConflicts() throws {
        let original = """
            [bindings]
            window_focus_west = "cmd-h"
            window_focus_east = "cmd-h"
            [miri]
            default_bindings_version = \(DefaultBinding.currentVersion)
            """
        let store = try store(original)
        let before = try String(contentsOf: url, encoding: .utf8)
        let chord = Chord([.command], "h")
        #expect(throws: ShortcutRejection.usedBy(.action(.engine(command: "window_focus_east")))) {
            try store.apply(
                .move(chord, from: .engine(command: "window_focus_west"), to: .engine(command: "window_focus_north")))
        }
        #expect(try String(contentsOf: url, encoding: .utf8) == before)
    }

    @Test func addsReadsAndRemovesPerShortcutAppExclusions() throws {
        let initial = """
            [bindings]
            window_focus_west = ["ctrl+alt-leftarrow", "ctrl-h"]

            [windows.custom-rule]
            title = ".*"
            bundle_id = "com.example.custom"
            floating = true
            """
        let ctrlH = Chord([.control], "h")
        let ctrlAltLeft = Chord([.control, .option], "leftarrow")
        let ctrlL = Chord([.control], "l")
        let ghostty = "com.mitchellh.ghostty"

        let withGhostty = try Shortcuts(document: try TOMLDocument(initial), layout: us).addingExclusion(
            ghostty, for: ctrlH)
        let afterAdd = Shortcuts(document: withGhostty, layout: us)
        #expect(afterAdd.excludedApps(for: ctrlH) == [ghostty])
        #expect(afterAdd.excludedApps(for: ctrlAltLeft).isEmpty)
        #expect(withGhostty.value(at: ["windows", "miri-shortcut-exception-\(ghostty)", "title"]) == .string(".*"))
        #expect(
            withGhostty.value(at: ["windows", "miri-shortcut-exception-\(ghostty)", "bundle_id"]) == .string(ghostty))
        #expect(
            withGhostty.value(at: ["windows", "miri-shortcut-exception-\(ghostty)", "bindings_passthrough"])
                == .array([.string("ctrl-h")]))

        let idempotent = try afterAdd.addingExclusion(ghostty, for: ctrlH)
        #expect(idempotent.text == withGhostty.text)

        let withTwo = try afterAdd.addingExclusion(ghostty, for: ctrlL)
        #expect(
            withTwo.value(at: ["windows", "miri-shortcut-exception-\(ghostty)", "bindings_passthrough"])
                == .array([.string("ctrl-h"), .string("ctrl-l")]))

        let keptOne = try Shortcuts(document: withTwo, layout: us).removingExclusion(ghostty, for: ctrlH)
        #expect(Shortcuts(document: keptOne, layout: us).excludedApps(for: ctrlH).isEmpty)
        #expect(Shortcuts(document: keptOne, layout: us).excludedApps(for: ctrlL) == [ghostty])

        let removedAll = try Shortcuts(document: keptOne, layout: us).removingExclusion(ghostty, for: ctrlL)
        #expect(removedAll.value(at: ["windows", "miri-shortcut-exception-\(ghostty)"]) == nil)
        #expect(removedAll.value(at: ["windows", "custom-rule", "floating"]) == .boolean(true))
    }

    @Test func removingShortcutOrResettingClearsItsAppExclusions() throws {
        let initial = """
            [bindings]
            window_focus_west = ["ctrl+alt-leftarrow", "ctrl-h"]

            [windows.custom-rule]
            title = ".*"
            floating = true
            """
        let focusWest = ShortcutAction.engine(command: "window_focus_west")
        let ctrlH = Chord([.control], "h")
        let ctrlAltLeft = Chord([.control, .option], "leftarrow")
        let ghostty = "com.mitchellh.ghostty"

        var doc = try Shortcuts(document: try TOMLDocument(initial), layout: us).addingExclusion(ghostty, for: ctrlH)
        doc = try Shortcuts(document: doc, layout: us).addingExclusion(ghostty, for: ctrlAltLeft)

        let afterRemove = try Shortcuts(document: doc, layout: us).removing(ctrlH, from: focusWest)
        #expect(Shortcuts(document: afterRemove, layout: us).excludedApps(for: ctrlH).isEmpty)
        #expect(Shortcuts(document: afterRemove, layout: us).excludedApps(for: ctrlAltLeft) == [ghostty])

        let afterReset = try Shortcuts(document: afterRemove, layout: us).resettingToDefaults()
        #expect(Shortcuts(document: afterReset, layout: us).excludedApps(for: ctrlAltLeft).isEmpty)
        #expect(afterReset.value(at: ["windows", "miri-shortcut-exception-\(ghostty)"]) == nil)
        #expect(afterReset.value(at: ["windows", "custom-rule", "floating"]) == .boolean(true))
    }

    @Test func storeAppliesAndReloadsPerShortcutAppExclusions() throws {
        let store = try store("[bindings]\nwindow_focus_west = [\"ctrl+alt-leftarrow\", \"ctrl-h\"]\n")
        let ctrlH = Chord([.control], "h")
        let ghostty = "com.mitchellh.ghostty"
        try store.apply(.addExclusion(bundleID: ghostty, for: ctrlH))
        #expect(store.shortcuts?.excludedApps(for: ctrlH) == [ghostty])
        store.load(reduceMotion: false)
        #expect(store.issue == nil)
        #expect(store.shortcuts?.excludedApps(for: ctrlH) == [ghostty])
        try store.apply(.removeExclusion(bundleID: ghostty, for: ctrlH))
        #expect(store.shortcuts?.excludedApps(for: ctrlH) == [])
    }

    @Test func malformedConfigPreservesApplicationChordExclusions() throws {
        let store = try store("[miri]\nstop_shortcut = \"ctrl+cmd-s\"\n")
        let stop = Chord([.control, .command], "s")
        let ghostty = "com.mitchellh.ghostty"
        let finder = "com.apple.finder"
        try store.apply(.addExclusion(bundleID: ghostty, for: stop))
        #expect(store.stopChordExclusions[stop] == [ghostty])
        // A malformed Stop entry with a valid Find entry reusing the same chord must not overwrite Stop's exclusions.
        try """
        [miri]
        stop_shortcut = 5
        find_window_shortcut = "ctrl+cmd-s"

        [windows."miri-shortcut-exception-\(finder)"]
        title = ".*"
        bundle_id = "\(finder)"
        bindings_passthrough = ["ctrl+cmd-s"]
        """.write(to: url, atomically: true, encoding: .utf8)
        store.load(reduceMotion: false)
        #expect(store.shortcuts == nil)
        #expect(store.stopChordExclusions[stop] == [ghostty])
        #expect(store.findWindowChordExclusions[stop] == [finder])
    }

    @Test func storeTracksAndPreservesCheatSheetShortcutAndExclusions() throws {
        let store = try store("")
        #expect(store.cheatSheetChordsToRegister == [DefaultBinding.cheatSheetChord])
        let terminal = "com.apple.Terminal"
        try store.apply(.addExclusion(bundleID: terminal, for: DefaultBinding.cheatSheetChord))
        #expect(store.cheatSheetChordExclusions[DefaultBinding.cheatSheetChord] == [terminal])

        // Malformed cheat_sheet_shortcut keeps previous valid registration and exclusions.
        try "[miri]\ncheat_sheet_shortcut = 123\n".write(to: url, atomically: true, encoding: .utf8)
        store.load(reduceMotion: false)
        guard case .invalidValue(let key, _) = store.issue else {
            Issue.record("expected invalidValue, got \(String(describing: store.issue))")
            return
        }
        #expect(key == "miri.cheat_sheet_shortcut")
        #expect(store.cheatSheetChordsToRegister == [DefaultBinding.cheatSheetChord])
        #expect(store.cheatSheetChordExclusions[DefaultBinding.cheatSheetChord] == [terminal])
    }

    @Test func listsUnboundPresetShrinkBalanceAndFocusFloatingActions() throws {
        let store = try store("")
        let shortcuts = try #require(store.shortcuts)
        let actions: [(command: String, title: String, chord: Chord)] = [
            ("window_resize_shrink", "Cycle preset widths backward", Chord([.control, .option, .shift], "r")),
            ("window_balance", "Equalize column widths", Chord([.control, .option, .shift], "0")),
            ("window_focus_unmanaged", "Focus floating window", Chord([.control, .option, .shift], "u")),
        ]
        for entry in actions {
            let action = ShortcutAction.engine(command: entry.command)
            #expect(ShortcutAction.editable.contains(action))
            #expect(action.title == entry.title)
            #expect(shortcuts.chords(for: action).isEmpty)
            try store.apply(.add(entry.chord, to: action))
            #expect(store.shortcuts?.chords(for: action) == [entry.chord])
        }
        let saved = try TOMLDocument(String(contentsOf: url, encoding: .utf8))
        #expect(saved.value(at: ["bindings", "window_resize_shrink"]) == .string("ctrl+alt+shift-r"))
        #expect(saved.value(at: ["bindings", "window_balance"]) == .string("ctrl+alt+shift-0"))
        #expect(saved.value(at: ["bindings", "window_focus_unmanaged"]) == .string("ctrl+alt+shift-u"))
        #expect(store.shortcuts?.others.isEmpty == true)
    }

    @Test func handWrittenShrinkAliasEditsUnderCyclePresetWidthsBackward() throws {
        let store = try store(
            "[bindings]\nwindow_shrink = \"ctrl+alt+shift-r\"\n[miri]\ndefault_bindings_version = \(DefaultBinding.currentVersion)\n"
        )
        let action = ShortcutAction.engine(command: "window_resize_shrink")
        let chord = Chord([.control, .option, .shift], "r")
        #expect(store.shortcuts?.chords(for: action) == [chord])
        #expect(store.shortcuts?.others.isEmpty == true)
        try store.apply(.remove(chord, from: action))
        #expect(store.shortcuts?.chords(for: action) == [])
        let saved = try TOMLDocument(String(contentsOf: url, encoding: .utf8))
        #expect(saved.value(at: ["bindings", "window_shrink"]) == nil)
    }
}

@MainActor struct SystemShortcutsTests {
    private let us = KeyLayout(inputSourceID: "com.apple.keylayout.US")!

    @Test func mergesUserChangesOverTheDefaults() {
        let system = SystemShortcuts.parse(
            symbolicHotKeys: [
                // Spotlight disabled.
                "64": ["enabled": false, "value": ["parameters": [32, 49, 1_048_576], "type": "standard"]],
                // Mission Control moved to ⌃⌥M.
                "32": ["enabled": true, "value": ["parameters": [109, 46, 786_432], "type": "standard"]],
                // Move left a space with the fn bit macOS adds to arrows.
                "79": ["enabled": true, "value": ["parameters": [65_535, 123, 8_650_752], "type": "standard"]],
                // Switch to Desktop 1 turned on.
                "118": ["enabled": true],
                "999": ["enabled": true, "value": ["parameters": [107, 40, 1_572_864], "type": "standard"]],
                "998": ["enabled": false, "value": ["parameters": [107, 37, 1_572_864], "type": "standard"]],
                "997": ["enabled": true, "value": ["parameters": [65_535, 65_535, 0], "type": "standard"]],
            ], layout: us)
        func names(_ chord: Chord) -> String? { system.conflict(for: chord)?.name }
        #expect(names(Chord([.command], "space")) == nil)
        #expect(names(Chord([.control], "uparrow")) == nil)
        #expect(names(Chord([.control, .option], "m")) == "Mission Control")
        #expect(names(Chord([.control], "leftarrow")) == "Move left a space")
        #expect(names(Chord([.control], "1")) == "Switch to Desktop 1")
        #expect(names(Chord([.control], "2")) == nil)
        #expect(names(Chord([.option, .command], "k"))?.isEmpty == false)
        #expect(names(Chord([.option, .command], "l")) == nil)
    }

    @Test func findsDefaultAndAppShortcuts() {
        let system = SystemShortcuts.parse(symbolicHotKeys: [:], layout: us)
        #expect(system.conflict(for: Chord([.command], "space"))?.name == "Show Spotlight search")
        #expect(system.conflict(for: Chord([.command], "q"))?.name == "Quit the frontmost app")
        #expect(system.conflict(for: Chord([.control, .command], "q"))?.name == "Lock Screen")
        #expect(system.conflict(for: Chord([.control, .option], "q")) == nil)
    }

    @Test func appShortcutsFollowTheLayout() throws {
        let azerty = try #require(KeyLayout(inputSourceID: "com.apple.keylayout.French"))
        let system = SystemShortcuts.parse(symbolicHotKeys: [:], layout: azerty)
        // ⌘Q on AZERTY is the key at the US A position.
        #expect(system.conflict(for: Chord([.command], "q"))?.keyCode == 0)
    }

    @Test func applicationShortcutRegistrationsSkipFunctionAndMatchUnchangedBindings() {
        let regular = Chord([.control, .option], "return")
        let withFn = Chord([.control, .function], "return")
        let other = Chord([.control, .option], "q")

        let first = ApplicationShortcutRegistration(chord: regular, layout: KeyLayout.positional)
        let repeated = ApplicationShortcutRegistration(chord: regular, layout: KeyLayout.positional)
        let skipped = ApplicationShortcutRegistration(chord: withFn, layout: KeyLayout.positional)
        let changed = ApplicationShortcutRegistration(chord: other, layout: KeyLayout.positional)

        #expect(first != nil)
        #expect(skipped == nil)
        #expect(first == repeated)
        #expect(first != changed)
    }
}
