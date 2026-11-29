import Foundation
import Testing

@testable import MiriCore

struct WindowRulesTests {
    @Test func suggestsIdentifierOverSubroleAndTitleAndExcludesUnrelatedSiblings() {
        let previewA = OpenWindowSnapshot(
            id: 1, pid: 100, bundleID: "com.example.editor", appName: "Editor",
            title: "Preview A", role: "AXWindow", subrole: "AXStandardWindow", identifier: "editor-preview")
        let previewB = OpenWindowSnapshot(
            id: 2, pid: 100, bundleID: "com.example.editor", appName: "Editor",
            title: "Preview B", role: "AXWindow", subrole: "AXStandardWindow", identifier: "editor-preview")
        let doc = OpenWindowSnapshot(
            id: 3, pid: 100, bundleID: "com.example.editor", appName: "Editor",
            title: "Draft.md", role: "AXWindow", subrole: "AXStandardWindow", identifier: "editor-doc")

        let all = [previewA, previewB, doc]
        let suggestion = WindowRuleSuggestion.suggest(for: previewA, among: all)
        #expect(suggestion == .reliable(.identifier("editor-preview")))

        let candidate = WindowRule(
            bundleID: "com.example.editor", matcher: .identifier("editor-preview"), placement: .float)
        let preview = WindowRules.preview(saving: candidate, in: [], openWindows: all)
        #expect(preview.map(\.window.id) == [1, 2])
        #expect(preview.allSatisfy { $0.willFloat && $0.willChange })
    }

    @Test func returnsUnreliableWhenNoIdentifierSubroleOrStaticTitleExists() {
        let doc = OpenWindowSnapshot(
            id: 10, pid: 200, bundleID: "com.example.app", appName: "App",
            title: "Report.docx \u{2014} Word", role: "AXWindow", subrole: "AXStandardWindow", identifier: nil)
        #expect(WindowRuleSuggestion.suggest(for: doc, among: [doc]) == .unreliable)

        let uuidWindow = OpenWindowSnapshot(
            id: 11, pid: 200, bundleID: "com.example.app", appName: "App",
            title: "Untitled 1", role: "AXWindow", subrole: "AXStandardWindow",
            identifier: "550E8400-E29B-41D4-A716-446655440000")
        #expect(WindowRuleSuggestion.suggest(for: uuidWindow, among: [uuidWindow]) == .unreliable)
    }

    @Test func narrowerRuleWinsPerSettingAndOrderBreaksTies() throws {
        let doc = try TOMLDocument(
            """
            [windows.miri-rule-1]
            bundle_id = "com.example.editor"
            title = ".*"
            floating = true
            dont_focus = true

            [windows.miri-rule-2]
            bundle_id = "com.example.editor"
            title = ".*"
            identifier = "editor-preview"
            floating = false
            """)
        let rules = WindowRules(document: doc)
        #expect(rules.rules.count == 2)

        let preview = OpenWindowSnapshot(
            id: 1, pid: 100, bundleID: "com.example.editor", appName: "Editor",
            title: "Preview", identifier: "editor-preview")
        #expect(WindowRules.effectivePlacement(for: preview, rules: rules.rules) == .keepTiled)

        // Equal specificity tie-break uses Settings order.
        let tiedDoc = try TOMLDocument(
            """
            [windows.miri-rule-1]
            bundle_id = "com.example.editor"
            title = "Preview"
            floating = true

            [windows.miri-rule-2]
            bundle_id = "com.example.editor"
            title = ".*"
            subrole = "AXDialog"
            floating = false
            """)
        let tiedRules = WindowRules(document: tiedDoc)
        let dialogPreview = OpenWindowSnapshot(
            id: 2, pid: 100, bundleID: "com.example.editor", appName: "Editor",
            title: "Preview", subrole: "AXDialog")
        #expect(WindowRules.effectivePlacement(for: dialogPreview, rules: tiedRules.rules) == .float)

        let reordered = try tiedRules.moving(id: "miri-rule-2", offset: -1)
        let afterMove = WindowRules(document: reordered)
        #expect(afterMove.rules.map(\.id) == ["miri-rule-2", "miri-rule-1"])
        #expect(WindowRules.effectivePlacement(for: dialogPreview, rules: afterMove.rules) == .keepTiled)
    }

