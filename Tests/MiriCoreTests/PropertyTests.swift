import CoreGraphics
import Foundation
import Synchronization
import Testing

@testable import MiriCore

/// Deterministic PRNG so every property test failure is reproducible by seed.
private struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func bool() -> Bool { next() & 1 == 1 }

    mutating func int(in range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound) &+ 1
        return range.lowerBound + Int(next() % span)
    }

    mutating func double(in range: ClosedRange<Double>) -> Double {
        let unit = Double(next() >> 11) / Double(1 << 53)
        return range.lowerBound + unit * (range.upperBound - range.lowerBound)
    }

    mutating func pick<T>(_ items: [T]) -> T {
        items[Int(next() % UInt64(items.count))]
    }

    mutating func string(alphabet: [Character], length: ClosedRange<Int>) -> String {
        let count = int(in: length)
        var result = ""
        result.reserveCapacity(count)
        for _ in 0..<count {
            result.append(pick(alphabet))
        }
        return result
    }
}

/// Property tests turning past MiriCore bug fixes into universal invariants.
@Suite("MiriCore Property Tests")
struct MiriCorePropertyTests {
    /// Scales iteration budgets when `MIRI_PROP_MULTIPLIER` is set (e.g., `10` in nightly CI).
    private static var propMultiplier: Int {
        guard let raw = ProcessInfo.processInfo.environment["MIRI_PROP_MULTIPLIER"],
            let value = Int(raw)
        else { return 1 }
        return min(max(value, 1), 50)
    }

    // MARK: - 1. TOML round-trip, byte-preservation, non-editable rejection, and parser totality

    @Test func tomlValueRoundTripAndFramePreservation() throws {
        var rng = SplitMix64(seed: 0x544F_4D4C_0001)
        let keyChars = Array("abcXYZ012_- .\"\\é日本語")
        let strChars = Array("abc123 \t\n\"\\#'[]{}=é日本語\u{0008}\u{000C}")
        let tableNames = ["options", "bindings", "miri", "windows", "custom-section"]

        for iteration in 0..<(120 * Self.propMultiplier) {
            let table = [rng.pick(tableNames)]
            let key = rng.string(alphabet: keyChars, length: 1...12)
            let value: TOMLValue
            switch rng.int(in: 0...4) {
            case 0:
                value = .string(rng.string(alphabet: strChars, length: 0...24))
            case 1:
                value = .integer(Int64(rng.int(in: -100_000...100_000)))
            case 2:
                let scaled = Double(rng.int(in: -50_000...50_000)) / 100.0
                value = .float(scaled)
            case 3:
                value = .boolean(rng.bool())
            default:
                let count = rng.int(in: 0...5)
                let items = (0..<count).map { _ in TOMLValue.string(rng.string(alphabet: strChars, length: 0...10)) }
                value = .array(items)
            }

            let comment = "# keep-comment-\(iteration)"
            let initial = "\(comment)\n[anchor]\nuntouched = \"stay-\(iteration)\"\n"
            let doc = try TOMLDocument(initial)
            let updated = try doc.setting(value, table: table, key: key)

            #expect(
                updated.value(at: table + [key]) == value,
                "seed iteration \(iteration): failed round-trip for key=\(key.debugDescription)")
            // Byte-preservation frame property: original unrelated bytes remain an exact prefix.
            #expect(
                updated.text.hasPrefix(initial),
                "seed iteration \(iteration): setting key mutated unrelated bytes before the new section")

            // Removing the written key restores absence without altering original unrelated bytes,
            // and removing an already-absent key is a byte-identical no-op.
            let removed = try updated.removing(table: table, key: key)
            #expect(removed.value(at: table + [key]) == nil)
            #expect(removed.text.hasPrefix(initial))

