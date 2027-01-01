import CoreGraphics
import Testing

@testable import MiriCore

struct WindowRecoveryTests {
    /// A 1440 by 875 laptop display below the menu bar, and a 2560 by 1415 external display to its right.
    let laptop = WindowRecovery.Display(CGRect(x: 0, y: 0, width: 1440, height: 900), menuBar: 25)
    let external = WindowRecovery.Display(CGRect(x: 1440, y: 0, width: 2560, height: 1440), menuBar: 25)

    @Test func leavesReachableWindowsAlone() {
        #expect(WindowRecovery.target(for: CGRect(x: 100, y: 100, width: 800, height: 600), displays: [laptop]) == nil)
        let straddling = CGRect(x: 1000, y: 100, width: 800, height: 600)
        #expect(WindowRecovery.target(for: straddling, displays: [laptop, external]) == nil)
    }

    @Test func returnsAnEngineSliverToItsOwnDisplay() {
        // The engine parks off-screen columns with a few points showing at the display edge.
        let sliver = CGRect(x: 1435, y: 25, width: 900, height: 875)
        let target = WindowRecovery.target(for: sliver, displays: [laptop])
        #expect(target == CGRect(x: 270, y: 69, width: 900, height: 787))
    }

    @Test func keepsAWindowOnTheDisplayThatHoldsMostOfIt() {
        let parked = CGRect(x: 3990, y: 200, width: 1000, height: 700)
        let target = WindowRecovery.target(for: parked, displays: [laptop, external])
        #expect(target == CGRect(x: 2220, y: 383, width: 1000, height: 700))
    }

