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
        #expect(preview.allSatisfy { $0.willFloat == true && $0.willChange })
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
        #expect(WindowRules.certainEffectiveFloating(for: preview, rules: rules.rules) == false)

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
        #expect(WindowRules.certainEffectiveFloating(for: dialogPreview, rules: tiedRules.rules) == true)

        let reordered = try tiedRules.moving(id: "miri-rule-2", offset: -1)
        let afterMove = WindowRules(document: reordered)
        #expect(afterMove.rules.map(\.id) == ["miri-rule-2", "miri-rule-1"])
        #expect(WindowRules.certainEffectiveFloating(for: dialogPreview, rules: afterMove.rules) == false)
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
            border_radius = 12.0
            """)
        let rules = WindowRules(document: doc)
        let win = OpenWindowSnapshot(
            id: 1, pid: 100, bundleID: "com.example.app", appName: "App", title: "Main", isFloating: true)

        // Earlier hand-written rule wins equal-specificity tie against a new Settings Keep tiled rule.
        let newKeepTiled = WindowRule(bundleID: "com.example.app", matcher: .allWindows, placement: .keepTiled)
        let preview = WindowRules.preview(saving: newKeepTiled, in: rules.allConfiguredRules, openWindows: [win])
        #expect(preview.count == 1)
        #expect(preview[0].willFloat == true)

        // Editing miri-rule-1 in place preserves its extra `border_radius = 12.0` key and its position after hand_float.
        let edited = try rules.saving(
            WindowRule(id: "miri-rule-1", bundleID: "com.example.app", matcher: .allWindows, placement: .keepTiled))
        #expect(edited.value(at: ["windows", "miri-rule-1", "border_radius"]) == .float(12.0))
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

    @Test(arguments: [
        ("built-in", WindowRule.DisplayTarget.builtIn),
        ("Built-In", .builtIn),
        ("builtin", .builtIn),
        ("BUILTIN", .builtIn),
        ("external", .external),
        ("External", .external),
        ("main", .main),
        ("Main", .main),
        ("primary", .main),
        ("PRIMARY", .main),
        ("  external  ", .external),
        ("DELL U2723QE", .named("DELL U2723QE")),
        ("  LG UltraFine ", .named("LG UltraFine")),
        ("37D8832A-2D66-02CA-B9F7-8F30A301B230", .named("37D8832A-2D66-02CA-B9F7-8F30A301B230")),
    ])
    func readsADisplayTarget(raw: String, expected: WindowRule.DisplayTarget) {
        #expect(WindowRule.DisplayTarget(tomlValue: raw) == expected)
    }

    @Test func rejectsABlankDisplayTarget() {
        #expect(WindowRule.DisplayTarget(tomlValue: "") == nil)
        #expect(WindowRule.DisplayTarget(tomlValue: "   \n") == nil)
    }

    @Test func writesEachDisplayTargetAsTheEngineReadsIt() {
        #expect(WindowRule.DisplayTarget.builtIn.tomlValue == "built-in")
        #expect(WindowRule.DisplayTarget.external.tomlValue == "external")
        #expect(WindowRule.DisplayTarget.main.tomlValue == "main")
        #expect(WindowRule.DisplayTarget.named("DELL U2723QE").tomlValue == "DELL U2723QE")
        for target in [WindowRule.DisplayTarget.builtIn, .external, .main, .named("Studio Display")] {
            #expect(WindowRule.DisplayTarget(tomlValue: target.tomlValue) == target)
        }
    }

    @Test func parsesDisplayFromManagedAndHandWrittenRules() throws {
        let doc = try TOMLDocument(
            """
            [windows.miri-rule-1]
            bundle_id = "com.example.chat"
            title = ".*"
            display = "Built-in"

            [windows.hand_written]
            bundle_id = "com.example.editor"
            title = ".*"
            display = "DELL U2723QE"
            floating = false

            [windows.miri-rule-2]
            bundle_id = "com.example.music"
            title = ".*"
            display = "  "
            floating = true
            """)
        let rules = WindowRules(document: doc)
        #expect(rules.rules.map(\.id) == ["miri-rule-1", "miri-rule-2"])
        #expect(rules.rules[0].display == .builtIn)
        #expect(rules.rules[0].placement == nil)
        #expect(rules.rules[0].openInBackground == false)
        #expect(rules.rules[1].display == nil)
        #expect(rules.allConfiguredRules.first { $0.id == "hand_written" }?.display == .named("DELL U2723QE"))
    }

    @Test func savesEditsAndRemovesADisplayTarget() throws {
        let saved = try WindowRules(document: TOMLDocument("")).saving(
            WindowRule(bundleID: "com.example.chat", matcher: .allWindows, placement: nil, display: .external))
        #expect(saved.value(at: ["windows", "miri-rule-1", "display"]) == .string("external"))
        #expect(saved.value(at: ["windows", "miri-rule-1", "floating"]) == nil)
        #expect(saved.value(at: ["windows", "miri-rule-1", "dont_focus"]) == nil)

        // A display-only rule survives a reload from the saved text, as after a restart.
        let reloaded = WindowRules(document: try TOMLDocument(saved.text))
        #expect(reloaded.rules.count == 1)
        var rule = try #require(reloaded.rules.first)
        #expect(rule.display == .external)
        #expect(rule.placement == nil)
        #expect(rule.openInBackground == false)

        rule.display = .named("LG UltraFine")
        let renamed = try reloaded.saving(rule)
        #expect(renamed.value(at: ["windows", "miri-rule-1", "display"]) == .string("LG UltraFine"))
        let renamedRules = WindowRules(document: renamed)
        #expect(renamedRules.rules.first?.display == .named("LG UltraFine"))

        var cleared = try #require(renamedRules.rules.first)
        cleared.display = nil
        cleared.placement = .float
        let removed = try renamedRules.saving(cleared)
        #expect(removed.value(at: ["windows", "miri-rule-1", "display"]) == nil)
        #expect(removed.value(at: ["windows", "miri-rule-1", "floating"]) == .boolean(true))
        #expect(WindowRules(document: removed).rules.first?.display == nil)
    }

    @Test func editingADisplayKeepsTheRulesOtherKeys() throws {
        let doc = try TOMLDocument(
            """
            [windows.miri-rule-1]
            bundle_id = "com.example.app"
            title = ".*"
            floating = true
            dont_focus = true
            width = 0.5
            """)
        let rules = WindowRules(document: doc)
        var rule = try #require(rules.rules.first)
        rule.display = .main
        let saved = try rules.saving(rule)
        #expect(saved.value(at: ["windows", "miri-rule-1", "display"]) == .string("main"))
        #expect(saved.value(at: ["windows", "miri-rule-1", "floating"]) == .boolean(true))
        #expect(saved.value(at: ["windows", "miri-rule-1", "dont_focus"]) == .boolean(true))
        #expect(saved.value(at: ["windows", "miri-rule-1", "width"]) == .float(0.5))
    }

    @Test func duplicateModelDisplaysProduceDistinctUUIDOptionsAndLabels() {
        let displays = [
            ConnectedDisplay(name: "LG 27UK850", uuid: "UUID-RIGHT", minX: 2560, minY: 0, id: 3),
            ConnectedDisplay(name: "Built-in Retina Display", uuid: "UUID-BUILTIN", minX: -1440, minY: 0, id: 1),
            ConnectedDisplay(name: "LG 27UK850", uuid: "UUID-LEFT", minX: 0, minY: 0, id: 2),
        ]
        let options = WindowRule.DisplayTarget.connectedOptions(from: displays)
        #expect(
            options == [
                DisplayTargetOption(target: .named("Built-in Retina Display"), label: "Built-in Retina Display"),
                DisplayTargetOption(target: .named("UUID-LEFT"), label: "LG 27UK850 (1)"),
                DisplayTargetOption(target: .named("UUID-RIGHT"), label: "LG 27UK850 (2)"),
            ])
        #expect(WindowRule.DisplayTarget.displayLabel(for: "uuid-right", among: displays) == "LG 27UK850 (2)")
        #expect(
            WindowRule.DisplayTarget.displayLabel(for: "uuid-builtin", among: displays) == "Built-in Retina Display")
        #expect(WindowRule.DisplayTarget.displayLabel(for: "OFFLINE-UUID", among: displays) == "OFFLINE-UUID")

        // When one twin monitor is unplugged, a rule storing the remaining monitor's UUID
        // reuses that connected display's row rather than creating a duplicate model-name row.
        let solo = [displays[0], displays[1]]
        let soloOptions = WindowRule.DisplayTarget.connectedOptions(from: solo, preserving: .named("UUID-RIGHT"))
        #expect(
            soloOptions == [
                DisplayTargetOption(target: .named("Built-in Retina Display"), label: "Built-in Retina Display"),
                DisplayTargetOption(target: .named("UUID-RIGHT"), label: "LG 27UK850"),
            ])
    }

    @Test func keepTiledKindSpecificityDistinguishesAllWindowsFromTargetedMatchers() throws {
        let saved = try WindowRules(document: TOMLDocument("")).saving(
            WindowRule(bundleID: "notion.id", matcher: .allWindows, placement: .keepTiled))
        #expect(saved.value(at: ["windows", "miri-rule-1", "bundle_id"]) == .string("notion.id"))
        #expect(saved.value(at: ["windows", "miri-rule-1", "title"]) == .string(".*"))
        #expect(saved.value(at: ["windows", "miri-rule-1", "floating"]) == .boolean(false))
        #expect(saved.value(at: ["windows", "miri-rule-1", "identifier"]) == nil)
        #expect(saved.value(at: ["windows", "miri-rule-1", "subrole"]) == nil)

        let parsedAllWindows = try #require(WindowRules(document: saved).rules.first)
        #expect(parsedAllWindows.matcher == .allWindows)
        #expect(parsedAllWindows.matcher.kindSpecificity == 0)
        #expect(parsedAllWindows.specificity == 1)
        #expect(parsedAllWindows.targetsWindowKind == false)

        let targetedMatchers: [WindowRule.Matcher] = [
            .identifier("fixed-panel"),
            .subrole("AXFloatingWindow"),
            .exactTitle("Fixed Tool"),
            .titleContains("Inspector"),
        ]
        for matcher in targetedMatchers {
            let rule = WindowRule(bundleID: "com.example.tools", matcher: matcher, placement: .keepTiled)
            #expect(matcher.kindSpecificity == 1)
            #expect(rule.specificity == 2)
            #expect(rule.targetsWindowKind == true)
        }

        let handWrittenDoc = try TOMLDocument(
            """
            [windows.wildcard_star]
            bundle_id = "notion.id"
            title = ".*"
            floating = false

            [windows.wildcard_anchored]
            bundle_id = "notion.id"
            title = "^.*$"
            floating = false

            [windows.wildcard_empty]
            bundle_id = "notion.id"
            title = ""
            floating = false

            [windows.role_targeted]
            bundle_id = "com.example.tools"
            role = "AXWindow"
            title = ".*"
            floating = false

            [windows.title_targeted]
            bundle_id = "com.apple.finder"
            title = "^MiriDMGBranded$"
            floating = false
            """)
        let allRules = WindowRules(document: handWrittenDoc).allConfiguredRules
        let ruleByID = Dictionary(uniqueKeysWithValues: allRules.map { ($0.id, $0) })

        for wildcardID in ["wildcard_star", "wildcard_anchored", "wildcard_empty"] {
            let rule = try #require(ruleByID[wildcardID])
            #expect(rule.targetsWindowKind == false)
            #expect(rule.specificity == 1)
        }
        for targetedID in ["role_targeted", "title_targeted"] {
            let rule = try #require(ruleByID[targetedID])
            #expect(rule.targetsWindowKind == true)
            #expect(rule.specificity == 2)
        }
    }

    private func makeNotionWindow(
        id: UInt32,
        bundleID: String = "notion.id",
        appName: String = "Notion",
        title: String = "Workspace",
        role: String? = "AXWindow",
        subrole: String? = "AXStandardWindow",
        identifier: String? = nil,
        isFloating: Bool = false,
        autoFloats: Bool = false,
        manualOverride: Bool? = nil,
        hasLivePlacement: Bool = true
    ) -> OpenWindowSnapshot {
        OpenWindowSnapshot(
            id: id, pid: 100, bundleID: bundleID, appName: appName, title: title,
            role: role, subrole: subrole, identifier: identifier,
            isFloating: isFloating, autoFloats: autoFloats,
            manualOverride: manualOverride, hasLivePlacement: hasLivePlacement)
    }

    @Test func previewReflectsAutoFloatOverridesAndStoppedFallback() {
        let globalFloat = WindowRule(id: "global-float", bundleID: "", matcher: .allWindows, placement: .float)
        let candidateKeepTiled = WindowRule(bundleID: "notion.id", matcher: .allWindows, placement: .keepTiled)
        let normalWindow = makeNotionWindow(id: 10, isFloating: true, manualOverride: false)
        let helperWindow = makeNotionWindow(
            id: 11, title: "", isFloating: true, autoFloats: true, manualOverride: false)

        let preview = WindowRules.preview(
            saving: candidateKeepTiled, in: [globalFloat], openWindows: [normalWindow, helperWindow])
        #expect(preview.count == 2)
        #expect(preview.first { $0.id == 10 }?.willFloat == false)
        #expect(preview.first { $0.id == 11 }?.willFloat == true)

        // Manual tile/float overrides stay intact across rule previews.
        let manuallyTiled = makeNotionWindow(
            id: 12, title: "Quick", role: nil, subrole: nil, autoFloats: true, manualOverride: true)
        #expect(
            WindowRules.preview(
                saving: WindowRule(bundleID: "notion.id", matcher: .allWindows, placement: .float),
                in: [], openWindows: [manuallyTiled]
            ).first?.willFloat == false)

        let manuallyFloated = makeNotionWindow(id: 14, isFloating: true, manualOverride: true)
        let floatOverride = WindowRules.preview(saving: candidateKeepTiled, in: [], openWindows: [manuallyFloated])
        #expect(floatOverride.first?.currentlyFloating == true)
        #expect(floatOverride.first?.willFloat == true)

        // Stopped-engine AX fallback (`hasLivePlacement == false`) reports unknown placement rather than guessing.
        let axFallback = makeNotionWindow(
            id: 21, title: "Quick Find", subrole: "AXDialog", autoFloats: true, hasLivePlacement: false)
        for candidate in [
            WindowRule(bundleID: "notion.id", matcher: .allWindows, placement: .float),
            candidateKeepTiled,
            WindowRule(bundleID: "notion.id", matcher: .subrole("AXDialog"), placement: .keepTiled),
        ] {
            let item = WindowRules.preview(saving: candidate, in: [], openWindows: [axFallback]).first
            #expect(item?.currentlyFloating == nil)
            #expect(item?.willFloat == nil)
            #expect(item?.willChange == false)
        }
    }

    @Test func previewPreservesManagedRoleEmptyAttributesAndExactLiteralMatching() throws {
        // Managed miri-rule-* with preserved role = "AXWindow" keeps targetsWindowKind == true and force-tiles helpers.
        let helperWindow = makeNotionWindow(
            id: 11, title: "", isFloating: true, autoFloats: true, manualOverride: false)
        let nonWindowHelper = makeNotionWindow(
            id: 13, title: "Popover", role: "AXPopover", subrole: nil, isFloating: true, autoFloats: true,
            manualOverride: false)
        let doc = try TOMLDocument(
            """
            [windows.miri-rule-1]
            bundle_id = "notion.id"
            role = "AXWindow"
            title = ".*"
            floating = false
            """)
        let parsed = WindowRules(document: doc)
        let rule = try #require(parsed.rules.first)
        #expect(rule.matcher == .allWindows)
        #expect(rule.targetsWindowKind == true)
        #expect(rule.specificity == 2)
        #expect(rule.certainMatch(helperWindow) == true)
        #expect(rule.certainMatch(nonWindowHelper) == false)

        let roleCandidate = WindowRule(
            id: "miri-rule-1", bundleID: "notion.id", matcher: .allWindows, placement: .keepTiled)
        let rolePreview = WindowRules.preview(
            saving: roleCandidate, replacing: "miri-rule-1",
            in: parsed.allConfiguredRules, openWindows: [helperWindow, nonWindowHelper])
        #expect(rolePreview.map(\.id) == [11])
        #expect(rolePreview.first?.willFloat == false)

        // Empty identifier never matches; empty role/subrole use exact optional equality; ^.*$ rejects newlines.
        let attrDoc = try TOMLDocument(
            """
            [windows.miri-rule-2]
            bundle_id = "notion.id"
            identifier = ""
            title = ".*"
            floating = true

            [windows.miri-rule-3]
            bundle_id = "notion.id"
            title = "^.*$"
            floating = true

            [windows.miri-rule-4]
            bundle_id = "notion.id"
            role = ""
            subrole = ""
            title = ".*"
            floating = true
            """)
        let attrRules = Dictionary(
            uniqueKeysWithValues: WindowRules(document: attrDoc).allConfiguredRules.map { ($0.id, $0) })
        let noIdentWin = makeNotionWindow(id: 15, title: "Main", role: nil, subrole: nil)
        #expect(attrRules["miri-rule-2"]?.certainMatch(noIdentWin) == false)
        #expect(
            attrRules["miri-rule-2"]?.certainMatch(
                makeNotionWindow(id: 16, title: "Main", role: nil, subrole: nil, identifier: "")) == false)

        let emptyRoleRule = try #require(attrRules["miri-rule-4"])
        #expect(emptyRoleRule.certainMatch(noIdentWin) == false)
        #expect(emptyRoleRule.certainMatch(makeNotionWindow(id: 18, title: "Main", role: "", subrole: "")) == true)
        #expect(emptyRoleRule.certainMatch(makeNotionWindow(id: 19, title: "Main")) == false)

        let anchoredRule = try #require(attrRules["miri-rule-3"])
        #expect(anchoredRule.targetsWindowKind == false)
        #expect(anchoredRule.certainMatch(noIdentWin) == true)
        #expect(
            anchoredRule.certainMatch(makeNotionWindow(id: 17, title: "line1\nline2", role: nil, subrole: nil)) == false
        )
        #expect(
            anchoredRule.certainMatch(makeNotionWindow(id: 20, title: "Workspace\n", role: nil, subrole: nil)) == false)
        #expect(anchoredRule.certainMatch(makeNotionWindow(id: 44, title: "a\r\nb", role: nil, subrole: nil)) == false)
        #expect(anchoredRule.certainMatch(makeNotionWindow(id: 45, title: "a\rb", role: nil, subrole: nil)) == true)

        // Editing a managed rule that preserves `role` keeps literal `.exactTitle` matching (`Workspace` != `Workspace\n`).
        let managedRoleStore = WindowRules(
            document: try TOMLDocument(
                """
                [windows.miri-rule-5]
                bundle_id = "notion.id"
                role = "AXWindow"
                title = ".*"
                floating = true
                """))
        let exactWin = makeNotionWindow(id: 22)
        let newlineHelper = makeNotionWindow(
            id: 23, title: "Workspace\n", subrole: "AXUnknown", isFloating: true, autoFloats: true)
        let exactHelper = makeNotionWindow(id: 24, subrole: "AXUnknown", autoFloats: true)
        let wrongRoleWin = makeNotionWindow(id: 25, role: "AXSheet")
        let editedRoleCandidate = WindowRule(
            id: "miri-rule-5", bundleID: "notion.id", matcher: .exactTitle("Workspace"), placement: .keepTiled)
        let editedRolePreview = WindowRules.preview(
            saving: editedRoleCandidate, replacing: "miri-rule-5",
            in: managedRoleStore.allConfiguredRules, openWindows: [exactWin, newlineHelper])
        #expect(editedRolePreview.first { $0.id == 22 }?.willFloat == false)
        #expect(editedRolePreview.first { $0.id == 23 }?.willFloat == true)

        let reparsedRoleStore = WindowRules(document: try managedRoleStore.saving(editedRoleCandidate))
        let reparsedRule5 = try #require(reparsedRoleStore.rules.first { $0.id == editedRoleCandidate.id })
        let secondRoleCandidate = WindowRule(
            id: reparsedRule5.id, bundleID: reparsedRule5.bundleID,
            matcher: .exactTitle("Workspace"), placement: .keepTiled, openInBackground: true)
        let secondPreview = WindowRules.preview(
            saving: secondRoleCandidate, replacing: reparsedRule5.id,
            in: reparsedRoleStore.allConfiguredRules,
            openWindows: [exactWin, newlineHelper, exactHelper, wrongRoleWin])
        #expect(secondPreview.map(\.id) == [22, 24])
        #expect(secondPreview.allSatisfy { $0.willFloat == false })

        let postSaveFloat = WindowRule(bundleID: "notion.id", matcher: .allWindows, placement: .float)
        let postSavePreview = WindowRules.preview(
            saving: postSaveFloat, replacing: nil,
            in: reparsedRoleStore.allConfiguredRules,
            openWindows: [exactWin, newlineHelper, exactHelper, wrongRoleWin])
        #expect(postSavePreview.first { $0.id == 22 }?.willFloat == false)
        #expect(postSavePreview.first { $0.id == 23 }?.willFloat == true)
        #expect(postSavePreview.first { $0.id == 24 }?.willFloat == false)
        #expect(postSavePreview.first { $0.id == 25 }?.willFloat == true)

        // UTF-8 exact & substring matching distinguishes NFC from NFD; redundant punctuation escapes stay literal.
        let accentedDoc = try TOMLDocument(
            """
            [windows.miri-rule-6]
            bundle_id = "notion.id"
            role = "AXWindow"
            title = "^Caf\\u00E9$"
            floating = false
            """)
        let nfcWin = makeNotionWindow(id: 26, title: "Caf\u{00E9}")
        let nfdWin = makeNotionWindow(id: 27, title: "Cafe\u{0301}")
        let savedAccented = try WindowRules(document: accentedDoc).saving(
            WindowRule(
                id: "miri-rule-6", bundleID: "notion.id", matcher: .exactTitle("Caf\u{00E9}"), placement: .keepTiled))
        let accentedPreview = WindowRules.preview(
            saving: postSaveFloat, replacing: nil,
            in: WindowRules(document: savedAccented).allConfiguredRules, openWindows: [nfcWin, nfdWin])
        #expect(accentedPreview.first { $0.id == 26 }?.willFloat == false)
        #expect(accentedPreview.first { $0.id == 27 }?.willFloat == true)

        let containsAccented = WindowRule(
            bundleID: "notion.id", matcher: .titleContains("Caf\u{00E9}"), placement: .keepTiled)
        #expect(containsAccented.certainMatch(nfcWin) == true)
        #expect(containsAccented.certainMatch(makeNotionWindow(id: 28, title: "My Cafe\u{0301}")) == false)

        let escapedRules = WindowRules(
            document: try TOMLDocument(
                """
                [windows.miri-rule-7]
                bundle_id = "notion.id"
                role = "AXWindow"
                title = "^Workspace\\\\!$"
                floating = false
                """))
        #expect(escapedRules.rules.first { $0.id == "miri-rule-7" }?.matcher == .exactTitle("Workspace!"))
        let bangPreview = WindowRules.preview(
            saving: postSaveFloat, replacing: nil,
            in: escapedRules.allConfiguredRules,
            openWindows: [
                makeNotionWindow(id: 29, title: "Workspace!"), makeNotionWindow(id: 30, title: "Workspace!\n"),
            ])
        #expect(bangPreview.first { $0.id == 29 }?.willFloat == false)
        #expect(bangPreview.first { $0.id == 30 }?.willFloat == true)
    }

    @Test func previewHandlesRustRegexParityUncertainSyntaxAndEmptyBundleID() throws {
        let postSaveFloat = WindowRule(bundleID: "notion.id", matcher: .allWindows, placement: .float)
        let exactWin = makeNotionWindow(id: 22)
        let numberedWin = makeNotionWindow(id: 31, title: "Workspace 2")
        let numberedNewlineWin = makeNotionWindow(id: 32, title: "Workspace 2\n")

        // Simple ASCII regexes keep exact predictions (including `$` not matching trailing `\n`).
        let customRegexRules = WindowRules(
            document: try TOMLDocument(
                """
                [windows.custom-numbered]
                bundle_id = "notion.id"
                title = "^Workspace [0-9]+$"
                floating = false
                """)
        ).allConfiguredRules
        let anchorPreview = WindowRules.preview(
            saving: postSaveFloat, replacing: nil,
            in: customRegexRules, openWindows: [numberedWin, numberedNewlineWin])
        #expect(anchorPreview.first { $0.id == 31 }?.willFloat == false)
        #expect(anchorPreview.first { $0.id == 32 }?.willFloat == true)

        // Exact literal/character-class/single-bracket parity checks.
        let literalCases: [(pattern: String, title: String, expected: Bool?)] = [
            ("price \\$5", "price $5", true),
            ("[a$b]", "$", true),
            ("a-z", "a-z", true),
            ("^a++$", "Workspace", nil),
            ("(?x)^[a # [\n]$", "a\n", nil),
            ("(?m:^Notes$)", "Notes\rmore", nil),
            ("^[:digit:]$", "5", false),
            ("^[:digit:]$", "d", true),
            ("^[:digit:]$", ":", true),
            (#"^[\:digit\:]$"#, "5", false),
            (#"^[\:digit\:]$"#, "d", true),
            (#"^[\:digit\:]$"#, ":", true),
            ("^[.ch.]$", ".", true),
            ("^[.ch.]$", "ch", false),
            ("^[=a=]$", "a", true),
            ("^[=a=]$", "\u{00E1}", false),
        ]
        for (idx, entry) in literalCases.enumerated() {
            let raw = WindowRule.RawMatch(role: nil, subrole: nil, identifier: nil, titlePattern: entry.pattern)
            let win = makeNotionWindow(id: UInt32(100 + idx), title: entry.title, role: nil, subrole: nil)
            #expect(raw.certainMatch(win) == entry.expected, "pattern=\(entry.pattern) title=\(entry.title)")
        }

        // Exotic Rust regex syntax returns unknown placement (`willFloat == nil`) when it could change the outcome.
        let exoticTOMLs: [(String, [OpenWindowSnapshot])] = [
            (
                """
                [windows.custom-scoped-m]
                bundle_id = "notion.id"
                title = "(?m:^Notes$)|^Workspace [0-9]+$"
                floating = false
                """,
                [
                    makeNotionWindow(id: 35, title: "Notes\nmore"),
                    makeNotionWindow(id: 41, title: "Notes\rmore"),
                    numberedWin,
                    numberedNewlineWin,
                ]
            ),
            (
                """
                [windows.custom-posix-dollar]
                bundle_id = "notion.id"
                title = "^[[:digit:]$]$"
                floating = false
                """,
                [makeNotionWindow(id: 36, title: "$"), makeNotionWindow(id: 42, title: "٢")]
            ),
            (
                """
                [windows.miri-rule-8]
                bundle_id = "notion.id"
                role = "AXWindow"
                title = "^Workspace .\\u0301$"
                floating = false
                """,
                [makeNotionWindow(id: 39, title: "Workspace a\u{0301}")]
            ),
            (
                """
                [windows.custom-extended-comment]
                bundle_id = "notion.id"
                title = "(?x)^[a # [\\n]$"
                floating = false
                """,
                [makeNotionWindow(id: 43, title: "a\n")]
            ),
            (
                """
                [windows.miri-rule-9]
                bundle_id = "notion.id"
                role = "AXWindow"
                title = "^\\\\<Workspace\\\\>$"
                floating = false
                """,
                [exactWin]
            ),
        ]
        for (toml, windows) in exoticTOMLs {
            let preview = WindowRules.preview(
                saving: postSaveFloat, replacing: nil,
                in: WindowRules(document: try TOMLDocument(toml)).allConfiguredRules, openWindows: windows)
            #expect(preview.count == windows.count)
            #expect(preview.allSatisfy { $0.willFloat == nil })
        }

        // Agreeing or non-matching uncertain rules keep certain previews.
        let scopedMultilineRules = WindowRules(document: try TOMLDocument(exoticTOMLs[0].0)).allConfiguredRules
        #expect(
            WindowRules.preview(
                saving: WindowRule(bundleID: "notion.id", matcher: .allWindows, placement: .keepTiled),
                replacing: nil, in: scopedMultilineRules,
                openWindows: [makeNotionWindow(id: 41, title: "Notes\rmore")]
            ).first?.willFloat == false)

        let wordBoundaryRules = WindowRules(document: try TOMLDocument(exoticTOMLs[4].0)).allConfiguredRules
        let wrongAppOrRolePreview = WindowRules.preview(
            saving: postSaveFloat, replacing: nil, in: wordBoundaryRules,
            openWindows: [
                makeNotionWindow(id: 47, bundleID: "com.other.app", appName: "Other", subrole: nil),
                makeNotionWindow(id: 25, role: "AXSheet"),
            ])
        #expect(wrongAppOrRolePreview.map(\.id) == [25])
        #expect(wrongAppOrRolePreview.first?.willFloat == true)

        // Single-bracket `[:digit:]` preview stays exact (`5` floats, `d` keeps tiled).
        let singleBracketDoc = try TOMLDocument(
            """
            [windows.custom-single-bracket]
            bundle_id = "notion.id"
            title = "^[:digit:]$"
            floating = false
            """)
        let singleBracketPreview = WindowRules.preview(
            saving: postSaveFloat, replacing: nil,
            in: WindowRules(document: singleBracketDoc).allConfiguredRules,
            openWindows: [
                makeNotionWindow(id: 48, title: "5", role: nil, subrole: nil),
                makeNotionWindow(id: 49, title: "d", role: nil, subrole: nil),
            ])
        #expect(singleBracketPreview.first { $0.id == 48 }?.willFloat == true)
        #expect(singleBracketPreview.first { $0.id == 49 }?.willFloat == false)

        // Explicit `bundle_id = ""` matches only empty bundle IDs and counts toward specificity.
        let emptyBundleDoc = try TOMLDocument(
            """
            [windows.custom-empty-bundle]
            bundle_id = ""
            title = "^Report$"
            floating = false
            """)
        let emptyBundleRule = try #require(
            WindowRules(document: emptyBundleDoc).allConfiguredRules.first { $0.id == "custom-empty-bundle" })
        #expect(emptyBundleRule.specificity == 2)
        let notionReportWin = makeNotionWindow(id: 55, title: "Report", role: nil, subrole: nil)
        let blankBundleReportWin = makeNotionWindow(
            id: 56, bundleID: "", appName: "Unknown", title: "Report", role: nil, subrole: nil)
        #expect(emptyBundleRule.certainMatch(notionReportWin) == false)
        #expect(emptyBundleRule.certainMatch(blankBundleReportWin) == true)
        let emptyBundlePreview = WindowRules.preview(
            saving: postSaveFloat, replacing: nil,
            in: WindowRules(document: emptyBundleDoc).allConfiguredRules,
            openWindows: [notionReportWin, blankBundleReportWin])
        #expect(emptyBundlePreview.map(\.id) == [55])
        #expect(emptyBundlePreview.first?.willFloat == true)
    }

    @Test func initialWidthRoundTripsRatiosIntegersAndComplementFocused() throws {
        let initial = try TOMLDocument(
            """
            [windows.miri-rule-1]
            bundle_id = "com.apple.Terminal"
            title = ".*"
            width = 0.33

            [windows.miri-rule-2]
            bundle_id = "com.apple.Notes"
            title = ".*"
            width = "complement_focused"

            [windows.miri-rule-3]
            bundle_id = "com.apple.Safari"
            title = ".*"
            width = 1
            """)
        let rules = WindowRules(document: initial)
        #expect(rules.rules.map(\.initialWidth) == [.ratio(0.33), .complementFocused, .ratio(1.0)])

        // Re-saving preserves an integer `width = 1` literal when unchanged.
        let preserved = try rules.saving(rules.rules[2])
        #expect(preserved.value(at: ["windows", "miri-rule-3", "width"]) == .integer(1))

        // Changing to complement_focused writes the string token, and clearing removes the key.
        var edited = rules.rules[0]
        edited.initialWidth = .complementFocused
        let updated = try rules.saving(edited)
        #expect(updated.value(at: ["windows", "miri-rule-1", "width"]) == .string("complement_focused"))

        edited.initialWidth = nil
        let cleared = try WindowRules(document: updated).saving(edited)
        #expect(cleared.value(at: ["windows", "miri-rule-1", "width"]) == nil)

        // Saving a brand-new width-only rule writes the float ratio cleanly.
        let added = try WindowRules(document: cleared).saving(
            WindowRule(
                bundleID: "com.example.editor",
                matcher: .allWindows,
                placement: nil,
                initialWidth: .ratio(0.66)))
        #expect(added.value(at: ["windows", "miri-rule-4", "width"]) == .float(0.66))
        #expect(added.value(at: ["windows", "miri-rule-4", "floating"]) == nil)
    }

    @Test func offeredInitialWidthOptionsPreserveHandWrittenRatiosAndFloatRulesIgnoreWidth() {
        let presets = [0.25, 0.33, 0.5, 0.66, 0.75]
        #expect(
            WindowRule.InitialWidth.offeredOptions(presets: presets, preserving: .ratio(0.5))
                == [.ratio(0.25), .ratio(0.33), .ratio(0.5), .ratio(0.66), .ratio(0.75), .complementFocused])
        // Switching away from a saved hand-written ratio keeps it selectable until the user saves.
        #expect(
            WindowRule.InitialWidth.offeredOptions(presets: presets, preserving: .ratio(0.42), selected: .ratio(0.5))
                == [
                    .ratio(0.25), .ratio(0.33), .ratio(0.5), .ratio(0.66), .ratio(0.75), .ratio(0.42),
                    .complementFocused,
                ])
        #expect(
            WindowRule.InitialWidth.offeredOptions(presets: presets, preserving: .complementFocused)
                == [.ratio(0.25), .ratio(0.33), .ratio(0.5), .ratio(0.66), .ratio(0.75), .complementFocused])

        let floatRule = WindowRule(
            bundleID: "com.example.app", matcher: .allWindows, placement: .float, initialWidth: .ratio(0.33))
        let tiledRule = WindowRule(
            bundleID: "com.example.app", matcher: .allWindows, placement: .keepTiled, initialWidth: .ratio(0.33))
        let widthOnlyRule = WindowRule(
            bundleID: "com.example.app", matcher: .allWindows, placement: nil, initialWidth: .complementFocused)
        #expect(floatRule.effectiveInitialWidth == nil)
        #expect(tiledRule.effectiveInitialWidth == .ratio(0.33))
        #expect(widthOnlyRule.effectiveInitialWidth == .complementFocused)
    }

    @Test func squareBracketTitlesRoundTripAndReDoSPatternsReturnUnknownFast() throws {
        // Titles containing `]` (such as `[zsh]` or `a[0]`) must round-trip cleanly as literal matchers and match.
        let bracketRule = WindowRule(
            bundleID: "com.apple.Terminal", matcher: .exactTitle("[zsh]"), placement: .float)
        let saved = try WindowRules(document: TOMLDocument("")).saving(bracketRule)
        #expect(saved.value(at: ["windows", "miri-rule-1", "title"]) == .string(#"^\[zsh\]$"#))

        let reloaded = try #require(WindowRules(document: saved).rules.first)
        #expect(reloaded.matcher == .exactTitle("[zsh]"))
        let zshWin = OpenWindowSnapshot(
            id: 60, pid: 100, bundleID: "com.apple.Terminal", appName: "Terminal", title: "[zsh]")
        let otherWin = OpenWindowSnapshot(
            id: 61, pid: 100, bundleID: "com.apple.Terminal", appName: "Terminal", title: "zsh")
        #expect(reloaded.certainMatch(zshWin) == true)
        #expect(reloaded.certainMatch(otherWin) == false)

        // Legacy saved pattern with unescaped `]` (`^\[zsh]$`) also decodes cleanly as literal `[zsh]`.
        let legacyDoc = try TOMLDocument(
            """
            [windows.miri-rule-1]
            bundle_id = "com.apple.Terminal"
            title = "^\\\\[zsh]$"
            floating = true
            """)
        let legacyRule = try #require(WindowRules(document: legacyDoc).rules.first)
        #expect(legacyRule.matcher == .exactTitle("[zsh]"))
        #expect(legacyRule.certainMatch(zshWin) == true)

        // Standalone `]` in a regex pattern also matches literally.
        let regexWithBracket = WindowRule.RawMatch(
            role: nil, subrole: nil, identifier: nil, titlePattern: #"^\[[a-z]+\]$"#)
        #expect(regexWithBracket.certainMatch(zshWin) == true)
        let legacyRegexWithBracket = WindowRule.RawMatch(
            role: nil, subrole: nil, identifier: nil, titlePattern: #"^\[[a-z]+]$"#)
        #expect(legacyRegexWithBracket.certainMatch(zshWin) == true)

        // Astral Unicode (emoji) titles match `.` as one Unicode scalar, matching Rust `regex`.
        let emojiWin = OpenWindowSnapshot(
            id: 63, pid: 100, bundleID: "com.example.app", appName: "App", title: "Note 😀 1")
        let dotRegex = WindowRule.RawMatch(role: nil, subrole: nil, identifier: nil, titlePattern: "^Note . 1$")
        #expect(dotRegex.certainMatch(emojiWin) == true)

        // Backtracking-hostile regexes evaluate in linear time via the Thompson NFA and return exact answers.
        let attackTitle = String(repeating: "a", count: 800) + "!"
        let attackWin = OpenWindowSnapshot(
            id: 62, pid: 100, bundleID: "com.example.app", appName: "App", title: attackTitle)
        let matchingWin = OpenWindowSnapshot(
            id: 64, pid: 100, bundleID: "com.example.app", appName: "App", title: String(repeating: "a", count: 800))
        let repeatedAlt = String(repeating: "(a|a)", count: 22) + "b"
        for pattern in ["^(a+)+$", "^(a*)*$", "^(a|aa)+$", "a*a*a*a*a*a*a*a*b", "a*a*b", repeatedAlt] {
            let raw = WindowRule.RawMatch(role: nil, subrole: nil, identifier: nil, titlePattern: pattern)
            #expect(raw.certainMatch(attackWin) == false, "Expected \(pattern) to evaluate cleanly to false")
        }
        #expect(
            WindowRule.RawMatch(role: nil, subrole: nil, identifier: nil, titlePattern: "^(a+)+$")
                .certainMatch(matchingWin) == true)

        // Oversized repetitions that can exceed Rust's compiled-size limit stay conservatively uncertain (`nil`).
        for pattern in ["^(a{1000}){1000}$", "^a{1000}$", "^(a{25}){25}$"] {
            let raw = WindowRule.RawMatch(role: nil, subrole: nil, identifier: nil, titlePattern: pattern)
            #expect(raw.certainMatch(attackWin) == nil, "Expected \(pattern) to return uncertain (nil)")
        }
    }
}
