import Testing

@testable import MiriCore

struct VirtualDesktopsTests {
    private func desktop(
        _ number: UInt32, space: UInt64 = 1, shown: Bool = false, windows: [Int32] = [1]
    ) -> EngineQueryState.Workspace {
        EngineQueryState.Workspace(
            number: number, nativeWorkspaceId: space, active: shown, shown: shown,
            windows: windows.map { EngineQueryState.Window(windowId: $0) })
    }

    private func state(activeSpace: UInt64?, _ desktops: [EngineQueryState.Workspace]) -> EngineQueryState {
        EngineQueryState(active: .init(nativeWorkspaceId: activeSpace), virtualWorkspaces: desktops)
    }

    @Test func oneDesktopShowsNothing() {
        #expect(state(activeSpace: 1, [desktop(1, shown: true)]).desktopsToShow.isEmpty)
        #expect(state(activeSpace: nil, [desktop(1), desktop(2)]).desktopsToShow.isEmpty)
    }

    @Test func severalDesktopsShowWhichOneIsInViewAlsoWhenItIsEmpty() {
        let desktops = state(activeSpace: 1, [desktop(1), desktop(2, shown: true, windows: []), desktop(3)])
            .desktopsToShow
        #expect(
            desktops == [
                VirtualDesktop(number: 1, isInView: false, isEmpty: false),
                VirtualDesktop(number: 2, isInView: true, isEmpty: true),
                VirtualDesktop(number: 3, isInView: false, isEmpty: false),
            ])
    }

    @Test func eachDisplayHasItsOwnDesktops() {
        let workspaces = [
            desktop(1, space: 1), desktop(2, space: 1, shown: true),
            desktop(1, space: 9, shown: true),
        ]
        #expect(state(activeSpace: 1, workspaces).desktopsToShow.map(\.number) == [1, 2])
        #expect(state(activeSpace: 9, workspaces).desktopsToShow.isEmpty)
    }

    @Test func fullScreenWindowInViewShowsNothing() {
        let workspaces = [desktop(1), desktop(2), desktop(1, space: 50, shown: true)]
        #expect(state(activeSpace: 50, workspaces).desktopsToShow.isEmpty)
    }

    @Test func clickOnADesktopSendsItsNumberCountedFromZero() {
        #expect(VirtualDesktop(number: 1, isInView: false, isEmpty: false).goTo == .virtualNumber(0))
        #expect(VirtualDesktop(number: 9, isInView: false, isEmpty: false).goTo == .virtualNumber(8))
    }
}