    @Test func movesAWindowWithNoVisiblePartToTheMainDisplay() {
        let lost = CGRect(x: -5000, y: -5000, width: 600, height: 400)
        #expect(
            WindowRecovery.target(for: lost, displays: [external, laptop])
                == CGRect(x: 2420, y: 533, width: 600, height: 400))
    }

    @Test func shrinksAWindowLargerThanItsDisplay() {
        let wide = CGRect(x: 1400, y: 25, width: 3000, height: 2000)
        let target = WindowRecovery.target(for: wide, displays: [laptop])
        #expect(target == CGRect(x: 72, y: 69, width: 1296, height: 787))
    }

    @Test func findsWindowsThatMayBelongToAHiddenDesktop() {
        func mayHaveHidden(_ window: CGRect, on displays: [WindowRecovery.Display]) -> Bool {
            WindowRecovery.mayHaveHiddenWindows(among: [window], displays: displays)
        }
        let inView = CGRect(x: 100, y: 25, width: 1000, height: 875)
        let inCorner = CGRect(x: 1430, y: 868, width: 1000, height: 875)
        let atTheSide = CGRect(x: 1430, y: 25, width: 1000, height: 875)
        #expect(!mayHaveHidden(inView, on: [laptop]))
        #expect(mayHaveHidden(inCorner, on: [laptop]))
        #expect(!mayHaveHidden(atTheSide, on: [laptop]))
        #expect(WindowRecovery.mayHaveHiddenWindows(among: [inView, inCorner], displays: [laptop]))
        #expect(!WindowRecovery.mayHaveHiddenWindows(among: [], displays: [laptop]))

        // A display below takes both corners, so the engine parks the window at the side.
        let below = WindowRecovery.Display(CGRect(x: -500, y: 900, width: 2560, height: 1440), menuBar: 25)
        #expect(mayHaveHidden(atTheSide, on: [laptop, below]))
        #expect(!mayHaveHidden(inView, on: [laptop, below]))
        #expect(!mayHaveHidden(CGRect(x: 0, y: 925, width: 1000, height: 1400), on: [laptop, below]))

        // What cannot be read counts as hidden.
        #expect(WindowRecovery.mayHaveHiddenWindows(among: nil, displays: [laptop]))
        #expect(WindowRecovery.mayHaveHiddenWindows(among: [], displays: []))
    }

    @Test func ignoresEmptyInput() {
        #expect(
            WindowRecovery.target(
                for: CGRect(x: 0, y: 0, width: 100, height: 100), displays: [WindowRecovery.Display]()) == nil)
        #expect(WindowRecovery.target(for: .zero, displays: [laptop]) == nil)
    }

    @Test func doesNotDoubleCountMirroredDisplaysAndRecoversOffTopTitleBar() {
        // 30% visible on mirrored displays must NOT be double-counted as 60% reachable.
        let mirrored = [laptop, laptop]
        let mostlyOffScreen = CGRect(x: 1140, y: 100, width: 1000, height: 600)
        let recoveredMirrored = WindowRecovery.target(for: mostlyOffScreen, displays: mirrored)
        #expect(recoveredMirrored != nil)
        if let recoveredMirrored {
            #expect(WindowRecovery.target(for: recoveredMirrored, displays: mirrored) == nil)
        }

        // More than 50% visible horizontally/vertically, but title bar is completely above the menu bar (y < 25).
        let offTop = CGRect(x: 200, y: -150, width: 800, height: 600)
        let recoveredOffTop = WindowRecovery.target(for: offTop, displays: [laptop])
        #expect(recoveredOffTop != nil)
        if let recoveredOffTop {
            #expect(recoveredOffTop.minY >= laptop.visibleFrame.minY)
            #expect(WindowRecovery.target(for: recoveredOffTop, displays: [laptop]) == nil)
        }
    }

    /// Each frame is one where the engine parks a window of a hidden desktop.
    @Test func returnsAWindowOfAHiddenDesktopToItsOwnDisplay() throws {
        let size = CGSize(width: 1200, height: 1300)
        let dock = WindowRecovery.Display(external.frame, menuBar: 25, dock: 70)
        let below = WindowRecovery.Display(CGRect(x: 1000, y: 1440, width: 3000, height: 1200), menuBar: 25)
        let cases: [(String, CGPoint, WindowRecovery.Display, [WindowRecovery.Display])] = [
            ("beside the Dock", CGPoint(x: 3990, y: 1408), dock, [laptop, dock]),
            ("past the left corner", CGPoint(x: 1 - 1200, y: 868), laptop, [external, laptop]),
            ("past a side edge, over a display below", CGPoint(x: 3990, y: 0), external, [below, external]),
        ]
        for (place, corner, own, displays) in cases {
            let parked = CGRect(origin: corner, size: size)
            let target = try #require(WindowRecovery.target(for: parked, displays: displays), "\(place)")
            #expect(own.visibleFrame.contains(target), "\(place): \(target)")
        }
    }

    @Test func asksAWindowAgainUntilItIsBack() {
        let apps = FakeApps([1: corner, 2: corner])
        apps.refusals = [1: 2]
        let summary = apps.rescue(laptop)
        #expect(summary == .init(checked: 2, moved: 2))
        #expect(apps.allBack(on: laptop))
        #expect(apps.moves == [1: 3, 2: 1])
    }

    @Test func seesAWindowThatTheDeadEngineParksAfterTheFirstLook() {
        // The engine asked for this frame before it died, and the app obeys late.
        let shown = CGRect(x: 100, y: 100, width: 800, height: 600)
        let apps = FakeApps([1: shown])
        apps.late = [1: corner]
        apps.rescue(laptop)
        #expect(apps.allBack(on: laptop))
    }

    @Test func waitsForAnAppThatDoesNotAnswer() {
        let apps = FakeApps([1: corner])
        apps.silentLooks = 3
        apps.rescue(laptop)
        #expect(apps.allBack(on: laptop))
    }

    @Test func waitsForAnAppThatOnlyListsItsWindows() {
        let apps = FakeApps([1: corner])
        apps.framelessLooks = 3
        #expect(apps.rescue(laptop) == .init(checked: 1, moved: 1))
        #expect(apps.allBack(on: laptop))
    }

    @Test func leavesWindowsInPlaceAloneAndStopsWaitingInTheEnd() {
        let shown = CGRect(x: 100, y: 100, width: 800, height: 600)
        let calm = FakeApps([1: shown])
        #expect(calm.rescue(laptop) == .init(checked: 1, moved: 0))
        #expect(calm.looks == 2 && calm.moves.isEmpty)

        let stuck = FakeApps([1: corner])
        stuck.refusals = [1: .max]
        stuck.rescue(laptop)
        #expect(stuck.looks == stuck.patience + 1)
    }

    @Test func bringsAPartlyOffscreenRightWindowOntoTheSameDisplay() {
        // Reproduces #526: an 880-wide window with only 40 points visible on the right edge.
        let mainVisible = CGRect(x: 0, y: 0, width: 2560, height: 1410)
        let clipped = CGRect(x: 2520, y: 500, width: 880, height: 640)
        let fitted = WindowPlacement.fitted(clipped, in: mainVisible)
        #expect(fitted == CGRect(x: 1680, y: 500, width: 880, height: 640))
        #expect(mainVisible.contains(fitted))
    }

    @Test func recoversOnLaunchOnlyForOrphansOrInterruptedSessionsWithoutCompetingManager() {
        #expect(
            !WindowRecovery.shouldRecoverOnLaunch(
                stoppedOrphans: false, hadInterruptedSession: false, hasCompetingManager: false))
        #expect(
            !WindowRecovery.shouldRecoverOnLaunch(
                stoppedOrphans: false, hadInterruptedSession: false, hasCompetingManager: true))
        #expect(
            WindowRecovery.shouldRecoverOnLaunch(
                stoppedOrphans: false, hadInterruptedSession: true, hasCompetingManager: false))
        #expect(
            !WindowRecovery.shouldRecoverOnLaunch(
                stoppedOrphans: false, hadInterruptedSession: true, hasCompetingManager: true))
        #expect(
            WindowRecovery.shouldRecoverOnLaunch(
                stoppedOrphans: true, hadInterruptedSession: false, hasCompetingManager: false))
        #expect(
            WindowRecovery.shouldRecoverOnLaunch(
                stoppedOrphans: true, hadInterruptedSession: false, hasCompetingManager: true))
        #expect(
            WindowRecovery.shouldRecoverOnLaunch(
                stoppedOrphans: true, hadInterruptedSession: true, hasCompetingManager: false))
        #expect(
            WindowRecovery.shouldRecoverOnLaunch(
                stoppedOrphans: true, hadInterruptedSession: true, hasCompetingManager: true))
    }

    @Test(arguments: [false, true], [false, true])
    func looksAgainAfterFullScreenOnlyWhileNothingElseManagesWindows(missed: Bool, engineIsRunning: Bool) {
        for isQuitting in [false, true] {
            for hasCompetingManager in [false, true] {
                #expect(
                    WindowRecovery.shouldLookAgain(
                        missedWindowsBehindFullScreen: missed, engineIsRunning: engineIsRunning,
                        isQuitting: isQuitting, hasCompetingManager: hasCompetingManager)
                        == (missed && !engineIsRunning && !isQuitting && !hasCompetingManager))
            }
        }
    }

    @Test func looksForACompetingManagerOnlyAfterItMissedWindows() {
        var asked = false
        func hasCompetingManager() -> Bool {
            asked = true
            return false
        }
        _ = WindowRecovery.shouldLookAgain(
            missedWindowsBehindFullScreen: false, engineIsRunning: false, isQuitting: false,
            hasCompetingManager: hasCompetingManager())
        #expect(!asked)
    }
}