            let removedAgain = try removed.removing(table: table, key: key)
            #expect(removedAgain.text == removed.text)
        }
    }

    @Test func tomlNonEditableInlineAndDottedStructuresAlwaysReject() throws {
        var rng = SplitMix64(seed: 0x544F_4D4C_0002)
        let keys = ["alpha", "beta", "gamma", "sensitivity", "top"]
        for _ in 0..<60 {
            let k = rng.pick(keys)
            let inlineDoc = try TOMLDocument("section = { \(k) = 1 }\n")
            #expect(throws: TOMLEditError.self) {
                _ = try inlineDoc.setting(.integer(2), table: ["section"], key: k)
            }
            #expect(throws: TOMLEditError.self) {
                _ = try inlineDoc.removing(table: ["section"], key: k)
            }

            let dottedDoc = try TOMLDocument("section.\(k) = 1\n")
            #expect(throws: TOMLEditError.self) {
                _ = try dottedDoc.setting(.integer(2), table: ["section"], key: k)
            }
            #expect(throws: TOMLEditError.self) {
                _ = try dottedDoc.removing(table: ["section"], key: k)
            }
        }
    }

    @Test func tomlParserTotalityAndErrorLineBounds() {
        var rng = SplitMix64(seed: 0x544F_4D4C_0003)
        let fuzzChars = Array("a1=_[]{}.,\"'\\#\n\r\t +-:09eTfu")
        for _ in 0..<(300 * Self.propMultiplier) {
            let input = rng.string(alphabet: fuzzChars, length: 0...80)
            // Count LF bytes so CRLF ("\r\n") counts as a newline rather than collapsing into 1 Swift Character.
            let lineCount = input.utf8.filter { $0 == 0x0A }.count + 1
            do {
                _ = try TOMLDocument(input)
            } catch {
                #expect(error.line >= 1 && error.line <= lineCount)
            }
        }
    }

    // MARK: - 2. Engine command, chord parsing, Unicode scalar parity, and KeyLayout laws

    @Test func engineCommandCanonicalizationIdempotenceAndAliases() throws {
        var rng = SplitMix64(seed: 0x434D_4400_0001)
        // Explicit alias-to-canonical expectations (catches broken alias mapping even if idempotent).
        let expectedAliases: [(String, String)] = [
            ("window_grow", "window_resize_grow"),
            ("window_shrink", "window_resize_shrink"),
            ("window_resize", "window_resize_grow"),
            ("window_fullwidth", "window_maximize"),
            ("window_stack", "window_stack_west"),
            ("window_unstack", "window_unstack_east"),
            ("window_focus_01", "window_focus_1"),
            ("window_focus_+3", "window_focus_3"),
            ("window_virtual_2", "window_virtualnum_2"),
            ("window_virtualnum_02", "window_virtualnum_2"),
            ("window_displaymove_0", "window_displaymove_0"),
            ("window_displaysend_+0", "window_displaysend_0"),
            ("mouse_display_0", "mouse_display_0"),
            ("window_float_id_42", "window_float_id_42"),
            ("window_focus_id_+7", "window_focus_id_7"),
            ("window_vertical_grow", "window_vertical_resize_grow"),
            ("window_vertical_step_shrink", "window_vertical_step_shrink"),
            ("window_focus_back", "window_focus_back"),
            ("window_focus_forward", "window_focus_forward"),
            ("window_togglefloatlayer", "window_togglefloatlayer"),
        ]
        for (input, expected) in expectedAliases {
            #expect(EngineCommand.canonical(input) == expected, "alias mismatch for \(input)")
            #expect(EngineCommand.canonical(expected) == expected, "not idempotent: \(expected)")
        }
        for sample in DefaultBinding.table.map(\.command) + ["quit", "restart", "printstate", "showmenu", "hidemenu"] {
            let first = try #require(EngineCommand.canonical(sample))
            #expect(EngineCommand.canonical(first) == first, "not idempotent: \(sample) -> \(first)")
        }

        // Zero-padding and leading '+' invariance checked against the exact expected non-nil canonical string.
        let numericMappings: [(rawPrefix: String, canonicalPrefix: String)] = [
            ("window_focus_", "window_focus_"),
            ("window_virtual_", "window_virtualnum_"),
            ("window_virtualnum_", "window_virtualnum_"),
            ("window_focus_id_", "window_focus_id_"),
            ("window_displaymove_", "window_displaymove_"),
            ("window_displaysend_", "window_displaysend_"),
            ("mouse_display_", "mouse_display_"),
        ]
        for _ in 0..<100 {
            let n = rng.int(in: 1...999)
            let zeros = String(repeating: "0", count: rng.int(in: 0...4))
            let plus = rng.bool() ? "+" : ""
            for (rawPrefix, canonicalPrefix) in numericMappings {
                let raw = "\(rawPrefix)\(plus)\(zeros)\(n)"
                #expect(EngineCommand.canonical(raw) == "\(canonicalPrefix)\(n)")
            }
        }

        // 0 is rejected for 1-based commands, accepted for 0-based display commands.
        #expect(EngineCommand.canonical("window_focus_0") == nil)
        #expect(EngineCommand.canonical("window_virtual_0") == nil)
        #expect(EngineCommand.canonical("window_float_id_0") == nil)
        #expect(EngineCommand.canonical("window_displaymove_0") == "window_displaymove_0")
        #expect(EngineCommand.canonical("mouse_display_0") == "mouse_display_0")

        // Combining mark after '_' must split at scalar '_' like Rust (bug 46126c4b).
        #expect(EngineCommand.canonical("quit_\u{0301}") == "quit")
        #expect(EngineCommand.canonical("window_maximize_\u{0301}") == "window_maximize")
        #expect(EngineCommand.canonical("showmenu_\u{0301}") == nil)
    }

    @Test func engineKeyUnicodeScalarSplittingAndWhitespaceParity() {
        let rustSpaces: [UnicodeScalar] = [
            "\u{0009}", "\u{000A}", "\u{000B}", "\u{000C}", "\u{000D}", "\u{0020}", "\u{0085}", "\u{00A0}",
            "\u{1680}", "\u{2000}", "\u{2001}", "\u{2002}", "\u{2003}", "\u{2004}", "\u{2005}", "\u{2006}",
            "\u{2007}", "\u{2008}", "\u{2009}", "\u{200A}", "\u{2028}", "\u{2029}", "\u{202F}", "\u{205F}",
            "\u{3000}",
        ]
        for space in rustSpaces {
            let s = String(space)
            #expect(EngineKey.problem(in: "\(s)ctrl\(s)+\(s)alt\(s)-\(s)h\(s)") == nil)
        }
        // Foundation considers zero-width space / BOM whitespace, but Rust rejects them (bug 8ad7a265).
        for nonRust in ["\u{200B}", "\u{FEFF}"] {
            let problem = EngineKey.problem(in: "\(nonRust)ctrl-h")
            if case .invalidModifier = problem {
            } else {
                Issue.record(
                    "Expected .invalidModifier for \(nonRust.debugDescription), got \(String(describing: problem))")
            }
        }
        // Combining mark after '+' or '-' must split at the ASCII separator first (bug eca2e2c9).
        if case .invalidModifier(_, let name) = EngineKey.problem(in: "ctrl+\u{0301}alt-h") {
            #expect(name == "\u{0301}alt")
        } else {
            Issue.record("Expected combining mark after '+' to belong to the second modifier")
        }
        if case .unknownKey(_, let key) = EngineKey.problem(in: "ctrl+alt-\u{0301}h") {
            #expect(key == "\u{0301}h")
        } else {
            Issue.record("Expected combining mark after '-' to belong to the key")
        }
    }

    @Test @MainActor func keyLayoutRoundTripAndConflictEquivalence() throws {
        let usLayout = try #require(KeyLayout(inputSourceID: "com.apple.keylayout.US"))
        let azerty = try #require(KeyLayout(inputSourceID: "com.apple.keylayout.French"))
        let layouts = [KeyLayout.positional, usLayout, azerty]

        var rng = SplitMix64(seed: 0x4B45_5900_0001)
        let modifierSets: [Set<ChordModifier>] = [
            [.control, .option], [.control, .option, .shift], [.command, .shift], [.control],
        ]

        // Fixed layout-specific physical-key conflict checks (not satisfied by string equality alone).
        #expect(usLayout.conflicts(Chord([.control, .option], "="), Chord([.control, .option], "equal")))
        #expect(!usLayout.conflicts(Chord([.control, .option], "-"), Chord([.control, .option], "equal")))
        #expect(azerty.conflicts(Chord([.control, .option], "-"), Chord([.control, .option], "equal")))
        #expect(!azerty.conflicts(Chord([.control, .option], "="), Chord([.control, .option], "equal")))

        for layout in layouts {
            let allCodes = EngineKey.layoutKeys.map(\.code) + EngineKey.literalKeys.map(\.code)
            var reachableNames: [String] = []
            for code in allCodes {
                if let name = layout.name(for: code) {
                    #expect(layout.keyCode(for: name) == code, "round-trip failed for code \(code) -> \(name)")
                    #expect(
                        EngineKey.problem(in: "ctrl-\(name)", layout: layout) == nil,
                        "name(for:) produced unreadable engine key: \(name)")
                    reachableNames.append(name)
                }
            }

            // Conflict relation laws: reflexivity, symmetry, transitivity, and modifier separation.
            let extraNames = ["=", "equal", "-", "minus", "1", "a", "q", "h", "leftarrow"]
            let candidates = reachableNames + extraNames
            for _ in 0..<200 {
                let mods1 = rng.pick(modifierSets)
                let mods2 = rng.pick(modifierSets)
                let a = Chord(mods1, rng.pick(candidates))
                let b = Chord(mods1, rng.pick(candidates))
                let c = Chord(mods1, rng.pick(candidates))

                #expect(layout.conflicts(a, a))
                #expect(layout.conflicts(a, b) == layout.conflicts(b, a))
                if layout.conflicts(a, b) && layout.conflicts(b, c) {
                    #expect(layout.conflicts(a, c))
                }
                if mods1 != mods2 {
                    let other = Chord(mods2, a.key)
                    #expect(!layout.conflicts(a, other))
                }
            }
        }
    }

    // MARK: - 3. DefaultBinding upgrade idempotence, user preservation, and Shortcuts invariants

    @Test @MainActor func defaultBindingUpgradeIdempotenceAndNoCollisions() throws {
        let layout = KeyLayout(inputSourceID: "com.apple.keylayout.US") ?? .positional
        var rng = SplitMix64(seed: 0x4249_4E44_0001)
        let customChords = [
            "ctrl+cmd-1", "ctrl+cmd-2", "ctrl+cmd-3", "ctrl+cmd-4", "ctrl+cmd-5",
            "alt+cmd-a", "alt+cmd-s", "alt+cmd-d", "alt+cmd-f", "alt+cmd-g",
            "ctrl+shift-f1", "ctrl+shift-f2", "ctrl+shift-f3", "ctrl+shift-f4",
        ]
        let commands = DefaultBinding.table.map(\.command)
        let raiseFloatingVersion = try #require(
            DefaultBinding.table.first { $0.command == "window_raise_floating" }?.version)

        for iteration in 0..<50 {
            var doc = try TOMLDocument("")
            var userPinned: [(String, TOMLValue)] = []
            var usedChords: Set<String> = []

            let versionChoice = rng.int(in: 0...DefaultBinding.currentVersion)
            if versionChoice > 0 {
                doc = try doc.setting(.integer(Int64(versionChoice)), table: ["miri"], key: "default_bindings_version")
            }

            let customCount = rng.int(in: 0...5)
            for _ in 0..<customCount {
                let cmd = rng.pick(commands)
                let chord = rng.pick(customChords)
                guard !usedChords.contains(chord), !userPinned.contains(where: { $0.0 == cmd }) else { continue }
                usedChords.insert(chord)
                let value: TOMLValue = rng.bool() ? .string(chord) : .array([.string(chord)])
                doc = try doc.setting(value, table: ["bindings"], key: cmd)
                userPinned.append((cmd, value))
            }

            let once = try DefaultBinding.adding(to: doc, layout: layout)
            let twice = try DefaultBinding.adding(to: once, layout: layout)

            // Idempotence: upgrading an already-upgraded document is a byte-identical no-op.
            #expect(twice.text == once.text, "iteration \(iteration): upgrade was not idempotent")

            // An older/unversioned config must actually be upgraded to `currentVersion` and gain eligible defaults.
            if versionChoice < DefaultBinding.currentVersion {
                #expect(
                    once.value(at: ["miri", "default_bindings_version"])
                        == .integer(Int64(DefaultBinding.currentVersion)),
                    "iteration \(iteration): version was not bumped to \(DefaultBinding.currentVersion)")
                let shortcuts = Shortcuts(document: once, layout: layout)
                if versionChoice < raiseFloatingVersion {
                    #expect(
                        !shortcuts.chords(for: .engine(command: "window_raise_floating")).isEmpty,
                        "iteration \(iteration): eligible default binding was not added")
                }
                if versionChoice == 0 {
                    #expect(
                        !shortcuts.chords(for: .engine(command: "window_focus_west")).isEmpty,
                        "iteration \(iteration): version-1 default binding was not added for unversioned config")
                }
            }

            // User preservation: every custom binding we wrote stays intact.
            for (cmd, expected) in userPinned {
                #expect(
                    once.value(at: ["bindings", cmd]) == expected,
                    "iteration \(iteration): user binding \(cmd) was overwritten")
            }

            // No introduced collisions among all active bindings + stop + find-window.
            let shortcuts = Shortcuts(document: once, layout: layout)
            let allChords: [Chord] =
                ShortcutAction.editable.flatMap { shortcuts.chords(for: $0) }
                + shortcuts.others.flatMap(\.chords)
            for i in allChords.indices {
                for j in allChords.indices where j > i {
                    #expect(
                        !layout.conflicts(allChords[i], allChords[j]),
                        "iteration \(iteration): collision introduced between \(allChords[i]) and \(allChords[j])"
                    )
                }
            }
        }

        // A user-held default chord must stay with the user's command rather than being copied onto the newer default.
        let heldDoc = try TOMLDocument(
            "[miri]\ndefault_bindings_version = 6\n[bindings]\nwindow_manage = \"ctrl+alt+shift-f\"\n")
        let upgradedHeld = try DefaultBinding.adding(to: heldDoc, layout: layout)
        #expect(
            upgradedHeld.value(at: ["miri", "default_bindings_version"])
                == .integer(Int64(DefaultBinding.currentVersion)))
        #expect(upgradedHeld.value(at: ["bindings", "window_manage"]) == .string("ctrl+alt+shift-f"))
        #expect(upgradedHeld.value(at: ["bindings", "window_raise_floating"]) == nil)

        // Verify ownership precedence directly when an engine binding collides with Stop and Find Window.
        let conflictDoc = try TOMLDocument(
            "[miri]\nstop_shortcut = \"ctrl+alt-q\"\nfind_window_shortcut = [\"ctrl+alt-q\", \"ctrl+alt-k\"]\n"
                + "[bindings]\nwindow_focus_west = \"ctrl+alt-k\"\n")
        let conflictShortcuts = Shortcuts(document: conflictDoc, layout: layout)
        #expect(conflictShortcuts.chordsToRegister(for: .stop) == [Chord([.control, .option], "q")])
        #expect(conflictShortcuts.chordsToRegister(for: .findWindow).isEmpty)
    }

    @Test @MainActor func shortcutEditsAndExclusionsStateMachine() throws {
        let layout = KeyLayout(inputSourceID: "com.apple.keylayout.US") ?? .positional
        var rng = SplitMix64(seed: 0x5348_4F52_0001)
        let actions: [ShortcutAction] = [
            .engine(command: "window_focus_west"),
            .engine(command: "window_focus_east"),
            .engine(command: "window_maximize"),
            .findWindow,
            .stop,
        ]
        let pool: [Chord] = [
            Chord([.control, .option], "h"),
            Chord([.control, .option], "l"),
            Chord([.control, .option], "f"),
            Chord([.control, .option], "q"),
            Chord([.control, .command], "k"),
            Chord([.control, .command], "j"),
        ]
        let apps = ["com.apple.Terminal", "com.mitchellh.ghostty", "com.apple.Safari"]

        var doc = try DefaultBinding.adding(to: try TOMLDocument(""), layout: layout)
        for step in 0..<80 {
            let shortcuts = Shortcuts(document: doc, layout: layout)
            let action = rng.pick(actions)
            let chord = rng.pick(pool)
            switch rng.int(in: 0...3) {
            case 0:
                let rejection = shortcuts.rejection(adding: chord, to: action)
                if rejection == nil {
                    doc = try shortcuts.adding(chord, to: action)
                    let updated = Shortcuts(document: doc, layout: layout)
                    #expect(
                        updated.chords(for: action).contains { layout.conflicts($0, chord) },
                        "step \(step): added chord missing")
                    #expect(updated.rejection(adding: chord, to: action) == .alreadyAssigned)
                } else {
                    #expect(throws: ShortcutRejection.self) {
                        _ = try shortcuts.adding(chord, to: action)
                    }
                }
            case 1:
                let existing = shortcuts.chords(for: action)
                if let victim = existing.first {
                    doc = try shortcuts.removing(victim, from: action)
                    let updated = Shortcuts(document: doc, layout: layout)
                    #expect(
                        !updated.chords(for: action).contains { layout.conflicts($0, victim) },
                        "step \(step): removed chord remained")
                    #expect(updated.excludedApps(for: victim).isEmpty)
                }
            case 2:
                let app = rng.pick(apps)
                if let assigned = shortcuts.chords(for: action).first {
                    let once = try shortcuts.addingExclusion(app, for: assigned)
                    let afterAdd = Shortcuts(document: once, layout: layout)
                    #expect(
                        afterAdd.excludedApps(for: assigned).contains(app),
                        "step \(step): addingExclusion did not record \(app)")
                    let twice = try afterAdd.addingExclusion(app, for: assigned)
                    #expect(once.text == twice.text, "step \(step): addingExclusion not idempotent")
                    doc = once
                }
            default:
                let app = rng.pick(apps)
                if let assigned = shortcuts.chords(for: action).first {
                    doc = try shortcuts.removingExclusion(app, for: assigned)
                    let updated = Shortcuts(document: doc, layout: layout)
                    #expect(!updated.excludedApps(for: assigned).contains(app))
                }
            }
        }
    }

    // MARK: - 4. WindowPlacement & WindowRecovery geometry laws

    @Test func windowPlacementAndRecoveryInvariants() {
        var rng = SplitMix64(seed: 0x4745_4F4D_0001)
        let eps = 1e-6

        for _ in 0..<(400 * Self.propMultiplier) {
            let visible = CGRect(
                x: rng.double(in: -2000...2000).rounded(),
                y: rng.double(in: -1500...1500).rounded(),
                width: rng.double(in: 200...3000).rounded(),
                height: rng.double(in: 200...2000).rounded())
            let frame = CGRect(
                x: rng.double(in: -4000...4000).rounded(),
                y: rng.double(in: -3000...3000).rounded(),
                width: rng.double(in: 0...4000).rounded(),
                height: rng.double(in: 0...3000).rounded())

            // WindowPlacement.fitted: containment, dimension clamping, idempotence, and fixed point.
            let fitted = WindowPlacement.fitted(frame, in: visible)
            #expect(fitted.minX >= visible.minX - eps && fitted.maxX <= visible.maxX + eps)
            #expect(fitted.minY >= visible.minY - eps && fitted.maxY <= visible.maxY + eps)
            #expect(abs(fitted.width - min(frame.width, visible.width)) <= eps)
            #expect(abs(fitted.height - min(frame.height, visible.height)) <= eps)
            #expect(WindowPlacement.fitted(fitted, in: visible) == fitted)
            if visible.contains(frame) {
                #expect(fitted == frame)
            }

            // WindowPlacement.enforcingMinimum: size floor, top-left pin (minX, maxY), idempotence.
            let minSize = CGSize(
                width: rng.double(in: 50...1200).rounded(),
                height: rng.double(in: 50...900).rounded())
            let enforced = WindowPlacement.enforcingMinimum(frame, minimum: minSize)
            #expect(enforced.width >= minSize.width - eps && enforced.height >= minSize.height - eps)
            #expect(abs(enforced.minX - frame.minX) <= eps)
            #expect(abs(enforced.maxY - frame.maxY) <= eps)
            #expect(WindowPlacement.enforcingMinimum(enforced, minimum: minSize) == enforced)
        }

        // WindowRecovery.target: known stranded windows MUST return a valid reachable target,
        // and known reachable windows MUST return nil.
        for _ in 0..<200 {
            let main = CGRect(x: 0, y: 25, width: 1512, height: 957)
            let secondary = CGRect(
                x: rng.bool() ? 1512 : -1920,
                y: rng.double(in: -200...200).rounded(),
                width: 1920, height: 1055)
            let displays = rng.bool() ? [main, secondary] : [main]

            let stranded = CGRect(
                x: rng.bool() ? 5000 : -5000,
                y: rng.double(in: -2000...2000).rounded(),
                width: rng.double(in: 100...3000).rounded(),
                height: rng.double(in: 100...2000).rounded())
            let recovered = WindowRecovery.target(for: stranded, displays: displays)
            #expect(recovered != nil, "stranded window \(stranded) was not recovered")
            if let recovered {
                let hosting = displays.first {
                    recovered.minX >= $0.minX - 1 && recovered.maxX <= $0.maxX + 1
                        && recovered.minY >= $0.minY - 1 && recovered.maxY <= $0.maxY + 1
                }
                #expect(hosting != nil, "recovered frame \(recovered) not inside any display \(displays)")
                if let host = hosting {
                    #expect(recovered.width <= (host.width * WindowRecovery.maximumFraction).rounded(.down) + eps)
                    #expect(recovered.height <= (host.height * WindowRecovery.maximumFraction).rounded(.down) + eps)
                }
                // Idempotence: a recovered window is already reachable.
                #expect(WindowRecovery.target(for: recovered, displays: displays) == nil)
            }

            // A window with only a narrow sliver (< 50%) on the secondary display (and no overlap with main)
            // must recover onto the secondary display rather than falling back to main.
            let sliverWidth = rng.double(in: 20...120).rounded()
            let winWidth = rng.double(in: 400...900).rounded()
            let winHeight = rng.double(in: 200...600).rounded()
            let secondaryX =
                secondary.minX > main.minX
                ? secondary.maxX - sliverWidth
                : secondary.minX - winWidth + sliverWidth
            let secondaryStranded = CGRect(
                x: secondaryX,
                y: secondary.minY + rng.double(in: 0...300).rounded(),
                width: winWidth,
                height: winHeight)
            let secondaryRecovered = WindowRecovery.target(for: secondaryStranded, displays: [main, secondary])
            #expect(secondaryRecovered != nil, "secondary-sliver window \(secondaryStranded) was not recovered")
            if let secondaryRecovered {
                #expect(
                    secondaryRecovered.minX >= secondary.minX - 1 && secondaryRecovered.maxX <= secondary.maxX + 1
                        && secondaryRecovered.minY >= secondary.minY - 1
                        && secondaryRecovered.maxY <= secondary.maxY + 1,
                    "secondary-sliver recovery \(secondaryRecovered) did not land on secondary \(secondary)")
                #expect(
                    secondaryRecovered.width <= (secondary.width * WindowRecovery.maximumFraction).rounded(.down) + eps)
                #expect(
                    secondaryRecovered.height
                        <= (secondary.height * WindowRecovery.maximumFraction).rounded(.down) + eps)
                #expect(WindowRecovery.target(for: secondaryRecovered, displays: [main, secondary]) == nil)
            }

            let reachable = CGRect(
                x: main.minX + rng.double(in: 0...400).rounded(),
                y: main.minY + rng.double(in: 0...200).rounded(),
                width: rng.double(in: 200...900).rounded(),
                height: rng.double(in: 200...600).rounded())
            #expect(WindowRecovery.target(for: reachable, displays: displays) == nil)
        }
    }

    // MARK: - 5. WindowRules regex round-trip, specificity monotonicity, and EOF move reversibility

    @Test func windowRulesRegexRoundTripSpecificityAndMoveReversibility() throws {
        var rng = SplitMix64(seed: 0x5255_4C45_0001)
        let titleChars = Array("abc123 .+*?^$()[]{}|\\/-é")

        // Regex escape/unescape and TOML save/reload round-trip with exact/contains semantics.
        for _ in 0..<(150 * Self.propMultiplier) {
            let literal = rng.string(alphabet: titleChars, length: 0...25)
            let escaped = WindowRule.regexEscaped(literal)
            #expect(WindowRule.regexUnescaped(escaped) == literal)
            #expect(WindowRule.literalFromRegex(escaped) == literal)

            let exact = WindowRule(bundleID: "com.example.App", matcher: .exactTitle(literal))
            let savedExact = try WindowRules(document: TOMLDocument("")).saving(exact)
            let reloadedExact = try #require(WindowRules(document: savedExact).rules.first)
            let matchWin = OpenWindowSnapshot(
                id: 1, pid: 1, bundleID: "com.example.App", appName: "App", title: literal)
            let otherWin = OpenWindowSnapshot(
                id: 2, pid: 1, bundleID: "com.example.App", appName: "App", title: literal + "X")
            #expect(reloadedExact.matcher == .exactTitle(literal))
            #expect(exact.matches(matchWin))
            #expect(!exact.matches(otherWin))
            #expect(reloadedExact.matches(matchWin))
            #expect(!reloadedExact.matches(otherWin))

            if !literal.isEmpty && literal != ".*" && literal != "^.*$" {
                let contains = WindowRule(bundleID: "com.example.App", matcher: .titleContains(literal))
                let savedContains = try WindowRules(document: TOMLDocument("")).saving(contains)
                let reloadedContains = try #require(WindowRules(document: savedContains).rules.first)
                #expect(reloadedContains.matcher == .titleContains(literal))
                #expect(contains.matches(matchWin))
                #expect(contains.matches(otherWin))
                #expect(reloadedContains.matches(matchWin))
                #expect(reloadedContains.matches(otherWin))
            }
        }

        // Specificity monotonicity + file-order tie-breaking.
        let sampleWindow = OpenWindowSnapshot(
            id: 1, pid: 10, bundleID: "com.example.App", appName: "App", title: "Inspector",
            subrole: "AXFloatingWindow", identifier: "inspector-panel")
        for _ in 0..<100 {
            let broadPlacement: WindowRule.Placement = rng.bool() ? .float : .keepTiled
            let narrowPlacement: WindowRule.Placement = broadPlacement == .float ? .keepTiled : .float
            let broad = WindowRule(
                id: "miri-rule-1", bundleID: "com.example.App", matcher: .allWindows, placement: broadPlacement)
            let narrowMatcher: WindowRule.Matcher = rng.pick([
                .identifier("inspector-panel"), .subrole("AXFloatingWindow"),
                .exactTitle("Inspector"), .titleContains("spec"),
            ])
            let narrow = WindowRule(
                id: "miri-rule-2", bundleID: "com.example.App", matcher: narrowMatcher, placement: narrowPlacement)

            // Narrower rule wins regardless of file order.
            #expect(WindowRules.effectivePlacement(for: sampleWindow, rules: [broad, narrow]) == narrowPlacement)
            #expect(WindowRules.effectivePlacement(for: sampleWindow, rules: [narrow, broad]) == narrowPlacement)

            // Equal specificity: earlier rule in file order wins.
            let peer = WindowRule(
                id: "miri-rule-3", bundleID: "com.example.App", matcher: .allWindows, placement: narrowPlacement)
            #expect(WindowRules.effectivePlacement(for: sampleWindow, rules: [broad, peer]) == broadPlacement)
            #expect(WindowRules.effectivePlacement(for: sampleWindow, rules: [peer, broad]) == narrowPlacement)
        }

        // Save/parse round-trip and moving reversibility even without trailing EOF newline (bug 9edd2161).
        var doc = try TOMLDocument("")
        let ruleInputs = [
            WindowRule(bundleID: "com.apple.Finder", matcher: .allWindows, placement: .float, openInBackground: false),
            WindowRule(
                bundleID: "com.example.One", matcher: .exactTitle("Settings [1]"), placement: .keepTiled,
                openInBackground: true),
            WindowRule(
                bundleID: "com.example.Two", matcher: .identifier("main-panel"), placement: .float,
                openInBackground: false),
        ]
        for rule in ruleInputs {
            doc = try WindowRules(document: doc).saving(rule)
        }
        // Strip trailing newline to exercise EOF-without-newline swap handling.
        let noTrailingNewline = try TOMLDocument(doc.text.trimmingCharacters(in: .newlines))
        let initialOrder = WindowRules(document: noTrailingNewline).rules.map(\.id)
        #expect(initialOrder.count == 3)

        var current = noTrailingNewline
        for _ in 0..<40 {
            let rules = WindowRules(document: current).rules
            let idx = rng.int(in: 0...(rules.count - 1))
            let offset = rng.bool() ? 1 : -1
            guard rules.indices.contains(idx + offset) else { continue }
            var expectedForward = rules.map(\.id)
            expectedForward.swapAt(idx, idx + offset)
            let moved = try WindowRules(document: current).moving(id: rules[idx].id, offset: offset)
            #expect(WindowRules(document: moved).rules.map(\.id) == expectedForward)
            let movedBack = try WindowRules(document: moved).moving(id: rules[idx].id, offset: -offset)
            #expect(WindowRules(document: movedBack).rules.map(\.id) == rules.map(\.id))
            current = moved
        }
    }

    // MARK: - 6. GestureState precedence lattice, GestureSettingsSnapshot, and StripMovement

    @Test func gestureStateLatticeAndStripMovementLaws() throws {
        var rng = SplitMix64(seed: 0x4745_5354_0001)
        let prefs: [StripGesture] = [.off, .three, .four]
        let statuses: [SetupStatus] = [.notChecked("nc"), .passed, .unableToVerify("u"), .problem("conflict")]
        let optInts: [Int?] = [nil, 0, 1, 2]
        let optBools: [Bool?] = [nil, false, true]

        for _ in 0..<250 {
            let s1 = GestureSettingsSnapshot(
                threeFingerSwipe: rng.pick(optInts), fourFingerSwipe: rng.pick(optInts),
                threeFingerDrag: rng.pick(optBools))
            let s2 = GestureSettingsSnapshot(
                threeFingerSwipe: rng.pick(optInts), fourFingerSwipe: rng.pick(optInts),
                threeFingerDrag: rng.pick(optBools))

            // Symmetry & reflexivity of differs.
            #expect(!s1.differs(from: s1))
            #expect(s1.differs(from: s2) == s2.differs(from: s1))

            // Making a field nil can never introduce a new difference.
            if !s1.differs(from: s2) {
                var masked = s1
                masked.threeFingerSwipe = nil
                #expect(!masked.differs(from: s2))
            }

            let env = GestureEnvironment(macOSVersion: rng.bool() ? "15.1" : "15.2", gestureSettings: s1)
            let verEnv = GestureEnvironment(macOSVersion: rng.bool() ? "15.1" : "15.2", gestureSettings: s2)
            let verification: GestureVerification? =
                rng.bool()
                ? GestureVerification(
                    fingers: rng.bool() ? .three : .four, reversed: rng.bool(),
                    environment: verEnv, date: Date(timeIntervalSince1970: 1000))
                : nil
            let pref = rng.pick(prefs)
            let status = rng.pick(statuses)
            let reversed = rng.bool()
            let state = GestureState.evaluate(
                preference: pref, reversed: reversed, verification: verification, environment: env, conflict: status)

            if pref == .off {
                #expect(state == .off)
            } else if case .problem(let message) = status {
                #expect(state == .conflict(message))
            } else if case .passed = status {
                #expect(state == .enabled(verifiedAt: nil))
            } else if let v = verification,
                v.retestReason(fingers: pref.fingers!, reversed: reversed, environment: env) == nil
            {
                #expect(state == .enabled(verifiedAt: v.date))
            } else {
                if case .needsTest = state {
                } else {
                    Issue.record("Expected .needsTest, got \(state)")
                }
            }
        }

        // Direct check (without delegating to `retestReason`) that changing one readable setting invalidates verification.
        let baseSettings = GestureSettingsSnapshot(threeFingerSwipe: 0, fourFingerSwipe: 2, threeFingerDrag: false)
        let changedSettings = GestureSettingsSnapshot(threeFingerSwipe: 1, fourFingerSwipe: 2, threeFingerDrag: false)
        #expect(baseSettings.differs(from: changedSettings))
        let baseVerification = GestureVerification(
            fingers: .three, reversed: false,
            environment: GestureEnvironment(macOSVersion: "15.1", gestureSettings: baseSettings),
            date: Date(timeIntervalSince1970: 1000))
        #expect(
            GestureState.evaluate(
                preference: .three, reversed: false, verification: baseVerification,
                environment: GestureEnvironment(macOSVersion: "15.1", gestureSettings: changedSettings),
                conflict: .unableToVerify("u")) == .needsTest(.gestureSettingsChanged))

        // StripMovement antisymmetry and resize immunity.
        func snapshot(windows: [(Int, Int, Int)]) throws -> EngineStateSnapshot {
            let rows = windows.map {
                "{\"window_id\":\($0.0),\"frame\":{\"x\":\($0.1),\"width\":\($0.2)}}"
            }.joined(separator: ",")
            let json =
                "{\"active\":{\"native_workspace_id\":1,\"virtual_workspace_number\":1},"
                + "\"virtual_workspaces\":[{\"number\":1,\"native_workspace_id\":1,\"windows\":[\(rows)]}]}"
            return try EngineStateSnapshot(json: Data(json.utf8))
        }

        for _ in 0..<100 {
            let count = rng.int(in: 1...5)
            let dx = rng.int(in: 1...400) * (rng.bool() ? 1 : -1)
            var beforeWindows: [(Int, Int, Int)] = []
            var afterWindows: [(Int, Int, Int)] = []
            var resizedWindows: [(Int, Int, Int)] = []
            for id in 0..<count {
                let x = rng.int(in: -500...1500)
                let w = rng.int(in: 200...900)
                beforeWindows.append((id, x, w))
                afterWindows.append((id, x + dx, w))
                resizedWindows.append((id, x + dx, w + (id == 0 ? 10 : 0)))
            }
            let a = try snapshot(windows: beforeWindows)
            let b = try snapshot(windows: afterWindows)
            let r = try snapshot(windows: resizedWindows)

            #expect(StripMovement.between(a, b) == (dx < 0 ? .left : .right))
            #expect(StripMovement.between(b, a) == (dx < 0 ? .right : .left))
            #expect(StripMovement.between(a, r) == nil)
        }
    }

    // MARK: - 7. ShortcutSearch invariants

    @Test @MainActor func shortcutSearchSubsetSelfMatchAndWhitespaceIdentity() throws {
        let layout = KeyLayout(inputSourceID: "com.apple.keylayout.US") ?? .positional
        let doc = try DefaultBinding.adding(to: try TOMLDocument(""), layout: layout)
        let shortcuts = Shortcuts(document: doc, layout: layout)
        let index = ShortcutSearch(bundle: .main)
        let actions = ShortcutAction.editable
        let actionSet = Set(actions)

        // Whitespace-only queries always preserve exact default order.
        for q in ["", " ", "  \t\n  "] {
            #expect(index.filter(actions, query: q, shortcuts: shortcuts) == actions)
        }
        // Nonmatching queries must filter down to empty (not return all actions).
        #expect(index.filter(actions, query: "zxqvbnm", shortcuts: shortcuts).isEmpty)

        // Every action matches its own title and word-reversed title; results are duplicate-free subsets.
        for action in actions {
            let title = action.title
            let results = index.filter(actions, query: title, shortcuts: shortcuts)
            #expect(results.contains(action), "action \(action) did not match its own title \(title)")
            #expect(Set(results).count == results.count, "duplicate results for \(title)")
            #expect(Set(results).isSubset(of: actionSet))

            let reversedWords = title.split(separator: " ").reversed().joined(separator: " ")
            let reversedResults = index.filter(actions, query: reversedWords, shortcuts: shortcuts)
            #expect(reversedResults.contains(action), "word-permuted query failed for \(title)")
        }
    }

    // MARK: - 8. CrashPolicy sliding window boundedness

    @Test func crashPolicyWindowBoundedness() {
        var rng = SplitMix64(seed: 0x4352_4153_0001)
        for _ in 0..<100 {
            var policy = CrashPolicy()
            var now = Date(timeIntervalSince1970: 1_000_000)
            var recent: [Date] = []

            for _ in 0..<30 {
                if rng.int(in: 0...9) == 0 {
                    policy.reset()
                    recent.removeAll()
                    continue
                }
                let step =
                    rng.int(in: 0...5) == 0
                    ? -Double(rng.int(in: 1...10_000))
                    : Double(rng.int(in: 0...400))
                now = now.addingTimeInterval(step)
                let shouldRestart = policy.recordCrash(at: now)
                recent =
                    recent.filter {
                        let elapsed = now.timeIntervalSince($0)
                        return elapsed >= 0 && elapsed < CrashPolicy.window
                    } + [now]
                #expect(shouldRestart == (recent.count < CrashPolicy.limit))
                #expect(policy.crashes.count == recent.count)
            }
        }
    }

    // MARK: - 9. WindowRuleRegex Thompson NFA totality, equivalence, and linear-time safety

    @Test func windowRuleRegexNFATotalityAndLinearTimeSafety() throws {
        var rng = SplitMix64(seed: 0x5245_4758_0001)
        let alphabet = Array("ab09^$.*+?()[]{}|\\-,&~:<>=_ \t\n/é日本語")
        let titles = ["", "Settings", "Inspector [1]", "日本語 タイトル", "emoji 😀", "aaa\nbbb"]
        for _ in 0..<(600 * Self.propMultiplier) {
            let pattern = rng.string(alphabet: alphabet, length: 0...32)
            let title = rng.pick(titles)
            // Totality: none of the regex helpers may crash or hang on malformed or arbitrary Unicode input.
            _ = WindowRule.literalFromRegex(pattern)
            _ = WindowRule.regexUnescaped(pattern)
            let escaped = WindowRule.regexEscaped(pattern)
            #expect(WindowRule.regexUnescaped(escaped) == pattern)
            #expect(WindowRule.literalFromRegex(escaped) == pattern)
            _ = WindowRule.RawMatch.safeSimpleRegexMatch(fromRustRegex: pattern, title: title)
        }

        // Literal equivalence: any escaped ASCII literal matches via the NFA iff it is a UTF-8 substring.
        let asciiAlphabet = Array("ab09[](){}^$.*+?|\\- :/")
        for _ in 0..<(200 * Self.propMultiplier) {
            let needle = rng.string(alphabet: asciiAlphabet, length: 1...12)
            let haystack = rng.string(alphabet: asciiAlphabet, length: 0...24)
            let escaped = WindowRule.regexEscaped(needle)
            #expect(
                WindowRule.RawMatch.safeSimpleRegexMatch(fromRustRegex: escaped, title: haystack)
                    == WindowRule.utf8Contains(haystack, needle))
            #expect(
                WindowRule.RawMatch.safeSimpleRegexMatch(fromRustRegex: "^\(escaped)$", title: haystack)
                    == WindowRule.utf8Equals(haystack, needle))
        }

        // Linear-time safety: backtracking-hostile shapes finish quickly with exact boolean results.
        let atoms = ["a", "[a-z]", "."]
        let innerQuants = ["+", "*", "{1,5}"]
        let outerQuants = ["+", "*", "{2,8}"]
        let hostileInput = String(repeating: "a", count: 120) + "\n"
        let allAs = String(repeating: "a", count: 10)
        for _ in 0..<(100 * Self.propMultiplier) {
            let atom = rng.pick(atoms)
            let nested = "^(\(atom)\(rng.pick(innerQuants)))\(rng.pick(outerQuants))$"
            #expect(WindowRule.RawMatch.safeSimpleRegexMatch(fromRustRegex: nested, title: hostileInput) == false)
            #expect(WindowRule.RawMatch.safeSimpleRegexMatch(fromRustRegex: nested, title: allAs) == true)
            let alt = "^(\(atom)|\(atom)\(atom))\(rng.pick(outerQuants))$"
            #expect(WindowRule.RawMatch.safeSimpleRegexMatch(fromRustRegex: alt, title: hostileInput) == false)
            #expect(WindowRule.RawMatch.safeSimpleRegexMatch(fromRustRegex: alt, title: allAs) == true)
        }
    }

    // MARK: - 10. TOML CRLF editing, implicit parent tables, and NaN/Inf verification

    @Test func tomlEditingCRLFImplicitTablesAndNaNRoundTrip() throws {
        var rng = SplitMix64(seed: 0x4352_4C46_0001)
        for _ in 0..<(100 * Self.propMultiplier) {
            let leadingBOM = rng.bool() ? "\u{FEFF}" : ""
            let newline = rng.bool() ? "\r\n" : "\n"
            let trailingEOFNewline = rng.bool()
            let sectionCount = rng.int(in: 2...5)
            var sections: [String] = []
            for idx in 0..<sectionCount {
                sections.append("[windows.r\(idx)]\(newline)title = \"v\(idx)\"")
            }
            let raw = leadingBOM + sections.joined(separator: newline + newline) + (trailingEOFNewline ? newline : "")
            var doc = try TOMLDocument(raw)
            var order = (0..<sectionCount).map { "r\($0)" }
            #expect(doc.subtableNames(in: ["windows"]) == order)

            for _ in 0..<5 {
                let a = rng.int(in: 0...(sectionCount - 1))
                let b = rng.int(in: 0...(sectionCount - 1))
                let before = doc.text
                doc = try doc.swappingTables(["windows", order[a]], ["windows", order[b]])
                order.swapAt(a, b)
                #expect(doc.subtableNames(in: ["windows"]) == order)
                #expect(doc.text.hasPrefix(leadingBOM))
                #expect(
                    !doc.text.unicodeScalars.enumerated().contains { idx, scalar in
                        scalar == "\r"
                            && (idx + 1 >= doc.text.unicodeScalars.count
                                || doc.text.unicodeScalars[
                                    doc.text.unicodeScalars.index(doc.text.unicodeScalars.startIndex, offsetBy: idx + 1)
                                ] != "\n")
                    })
                let reversed = try doc.swappingTables(["windows", order[a]], ["windows", order[b]])
                #expect(reversed.text == before)
            }

            let victim = order.remove(at: rng.int(in: 0...(order.count - 1)))
            let afterRemove = try doc.removingTable(["windows", victim])
            #expect(afterRemove.text.hasPrefix(leadingBOM))
            #expect(afterRemove.subtableNames(in: ["windows"]) == order)
        }

        // TOML 1.1: \xHH escapes, multiline inline tables, and optional-seconds times/date-times.
        for code in UInt32(0x00)...UInt32(0xFF) {
            let hex = String(format: "%02x", code)
            let doc = try TOMLDocument("v = \"\\x\(hex)\"\n")
            #expect(doc.value(at: ["v"]) == .string(String(Unicode.Scalar(code)!)))
        }
        for _ in 0..<(60 * Self.propMultiplier) {
            let hour = rng.int(in: 0...23)
            let minute = rng.int(in: 0...59)
            let hm = String(format: "%02d:%02d", hour, minute)
            let sep = rng.pick(["T", "t", " "])
            let offset = rng.pick(["", "Z", "z", "+05:30", "-08:00"])
            let dt = "2026-04-15\(sep)\(hm)\(offset)"
            let trailingComma = rng.bool() ? "," : ""
            let doc = try TOMLDocument(
                "\(rng.bool() ? "\u{FEFF}" : "")t = {\n  # comment\n  hm = \(hm),\n  dt = \(dt)\(trailingComma)\n}\n"
            )
            #expect(doc.value(at: ["t", "hm"]) == .dateTime(hm))
            #expect(doc.value(at: ["t", "dt"]) == .dateTime(dt))
        }

        // Implicit parent tables created by subtable headers accept new parent keys without losing subtables.
        let names = ["alpha", "beta", "gamma", "delta"]
        for _ in 0..<(60 * Self.propMultiplier) {
            let parent = rng.pick(names)
            let child = rng.pick(names)
            let childVal = Int64(rng.int(in: 1...999))
            let parentVal = Double(rng.int(in: 1...100)) / 10.0
            let doc = try TOMLDocument("[\(parent).\(child)]\nk = \(childVal)\n")
            let edited = try doc.setting(.float(parentVal), table: [parent], key: "p")
            #expect(edited.value(at: [parent, "p"]) == .float(parentVal))
            #expect(edited.value(at: [parent, child, "k"]) == .integer(childVal))
        }

        // Special IEEE 754 floats round-trip through TOMLDocument.setting self-verification.
        let nanDoc = try TOMLDocument("").setting(.float(.nan), table: ["t"], key: "v")
        if case .float(let value) = nanDoc.value(at: ["t", "v"]) {
            #expect(value.isNaN)
        } else {
            Issue.record("Expected NaN float value")
        }
        let infDoc = try TOMLDocument("").setting(.float(.infinity), table: ["t"], key: "v")
        #expect(infDoc.value(at: ["t", "v"]) == .float(.infinity))
        let negInfDoc = try TOMLDocument("").setting(.float(-.infinity), table: ["t"], key: "v")
        #expect(negInfDoc.value(at: ["t", "v"]) == .float(-.infinity))
    }

    // MARK: - 11. EngineSupervisor randomized state-machine invariants

    @MainActor @Test func engineSupervisorStateMachineInvariants() {
        var rng = SplitMix64(seed: 0x454E_4749_0001)
        for _ in 0..<(80 * Self.propMultiplier) {
            let launcher = FakeLauncher()
            var allowed = rng.bool()
            var now = Date(timeIntervalSince1970: 100_000)
            var liveEngine: FakeEngine?
            var recoveries = 0
            var exitedCount = 0
            var expectingStop = false

            let supervisor = EngineSupervisor(
                launcher: launcher,
                recoverWindows: { recoveries += 1 },
                shouldStart: { allowed },
                now: { now },
                sleep: { _ in await Task.yield() })

            for _ in 0..<40 {
                let liveCountBefore = launcher.engines.count
                switch rng.int(in: 0...8) {
                case 0:
                    supervisor.start()
                    if allowed && liveEngine == nil { expectingStop = false }
                case 1:
                    expectingStop = true
                    supervisor.stop()
                    if let current = liveEngine, current.exitsOnInterrupt {
                        liveEngine = nil
                        exitedCount += 1
                    }
                case 2:
                    supervisor.restartManually()
                    if allowed { expectingStop = false }
                    if let current = liveEngine, current.exitsOnInterrupt {
                        liveEngine = nil
                        exitedCount += 1
                    }
                case 3:
                    allowed.toggle()
                case 4:
                    let jump = rng.bool() ? Double(rng.int(in: 0...400)) : -Double(rng.int(in: 1...1000))
                    now = now.addingTimeInterval(jump)
                case 5:
                    if let current = liveEngine {
                        liveEngine = nil
                        exitedCount += 1
                        current.crash()
                    }
                case 6:
                    if let current = liveEngine {
                        liveEngine = nil
                        exitedCount += 1
                        current.onExit(EngineSupervisor.permissionRevokedExitCode)
                    }
                case 7:
                    if let current = liveEngine {
                        liveEngine = nil
                        exitedCount += 1
                        current.onExit(0)
                    }
                default:
                    launcher.failure = rng.bool() ? CocoaError(.fileNoSuchFile) : nil
                }

                if launcher.engines.count > liveCountBefore {
                    let newest = launcher.engines.last!
                    newest.exitsOnInterrupt = rng.bool()
                    // OneEngine + StopStands: a new engine can only launch when no prior engine was live and allowed.
                    #expect(liveEngine == nil)
                    #expect(allowed)
                    #expect(!expectingStop)
                    liveEngine = newest
                }

                // StoppedMeansNoEngine: stopped or failed implies no live process.
                if case .stopped = supervisor.state { #expect(liveEngine == nil) }
                if case .failed = supervisor.state { #expect(liveEngine == nil) }
                if case .running(let pid) = supervisor.state { #expect(liveEngine?.pid == pid) }
                // Recovery runs on every single engine exit.
                #expect(recoveries == exitedCount)
                // `isStopping` can only be true while a live engine exists.
                if supervisor.isStopping { #expect(liveEngine != nil) }
            }
            supervisor.stop()
        }
    }

    // MARK: - 12. LicenseManager randomized state-machine invariants

    @MainActor @Test func licenseManagerStateMachineInvariants() async {
        var rng = SplitMix64(seed: 0x4C49_4345_0001)
        for run in 0..<(30 * Self.propMultiplier) {
            let clock = FakeClock(Date(timeIntervalSince1970: 1_750_000_000 + Double(run * 1000)))
            let storage = InMemoryLicenseStorage()
            let revokedStore = InMemoryRevokedStore()
            let timers = FakeTimerScheduler()
            let serverState = Mutex((outcome: 0, nextInstance: 1))
            var revokedOnServer: Set<String> = []

            let transport = ScriptedTransport { request in
                let url = request.url?.absoluteString ?? ""
                if url.hasSuffix("/license/activate/") {
                    let (outcome, instID) = serverState.withLock { state -> (Int, Int) in
                        let current = state.nextInstance
                        if state.outcome != 2 { state.nextInstance += 1 }
                        return (state.outcome, current)
                    }
                    if outcome == 2 { throw URLError(.notConnectedToInternet) }
                    return httpResponse(for: request, status: 201, json: activationJSON(instanceId: "inst-\(instID)"))
                }
                let outcome = serverState.withLock { $0.outcome }
                if url.hasSuffix("/license/deactivate/") {
                    if outcome == 2 { throw URLError(.notConnectedToInternet) }
                    return httpResponse(for: request, status: 200, json: #"{"message":"Deactivated"}"#)
                }
                switch outcome {
                case 0:
                    return httpResponse(for: request, status: 200, json: validationValidJSON())
                case 1:
                    return httpResponse(
                        for: request, status: 404,
                        json: #"{"valid":false,"code":"REVOKED","detail":"Revoked"}"#)
                default:
                    throw URLError(.notConnectedToInternet)
                }
            }

            var manager = makeManager(
                storage: storage, revokedStore: revokedStore, transport: transport, clock: clock, timers: timers)
            _ = manager.startMonitoring()

            for _ in 0..<25 {
                storage.saveError = rng.int(in: 0...4) == 0 ? TestStorageError(message: "save fail") : nil
                storage.deleteError = rng.int(in: 0...4) == 0 ? TestStorageError(message: "delete fail") : nil
                let outcome = rng.int(in: 0...2)
                serverState.withLock { $0.outcome = outcome }

                switch rng.int(in: 0...6) {
                case 0:
                    await manager.activate(key: "MIR-PROP-KEY")
                    if let inst = manager.storedLicense?.instanceId {
                        revokedOnServer.remove(inst)
                    }
                case 1:
                    let beforeInst = manager.storedLicense?.instanceId
                    await manager.validate(silentOnNetworkError: rng.bool())
                    if outcome == 1, let beforeInst, !manager.cleanupPending || manager.storedLicense == nil {
                        revokedOnServer.insert(beforeInst)
                    }
                case 2:
                    let beforeInst = manager.storedLicense?.instanceId
                    await manager.deactivate()
                    if outcome != 2, let beforeInst {
                        revokedOnServer.insert(beforeInst)
                    }
                case 3:
                    manager.retryCleanup()
                case 4:
                    let delta: TimeInterval = rng.pick([
                        -3_600, 3_600, StoredLicense.refreshInterval,
                        StoredLicense.offlineLeaseDuration - 60, StoredLicense.offlineLeaseDuration + 60,
                    ])
                    clock.advance(by: delta)
                    let task = manager.checkLease()
                    await task?.value
                case 5:
                    manager.stopMonitoring()
                    manager = makeManager(
                        storage: storage, revokedStore: revokedStore, transport: transport, clock: clock,
                        timers: timers)
                    let task = manager.startMonitoring()
                    await task?.value
                default:
                    let task = manager.checkLease()
                    await task?.value
                }

                // Reconcile and verify core invariants after every step.
                _ = manager.reconcileGate()
                #expect((manager.gateState == .blocked) == manager.isBlockingStart)
                if manager.gateState == .blocked {
                    #expect(timers.activeHandle == nil)
                } else if let handle = timers.activeHandle {
                    // Refresh retry invariant: while allowed, timer never jumps past refreshInterval.
                    #expect(handle.interval >= 1)
                    #expect(handle.interval <= StoredLicense.refreshInterval)
                }
                if let stored = manager.storedLicense, revokedOnServer.contains(stored.instanceId) {
                    #expect(manager.gateState == .blocked)
                }
            }
            manager.stopMonitoring()
        }
    }

    // MARK: - 13. EngineLifecycleDecision and SetupChecker exhaustive gating invariants

    @Test func engineLifecycleDecisionAndSetupCheckerExhaustiveGating() {
        // Exhaustively verify all 2^6 = 64 boolean input combinations for shouldStartEngine.
        for mask in 0..<64 {
            let isQuitting = (mask & 1) != 0
            let stoppedByUser = (mask & 2) != 0
            let isLicenseBlockingStart = (mask & 4) != 0
            let hasStartBlockers = (mask & 8) != 0
            let accessibilityTrusted = (mask & 16) != 0
            let hasCompetingManager = (mask & 32) != 0
            let expected =
                !isQuitting && !stoppedByUser && !isLicenseBlockingStart && !hasStartBlockers
                && accessibilityTrusted && !hasCompetingManager
            #expect(
                EngineLifecycleDecision.shouldStartEngine(
                    isQuitting: isQuitting,
                    stoppedByUser: stoppedByUser,
                    isLicenseBlockingStart: isLicenseBlockingStart,
                    hasStartBlockers: hasStartBlockers,
                    accessibilityTrusted: accessibilityTrusted,
                    hasCompetingManager: hasCompetingManager) == expected)
        }

        // Verify SetupChecker.hasCompetingManager agrees with SetupChecker.evaluate(.competingManagers) on all subsets.
        let bundlePool = [
            "com.github.karinushka.paneru", "bobko.aerospace", "com.amethyst.Amethyst", "com.apple.Safari",
        ]
        let processPool = ["paneru", "AeroSpace", "yabai", "zsh"]
        var rng = SplitMix64(seed: 0x5345_5455_0001)
        for _ in 0..<(100 * Self.propMultiplier) {
            let bundles = Set(bundlePool.filter { _ in rng.bool() })
            let procs = Set(processPool.filter { _ in rng.bool() })
            let obs = SetupObservation(
                accessibilityTrusted: true, spansDisplays: false, stageManager: false,
                threeFingerSwipe: 0, fourFingerSwipe: 0, threeFingerDrag: false,
                edgeTiling: false, menuBarTiling: false, optionDragTiling: false,
                runningBundleIdentifiers: bundles, runningProcessNames: procs, macOSMajorVersion: 27)
            let checkBlocking = SetupChecker.evaluate(obs).first { $0.id == .competingManagers }?.isBlocking == true
            let liveCheck = SetupChecker.hasCompetingManager(
                runningBundleIdentifiers: bundles, runningProcessNames: procs)
            #expect(checkBlocking == liveCheck)
        }
    }

    // MARK: - 14. WindowRecovery overlapping/mirrored displays and draggable titlebar reachability

    @Test func windowRecoveryMirroredDisplaysTitleBarAndIdempotence() {
        var rng = SplitMix64(seed: 0x5245_434F_0002)
        for _ in 0..<(200 * Self.propMultiplier) {
            let display = CGRect(
                x: rng.double(in: -500...500).rounded(),
                y: rng.double(in: 25...120).rounded(),
                width: rng.double(in: 1000...2560).rounded(),
                height: rng.double(in: 700...1440).rounded())
            let mirrored = [display, display, display]
            let window = CGRect(
                x: display.minX + rng.double(in: -1200...2600).rounded(),
                y: display.minY + rng.double(in: -600...1200).rounded(),
                width: rng.double(in: 100...1600).rounded(),
                height: rng.double(in: 100...1200).rounded())

            // Duplicating an identical display (mirroring) must never change whether a window needs recovery.
            let singleTarget = WindowRecovery.target(for: window, displays: [display])
            let mirroredTarget = WindowRecovery.target(for: window, displays: mirrored)
            #expect((singleTarget == nil) == (mirroredTarget == nil))
            if let recovered = mirroredTarget {
                #expect(recovered.minY >= display.minY)
                #expect(WindowRecovery.target(for: recovered, displays: mirrored) == nil)
            }

            // A window whose titlebar lies strictly above the display's visible frame must always be recovered,
            // even when more than half of its body overlaps the display.
            let bodyHeight = rng.double(in: 300...600).rounded()
            let offTop = CGRect(
                x: display.minX + 100,
                y: display.minY - WindowRecovery.titleBarHeight - rng.double(in: 1...60).rounded(),
                width: 600,
                height: bodyHeight)
            let recoveredTop = WindowRecovery.target(for: offTop, displays: [display])
            #expect(recoveredTop != nil)
            if let recoveredTop {
                #expect(recoveredTop.minY >= display.minY)
                #expect(WindowRecovery.target(for: recoveredTop, displays: [display]) == nil)
            }
        }
    }

    // MARK: - 15. MiriDockSnapshot peek, focus, and column-reorder laws

    @Test func miriDockSnapshotPeekAndFocusLaws() {
        var rng = SplitMix64(seed: 0x444F_434B_0001)
        for _ in 0..<(150 * Self.propMultiplier) {
            let columnCount = rng.int(in: 2...7)
            var nextWindowID: Int32 = 100
            var columns: [MiriDockColumn] = []
            var allIDs: [Int32] = []
            for colIdx in 0..<columnCount {
                let rowCount = rng.int(in: 1...3)
                var windows: [MiriDockWindow] = []
                for row in 0..<rowCount {
                    let id = nextWindowID
                    nextWindowID += 1
                    allIDs.append(id)
                    windows.append(
                        MiriDockWindow(
                            id: id, bundleId: "com.example.App\(colIdx)", appName: "App\(colIdx)",
                            title: "Window \(id)", row: row, isFocused: colIdx == 0 && row == 0, isVisible: true))
                }
                let group = MiriDockAppGroup(
                    id: "\(colIdx):app", bundleId: "com.example.App\(colIdx)", appName: "App\(colIdx)",
                    windows: windows, isFocused: colIdx == 0)
                columns.append(
                    MiriDockColumn(
                        columnIndex: UInt32(colIdx), appGroups: [group], isFocused: colIdx == 0, visibility: .visible))
            }
            let snapshot = MiriDockSnapshot(
                displayId: 1, nativeWorkspaceId: 10, focusedWindowId: allIDs[0],
                columns: columns, visibleColumnRange: 0...(columnCount - 1), leadingFrameX: 0)

            // Reflexivity: identical snapshot never peeks.
            #expect(!snapshot.shouldRevealPeek(from: snapshot))

            // Bare focus change never reveals contextual peek.
            let targetID = rng.pick(allIDs)
            #expect(!snapshot.updatingFocus(windowId: targetID).shouldRevealPeek(from: snapshot))

            // Swapping any two distinct columns MUST reveal contextual peek even with identical column indices.
            let a = rng.int(in: 0...(columnCount - 1))
            var b = rng.int(in: 0...(columnCount - 1))
            if b == a { b = (a + 1) % columnCount }
            var swappedCols = columns
            let colA = columns[a]
            let colB = columns[b]
            swappedCols[a] = MiriDockColumn(
                columnIndex: colA.columnIndex, appGroups: colB.appGroups, isFocused: colB.isFocused,
                visibility: colA.visibility)
            swappedCols[b] = MiriDockColumn(
                columnIndex: colB.columnIndex, appGroups: colA.appGroups, isFocused: colA.isFocused,
                visibility: colB.visibility)
            let swapped = MiriDockSnapshot(
                displayId: snapshot.displayId, nativeWorkspaceId: snapshot.nativeWorkspaceId,
                focusedWindowId: snapshot.focusedWindowId, columns: swappedCols,
                visibleColumnRange: snapshot.visibleColumnRange, leadingFrameX: snapshot.leadingFrameX)
            #expect(swapped.shouldRevealPeek(from: snapshot))

            // Display switch or workspace switch MUST reveal peek.
            let otherDisplay = MiriDockSnapshot(
                displayId: 2, nativeWorkspaceId: snapshot.nativeWorkspaceId,
                focusedWindowId: snapshot.focusedWindowId, columns: columns,
                visibleColumnRange: snapshot.visibleColumnRange, leadingFrameX: snapshot.leadingFrameX)
            #expect(otherDisplay.shouldRevealPeek(from: snapshot))
        }
    }
}
