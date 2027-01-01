import Foundation
import Testing

@testable import MiriCore

struct DefaultBindingsTests {
    private let temp: TempDirectory
    private var url: URL { temp.child("config.toml") }

    init() throws {
        temp = try TempDirectory(prefix: "miri-bindings", create: false)
    }

    private func load(
        _ original: String? = nil, layout: KeyLayout = KeyLayout(keys: [.init(code: 0x18, character: "=")])
    ) throws -> (ConfigurationStore, TOMLDocument) {
        if let original {
            try FileManager.default.createDirectory(at: temp.url, withIntermediateDirectories: true)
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

    @Test func anUpgradeAddsTheOverviewShortcut() throws {
        let (_, added) = try load("[miri]\ndefault_bindings_version = 7\n")
        #expect(added.value(at: ["bindings", "overview"]) == .string("ctrl+alt-o"))
        #expect(
            added.value(at: ["miri", "default_bindings_version"]) == .integer(Int64(DefaultBinding.currentVersion)))
    }

    @Test(arguments: [nil, "[miri]\ndefault_bindings_version = 8\n"])
    func newAndExistingUsersGetTheDesktopShortcutsOnce(original: String?) throws {
        let (store, document) = try load(original)
        #expect(document.value(at: ["bindings", "window_virtual_west"]) == .string("ctrl+alt+cmd-leftbracket"))
        #expect(document.value(at: ["bindings", "window_virtual_east"]) == .string("ctrl+alt+cmd-rightbracket"))
        for number in 1...9 {
            #expect(
                document.value(at: ["bindings", "window_virtualnum_\(number)"]) == .string("ctrl+alt+cmd-\(number)"))
        }
        for command in ["virtualadd", "virtualclose", "virtualmove_east", "virtualsend_east", "virtualsendnum_1"] {
            #expect(document.value(at: ["bindings", "window_\(command)"]) == nil, "\(command) has a default")
        }
        // A shortcut that the user removes stays away.
        let edited = document.text.replacingOccurrences(of: "window_virtualnum_3 = \"ctrl+alt+cmd-3\"\n", with: "")
        #expect(edited != document.text)
        try edited.write(to: url, atomically: true, encoding: .utf8)
        store.load(reduceMotion: false)
        #expect(store.issue == nil)
        #expect(try String(contentsOf: url, encoding: .utf8) == edited)
    }