extension WindowRecovery.Display {
    init(_ frame: CGRect, menuBar: CGFloat = 0, dock: CGFloat = 0) {
        self.init(
            frame: frame,
            visibleFrame: CGRect(
                x: frame.minX, y: frame.minY + menuBar, width: frame.width, height: frame.height - menuBar - dock))
    }
}

/// Where the engine parks a window of a hidden desktop on the laptop display.
private let corner = CGRect(x: 1430, y: 868, width: 800, height: 600)

/// Windows of other apps that refuse a move, obey late, or do not answer for a while.
private final class FakeApps {
    var frames: [Int: CGRect]
    var refusals: [Int: Int] = [:]
    /// Frames that land soon after the first look, whether or not the rescue still looks then.
    var late: [Int: CGRect] = [:]
    var silentLooks = 0
    /// Looks at which the app lists its windows, but is too slow to say where they are.
    var framelessLooks = 0
    let patience = 6
    private(set) var looks = 0
    private(set) var moves: [Int: Int] = [:]

    init(_ frames: [Int: CGRect]) { self.frames = frames }

    @discardableResult
    func rescue(_ display: WindowRecovery.Display) -> WindowRecovery.Summary {
        var waits = 0
        defer { frames.merge(late) { _, late in late } }
        return WindowRecovery.rescue(
            displays: [display],
            look: {
                looks += 1
                guard looks > silentLooks else { return [nil] }
                return [frames.map { (window: $0.key, frame: looks > framelessLooks ? $0.value : nil) }]
            },
            move: { (window: Int, target: CGRect) in
                moves[window, default: 0] += 1
                if let left = refusals[window], left > 0 {
                    refusals[window] = left - 1
                    return false
                }
                frames[window] = target
                return true
            },
            wait: {
                frames.merge(late) { _, late in late }
                late = [:]
                waits += 1
                return waits <= patience
            })
    }

