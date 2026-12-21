import Foundation
import Testing

@testable import MiriCore

struct WindowSearchTests {
    @Test func findsParkedWindowsByTitleAndAppWithoutRepeatingAWindow() throws {
        let json = """
            {"virtual_workspaces":[{"windows":[
              {"window_id":1,"bundle_id":"org.example.edit","app_name":"Editor","title":"Release Notes","focused":false,"floating":false,"column":2},
              {"window_id":2,"bundle_id":"org.example.term","app_name":"Terminal","title":"Release build","focused":true,"floating":false,"column":0},
              {"window_id":3,"bundle_id":"org.example.miri","app_name":"Miri","title":"Settings","focused":false,"floating":true},
              {"window_id":1,"bundle_id":"org.example.edit","app_name":"Editor","title":"Release Notes","focused":false,"floating":false,"column":2}
            ]}]}
            """
        let search = try WindowSearch(
            state: EngineQueryState(json: Data(json.utf8)), excludingBundle: "org.example.miri")
        #expect(search.matching("").map(\.id) == [2, 1])
        #expect(search.matching("rln").first?.id == 1)
        #expect(search.matching("edit notes").map(\.id) == [1])
        #expect(search.matching("edit rln").map(\.id) == [1])
        #expect(search.matching("terminal").first?.id == 2)
        #expect(search.matching("zzzz").isEmpty)
    }

    @Test func partialTitleWithANumberKeepsTheMatchingWindowIdentity() throws {
        let json = """
            {"virtual_workspaces":[{"windows":[
              {"window_id":1,"bundle_id":"org.example.fixture1","app_name":"AXFixture fixture-1","title":"Miri harmless Accessibility fixture - fixture-1","focused":false,"floating":false,"column":0},
              {"window_id":2,"bundle_id":"org.example.fixture2","app_name":"AXFixture fixture-2","title":"Miri harmless Accessibility fixture - fixture-2","focused":true,"floating":false,"column":1}
            ]}]}
            """
        let search = try WindowSearch(state: EngineQueryState(json: Data(json.utf8)), excludingBundle: nil)
        #expect(search.matching("").map(\.id) == [2, 1])
        #expect(search.matching("fxtur1").map(\.id) == [1])
    }

    @Test func buildsFromQueryStateAndNormalizesMultilineAndBlankTitles() {
        let state = EngineQueryState(
            virtualWorkspaces: [
                EngineQueryState.Workspace(
                    number: 1,
                    nativeWorkspaceId: 1,
                    active: true,
                    shown: true,
                    windows: [
                        EngineQueryState.Window(
                            windowId: 10, bundleId: "com.apple.Safari", appName: "Safari",
                            title: "  PR #592\n   Review   comments \n ", focused: true, column: 0),
                        EngineQueryState.Window(
                            windowId: 11, bundleId: "com.apple.Notes", appName: "Notes",
                            title: "   \n\t  ", floating: true),
                        EngineQueryState.Window(
                            windowId: 12, bundleId: "org.example.miri", appName: "Miri",
                            title: "Settings", floating: true),
                    ])
            ])
        let search = WindowSearch(state: state, excludingBundle: "org.example.miri")
        let all = search.matching("")
        #expect(all.map(\.id) == [10, 11])
        #expect(all[0].title == "PR #592 Review comments")
        #expect(all[1].title == "")
        #expect(search.matching("592 review").map(\.id) == [10])
    }

    @Test func preservesSpatialColumnStackFloatingAndDisplaySpaceMetadata() {
        let state = EngineQueryState(
            active: EngineQueryState.Active(
                displayId: 1, nativeWorkspaceId: 100, virtualWorkspaceNumber: 1, focusedWindowId: 1),
            virtualWorkspaces: [
                EngineQueryState.Workspace(
                    number: 1,
                    nativeWorkspaceId: 100,
                    active: true,
                    shown: true,
                    windows: [
                        EngineQueryState.Window(
                            windowId: 1, bundleId: "dev.t3.code", appName: "T3 Code", title: "T3 Code",
                            focused: true, floating: false, visible: true, column: 1, row: 0),
                        EngineQueryState.Window(
                            windowId: 2, bundleId: "app.ardia", appName: "Ardia", title: "AI Prompts",
                            focused: false, floating: false, visible: true, column: 2, row: 0),
                        EngineQueryState.Window(
                            windowId: 3, bundleId: "app.ardia", appName: "Ardia", title: "Paneru repo",
                            focused: false, floating: false, visible: false, column: 2, row: 1),
                        EngineQueryState.Window(
                            windowId: 4, bundleId: "com.apple.Notes", appName: "Notes", title: "Quick Note",
                            focused: false, floating: true, visible: true, column: nil, row: nil),
                    ]),
                EngineQueryState.Workspace(
                    number: 1,
                    nativeWorkspaceId: 200,
                    active: false,
                    shown: true,
                    windows: [
                        EngineQueryState.Window(
                            windowId: 5, bundleId: "app.ardia", appName: "Ardia", title: "PR #738",
                            focused: false, floating: false, visible: true, column: 0, row: 0)
                    ]),
            ])

        let search = WindowSearch(state: state, excludingBundle: nil)
        let byID = Dictionary(uniqueKeysWithValues: search.matching("").map { ($0.id, $0) })

        #expect(byID[1]?.column == 2)
        #expect(byID[1]?.stackRow == nil)
        #expect(byID[1]?.stackCount == 1)
        #expect(byID[1]?.repeatsAppName == true)
        #expect(byID[1]?.isOnActiveSpace == true)

        #expect(byID[2]?.column == 3)
        #expect(byID[2]?.stackRow == 1)
        #expect(byID[2]?.stackCount == 2)
        #expect(byID[2]?.repeatsAppName == false)

        #expect(byID[3]?.column == 3)
        #expect(byID[3]?.stackRow == 2)
        #expect(byID[3]?.stackCount == 2)
        #expect(byID[3]?.visible == false)

        #expect(byID[4]?.floating == true)
        #expect(byID[4]?.column == nil)
        #expect(byID[4]?.stackCount == 0)

        #expect(byID[5]?.column == 1)
        #expect(byID[5]?.isOnActiveSpace == false)
    }