    @Test func theDesktopShortcutsLeaveTheUsersKeysAlone() throws {
        let (store, document) = try load(
            """
            [miri]
            default_bindings_version = 8
            [bindings]
            window_center = "ctrl+alt+cmd-1"
            window_virtual_2 = "ctrl+alt+cmd-g"
            """)
        #expect(document.value(at: ["bindings", "window_center"]) == .string("ctrl+alt+cmd-1"))
        #expect(document.value(at: ["bindings", "window_virtualnum_1"]) == nil)
        // `window_virtual_2` names the same command, so its default is not added.
        #expect(document.value(at: ["bindings", "window_virtual_2"]) == .string("ctrl+alt+cmd-g"))
        #expect(document.value(at: ["bindings", "window_virtualnum_2"]) == nil)
        #expect(document.value(at: ["bindings", "window_virtualnum_3"]) == .string("ctrl+alt+cmd-3"))
        #expect(
            store.keptDefaults == [
                KeptDefault(
                    action: .engine(command: "window_virtualnum_1"), kept: [],
                    wanted: Chord([.control, .option, .command], "1"),
                    owner: .action(.engine(command: "window_center")))
            ])
    }

    @Test func anUpgradeLeavesATakenOverviewChordAloneAndReportsIt() throws {
        let (store, taken) = try load(
            "[miri]\ndefault_bindings_version = 7\n[bindings]\nwindow_center = \"ctrl+alt-o\"\n")
        #expect(store.issue == nil)
        #expect(taken.value(at: ["bindings", "window_center"]) == .string("ctrl+alt-o"))
        #expect(taken.value(at: ["bindings", "overview"]) == nil)
        #expect(
            store.keptDefaults == [
                KeptDefault(
                    action: .engine(command: "overview"), kept: [],
                    wanted: Chord([.control, .option], "o"),
                    owner: .action(.engine(command: "window_center")))
            ])
        let (restarted, _) = try load()
        #expect(restarted.issue == nil)
        #expect(restarted.keptDefaults == store.keptDefaults)
    }

    @Test func keepsUnversionedUserBindingsThatHoldDefaultChords() throws {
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

    @Test func backsUpTheOriginalFileBeforeUpgradingDefaults() throws {
        let original = """
            # My shortcuts.
            [bindings]
            window_center = "ctrl+alt-c"
            [miri]
            default_bindings_version = 7
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "overview"]) == .string("ctrl+alt-o"))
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
        let original = "[miri]\ndefault_bindings_version = 7\n"
        try FileManager.default.createDirectory(at: temp.url, withIntermediateDirectories: true)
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
            [miri]
            default_bindings_version = 7
            stop_shortcut = "ctrl+alt-o"
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "overview"]) == nil)
        #expect(document.value(at: ["miri", "stop_shortcut"]) == .string("ctrl+alt-o"))
        #expect(store.stopChordsToRegister == [Chord([.control, .option], "o")])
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
        ("window_virtualadd", "window_virtualadd"),
        ("window_virtualclose", "window_virtualclose"),
        ("window_virtualsendid_42_2", "window_virtualsendid_42_2"),
        ("window_virtualsendid_+42_02", "window_virtualsendid_42_2"),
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
        "overview_toggle", "window_virtualsendid", "window_virtualsendid_42", "window_virtualsendid_0_2",
        "window_virtualsendid_-1_2", "window_virtualsendid_42_0", "window_virtualsendid_42_east",
        "window_virtualsendid_42_2_extra", "window_virtualsendid_2147483648_2",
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

    @Test func unversionedFileSkipsReplacementDefaultsForBoundPredecessors() throws {
        let original = """
            [bindings]
            window_movedisplay_west = "ctrl+alt-g"
            window_focusedge_east = "ctrl+alt-p"
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "window_movedisplay_west"]) == .string("ctrl+alt-g"))
        #expect(document.value(at: ["bindings", "window_swap_first"]) == nil)
        #expect(document.value(at: ["bindings", "window_focusedge_east"]) == .string("ctrl+alt-p"))
        #expect(document.value(at: ["bindings", "window_focusdisplay_east"]) == nil)
        #expect(document.value(at: ["bindings", "window_swap_last"]) != nil)
    }

    @Test func unversionedFileAddsAndReportsBringFloatingWindowsToFront() throws {
        let (freshStore, freshDocument) = try load("[bindings]\nwindow_manage = \"ctrl+alt-t\"\n")
        #expect(freshStore.issue == nil)
        #expect(freshDocument.value(at: ["bindings", "window_raise_floating"]) == .string("ctrl+alt+shift-f"))
        #expect(freshDocument.value(at: ["bindings", "window_focus_managed"]) == nil)
        #expect(freshStore.keptDefaults.isEmpty)
        #expect(ShortcutAction.editable.contains(.engine(command: "window_raise_floating")))
        #expect(ShortcutAction.editable.contains(.engine(command: "window_focus_managed")))

        let (heldStore, heldDocument) = try load("[bindings]\nwindow_center = \"ctrl+alt+shift-f\"\n")
        #expect(heldStore.issue == nil)
        #expect(heldDocument.value(at: ["bindings", "window_center"]) == .string("ctrl+alt+shift-f"))
        #expect(heldDocument.value(at: ["bindings", "window_raise_floating"]) == nil)
        #expect(
            heldStore.keptDefaults == [
                KeptDefault(
                    action: .engine(command: "window_raise_floating"), kept: [],
                    wanted: Chord([.control, .option, .shift], "f"),
                    owner: .action(.engine(command: "window_center")))
            ])

        let (customStore, customDocument) = try load("[bindings]\nwindow_raise_floating = \"ctrl+alt-g\"\n")
        #expect(customStore.issue == nil)
        #expect(customDocument.value(at: ["bindings", "window_raise_floating"]) == .string("ctrl+alt-g"))
        #expect(customStore.keptDefaults.isEmpty)
    }

    @Test func version7UpgradeKeepsExistingOverviewBinding() throws {
        let original = """
            [bindings]
            overview = "ctrl+alt-g"

            [miri]
            default_bindings_version = 7
            """
        let (store, document) = try load(original)
        #expect(store.issue == nil)
        #expect(document.value(at: ["bindings", "overview"]) == .string("ctrl+alt-g"))
        #expect(
            document.value(at: ["miri", "default_bindings_version"]) == .integer(Int64(DefaultBinding.currentVersion)))
        #expect(store.keptDefaults.isEmpty)
    }

}
