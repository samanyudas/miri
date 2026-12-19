import Foundation
import Testing

@testable import MiriCore

@MainActor struct ShortcutSearchTests {
    private let us = KeyLayout(inputSourceID: "com.apple.keylayout.US")!
    private let focusWest = ShortcutAction.engine(command: "window_focus_west")
    private let maximize = ShortcutAction.engine(command: "window_maximize")
    private let center = ShortcutAction.engine(command: "window_center")
    private let jump3 = ShortcutAction.engine(command: "window_focus_3")
    private let stackWest = ShortcutAction.engine(command: "window_stack_west")

    private func defaultShortcuts() throws -> Shortcuts {
        let document = try DefaultBinding.adding(to: try TOMLDocument(""), layout: us)
        return Shortcuts(document: document, layout: us)
    }

    private func search(_ query: String, index: ShortcutSearch = ShortcutSearch(bundle: .main)) throws
        -> [ShortcutAction]
    {
        index.filter(ShortcutAction.editable, query: query, shortcuts: try defaultShortcuts())
    }

    @Test func emptyAndWhitespaceQueriesKeepDefaultOrder() throws {
        #expect(try search("") == ShortcutAction.editable)
        #expect(try search("   \t\n  ") == ShortcutAction.editable)
    }

    @Test func matchesMultiWordOutOfOrderAndTypoQueries() throws {
        #expect(try search("focus left").contains(focusWest))
        #expect(try search("left focus").contains(focusWest))
        #expect(try search("center").first == center)
        #expect(try search("maximise").first == maximize)
        #expect(try search("fucus left").contains(focusWest))
        #expect(try search("center colunm").first == center)
        #expect(try search("focus banana").isEmpty)
    }

    @Test func matchesAcronymsAndCompactSubsequences() throws {
        #expect(try search("fcl").first == focusWest)
        #expect(try search("maxwin").first == maximize)
        #expect(try search("focleft").first == focusWest)
        #expect(try search("stck").contains(stackWest))
        #expect(try search("qxz").isEmpty)
        #expect(try search("zzzz").isEmpty)
    }

    @Test func matchesShortcutChordsWithoutTypoFalsePositives() throws {
        #expect(try search("⌃⌥F").first == maximize)
        #expect(try search("⌃F").contains(maximize))
        #expect(try search("←").contains(focusWest))
        // ⌃⌥H and ⌃⌥J are 1 edit apart; searching ⌃⌥H must not match an action bound only to ⌃⌥J.
        let hMatches = try search("⌃⌥H")
        #expect(hMatches.contains(focusWest))
        #expect(!hMatches.contains(.engine(command: "window_focus_south")))
    }

    @Test func matchesOtherEngineBindings() throws {
        let shortcuts = Shortcuts(
            document: try TOMLDocument("[bindings]\nwindow_virtual_2 = \"ctrl+alt+cmd-2\"\n"), layout: us)
        let index = ShortcutSearch(bundle: .main)
        #expect(index.filterOthers(query: "virtual", shortcuts: shortcuts) == shortcuts.others)
        #expect(index.filterOthers(query: "vrtual", shortcuts: shortcuts) == shortcuts.others)
        #expect(index.filterOthers(query: "⌃⌥⌘2", shortcuts: shortcuts) == shortcuts.others)
        #expect(index.filterOthers(query: "nonexistent", shortcuts: shortcuts).isEmpty)
    }

    @Test func searchesAcrossAllShippedLanguagesFromCompiledCatalog() throws {
        let catalog = CompiledLocalizationCatalog.shared
        let index = ShortcutSearch(bundle: catalog.bundle)

        // Read every shipped language's translations directly from the catalog so copy edits never break this test.
        let focusTranslations = catalog.translations(for: "Focus column left")
        #expect(focusTranslations.count >= 20)
        for (lang, query) in focusTranslations {
            let results = try search(query, index: index)
            #expect(results.first == focusWest, "\(lang): expected \(focusWest) first for \"\(query)\", got \(results)")
        }

        for (lang, pattern) in catalog.translations(for: "Jump to column %lld") {
            let query = pattern.replacing("%lld", with: "3")
            let results = try search(query, index: index)
            #expect(results.first == jump3, "\(lang)-jump: expected \(jump3) first for \"\(query)\", got \(results)")
        }

        for (lang, query) in catalog.translations(for: "Stop window manager") {
            let results = try search(query, index: index)
            #expect(results.first == .stop, "\(lang)-stop: expected stop first for \"\(query)\", got \(results)")
        }

        // Cross-language fuzzy, diacritic-insensitive, Turkish-casing, and CJK partial-typo/subsequence queries.
        #expect(try search("聚焦列", index: index).contains(focusWest))
        #expect(try search("聚焦 左", index: index).contains(focusWest))
        #expect(try search("聚焦左测列", index: index).first == focusWest)
        #expect(try search("向左移东", index: index).first == .engine(command: "window_swap_west"))
        #expect(try search("窗口管里器", index: index).first == .stop)
        #expect(try search("最大化窗口", index: index).first == maximize)
        #expect(try search("ウィンドウ", index: index).contains(maximize))
        #expect(try search("左列", index: index).contains(focusWest))
        #expect(try search("YIĞ", index: index).contains(stackWest))
        #expect(try search("focar coluna a esquerda", index: index).first == focusWest)
        #expect(try search("cot ben trai", index: index).contains(focusWest))
        #expect(try search("العمود الايسر", index: index).contains(focusWest))
        // Full-width digits fold to half-width.
        let zhJumpFullWidth = try catalog.translation("Jump to column %lld", language: "zh-Hans")
            .replacing("%lld", with: "３")
        #expect(try search(zhJumpFullWidth, index: index).first == jump3)
    }
}
