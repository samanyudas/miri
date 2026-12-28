import Foundation
import Testing

@testable import MiriCore

final class DefaultBindingsTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "miri-bindings-\(UUID().uuidString)")
    private var url: URL { directory.appending(path: "config.toml") }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func load(
        _ original: String? = nil, layout: KeyLayout = KeyLayout(keys: [.init(code: 0x18, character: "=")])
    ) throws -> (ConfigurationStore, TOMLDocument) {
        if let original {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try original.write(to: url, atomically: true, encoding: .utf8)
        }
        let store = ConfigurationStore(url: url, appBundleIdentifier: "io.github.samanyudas.miri", layout: layout)
        store.load(reduceMotion: false)
        return (store, try TOMLDocument(String(contentsOf: url, encoding: .utf8)))
    }

    @Test func aNewInstallWritesCurrentDefaults() throws {
        let (store, document) = try load()
        #expect(store.issue == nil)
        #expect(
            document.value(at: ["miri", "default_bindings_version"]) == .integer(Int64(DefaultBinding.currentVersion)))
        guard case .table(let bindings) = document.value(at: ["bindings"]) else {
            Issue.record("expected a [bindings] table on new install")
            return
        }
        #expect(
            bindings["window_focus_west"]
                == .array([.string("ctrl+alt-leftarrow"), .string("ctrl+alt-h"), .string("ctrl+alt-a")]))
        #expect(bindings["window_center"] == .string("ctrl+alt-c"))
        #expect(bindings["window_manage"] == .string("ctrl+alt-t"))
        #expect(bindings["window_raise_floating"] == .string("ctrl+alt+shift-f"))
        #expect(bindings["window_focus_first"] == nil)
        #expect(bindings.keys.allSatisfy { EngineCommand.canonical($0) != nil })
        let all = chords(in: .table(bindings))
        #expect(Set(all).count == all.count)
    }

    @Test func keepsUserBindingsAndAddsDefaultsOnlyForFreeChords() throws {
        let original = """
            [bindings]
            window_focus_west = "alt - h" # my own
            window_center = "ctrl + lalt - l"
            quit = ["ctrl+alt-equal"]
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.text.contains(original + "\n"))
        let bindings = document.value(at: ["bindings"])
        #expect(bindings?["window_focus_west"] == .string("alt - h"))
        #expect(bindings?["window_center"] == .string("ctrl + lalt - l"))
        // ctrl+alt-l is taken by the user's window_center, so only the arrow and WASD defaults are added.
        #expect(bindings?["window_focus_east"] == .array([.string("ctrl+alt-rightarrow"), .string("ctrl+alt-d")]))
        // The only default chord for wider is taken, so the action stays unbound.
        #expect(bindings?["window_step_grow"] == nil)
        #expect(
            bindings?["window_focus_north"]
                == .array([.string("ctrl+alt-uparrow"), .string("ctrl+alt-k"), .string("ctrl+alt-w")]))
    }

    @Test func anOlderFullWidthBindingStaysAndCountsAsTheMaximizeToggle() throws {
        let original = """
            [bindings]
            window_fullwidth = "ctrl+alt-m"
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.text.hasPrefix(original + "\n"))
        #expect(document.value(at: ["bindings", "window_maximize"]) == nil)
        #expect(document.value(at: ["bindings", "window_center"]) == .string("ctrl+alt-c"))
    }

    @Test func aDeletedDefaultStaysDeleted() throws {
        let (store, first) = try load()
        let edited = first.text.replacingOccurrences(of: "window_center = \"ctrl+alt-c\"\n", with: "")
        #expect(edited != first.text)
        try edited.write(to: url, atomically: true, encoding: .utf8)
        store.load(reduceMotion: false)
        #expect(store.issue == nil)
        #expect(try String(contentsOf: url, encoding: .utf8) == edited)
    }

    @Test func anExistingFileWithoutBindingsGetsTheDefaults() throws {
        let original = """
            [miri]
            inner_gap = 8

            [options]
            preset_column_widths = [0.25, 0.33, 0.5, 0.66, 0.75]
            """
        let (_, document) = try load(original)
        #expect(document.text.hasPrefix("[miri]\ninner_gap = 8\n"))
        #expect(document.value(at: ["bindings", "window_manage"]) == .string("ctrl+alt-t"))
        #expect(
            document.value(at: ["miri", "default_bindings_version"]) == .integer(Int64(DefaultBinding.currentVersion)))
    }

    @Test func rejectsAnInvalidVersionWithoutWriting() throws {
        let original = "[miri]\ndefault_bindings_version = \"one\"\n"
        let (store, _) = try load(original)
        guard case .invalidValue(let key, let message) = store.issue else {
            Issue.record("expected an invalid value, got \(String(describing: store.issue))")
            return
        }
        #expect(key == "miri.default_bindings_version")
        #expect(!message.isEmpty)
        #expect(try String(contentsOf: url, encoding: .utf8) == original)
    }

    @Test(arguments: [
        "bindings = { window_focus_west = \"alt-h\" }\n",
        "bindings.window_focus_west = \"alt-h\"\n",
    ])
    func leavesBindingsMiriCannotEditAloneAndStillSaves(original: String) throws {
        let bindings = try TOMLDocument(original).value(at: ["bindings"])
        let (store, loaded) = try load(original)
        #expect(store.issue == nil)
        #expect(loaded.text.hasPrefix(original))
        #expect(loaded.value(at: ["bindings"]) == bindings)
        #expect(loaded.value(at: ["miri", "default_bindings_version"]) == nil)
        try store.update(reduceMotion: false) { $0.innerGap = 12 }
        let saved = try TOMLDocument(String(contentsOf: url, encoding: .utf8))
        #expect(saved.value(at: ["miri", "inner_gap"]) == .integer(12))
        #expect(saved.text.hasPrefix(original))
        #expect(saved.value(at: ["bindings"]) == bindings)
        #expect(saved.value(at: ["miri", "default_bindings_version"]) == nil)
        store.load(reduceMotion: false)
        #expect(store.issue == nil)
        #expect(try String(contentsOf: url, encoding: .utf8) == saved.text)
    }

    @Test(arguments: ["miri = { inner_gap = 8 }\n", "miri.inner_gap = 8\n"])
    func aMiriTableMiriCannotEditStillLoadsAndSavesOtherSettings(original: String) throws {
        let (store, loaded) = try load(original)
        #expect(store.issue == nil)
        #expect(loaded.text.hasPrefix(original))
        #expect(loaded.value(at: ["miri"]) == (try TOMLDocument(original)).value(at: ["miri"]))
        try store.update(reduceMotion: false) { $0.widthPresets = [0.4, 0.6] }
        let saved = try TOMLDocument(String(contentsOf: url, encoding: .utf8))
        #expect(saved.value(at: ["options", "preset_column_widths"]) == .array([.float(0.4), .float(0.6)]))
        #expect(saved.text.hasPrefix(original))
        #expect {
            try store.update(reduceMotion: false) { $0.innerGap = 12 }
        } throws: { error in
            guard case ConfigurationIssue.notEditable(let message) = error else { return false }
            return message.contains("miri.inner_gap")
        }
        #expect(try String(contentsOf: url, encoding: .utf8) == saved.text)
        #expect(store.settings.innerGap == 8)
        #expect {
            try store.update(reduceMotion: false) { $0.launchAtLogin = false }
        } throws: { error in
            guard case ConfigurationIssue.notEditable(let message) = error else { return false }
            return message.contains("miri.launch_at_login")
        }
        #expect(store.settings.launchAtLogin)
        store.load(reduceMotion: false)
        #expect(store.issue == nil)
        #expect(try String(contentsOf: url, encoding: .utf8) == saved.text)
    }

    @Test(arguments: [
        ("window_resize", ["window_grow"]),
        ("window_resize_grow", ["window_resize", "window_grow"]),
        ("window_resize_shrink", ["window_shrink"]),
        ("window_vertical_resize", ["window_vertical_grow"]),
        ("window_vertical_resize_shrink", ["window_vertical_shrink"]),
        ("window_stack", ["window_stack_west"]),
        ("window_unstack", ["window_unstack_east"]),
        ("window_focus_01", ["window_focus_1"]),
        ("window_focus_+9", ["window_focus_9"]),
        ("window_center_now", ["window_center"]),
    ])
    func anAliasCountsAsTheCommandItNames(alias: String, unbound: [String]) throws {
        let (store, document) = try load("[bindings]\n\"\(alias)\" = \"fn-f1\"\n")
        #expect(store.issue == nil)
        let bindings = document.value(at: ["bindings"])
        #expect(bindings?[alias] == .string("fn-f1"))
        for command in unbound { #expect(bindings?[command] == nil) }
        #expect(bindings?["window_manage"] == .string("ctrl+alt-t"))
    }

    @Test func aVersionOneFileMovesUnchangedResizeDefaultsAndKeepsChangedOnes() throws {
        let original = """
            [bindings]
            window_grow = "ctrl+alt-equal"
            window_shrink = "alt-minus"
            window_vertical_grow = ["ctrl+alt+shift-equal", "fn-f1"]
            window_vertical_shrink = "ctrl+alt+shift-minus"
            window_focus_west = "ctrl+alt-leftarrow"

            [miri]
            default_bindings_version = 1
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        let bindings = document.value(at: ["bindings"])
        #expect(bindings?["window_grow"] == nil)
        #expect(bindings?["window_step_grow"] == .string("ctrl+alt-equal"))
        #expect(bindings?["window_vertical_shrink"] == nil)
        #expect(bindings?["window_vertical_step_shrink"] == .string("ctrl+alt+shift-minus"))
        #expect(bindings?["window_shrink"] == .string("alt-minus"))
        #expect(bindings?["window_step_shrink"] == .string("ctrl+alt-minus"))
        #expect(bindings?["window_vertical_grow"] == .array([.string("ctrl+alt+shift-equal"), .string("fn-f1")]))
        #expect(bindings?["window_vertical_step_grow"] == nil)
        #expect(bindings?["window_focus_east"] == nil)
        // This file deleted every first and last column default, so their replacements stay unbound.
        for command in [
            "window_focusedge_west", "window_focusedge_east", "window_moveedge_west", "window_moveedge_east",
            "window_swap_first", "window_swap_last",
        ] {
            #expect(bindings?[command] == nil)
        }
        #expect(bindings?["window_focusdisplay_west"] == nil)
        #expect(
            bindings?["window_movedisplay_south"]
                == .array([
                    .string("ctrl+alt+cmd+shift-downarrow"), .string("ctrl+alt+cmd+shift-j"),
                    .string("ctrl+alt+cmd+shift-s"),
                ]))
        #expect(
            document.value(at: ["miri", "default_bindings_version"]) == .integer(Int64(DefaultBinding.currentVersion)))
    }

    @Test func deletedVersionOneResizeShortcutsStayDeletedAfterUpgrade() throws {
        let (store, document) = try load("[miri]\ndefault_bindings_version = 1\n")
        #expect(store.issue == nil)
        for command in [
            "window_step_grow", "window_step_shrink", "window_vertical_step_grow", "window_vertical_step_shrink",
        ] {
            #expect(document.value(at: ["bindings", command]) == nil)
        }
        #expect(document.value(at: ["bindings", "window_focusedge_west"]) == nil)
        #expect(
            document.value(at: ["bindings", "window_focusdisplay_north"])
                == .array([.string("ctrl+alt+cmd-uparrow"), .string("ctrl+alt+cmd-k"), .string("ctrl+alt+cmd-w")]))
        #expect(
            document.value(at: ["miri", "default_bindings_version"]) == .integer(Int64(DefaultBinding.currentVersion)))
    }

    @Test func anUpgradeAddsTheOverviewShortcut() throws {
        let (_, added) = try load("[miri]\ndefault_bindings_version = 7\n")
        #expect(added.value(at: ["bindings", "overview"]) == .string("ctrl+alt-o"))
        #expect(
            added.value(at: ["miri", "default_bindings_version"]) == .integer(Int64(DefaultBinding.currentVersion)))
    }

    @Test func anUpgradeLeavesATakenOverviewChordAlone() throws {
        let (store, taken) = try load(
            "[miri]\ndefault_bindings_version = 7\n[bindings]\nwindow_center = \"ctrl+alt-o\"\n")
        #expect(store.issue == nil)
        #expect(taken.value(at: ["bindings", "window_center"]) == .string("ctrl+alt-o"))
        #expect(taken.value(at: ["bindings", "overview"]) == nil)
    }

    @Test func keepsUnversionedUserBindingsThatMatchRetiredDefaults() throws {
        let original = """
            [bindings]
            window_grow = "ctrl+alt-equal"
            window_shrink = "ctrl+alt-minus"
            window_vertical_grow = "ctrl+alt+shift-equal"
            window_vertical_shrink = "ctrl+alt+shift-minus"
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.text.hasPrefix(original + "\n"))
        #expect(document.value(at: ["bindings", "window_grow"]) == .string("ctrl+alt-equal"))
        #expect(document.value(at: ["bindings", "window_shrink"]) == .string("ctrl+alt-minus"))
        #expect(document.value(at: ["bindings", "window_vertical_grow"]) == .string("ctrl+alt+shift-equal"))
        #expect(document.value(at: ["bindings", "window_vertical_shrink"]) == .string("ctrl+alt+shift-minus"))
        #expect(document.value(at: ["bindings", "window_step_grow"]) == nil)
        #expect(document.value(at: ["bindings", "window_vertical_step_grow"]) == nil)
        #expect(
            document.value(at: ["miri", "default_bindings_version"]) == .integer(Int64(DefaultBinding.currentVersion)))
    }

    @Test(arguments: [1, 2])
    func anUpgradeMovesUnchangedJoinDefaultsSoOpeningBracketMeansLeft(version: Int) throws {
        let original = """
            [bindings]
            window_stack_west = "ctrl+alt-rightbracket"
            window_stack_east = "ctrl+alt-leftbracket"
            window_unstack_east = "ctrl+alt+shift-rightbracket"
            window_unstack_west = "ctrl+alt+shift-leftbracket"

            [miri]
            default_bindings_version = \(version)
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        let bindings = document.value(at: ["bindings"])
        #expect(bindings?["window_stack_west"] == .string("ctrl+alt-leftbracket"))
        #expect(bindings?["window_stack_east"] == .string("ctrl+alt-rightbracket"))
        #expect(bindings?["window_unstack_east"] == .string("ctrl+alt+shift-rightbracket"))
        #expect(bindings?["window_unstack_west"] == .string("ctrl+alt+shift-leftbracket"))
        #expect(
            document.value(at: ["miri", "default_bindings_version"]) == .integer(Int64(DefaultBinding.currentVersion)))
        #expect(store.keptDefaults.isEmpty)
    }

    @Test func aCustomizedJoinStaysAndItsUnchangedCounterpartMovesToAFreeChord() throws {
        let original = """
            [bindings]
            window_stack_west = "ctrl+alt-rightbracket"
            window_stack_east = "ctrl+alt-p"

            [miri]
            default_bindings_version = 2
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "window_stack_west"]) == .string("ctrl+alt-leftbracket"))
        #expect(document.value(at: ["bindings", "window_stack_east"]) == .string("ctrl+alt-p"))
        #expect(store.keptDefaults.isEmpty)
    }

    @Test func aCustomizedJoinOnTheNewChordKeepsItsCounterpartOnTheOldOneAndReportsIt() throws {
        let original = """
            [bindings]
            window_stack_west = "ctrl+alt-rightbracket"
            window_stack_east = ["ctrl+alt-leftbracket", "fn-f1"]

            [miri]
            default_bindings_version = 2
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "window_stack_west"]) == .string("ctrl+alt-rightbracket"))
        #expect(
            document.value(at: ["bindings", "window_stack_east"])
                == .array([.string("ctrl+alt-leftbracket"), .string("fn-f1")]))
        #expect(
            document.value(at: ["miri", "default_bindings_version"]) == .integer(Int64(DefaultBinding.currentVersion)))
        #expect(
            store.keptDefaults == [
                KeptDefault(
                    action: .engine(command: "window_stack_west"), kept: [Chord([.control, .option], "rightbracket")],
                    wanted: Chord([.control, .option], "leftbracket"),
                    owner: .action(.engine(command: "window_stack_east")))
            ])
        store.load(reduceMotion: false)
        #expect(store.keptDefaults.count == 1)
        try store.apply(.resetToDefaults)
        #expect(store.keptDefaults.isEmpty)
        #expect(
            store.shortcuts?.chords(for: .engine(command: "window_stack_west")) == [
                Chord([.control, .option], "leftbracket")
            ])
    }

    @Test func aKeptJoinNoticeEndsWhenTheShortcutsNoLongerMatchIt() throws {
        let original = """
            [bindings]
            window_stack_west = "ctrl+alt-rightbracket"
            window_stack_east = ["ctrl+alt-leftbracket", "fn-f1"]

            [miri]
            default_bindings_version = 2
            """
        let (store, document) = try load(original)
        #expect(store.keptDefaults.count == 1)
        let freed = document.text.replacingOccurrences(of: "[\"ctrl+alt-leftbracket\", \"fn-f1\"]", with: "\"fn-f1\"")
        try freed.write(to: url, atomically: true, encoding: .utf8)
        store.load(reduceMotion: false)
        #expect(store.issue == nil)
        #expect(store.keptDefaults.isEmpty)

        try original.write(to: url, atomically: true, encoding: .utf8)
        store.load(reduceMotion: false)
        #expect(store.keptDefaults.count == 1)
        try store.apply(
            .remove(Chord([.control, .option], "rightbracket"), from: .engine(command: "window_stack_west")))
        #expect(store.keptDefaults.isEmpty)
    }

    @Test func aKeptJoinNoticeSurvivesARestart() throws {
        let (first, _) = try load(
            """
            [bindings]
            window_stack_west = "ctrl+alt-rightbracket"
            window_stack_east = ["ctrl+alt-leftbracket", "fn-f1"]

            [miri]
            default_bindings_version = 2
            """)
        let (restarted, document) = try load()
        #expect(
            document.value(at: ["miri", "default_bindings_version"]) == .integer(Int64(DefaultBinding.currentVersion)))
        #expect(restarted.keptDefaults.count == 1)
        #expect(restarted.keptDefaults == first.keptDefaults)
    }

    @Test func aBlockedJoinMoveCanBlockItsCounterpartSoNoChordIsShared() throws {
        let original = """
            [bindings]
            window_stack_west = "ctrl+alt-rightbracket"
            window_stack_east = "ctrl+alt-leftbracket"
            quit = "ctrl+alt-leftbracket"

            [miri]
            default_bindings_version = 2
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "window_stack_west"]) == .string("ctrl+alt-rightbracket"))
        #expect(document.value(at: ["bindings", "window_stack_east"]) == .string("ctrl+alt-leftbracket"))
        #expect(
            store.keptDefaults.map(\.owner) == [
                .action(.engine(command: "window_stack_east")), .action(.engine(command: "window_stack_west")),
            ])
    }

    @Test func aDeletedJoinStaysDeletedAndItsCounterpartMoves() throws {
        let original = """
            [bindings]
            window_stack_east = "ctrl+alt-leftbracket"

            [miri]
            default_bindings_version = 2
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "window_stack_west"]) == nil)
        #expect(document.value(at: ["bindings", "window_stack_east"]) == .string("ctrl+alt-rightbracket"))
    }

    @Test func keepsUnversionedJoinBindingsThatMatchTheOldDefaults() throws {
        let original = """
            [bindings]
            window_stack_west = "ctrl+alt-rightbracket"
            window_stack_east = "ctrl+alt-leftbracket"
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.text.hasPrefix(original + "\n"))
        #expect(document.value(at: ["bindings", "window_stack_west"]) == .string("ctrl+alt-rightbracket"))
        #expect(document.value(at: ["bindings", "window_stack_east"]) == .string("ctrl+alt-leftbracket"))
        // Each join still has its old default, and the other join holds its new one.
        #expect(store.keptDefaults.map(\.wanted.key) == ["leftbracket", "rightbracket"])
    }

    @Test func leavesOldJoinDefaultsInABindingsTableMiriCannotEdit() throws {
        let original = """
            bindings = { window_stack_west = "ctrl+alt-rightbracket", window_stack_east = "ctrl+alt-leftbracket" }
            [miri]
            default_bindings_version = 2
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.text.hasPrefix(original))
        #expect(document.value(at: ["miri", "default_bindings_version"]) == .integer(2))
    }

    @Test func backsUpTheOriginalFileBeforeUpgradingDefaults() throws {
        let original = """
            # My shortcuts.
            [bindings]
            window_grow = "ctrl+alt-equal"
            [miri]
            default_bindings_version = 1
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "window_grow"]) == nil)
        let backupDirectory = url.appendingPathExtension("backups")
        let manager = FileManager.default
        #expect(manager.fileExists(atPath: backupDirectory.path))
        guard manager.fileExists(atPath: backupDirectory.path) else { return }
        let backups = try manager.contentsOfDirectory(at: backupDirectory, includingPropertiesForKeys: nil)
        #expect(backups.count == 1)
        let backup = try #require(backups.first)
        #expect(try String(contentsOf: backup, encoding: .utf8) == original)
        store.load(reduceMotion: false)
        #expect(store.issue == nil)
        #expect(try manager.contentsOfDirectory(at: backupDirectory, includingPropertiesForKeys: nil) == backups)
    }

    @Test func leavesTheOriginalFileUntouchedWhenItsBackupCannotBeCreated() throws {
        let original = "[miri]\ndefault_bindings_version = 1\n"
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let backupDirectory = url.appendingPathExtension("backups")
        try "occupied".write(to: backupDirectory, atomically: true, encoding: .utf8)
        let (store, _) = try load(original)
        guard case .unwritable = store.issue else {
            Issue.record("expected a backup write failure, got \(String(describing: store.issue))")
            return
        }
        #expect(try String(contentsOf: url, encoding: .utf8) == original)
        #expect(try String(contentsOf: backupDirectory, encoding: .utf8) == "occupied")
    }

    @Test(arguments: [
        ("ctrl+alt-lefarrow", EngineKey.Problem.unknownKey(text: "ctrl+alt-lefarrow", name: "lefarrow")),
        ("ctrl+alt-", EngineKey.Problem.unknownKey(text: "ctrl+alt-", name: "")),
        ("ctrl+alt-H", EngineKey.Problem.unknownKey(text: "ctrl+alt-H", name: "H")),
        ("hyper-h", EngineKey.Problem.invalidModifier(text: "hyper-h", name: "hyper")),
        ("Ctrl-h", EngineKey.Problem.invalidModifier(text: "Ctrl-h", name: "Ctrl")),
        ("ctrl-alt-h", EngineKey.Problem.extraDash(text: "ctrl-alt-h")),
    ])
    func reportsABindingTheEngineCannotReadWithoutWriting(chord: String, expected: EngineKey.Problem) throws {
        #expect(EngineKey.problem(in: chord) == expected)
        let original = "[bindings]\nwindow_focus_west = [\"ctrl+alt-h\", \"\(chord)\"]\n"
        let (store, _) = try load(original)
        guard case .invalidValue(let key, let message) = store.issue else {
            Issue.record("expected an invalid value, got \(String(describing: store.issue))")
            return
        }
        #expect(key == "bindings.window_focus_west")
        #expect(message.contains(chord))
        #expect(try String(contentsOf: url, encoding: .utf8) == original)
    }

    @Test(arguments: ["ctrl+alt-=", "ctrl + lalt - leftarrow", "f5", "cmd+fn-keypad7", "ctrl+alt+shift+cmd-h"])
    func acceptsBindingsTheEngineReads(chord: String) throws {
        let (store, _) = try load("[bindings]\nquit = \"\(chord)\"\n")
        #expect(store.issue == nil)
    }

    @Test func theStopShortcutYieldsToABindingOnItsChord() throws {
        let (free, _) = try load()
        #expect(free.stopChordsToRegister == [DefaultBinding.stopChord])
        let (taken, _) = try load("[bindings]\nquit = \"ctrl + alt - q\"\n")
        #expect(taken.stopChordsToRegister.isEmpty)
    }

    @Test func acceptsAMultilineBindingAndReservesItsStopChord() throws {
        let original = "[bindings]\nwindow_center = \"\"\"\nctrl+alt-q\n\"\"\"\n"
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(store.stopChordsToRegister.isEmpty)
        #expect(document.text.hasPrefix(original))
    }

    @Test(arguments: ["", "ctrl+alt-c", "ctrl+alt-q"])
    func droppedUppercaseKeyLeavesStopFree(initialChord: String) throws {
        let (store, _) = try load("[bindings]\nwindow_center = \"\(initialChord)\"\n")
        let replacement = "[bindings]\nwindow_center = \"ctrl+alt-Q\"\n"
        try replacement.write(to: url, atomically: true, encoding: .utf8)

        store.load(reduceMotion: false)

        #expect(store.issue != nil)
        #expect(store.stopChordsToRegister == [DefaultBinding.stopChord])
        #expect(try String(contentsOf: url, encoding: .utf8) == replacement)
    }

    @Test(arguments: [
        "\u{0009}", "\u{000A}", "\u{000B}", "\u{000C}", "\u{000D}", "\u{0020}", "\u{0085}", "\u{00A0}",
        "\u{1680}", "\u{2000}", "\u{2001}", "\u{2002}", "\u{2003}", "\u{2004}", "\u{2005}", "\u{2006}",
        "\u{2007}", "\u{2008}", "\u{2009}", "\u{200A}", "\u{2028}", "\u{2029}", "\u{202F}", "\u{205F}",
        "\u{3000}",
    ])
    func trimsTheEnginesUnicodeWhitespace(whitespace: String) {
        let text = "\(whitespace)ctrl\(whitespace)+\(whitespace)alt\(whitespace)-\(whitespace)q\(whitespace)"
        #expect(EngineKey.problem(in: text) == nil)
        #expect(Chord(engineText: text) == DefaultBinding.stopChord)
    }

    @Test func splitsASCIISeparatorsBeforeCombiningMarks() {
        guard case .invalidModifier(_, let name) = EngineKey.problem(in: "ctrl+\u{301}alt-q") else {
            Issue.record("expected an invalid modifier after the ASCII plus")
            return
        }
        #expect(name == "\u{301}alt")
        #expect(Chord(engineText: "ctrl+\u{301}alt-q") == nil)
        guard case .unknownKey(_, let key) = EngineKey.problem(in: "ctrl+alt-\u{301}q") else {
            Issue.record("expected a dropped key after the ASCII dash")
            return
        }
        #expect(key == "\u{301}q")
        #expect(Chord(engineText: "ctrl+alt-\u{301}q")?.modifiers == [.control, .option])
    }

    @Test func noDefaultUsesTheStopChord() {
        #expect(!DefaultBinding.table.flatMap(\.chords).contains(DefaultBinding.stopChord))
    }

    @Test(arguments: ["?", "ü", "🙂"])
    func reportsACharacterTheLayoutCannotResolve(key: String) throws {
        let original = "[bindings]\nwindow_focus_west = \"ctrl+alt-\(key)\"\n"
        let (store, _) = try load(original)
        #expect(store.issue != nil)
        #expect(try String(contentsOf: url, encoding: .utf8) == original)
    }

    @MainActor @Test(arguments: [("US", "="), ("German", "ü"), ("French", "&")])
    func acceptsCharactersFromTheSelectedLayout(name: String, key: String) throws {
        let layout = try #require(KeyLayout(inputSourceID: "com.apple.keylayout.\(name)"))
        let original = "[bindings]\nwindow_focus_west = \"ctrl+alt-\(key)\"\n"
        let (store, _) = try load(original, layout: layout)
        #expect(store.issue == nil)
        #expect(
            store.shortcuts?.chords(for: .engine(command: "window_focus_west")) == [Chord([.control, .option], key)])
    }

    @Test func validatesCharactersAgainWhenTheLayoutChanges() throws {
        let original = "[bindings]\nwindow_focus_west = \"ctrl+alt-ü\"\n"
        let (store, _) = try load(original)
        store.layout = KeyLayout(keys: [.init(code: 0x21, character: "ü")])
        store.load(reduceMotion: false)
        #expect(store.issue == nil)
        store.layout = .positional
        store.load(reduceMotion: false)
        #expect(store.issue != nil)
    }

    @Test func reportsACanonicallyEquivalentCharacterTheEngineDrops() throws {
        let original = "[bindings]\nwindow_focus_west = \"ctrl+alt-u\u{0308}\"\n"
        let layout = KeyLayout(keys: [.init(code: 0x21, character: "ü")])
        let (store, _) = try load(original, layout: layout)
        #expect(store.issue != nil)
        #expect(try String(contentsOf: url, encoding: .utf8) == original)
    }

    @Test func theStopShortcutYieldsWhenAnotherBindingHasAnUnknownKey() throws {
        let original = """
            [bindings]
            window_center = "ctrl+alt-q"
            window_focus_west = "ctrl+alt-lefarrow"
            """
        let (store, _) = try load(original)
        #expect(store.issue != nil)
        #expect(store.stopChordsToRegister.isEmpty)
        #expect(try String(contentsOf: url, encoding: .utf8) == original)
    }

    @Test(
        arguments: [
            "hyper-h", "Ctrl-h", "ctrl-alt-h", "\u{200B}ctrl+alt-h", "\u{FEFF}ctrl+alt-h",
            "hyper-\u{301}q", "ctrl-\u{301}alt-\u{301}q",
        ], [true, false])
    func retainsStopShortcutOwnershipWhenTheEngineRejectsAReload(chord: String, wasFree: Bool) throws {
        let initialChord = wasFree ? "ctrl+alt-c" : "ctrl+alt-q"
        let (store, _) = try load("[bindings]\nwindow_center = \"\(initialChord)\"\n")
        try #require(store.issue == nil)
        #expect((store.stopChordsToRegister == [DefaultBinding.stopChord]) == wasFree)

        let replacementChord = wasFree ? "ctrl+alt-q" : "ctrl+alt-c"
        let replacement = """
            [bindings]
            window_center = "\(replacementChord)"
            window_focus_east = "ctrl+alt-lefarrow"
            window_focus_west = "\(chord)"
            """
        try replacement.write(to: url, atomically: true, encoding: .utf8)
        store.load(reduceMotion: false)

        #expect(store.issue != nil)
        #expect((store.stopChordsToRegister == [DefaultBinding.stopChord]) == wasFree)
        #expect(try String(contentsOf: url, encoding: .utf8) == replacement)
    }

    @Test(
        arguments: [
            "window_missing = \"hyper-h\"",
            "window_focus_west = 1",
            "window_focus_west = true",
            "window_focus_west = { key = \"ctrl+alt-h\" }",
            "window_focus_west = [\"ctrl+alt-lefarrow\", 1]",
            "window_focus_west = [\"ctrl+alt-lefarrow\", \"hyper-h\"]",
        ], [true, false])
    func rejectsBindingRowsWithoutChangingStopOwnership(row: String, wasFree: Bool) throws {
        let initialChord = wasFree ? "ctrl+alt-c" : "ctrl+alt-q"
        let (store, _) = try load("[bindings]\nwindow_center = \"\(initialChord)\"\n")
        try #require(store.issue == nil)
        let previousSettings = store.settings
        let replacementChord = wasFree ? "ctrl+alt-q" : "ctrl+alt-c"
        let replacement = "[bindings]\nwindow_center = \"\(replacementChord)\"\n\(row)\n"
        try replacement.write(to: url, atomically: true, encoding: .utf8)

        store.load(reduceMotion: false)

        guard case .invalidValue(let key, _) = store.issue else {
            Issue.record("expected an invalid binding, got \(String(describing: store.issue))")
            return
        }
        #expect(key == "bindings.\(row.components(separatedBy: " = ")[0])")
        #expect((store.stopChordsToRegister == [DefaultBinding.stopChord]) == wasFree)
        #expect(store.settings == previousSettings)
        #expect(try String(contentsOf: url, encoding: .utf8) == replacement)
        #expect(throws: ConfigurationIssue.self) { try store.update(reduceMotion: false) { $0.innerGap = 12 } }
        #expect(try String(contentsOf: url, encoding: .utf8) == replacement)
    }

    @Test(
        arguments: [
            "window_missing = \"ctrl+alt-h\"",
            "window_missing = \"ctrl+alt-q\"",
            "window_missing = \"ctrl+alt-lefarrow\"",
        ], [true, false])
    func skipsUnknownCommandsWhileReportingIssueAndUpdatingStopOwnership(row: String, wasFree: Bool) throws {
        let initialChord = wasFree ? "ctrl+alt-c" : "ctrl+alt-q"
        let (store, _) = try load("[bindings]\nwindow_center = \"\(initialChord)\"\n")
        try #require(store.issue == nil)
        let previousSettings = store.settings
        let replacementChord = wasFree ? "ctrl+alt-q" : "ctrl+alt-c"
        let replacement = "[bindings]\nwindow_center = \"\(replacementChord)\"\n\(row)\n"
        try replacement.write(to: url, atomically: true, encoding: .utf8)

        store.load(reduceMotion: false)

        guard case .invalidValue(let key, _) = store.issue else {
            Issue.record("expected a dropped-command issue, got \(String(describing: store.issue))")
            return
        }
        #expect(key == "bindings.window_missing")
        #expect((store.stopChordsToRegister == [DefaultBinding.stopChord]) == !wasFree)
        #expect(store.settings == previousSettings)
        #expect(try String(contentsOf: url, encoding: .utf8) == replacement)
        #expect(throws: ConfigurationIssue.self) { try store.update(reduceMotion: false) { $0.innerGap = 12 } }
        #expect(try String(contentsOf: url, encoding: .utf8) == replacement)
    }

    @Test(arguments: ["[]", "1", "\"ctrl+alt-q\""], [true, false])
    func rejectsANonTableBindingsSectionWithoutChangingStopOwnership(value: String, wasFree: Bool) throws {
        let initialChord = wasFree ? "ctrl+alt-c" : "ctrl+alt-q"
        let (store, _) = try load("[bindings]\nwindow_center = \"\(initialChord)\"\n")
        try #require(store.issue == nil)
        let replacement = "bindings = \(value)\n"
        try replacement.write(to: url, atomically: true, encoding: .utf8)

        store.load(reduceMotion: false)

        guard case .invalidValue(let key, _) = store.issue else {
            Issue.record("expected an invalid bindings section, got \(String(describing: store.issue))")
            return
        }
        #expect(key == "bindings")
        #expect((store.stopChordsToRegister == [DefaultBinding.stopChord]) == wasFree)
        #expect(try String(contentsOf: url, encoding: .utf8) == replacement)
    }

    @Test(arguments: ["", "window_missing = []\n"], [true, false])
    func acceptedReloadChangesStopOwnership(emptyRow: String, wasFree: Bool) throws {
        let initialChord = wasFree ? "ctrl+alt-c" : "ctrl+alt-q"
        let (store, _) = try load("[bindings]\nwindow_center = \"\(initialChord)\"\n")
        try #require(store.issue == nil)
        let replacementChord = wasFree ? "ctrl+alt-q" : "ctrl+alt-c"
        let replacement = "[bindings]\nwindow_center = \"\(replacementChord)\"\n\(emptyRow)"
        try replacement.write(to: url, atomically: true, encoding: .utf8)

        store.load(reduceMotion: false)

        #expect(store.issue == nil)
        #expect((store.stopChordsToRegister == [DefaultBinding.stopChord]) == !wasFree)
    }

    @Test func aRowWhoseChordsAreAllTakenStaysUnbound() throws {
        let (store, document) = try load(
            "[bindings]\nquit = [\"ctrl+alt-leftarrow\", \"ctrl+alt-h\", \"ctrl+alt-a\"]\n")
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "window_focus_west"]) == nil)
        #expect(
            document.value(at: ["bindings", "window_focus_east"])
                == .array([
                    .string("ctrl+alt-rightarrow"), .string("ctrl+alt-l"), .string("ctrl+alt-d"),
                ]))
        #expect(
            document.value(at: ["miri", "default_bindings_version"]) == .integer(Int64(DefaultBinding.currentVersion)))
    }

    @Test func anUpgradeLeavesAStopChordToStop() throws {
        let original = """
            [bindings]
            window_grow = "ctrl+alt-g"

            [miri]
            default_bindings_version = 1
            stop_shortcut = "ctrl+alt-equal"
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "window_step_grow"]) == nil)
        #expect(document.value(at: ["miri", "stop_shortcut"]) == .string("ctrl+alt-equal"))
        #expect(store.stopChordsToRegister == [Chord([.control, .option], "equal")])
    }

    @Test func aVersionAboveTheCurrentOneAddsNothing() throws {
        let next = DefaultBinding.currentVersion + 1
        let (store, document) = try load("[miri]\ndefault_bindings_version = \(next)\n")
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings"]) == nil)
        #expect(document.value(at: ["miri", "default_bindings_version"]) == .integer(Int64(next)))
    }

    @Test(arguments: [
        ("window_grow", "window_resize_grow"),
        ("window_resize", "window_resize_grow"),
        ("window_resize_grow_extra", "window_resize_grow"),
        ("window_shrink", "window_resize_shrink"),
        ("window_vertical", "window_vertical_resize_grow"),
        ("window_vertical_grow", "window_vertical_resize_grow"),
        ("window_vertical_resize_shrink", "window_vertical_resize_shrink"),
        ("window_stack", "window_stack_west"),
        ("window_unstack", "window_unstack_east"),
        ("window_focus_01", "window_focus_1"),
        ("window_focus_east", "window_focus_east"),
        ("window_focus_unmanaged", "window_focus_unmanaged"),
        ("window_virtual_2", "window_virtualnum_2"),
        ("window_virtualsend_east", "window_virtualsend_east"),
        ("window_virtualmove_02", "window_virtualmovenum_2"),
        ("mouse_nextdisplay", "mouse_nextdisplay"),
        ("window_step", "window_step_grow"),
        ("window_step_shrink", "window_step_shrink"),
        ("window_vertical_step", "window_vertical_step_grow"),
        ("window_vertical_step_shrink_now", "window_vertical_step_shrink"),
        ("window_focusdisplay_north", "window_focusdisplay_north"),
        ("window_movedisplay_east", "window_movedisplay_east"),
        ("window_focusedge_west", "window_focusedge_west"),
        ("window_moveedge_east_now", "window_moveedge_east"),
        ("window_maximize", "window_maximize"),
        ("window_fullwidth", "window_maximize"),
        ("window_maximize_now", "window_maximize"),
        ("window_consume", "window_consume"),
        ("window_consume_extra", "window_consume"),
        ("window_expel", "window_expel"),
        ("window_displaymove_2", "window_displaymove_2"),
        ("window_displaymove_02", "window_displaymove_2"),
        ("window_displaysend_0", "window_displaysend_0"),
        ("window_displaysend_3_extra", "window_displaysend_3"),
        ("mouse_display_2", "mouse_display_2"),
        ("mouse_display_03_extra", "mouse_display_3"),
        ("quit_now", "quit"),
        ("showmenu", "showmenu"),
        ("hidemenu", "hidemenu"),
        ("overview", "overview"),
    ])
    func readsABindingsKeyAsTheEngineDoes(key: String, canonical: String) {
        #expect(EngineCommand.canonical(key) == canonical)
    }

    @Test(arguments: [
        "window_focus_0", "window_focus", "window_focus_", "window_focus_-1", "window_swap_2", "window_resize_up",
        "window_stack_north", "window_virtual_0", "window", "Window_center", "window__center", "mouse", "",
        "window_step_up", "window_vertical_step_up", "window_focusdisplay_first", "window_focusdisplay",
        "window_movedisplay_2", "window_focusedge", "window_focusedge_north", "window_moveedge_first",
        "window_moveedge_2", "window_displaymove", "window_displaymove_east", "window_displaymove_-1",
        "window_displaysend", "window_displaysend_west", "mouse_display", "mouse_display_east", "mouse_display_-1",
        "showmenu_extra", "hidemenu_extra", "showmenu_", "hidemenu_",
        "overview_toggle",
    ])
    func rejectsBindingsKeysTheEngineRejects(key: String) {
        #expect(EngineCommand.canonical(key) == nil)
    }

    @Test(arguments: ["quit_\u{301}", "window_center_\u{301}"])
    func acceptsCommandAliasesSeparatedByScalarUnderscores(command: String) throws {
        let (store, _) = try load("[bindings]\n\"\(command)\" = \"ctrl+alt-q\"\n")
        #expect(store.issue == nil)
        #expect(store.stopChordsToRegister.isEmpty)
    }

    @Test func theEngineAcceptsEveryDefaultCommand() {
        for row in DefaultBinding.table { #expect(EngineCommand.canonical(row.command) != nil, "\(row.command)") }
    }

    @Test func noTwoDefaultsShareAChord() {
        let chords = DefaultBinding.table.flatMap(\.chords)
        #expect(Set(chords).count == chords.count)
        let commands = DefaultBinding.table.map(\.command)
        #expect(Set(commands).count == commands.count)
    }

    @Test(arguments: [
        ("ctrl+alt-h", "ctrl+alt-h"),
        ("ctrl + alt - h", "ctrl+alt-h"),
        ("lalt+rctrl-H", "ctrl+alt-h"),
        ("shift+cmd+alt+ctrl-leftarrow", "ctrl+alt+cmd+shift-leftarrow"),
        ("ctrl+alt-=", "ctrl+alt-equal"),
        ("ctrl+alt-]", "ctrl+alt-rightbracket"),
        ("tab", "tab"),
    ])
    func normalizesChordSpellingsToFindTakenChords(text: String, normalized: String) {
        #expect(Chord(engineText: text)?.description == normalized)
    }

    @Test(arguments: ["ctrl+alt-", "a-b-c", "hyper-h", ""])
    func ignoresTextThatNamesNoChord(text: String) {
        #expect(Chord(engineText: text) == nil)
    }

    /// The `[bindings]` table that version 3 of the default set wrote.
    private static let version3Defaults = """
        [bindings]
        window_focus_west = ["ctrl+alt-leftarrow", "ctrl+alt-h"]
        window_focus_east = ["ctrl+alt-rightarrow", "ctrl+alt-l"]
        window_focus_north = ["ctrl+alt-uparrow", "ctrl+alt-k"]
        window_focus_south = ["ctrl+alt-downarrow", "ctrl+alt-j"]
        window_focus_first = "ctrl+alt+cmd-leftarrow"
        window_focus_last = "ctrl+alt+cmd-rightarrow"
        window_focus_1 = "ctrl+alt-1"
        window_focus_2 = "ctrl+alt-2"
        window_focus_3 = "ctrl+alt-3"
        window_focus_4 = "ctrl+alt-4"
        window_focus_5 = "ctrl+alt-5"
        window_focus_6 = "ctrl+alt-6"
        window_focus_7 = "ctrl+alt-7"
        window_focus_8 = "ctrl+alt-8"
        window_focus_9 = "ctrl+alt-9"
        window_swap_west = ["ctrl+alt+shift-leftarrow", "ctrl+alt+shift-h"]
        window_swap_east = ["ctrl+alt+shift-rightarrow", "ctrl+alt+shift-l"]
        window_swap_north = ["ctrl+alt+shift-uparrow", "ctrl+alt+shift-k"]
        window_swap_south = ["ctrl+alt+shift-downarrow", "ctrl+alt+shift-j"]
        window_swap_first = "ctrl+alt+cmd+shift-leftarrow"
        window_swap_last = "ctrl+alt+cmd+shift-rightarrow"
        window_nextdisplay = "ctrl+alt-n"
        window_focusdisplay_north = "ctrl+alt+cmd-w"
        window_focusdisplay_west = "ctrl+alt+cmd-a"
        window_focusdisplay_south = "ctrl+alt+cmd-s"
        window_focusdisplay_east = "ctrl+alt+cmd-d"
        window_movedisplay_north = "ctrl+alt+cmd+shift-w"
        window_movedisplay_west = "ctrl+alt+cmd+shift-a"
        window_movedisplay_south = "ctrl+alt+cmd+shift-s"
        window_movedisplay_east = "ctrl+alt+cmd+shift-d"
        window_resize = "ctrl+alt-r"
        window_maximize = "ctrl+alt-f"
        window_center = "ctrl+alt-c"
        window_step_grow = "ctrl+alt-equal"
        window_step_shrink = "ctrl+alt-minus"
        window_vertical_step_grow = "ctrl+alt+shift-equal"
        window_vertical_step_shrink = "ctrl+alt+shift-minus"
        window_equalize = "ctrl+alt-0"
        window_stack_west = "ctrl+alt-leftbracket"
        window_stack_east = "ctrl+alt-rightbracket"
        window_unstack_east = "ctrl+alt+shift-rightbracket"
        window_unstack_west = "ctrl+alt+shift-leftbracket"
        window_manage = "ctrl+alt-t"

        """

    private func version3File(replacing changes: [String: String?] = [:], version: Int? = 3) -> String {
        var lines = Self.version3Defaults.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        for (key, value) in changes {
            let index = lines.firstIndex { $0.hasPrefix("\(key) = ") }
            switch (index, value) {
            case (let index?, let value?): lines[index] = "\(key) = \(value)"
            case (let index?, nil): lines.remove(at: index)
            case (nil, let value?): lines.insert("\(key) = \(value)", at: 1)
            case (nil, nil): break
            }
        }
        let bindings = lines.joined(separator: "\n")
        return version.map { bindings + "[miri]\ndefault_bindings_version = \($0)\n" } ?? bindings
    }

    private func chords(in bindings: TOMLValue?) -> [String] {
        guard case .table(let entries) = bindings else { return [] }
        return entries.values.flatMap { value -> [String] in
            switch value {
            case .string(let text): [text]
            case .array(let items): items.compactMap { if case .string(let text) = $0 { text } else { nil } }
            default: []
            }
        }
    }

    @Test func anUnchangedVersion3FileUpgradesToTheNewInstallSet() throws {
        let (fresh, freshDocument) = try load()
        #expect(fresh.issue == nil)
        try FileManager.default.removeItem(at: url)
        let (store, document) = try load(version3File())
        #expect(store.issue == nil)
        #expect(store.keptDefaults.isEmpty)
        #expect(document.value(at: ["bindings"]) == freshDocument.value(at: ["bindings"]))
        #expect(
            document.value(at: ["miri", "default_bindings_version"]) == .integer(Int64(DefaultBinding.currentVersion)))
        let all = chords(in: document.value(at: ["bindings"]))
        #expect(Set(all).count == all.count)
    }

    @Test func aCustomizedFirstColumnBindingStaysAndTheMonitorActionGetsItsChords() throws {
        let (store, document) = try load(
            version3File(replacing: ["window_focus_first": "\"ctrl+alt+cmd-f\""]))
        #expect(store.issue == nil)
        #expect(store.keptDefaults.isEmpty)
        let bindings = document.value(at: ["bindings"])
        #expect(bindings?["window_focus_first"] == .string("ctrl+alt+cmd-f"))
        #expect(bindings?["window_focusedge_west"] == nil)
        #expect(
            bindings?["window_focusdisplay_west"]
                == .array([.string("ctrl+alt+cmd-leftarrow"), .string("ctrl+alt+cmd-h"), .string("ctrl+alt+cmd-a")]))
    }

    @Test func aChordAnotherBindingHoldsStaysWithItAndIsReported() throws {
        let (store, document) = try load(
            version3File(replacing: ["window_center": "\"ctrl+alt+cmd-h\"", "window_resize": "\"ctrl+alt-a\""]))
        #expect(store.issue == nil)
        let bindings = document.value(at: ["bindings"])
        #expect(bindings?["window_center"] == .string("ctrl+alt+cmd-h"))
        #expect(
            bindings?["window_focusdisplay_west"]
                == .array([.string("ctrl+alt+cmd-leftarrow"), .string("ctrl+alt+cmd-a")]))
        #expect(bindings?["window_focus_west"] == .array([.string("ctrl+alt-leftarrow"), .string("ctrl+alt-h")]))
        #expect(
            Set(store.keptDefaults) == [
                KeptDefault(
                    action: .engine(command: "window_focus_west"),
                    kept: [Chord([.control, .option], "leftarrow"), Chord([.control, .option], "h")],
                    wanted: Chord([.control, .option], "a"), owner: .action(.cyclePresetWidths)),
                KeptDefault(
                    action: .engine(command: "window_focusdisplay_west"),
                    kept: [
                        Chord([.control, .option, .command], "leftarrow"), Chord([.control, .option, .command], "a"),
                    ],
                    wanted: Chord([.control, .option, .command], "h"),
                    owner: .action(.engine(command: "window_center"))),
            ])
        let all = chords(in: bindings)
        #expect(Set(all).count == all.count)
    }

    @Test func deletedFirstColumnAndMonitorBindingsLeaveTheEdgeActionUnbound() throws {
        let (store, document) = try load(
            version3File(replacing: ["window_focus_first": nil, "window_focusdisplay_west": nil]))
        #expect(store.issue == nil)
        #expect(store.keptDefaults.isEmpty)
        let bindings = document.value(at: ["bindings"])
        #expect(bindings?["window_focusedge_west"] == nil)
        #expect(bindings?["window_focus_first"] == nil)
        #expect(bindings?["window_focusdisplay_west"] == nil)
        #expect(
            bindings?["window_focusdisplay_east"]
                == .array([.string("ctrl+alt+cmd-rightarrow"), .string("ctrl+alt+cmd-l"), .string("ctrl+alt+cmd-d")]))
    }

    @Test func emptiedFirstColumnAndMonitorBindingsLeaveTheEdgeActionUnbound() throws {
        let (store, document) = try load(
            version3File(replacing: ["window_focus_first": "[]", "window_focusdisplay_west": "[]"]))
        #expect(store.issue == nil)
        let bindings = document.value(at: ["bindings"])
        #expect(bindings?["window_focusedge_west"] == nil)
        #expect(bindings?["window_focus_first"] == .array([]))
        #expect(bindings?["window_focusdisplay_west"] == .array([]))
    }

    @Test func oneDeletedPredecessorStillGivesTheFirstPositionMoveItsChords() throws {
        let (store, document) = try load(version3File(replacing: ["window_swap_first": nil]))
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "window_moveedge_west"]) == nil)
        #expect(
            document.value(at: ["bindings", "window_swap_first"])
                == .array([
                    .string("ctrl+alt+cmd+shift-leftarrow"), .string("ctrl+alt+cmd+shift-h"),
                    .string("ctrl+alt+cmd+shift-a"),
                ]))
        #expect(document.value(at: ["bindings", "window_movedisplay_west"]) == nil)
    }

    @Test func anUnversionedFileWithTheOldDefaultsKeepsThemUntilAReset() throws {
        let original = version3File(version: nil)
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.text.hasPrefix(original))
        let bindings = document.value(at: ["bindings"])
        for command in [
            "window_focusedge_west", "window_focusedge_east", "window_moveedge_west", "window_moveedge_east",
        ] {
            #expect(bindings?[command] == nil)
        }
        #expect(bindings?["window_focus_west"] == .array([.string("ctrl+alt-leftarrow"), .string("ctrl+alt-h")]))
        #expect(bindings?["window_focusdisplay_west"] == .string("ctrl+alt+cmd-a"))
        let all = chords(in: bindings)
        #expect(Set(all).count == all.count)
        try store.apply(.resetToDefaults)
        #expect(
            store.shortcuts?.chords(for: .engine(command: "window_focusdisplay_west")).count == 3)
        #expect(store.shortcuts?.chords(for: .engine(command: "window_swap_first")).count == 3)
        #expect(store.shortcuts?.document.value(at: ["bindings", "window_focusedge_west"]) == nil)
    }

    @Test func retiredActionsStayListedForCustomBindings() throws {
        let (store, _) = try load()
        for command in [
            "window_focus_first", "window_focus_last", "window_movedisplay_west", "window_movedisplay_east",
        ] {
            let action = ShortcutAction.engine(command: command)
            #expect(ShortcutAction.editable.contains(action))
            #expect(store.shortcuts?.chords(for: action) == [])
        }
        try store.apply(.add(Chord([.control, .option, .command], "f"), to: .engine(command: "window_focus_first")))
        #expect(
            store.shortcuts?.chords(for: .engine(command: "window_focus_first")) == [
                Chord([.control, .option, .command], "f")
            ])
    }

    private func version4File(replacing changes: [String: String?] = [:], version: Int? = 4) -> String {
        var bindings = [
            "window_focusedge_west": "[\"ctrl+alt+cmd-leftarrow\", \"ctrl+alt+cmd-h\", \"ctrl+alt+cmd-a\"]",
            "window_focusedge_east": "[\"ctrl+alt+cmd-rightarrow\", \"ctrl+alt+cmd-l\", \"ctrl+alt+cmd-d\"]",
            "window_moveedge_west":
                "[\"ctrl+alt+cmd+shift-leftarrow\", \"ctrl+alt+cmd+shift-h\", \"ctrl+alt+cmd+shift-a\"]",
            "window_moveedge_east":
                "[\"ctrl+alt+cmd+shift-rightarrow\", \"ctrl+alt+cmd+shift-l\", \"ctrl+alt+cmd+shift-d\"]",
        ]
        for (command, value) in changes { bindings[command] = value }
        let text = "[bindings]\n" + bindings.sorted { $0.key < $1.key }.map { "\($0.key) = \($0.value)\n" }.joined()
        return version.map { text + "[miri]\ndefault_bindings_version = \($0)\n" } ?? text
    }

    @Test func version4EdgeDefaultsTransferToDirectMonitorFocusAndOneJobMoves() throws {
        let original = version4File()
        let before = try TOMLDocument(original)
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(store.keptDefaults.isEmpty)
        for (side, end) in [("west", "first"), ("east", "last")] {
            #expect(document.value(at: ["bindings", "window_focusedge_\(side)"]) == nil)
            #expect(document.value(at: ["bindings", "window_moveedge_\(side)"]) == nil)
            #expect(
                document.value(at: ["bindings", "window_focusdisplay_\(side)"])
                    == before.value(at: ["bindings", "window_focusedge_\(side)"]))
            #expect(
                document.value(at: ["bindings", "window_swap_\(end)"])
                    == before.value(at: ["bindings", "window_moveedge_\(side)"]))
        }
        #expect(
            document.value(at: ["miri", "default_bindings_version"]) == .integer(Int64(DefaultBinding.currentVersion)))
        let all = chords(in: document.value(at: ["bindings"]))
        #expect(Set(all).count == all.count)
    }

    @Test(arguments: [false, true])
    func deletedOrEmptiedVersion4EdgeFocusDoesNotEnableMonitorFocus(emptied: Bool) throws {
        let (store, document) = try load(
            version4File(replacing: ["window_focusedge_west": emptied ? "[]" : nil]))
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "window_focusedge_west"]) == (emptied ? .array([]) : nil))
        #expect(document.value(at: ["bindings", "window_focusdisplay_west"]) == nil)
        #expect(store.shortcuts?.chords(for: .engine(command: "window_focusdisplay_east")).count == 3)
    }

    @Test(
        arguments: ["window_focusdisplay_west", "window_focusdisplay_west_custom"], ["[]", "\"ctrl+alt+cmd-f\""])
    func anExistingDirectMonitorValueKeepsItsEdgePredecessor(command: String, custom: String) throws {
        let original = version4File(replacing: [command: custom])
        let before = try TOMLDocument(original)
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(
            document.value(at: ["bindings", command])
                == before.value(at: ["bindings", command]))
        #expect(
            document.value(at: ["bindings", "window_focusedge_west"])
                == before.value(at: ["bindings", "window_focusedge_west"]))
        let all = chords(in: document.value(at: ["bindings"]))
        #expect(Set(all).count == all.count)
    }

    @Test func aVersion4DirectMonitorScalarIsACustomBinding() throws {
        let (store, document) = try load(
            version4File(replacing: [
                "window_focusedge_west": nil, "window_focusdisplay_west": "\"ctrl+alt+cmd-a\"",
            ]))
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "window_focusdisplay_west"]) == .string("ctrl+alt+cmd-a"))
    }

    @Test func customizedEdgeFocusKeepsItsChordAndReportsTheMonitorConflictAcrossRestart() throws {
        let (store, document) = try load(
            version4File(replacing: ["window_focusedge_west": "\"ctrl+alt+cmd-h\""]))
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "window_focusedge_west"]) == .string("ctrl+alt+cmd-h"))
        #expect(
            document.value(at: ["bindings", "window_focusdisplay_west"])
                == .array([.string("ctrl+alt+cmd-leftarrow"), .string("ctrl+alt+cmd-a")]))
        #expect(
            store.keptDefaults == [
                KeptDefault(
                    action: .engine(command: "window_focusdisplay_west"),
                    kept: [
                        Chord([.control, .option, .command], "leftarrow"), Chord([.control, .option, .command], "a"),
                    ],
                    wanted: Chord([.control, .option, .command], "h"), owner: .other("window_focusedge_west"))
            ])
        #expect(
            store.shortcuts?.others.contains(
                Shortcuts.OtherBinding(
                    key: "window_focusedge_west", chords: [Chord([.control, .option, .command], "h")]))
                == true)
        let (restarted, _) = try load()
        #expect(restarted.issue == nil)
        #expect(restarted.keptDefaults == store.keptDefaults)
        try document.text.replacingOccurrences(of: "window_focusedge_west = \"ctrl+alt+cmd-h\"\n", with: "").write(
            to: url, atomically: true, encoding: .utf8)
        restarted.load(reduceMotion: false)
        #expect(restarted.keptDefaults.isEmpty)
    }

    @Test func transferredFocusDefaultsRespectStopAndOtherChordOwnersAcrossRestart() throws {
        let original =
            version4File(replacing: ["window_center": "\"ctrl+alt+cmd-leftarrow\""])
            + "stop_shortcut = \"ctrl+alt+cmd-h\"\n"
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "window_focusedge_west"]) == nil)
        #expect(document.value(at: ["bindings", "window_focusdisplay_west"]) == .string("ctrl+alt+cmd-a"))
        #expect(document.value(at: ["bindings", "window_center"]) == .string("ctrl+alt+cmd-leftarrow"))
        #expect(store.stopChordsToRegister == [Chord([.control, .option, .command], "h")])
        #expect(Set(store.keptDefaults.map(\.owner)) == [.action(.engine(command: "window_center")), .action(.stop)])
        let (restarted, _) = try load()
        #expect(restarted.issue == nil)
        #expect(restarted.keptDefaults == store.keptDefaults)
    }

    @Test func aVersion3MonitorScalarGainsOnlyFreeChordsWhenFirstColumnAndStopAreCustomized() throws {
        let original =
            version3File(replacing: [
                "window_focus_first": "[\"ctrl+alt+cmd-leftarrow\", \"ctrl+alt+cmd-f\"]"
            ]) + "stop_shortcut = \"ctrl+alt+cmd-h\"\n"
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "window_focusdisplay_west"]) == .string("ctrl+alt+cmd-a"))
        #expect(
            document.value(at: ["bindings", "window_focus_first"])
                == .array([.string("ctrl+alt+cmd-leftarrow"), .string("ctrl+alt+cmd-f")]))
        #expect(
            Set(store.keptDefaults.map(\.owner)) == [.action(.engine(command: "window_focus_first")), .action(.stop)])
    }

    @Test func aVersion3FileKeepsAManuallyAddedVersion4EdgeDefault() throws {
        let original = version4File(version: 3)
        let before = try TOMLDocument(original)
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        for (side, end) in [("west", "first"), ("east", "last")] {
            for edge in ["focusedge", "moveedge"] {
                #expect(
                    document.value(at: ["bindings", "window_\(edge)_\(side)"])
                        == before.value(at: ["bindings", "window_\(edge)_\(side)"]))
            }
            #expect(document.value(at: ["bindings", "window_focusdisplay_\(side)"]) == nil)
            #expect(document.value(at: ["bindings", "window_swap_\(end)"]) == nil)
        }
    }

    @Test func aVersion1FileKeepsAManuallyAddedVersion2MonitorDefault() throws {
        let (store, document) = try load(
            """
            [bindings]
            window_focusdisplay_west = "ctrl+alt+cmd-a"
            [miri]
            default_bindings_version = 1
            """)
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "window_focusdisplay_west"]) == .string("ctrl+alt+cmd-a"))
    }

    @Test func unversionedEdgeFocusDefaultsStayUntilReset() throws {
        let original = version4File(version: nil)
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.text.hasPrefix(original))
        #expect(document.value(at: ["bindings", "window_focusdisplay_west"]) == nil)
        #expect(document.value(at: ["bindings", "window_focusdisplay_east"]) == nil)
        #expect(document.value(at: ["bindings", "window_swap_first"]) == nil)
        #expect(document.value(at: ["bindings", "window_swap_last"]) == nil)
        try store.apply(.resetToDefaults)
        for (side, end) in [("west", "first"), ("east", "last")] {
            #expect(store.shortcuts?.document.value(at: ["bindings", "window_focusedge_\(side)"]) == nil)
            #expect(store.shortcuts?.chords(for: .engine(command: "window_focusdisplay_\(side)")).count == 3)
            #expect(store.shortcuts?.chords(for: .engine(command: "window_swap_\(end)")).count == 3)
        }
    }

    @Test func deletedFirstPositionAndMonitorMovesLeaveTheFirstPositionMoveUnbound() throws {
        let (store, document) = try load(
            version3File(replacing: ["window_swap_first": nil, "window_movedisplay_west": "[]"]))
        #expect(store.issue == nil)
        let bindings = document.value(at: ["bindings"])
        #expect(bindings?["window_swap_first"] == nil)
        #expect(bindings?["window_movedisplay_west"] == .array([]))
        #expect(bindings?["window_moveedge_west"] == nil)
        #expect(
            bindings?["window_swap_last"]
                == .array([
                    .string("ctrl+alt+cmd+shift-rightarrow"), .string("ctrl+alt+cmd+shift-l"),
                    .string("ctrl+alt+cmd+shift-d"),
                ]))
    }

    @Test func aCustomizedFirstPositionMoveStaysAndKeepsTheMonitorMoveDefault() throws {
        let (store, document) = try load(
            version3File(replacing: ["window_swap_first": "\"ctrl+alt+cmd+shift-f\""]))
        #expect(store.issue == nil)
        let bindings = document.value(at: ["bindings"])
        #expect(bindings?["window_swap_first"] == .string("ctrl+alt+cmd+shift-f"))
        #expect(bindings?["window_movedisplay_west"] == .string("ctrl+alt+cmd+shift-a"))
        #expect(bindings?["window_moveedge_west"] == nil)
        #expect(bindings?["window_movedisplay_east"] == nil)
        let all = chords(in: bindings)
        #expect(Set(all).count == all.count)
    }

    /// A file with the unchanged defaults that version 5 wrote, with `changes` applied. A `nil` value deletes the key.
    private func version5File(replacing changes: [String: TOMLValue?] = [:]) throws -> String {
        let moves = { (keys: [String]) in TOMLValue.array(keys.map { .string("ctrl+alt+cmd+shift-\($0)") }) }
        var bindings: [String: TOMLValue?] = [
            "window_swap_first": nil, "window_swap_last": nil,
            "window_moveedge_west": moves(["leftarrow", "h", "a"]),
            "window_moveedge_east": moves(["rightarrow", "l", "d"]),
            "window_focusedge_west": .array([]), "window_focusedge_east": .array([]),
        ]
        bindings.merge(changes) { $1 }
        var document = try DefaultBinding.adding(to: TOMLDocument(""))
        for (key, value) in bindings.sorted(by: { $0.key < $1.key }) {
            document =
                try value.map { try document.setting($0, table: ["bindings"], key: key) }
                ?? document.removing(table: ["bindings"], key: key)
        }
        return try document.setting(.integer(5), table: ["miri"], key: "default_bindings_version").text
    }

    @Test func anUnchangedVersion5FileUpgradesToTheNewInstallSet() throws {
        let (fresh, freshDocument) = try load()
        #expect(fresh.issue == nil)
        try FileManager.default.removeItem(at: url)
        let (store, document) = try load(try version5File())
        #expect(store.issue == nil)
        #expect(store.keptDefaults.isEmpty)
        #expect(document.value(at: ["bindings"]) == freshDocument.value(at: ["bindings"]))
        #expect(
            document.value(at: ["miri", "default_bindings_version"]) == .integer(Int64(DefaultBinding.currentVersion)))
        #expect(store.shortcuts?.others == [])
    }

    @Test(arguments: [
        "window_moveedge_west", "window_moveedge_east", "window_focusedge_west", "window_focusedge_east",
    ])
    func aCustomShortcutOnARemovedActionStaysAndShowsAsAnOtherBinding(command: String) throws {
        let version5Moves = try TOMLDocument(version5File())
        let (store, document) = try load(try version5File(replacing: [command: .string("fn-f1")]))
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", command]) == .string("fn-f1"))
        #expect(!ShortcutAction.editable.contains(.engine(command: command)))
        #expect(store.shortcuts?.others == [Shortcuts.OtherBinding(key: command, chords: [Chord([.function], "f1")])])
        // The removed action keeps its own chord, so the one-job move still gets every default chord.
        for (side, end) in [("west", "first"), ("east", "last")] {
            #expect(
                document.value(at: ["bindings", "window_swap_\(end)"])
                    == version5Moves.value(at: ["bindings", "window_moveedge_\(side)"]))
        }
        #expect(store.keptDefaults.isEmpty)
    }

    @Test func aTrimmedEdgeMoveStaysAndTheFirstPositionMoveGetsOnlyFreeChords() throws {
        let original = try version5File(replacing: [
            "window_moveedge_west": .array([.string("ctrl+alt+cmd+shift-leftarrow")])
        ])
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(
            document.value(at: ["bindings", "window_moveedge_west"])
                == .array([.string("ctrl+alt+cmd+shift-leftarrow")]))
        #expect(
            document.value(at: ["bindings", "window_swap_first"])
                == .array([.string("ctrl+alt+cmd+shift-h"), .string("ctrl+alt+cmd+shift-a")]))
        #expect(
            store.keptDefaults == [
                KeptDefault(
                    action: .engine(command: "window_swap_first"),
                    kept: [
                        Chord([.control, .option, .command, .shift], "h"),
                        Chord([.control, .option, .command, .shift], "a"),
                    ],
                    wanted: Chord([.control, .option, .command, .shift], "leftarrow"),
                    owner: .other("window_moveedge_west"))
            ])
    }

    @Test(arguments: [nil, TOMLValue.array([])])
    func aDeletedOrEmptiedVersion5EdgeMoveLeavesTheFirstPositionMoveUnbound(value: TOMLValue?) throws {
        let (store, document) = try load(try version5File(replacing: ["window_moveedge_west": value]))
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "window_moveedge_west"]) == value)
        #expect(document.value(at: ["bindings", "window_swap_first"]) == nil)
        #expect(store.shortcuts?.chords(for: .engine(command: "window_swap_last")).count == 3)
        #expect(store.keptDefaults.isEmpty)
    }

    @Test(arguments: ["window_swap_first", "window_swap_first_custom"])
    func anExistingFirstPositionMoveKeepsItsEdgePredecessor(command: String) throws {
        let original = try version5File(replacing: [command: .string("fn-f1")])
        let before = try TOMLDocument(original)
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", command]) == .string("fn-f1"))
        #expect(
            document.value(at: ["bindings", "window_moveedge_west"])
                == before.value(at: ["bindings", "window_moveedge_west"]))
        #expect(document.value(at: ["bindings", "window_moveedge_east"]) == nil)
        #expect(store.shortcuts?.chords(for: .engine(command: "window_swap_last")).count == 3)
    }

    @Test func removedTwoJobActionsAreNotListed() {
        for command in [
            "window_moveedge_west", "window_moveedge_east", "window_focusedge_west", "window_focusedge_east",
        ] {
            #expect(!ShortcutAction.editable.contains(.engine(command: command)))
        }
        #expect(ShortcutAction.engine(command: "window_swap_first").title == "Move column to first position")
        #expect(ShortcutAction.engine(command: "window_swap_last").title == "Move column to last position")
    }

    @Test func everyDirectionalActionUsesTheSameModifiersOnArrowsHJKLAndWASD() {
        let keys = [
            "west": ["leftarrow", "h", "a"], "east": ["rightarrow", "l", "d"], "north": ["uparrow", "k", "w"],
            "south": ["downarrow", "j", "s"],
        ]
        let directional = DefaultBinding.table.filter { row in row.chords.contains { $0.key.hasSuffix("arrow") } }
        #expect(directional.count == 16)
        let ends = ["first": "west", "last": "east"]
        for row in directional {
            let suffix = String(row.command.split(separator: "_").last!)
            let direction = ends[suffix] ?? suffix
            #expect(row.chords.map(\.key) == keys[direction], "\(row.command)")
            #expect(Set(row.chords.map(\.modifiers)).count == 1, "\(row.command)")
            #expect(row.chords.allSatisfy { !$0.modifiers.contains(.function) }, "\(row.command)")
        }
    }

    @Test func version6UpgradeAddsBringFloatingWindowsToFront() throws {
        let original = """
            [bindings]
            window_manage = "ctrl+alt-t"

            [miri]
            default_bindings_version = 6
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "window_raise_floating"]) == .string("ctrl+alt+shift-f"))
        #expect(document.value(at: ["bindings", "window_focus_managed"]) == nil)
        #expect(
            document.value(at: ["miri", "default_bindings_version"]) == .integer(Int64(DefaultBinding.currentVersion)))
        #expect(store.keptDefaults.isEmpty)
        #expect(ShortcutAction.editable.contains(.engine(command: "window_raise_floating")))
        #expect(ShortcutAction.editable.contains(.engine(command: "window_focus_managed")))
    }

    @Test func version6UpgradeReportsHeldBringFloatingWindowsChord() throws {
        let original = """
            [bindings]
            window_center = "ctrl+alt+shift-f"

            [miri]
            default_bindings_version = 6
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "window_center"]) == .string("ctrl+alt+shift-f"))
        #expect(document.value(at: ["bindings", "window_raise_floating"]) == nil)
        #expect(
            store.keptDefaults == [
                KeptDefault(
                    action: .engine(command: "window_raise_floating"), kept: [],
                    wanted: Chord([.control, .option, .shift], "f"),
                    owner: .action(.engine(command: "window_center")))
            ])
    }

    @Test func version6UpgradeKeepsExistingBringFloatingWindowsBinding() throws {
        let original = """
            [bindings]
            window_raise_floating = "ctrl+alt-g"

            [miri]
            default_bindings_version = 6
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "window_raise_floating"]) == .string("ctrl+alt-g"))
        #expect(store.keptDefaults.isEmpty)
    }

}