    @Test func saveEditRemovePreservesOtherWindowTables() throws {
        let initial = try TOMLDocument(
            """
            [windows.miri-gaps]
            title = ".*"
            horizontal_padding = 4

            [windows.miri-settings]
            title = ".*"
            bundle_id = "io.github.samanyudas.miri.dev"
            floating = true
            """)
        let saved = try WindowRules(document: initial).saving(
            WindowRule(
                bundleID: "com.example.editor",
                matcher: .identifier("editor-preview"),
                placement: .float,
                openInBackground: true))
        let parsed = WindowRules(document: saved)
        #expect(parsed.rules.count == 1)
        #expect(parsed.rules[0].bundleID == "com.example.editor")
        #expect(parsed.rules[0].matcher == .identifier("editor-preview"))
        #expect(parsed.rules[0].placement == .float)
        #expect(parsed.rules[0].openInBackground == true)
        #expect(saved.value(at: ["windows", "miri-gaps", "horizontal_padding"]) == .integer(4))
        #expect(saved.value(at: ["windows", "miri-settings", "floating"]) == .boolean(true))

        let removed = try parsed.removing(id: parsed.rules[0].id)
        #expect(WindowRules(document: removed).rules.isEmpty)
        #expect(removed.value(at: ["windows", "miri-settings", "floating"]) == .boolean(true))
    }

    @Test func previewAccountsForHandWrittenRulesEditedOutMatchesAndPreservesExtraKeys() throws {
        let doc = try TOMLDocument(
            """
            [windows.hand_float]
            bundle_id = "com.example.app"
            title = ".*"
            floating = true

            [windows.miri-rule-1]
            bundle_id = "com.example.app"
            title = ".*"
            floating = true
            width = 0.5
            """)
        let rules = WindowRules(document: doc)
        let win = OpenWindowSnapshot(
            id: 1, pid: 100, bundleID: "com.example.app", appName: "App", title: "Main", isFloating: true)

        // Earlier hand-written rule wins equal-specificity tie against a new Settings Keep tiled rule.
        let newKeepTiled = WindowRule(bundleID: "com.example.app", matcher: .allWindows, placement: .keepTiled)
        let preview = WindowRules.preview(saving: newKeepTiled, in: rules.allConfiguredRules, openWindows: [win])
        #expect(preview.count == 1)
        #expect(preview[0].willFloat == true)

        // Editing miri-rule-1 in place preserves its extra `width = 0.5` key and its position after hand_float.
        let edited = try rules.saving(
            WindowRule(id: "miri-rule-1", bundleID: "com.example.app", matcher: .allWindows, placement: .keepTiled))
        #expect(edited.value(at: ["windows", "miri-rule-1", "width"]) == .float(0.5))
        #expect(edited.value(at: ["windows", "miri-rule-1", "floating"]) == .boolean(false))

        // Narrowing an edited rule still previews windows that stop matching and will change back.
        let soloDoc = try TOMLDocument(
            """
            [windows.miri-rule-1]
            bundle_id = "com.example.app"
            title = ".*"
            floating = true
            """)
        let solo = WindowRules(document: soloDoc)
        let narrowed = WindowRule(
            id: "miri-rule-1", bundleID: "com.example.app", matcher: .identifier("preview"), placement: .float)
        let editPreview = WindowRules.preview(
            saving: narrowed, replacing: "miri-rule-1", in: solo.allConfiguredRules, openWindows: [win])
        #expect(editPreview.count == 1)
        #expect(editPreview[0].willFloat == false)
        #expect(editPreview[0].willChange == true)

        // Hand-written regex + role rule wins specificity over Settings Keep tiled rule, and EOF reorder stays valid TOML.
        let regexAndEof = try TOMLDocument(
            "[windows.hand_regex]\n"
                + "bundle_id = \"com.example.app\"\n"
                + "role = \"AXWindow\"\n"
                + "title = \"^Report [0-9]+$\"\n"
                + "floating = true\n\n"
                + "[windows.miri-rule-1]\n"
                + "bundle_id = \"com.example.app\"\n"
                + "title = \".*\"\n"
                + "floating = false\n\n"
                + "[windows.miri-rule-2]\n"
                + "bundle_id = \"com.example.other\"\n"
                + "title = \".*\"\n"
                + "floating = true")
        let regexRules = WindowRules(document: regexAndEof)
        let reportWin = OpenWindowSnapshot(
            id: 2, pid: 100, bundleID: "com.example.app", appName: "App",
            title: "Report 42", role: "AXWindow", isFloating: true)
        let regexPreview = WindowRules.preview(
            saving: WindowRule(bundleID: "com.example.app", matcher: .allWindows, placement: .keepTiled),
            in: regexRules.allConfiguredRules, openWindows: [reportWin])
        #expect(regexPreview[0].willFloat == true)

        let swapped = try regexRules.moving(id: "miri-rule-2", offset: -1)
        #expect(WindowRules(document: swapped).rules.map(\.id) == ["miri-rule-2", "miri-rule-1"])
    }
}