    @Test func defaultSelectionSkipsFocusedWindowOnlyWhenQueryIsEmpty() {
        let state = EngineQueryState(
            virtualWorkspaces: [
                EngineQueryState.Workspace(
                    number: 1,
                    nativeWorkspaceId: 1,
                    active: true,
                    shown: true,
                    windows: [
                        EngineQueryState.Window(
                            windowId: 1, bundleId: "a", appName: "App A", title: "One", focused: true, column: 0),
                        EngineQueryState.Window(
                            windowId: 2, bundleId: "b", appName: "App B", title: "Two", focused: false, column: 1),
                    ])
            ])
        let all = WindowSearch(state: state, excludingBundle: nil).matching("")
        #expect(WindowSearch.defaultSelectionIndex(in: all, query: "") == 1)
        #expect(WindowSearch.defaultSelectionIndex(in: all, query: "   ") == 1)
        #expect(WindowSearch.defaultSelectionIndex(in: all, query: "App") == 0)
        #expect(WindowSearch.defaultSelectionIndex(in: [all[0]], query: "") == 0)
    }

    @Test func groupsByAppInFirstAppearanceOrder() {
        let state = EngineQueryState(
            virtualWorkspaces: [
                EngineQueryState.Workspace(
                    number: 1,
                    nativeWorkspaceId: 1,
                    active: true,
                    shown: true,
                    windows: [
                        EngineQueryState.Window(
                            windowId: 1, bundleId: "app.t3", appName: "T3 Code", title: "T3 Code", focused: true,
                            column: 0),
                        EngineQueryState.Window(
                            windowId: 2, bundleId: "app.ardia", appName: "Ardia", title: "Alpha", column: 1),
                        EngineQueryState.Window(
                            windowId: 3, bundleId: "app.ardia", appName: "Ardia", title: "Beta", column: 2),
                        EngineQueryState.Window(
                            windowId: 4, bundleId: "app.books", appName: "Books", title: "Staff Engineer", column: 3),
                    ])
            ])
        let results = WindowSearch(state: state, excludingBundle: nil).matching("")
        let groups = WindowSearch.groupedByApp(results)
        #expect(groups.map(\.appName) == ["T3 Code", "Ardia", "Books"])
        #expect(groups[1].windows.map(\.id) == [2, 3])
    }

    @Test func highlightsSubstringMultiWordAndSubsequenceMatchesSafely() {
        let title = "Miri Homepage Showcase - Prototype"

        let subRanges = WindowSearch.highlightRanges(in: title, for: "home")
        #expect(subRanges.map { String(title[$0]) } == ["Home"])

        let multiRanges = WindowSearch.highlightRanges(in: title, for: "miri proto")
        #expect(multiRanges.map { String(title[$0]) } == ["Miri", "Proto"])

        let acronymRanges = WindowSearch.highlightRanges(in: title, for: "mhs")
        #expect(acronymRanges.map { String(title[$0]) } == ["M", "H", "S"])

        #expect(WindowSearch.highlightRanges(in: title, for: "").isEmpty)
        #expect(WindowSearch.highlightRanges(in: title, for: "zzz").isEmpty)
    }

    @Test func includesMinimizedWindowsAfterActiveWindowsAndMatchesBySearch() throws {
        let json = """
            {"virtual_workspaces":[{"active":true,"shown":true,"windows":[
              {"window_id":1,"bundle_id":"org.example.notes","app_name":"Notes","title":"Scratchpad","focused":false,"floating":false,"minimized":true,"visible":false},
              {"window_id":2,"bundle_id":"org.example.term","app_name":"Terminal","title":"Shell","focused":true,"floating":false,"minimized":false,"visible":true,"column":0},
              {"window_id":3,"bundle_id":"org.example.web","app_name":"Browser","title":"Docs","focused":false,"floating":false,"minimized":false,"visible":true,"column":1}
            ]}]}
            """
        let state = try EngineQueryState(json: Data(json.utf8))
        let search = WindowSearch(state: state, excludingBundle: nil)

        let all = search.matching("")
        #expect(all.map(\.id) == [2, 3, 1])
        let minimized = try #require(all.last)
        #expect(minimized.minimized)
        #expect(!minimized.floating)
        #expect(minimized.column == nil)
        #expect(minimized.stackCount == 0)

        #expect(search.matching("scratch").map(\.id) == [1])
        #expect(search.matching("notes").map(\.id) == [1])
    }
}