    func allBack(on display: WindowRecovery.Display) -> Bool {
        frames.values.allSatisfy(display.visibleFrame.contains)
    }
}

extension WindowRecovery.Display {
    init(_ frame: CGRect, menuBar: CGFloat = 0, dock: CGFloat = 0) {
        self.init(
            frame: frame,
            visibleFrame: CGRect(
                x: frame.minX, y: frame.minY + menuBar, width: frame.width, height: frame.height - menuBar - dock))
    }
}

/// Where the engine parks a window of a hidden desktop on the laptop display.
private let corner = CGRect(x: 1430, y: 868, width: 800, height: 600)

/// Windows of other apps that refuse a move, obey late, or do not answer for a while.
private final class FakeApps {
    var frames: [Int: CGRect]
    var refusals: [Int: Int] = [:]
    /// Frames that land soon after the first look, whether or not the rescue still looks then.
    var late: [Int: CGRect] = [:]
    var silentLooks = 0
    /// Looks at which the app lists its windows, but is too slow to say where they are.
    var framelessLooks = 0
    let patience = 6
    private(set) var looks = 0
    private(set) var moves: [Int: Int] = [:]

    init(_ frames: [Int: CGRect]) { self.frames = frames }

    @discardableResult
    func rescue(_ display: WindowRecovery.Display) -> WindowRecovery.Summary {
        var waits = 0
        defer { frames.merge(late) { _, late in late } }
        return WindowRecovery.rescue(
            displays: [display],
            look: {
                looks += 1
                guard looks > silentLooks else { return [nil] }
                return [frames.map { (window: $0.key, frame: looks > framelessLooks ? $0.value : nil) }]
            },
            move: { (window: Int, target: CGRect) in
                moves[window, default: 0] += 1
                if let left = refusals[window], left > 0 {
                    refusals[window] = left - 1
                    return false
                }
                frames[window] = target
                return true
            },
            wait: {
                frames.merge(late) { _, late in late }
                late = [:]
                waits += 1
                return waits <= patience
            })
    }

    func allBack(on display: WindowRecovery.Display) -> Bool {
        frames.values.allSatisfy(display.visibleFrame.contains)
    }
}
