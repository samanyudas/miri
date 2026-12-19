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
}
