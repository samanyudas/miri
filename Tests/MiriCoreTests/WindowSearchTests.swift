import Foundation
import Testing

@testable import MiriCore

struct WindowSearchTests {
    @Test func findsParkedWindowsByTitleAndAppWithoutRepeatingAWindow() {
        let state = EngineQueryState(
            virtualWorkspaces: [
                EngineQueryState.Workspace(
                    windows: [
                        EngineQueryState.Window(
                            windowId: 1, bundleId: "org.example.edit", appName: "Editor", title: "Release Notes",
                            focused: false, floating: false, column: 2),
                        EngineQueryState.Window(
                            windowId: 2, bundleId: "org.example.term", appName: "Terminal", title: "Release build",
                            focused: true, floating: false, column: 0),
                        EngineQueryState.Window(
                            windowId: 3, bundleId: "org.example.miri", appName: "Miri", title: "Settings",
                            focused: false, floating: true),
                        EngineQueryState.Window(
                            windowId: 1, bundleId: "org.example.edit", appName: "Editor", title: "Release Notes",
                            focused: false, floating: false, column: 2),
                    ])
            ])
        let search = WindowSearch(state: state, excludingBundle: "org.example.miri")
        #expect(search.matching("").map(\.id) == [2, 1])
        #expect(search.matching("rln").first?.id == 1)
        #expect(search.matching("edit notes").map(\.id) == [1])
        #expect(search.matching("edit rln").map(\.id) == [1])
        #expect(search.matching("terminal").first?.id == 2)
        #expect(search.matching("zzzz").isEmpty)
    }

    @Test func partialTitleWithANumberKeepsTheMatchingWindowIdentity() {
        let state = EngineQueryState(
            virtualWorkspaces: [
                EngineQueryState.Workspace(
                    windows: [
                        EngineQueryState.Window(
                            windowId: 1, bundleId: "org.example.fixture1", appName: "AXFixture fixture-1",
                            title: "Miri harmless Accessibility fixture - fixture-1",
                            focused: false, floating: false, column: 0),
                        EngineQueryState.Window(
                            windowId: 2, bundleId: "org.example.fixture2", appName: "AXFixture fixture-2",
                            title: "Miri harmless Accessibility fixture - fixture-2",
                            focused: true, floating: false, column: 1),
                    ])
            ])
        let search = WindowSearch(state: state, excludingBundle: nil)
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
        let state = EngineQueryState(
            virtualWorkspaces: [
                EngineQueryState.Workspace(
                    active: true,
                    shown: true,
                    windows: [
                        EngineQueryState.Window(
                            windowId: 1, bundleId: "org.example.notes", appName: "Notes", title: "Scratchpad",
                            focused: false, floating: false, minimized: true, visible: false),
                        EngineQueryState.Window(
                            windowId: 2, bundleId: "org.example.term", appName: "Terminal", title: "Shell",
                            focused: true, floating: false, minimized: false, visible: true, column: 0),
                        EngineQueryState.Window(
                            windowId: 3, bundleId: "org.example.web", appName: "Browser", title: "Docs",
                            focused: false, floating: false, minimized: false, visible: true, column: 1),
                    ])
            ])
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

    @Test func findsTheWindowsOfADesktopAndNamesTheDesktopOnlyWhenThereAreSeveral() throws {
        func workspace(_ number: UInt32, space: UInt64, shown: Bool, windows: [(Int32, String)])
            -> EngineQueryState.Workspace
        {
            EngineQueryState.Workspace(
                number: number, nativeWorkspaceId: space, shown: shown,
                windows: windows.map {
                    EngineQueryState.Window(
                        windowId: $0.0, bundleId: "org.example.\($0.1)", appName: $0.1, title: "Window of \($0.1)",
                        visible: shown, column: 0, displayId: UInt32(space))
                })
        }
        let search = WindowSearch(
            state: EngineQueryState(
                active: .init(nativeWorkspaceId: 1),
                virtualWorkspaces: [
                    workspace(1, space: 1, shown: true, windows: [(1, "Editor")]),
                    workspace(2, space: 1, shown: false, windows: [(2, "Terminal"), (3, "Notes")]),
                    // The other display has one desktop, and a full-screen window has its own Space.
                    workspace(1, space: 2, shown: true, windows: [(4, "Mail")]),
                    workspace(1, space: 3, shown: true, windows: [(5, "Player")]),
                ]),
            excludingBundle: nil)

        #expect(Set(search.matching("desktop 2").map(\.id)) == [2, 3])
        #expect(search.matching("terminal desktop 2").map(\.id) == [2])
        #expect(search.matching("desktop 1").map(\.id) == [1])

        let byID = Dictionary(uniqueKeysWithValues: search.matching("").map { ($0.id, $0) })
        #expect(byID.values.filter(\.isOnAnotherDesktop).map(\.id).sorted() == [2, 3])
        #expect(byID[2]?.desktop?.number == 2)
        #expect(byID[1]?.desktop?.isInView == true)
        #expect(byID[4]?.desktop == nil)
        #expect(byID[5]?.desktop == nil)
        #expect(byID[2]?.displayId == 1)
        // Windows in the same column number of two desktops are not one stack.
        #expect(byID[1]?.stackCount == 1)
        #expect(byID[1]?.strip != byID[2]?.strip)
    }

    @Test func aSearchThatNamesADesktopFindsOnlyTheWindowsOfThatDesktop() {
        func search(onSecondDesktop windows: [EngineQueryState.Window]) -> WindowSearch {
            WindowSearch(
                state: EngineQueryState(virtualWorkspaces: [
                    EngineQueryState.Workspace(
                        number: 1, nativeWorkspaceId: 1, shown: true,
                        windows: [
                            EngineQueryState.Window(
                                windowId: 42, bundleId: "org.example.edit", appName: "Editor", title: "Budget 2026",
                                column: 0)
                        ]),
                    EngineQueryState.Workspace(number: 2, nativeWorkspaceId: 1, windows: windows),
                ]),
                excludingBundle: nil)
        }

        let withEmptyDesktop = search(onSecondDesktop: [])
        // The "2" of "2026" is not the number of the desktop.
        #expect(withEmptyDesktop.matching("desktop 2").isEmpty)
        #expect(withEmptyDesktop.matching("budget desktop 1").map(\.id) == [42])
        #expect(withEmptyDesktop.matching("Desktop 1 budget").map(\.id) == [42])
        #expect(withEmptyDesktop.matching("budget 2").map(\.id) == [42])

        let withWindow = search(onSecondDesktop: [
            EngineQueryState.Window(
                windowId: 73, bundleId: "org.example.web", appName: "Browser", title: "Docs", column: 0)
        ])
        #expect(withWindow.matching("desktop 2").map(\.id) == [73])
        #expect(withWindow.matching("editor desktop 2").isEmpty)
        #expect(Set(withWindow.matching("desktop").map(\.id)) == [42, 73])
    }
}
