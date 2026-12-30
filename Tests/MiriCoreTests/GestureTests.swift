import Foundation
import Testing

@testable import MiriCore

struct GestureStateTests {
    private static let tested = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private static let settings = GestureSettingsSnapshot(
        threeFingerSwipe: 2, fourFingerSwipe: 0, threeFingerDrag: false)
    private static let environment = GestureEnvironment(
        macOSVersion: "Version 27.0 (Build 27A100)", gestureSettings: settings)
    private static let fourFingers = GestureVerification(
        fingers: .four, reversed: false, environment: environment, date: tested)
    private static let unreadable = SetupStatus.unableToVerify("Miri could not read the macOS settings.")

    private func state(
        _ preference: StripGesture = .four, reversed: Bool = false,
        verification: GestureVerification? = fourFingers, environment: GestureEnvironment = environment,
        conflict: SetupStatus = unreadable
    ) -> GestureState {
        GestureState.evaluate(
            preference: preference, reversed: reversed, verification: verification, environment: environment,
            conflict: conflict)
    }

    private func environment(
        macOS: String = environment.macOSVersion,
        _ change: (inout GestureSettingsSnapshot) -> Void = { _ in }
    ) -> GestureEnvironment {
        var settings = Self.settings
        change(&settings)
        return GestureEnvironment(macOSVersion: macOS, gestureSettings: settings)
    }

    @Test func offStaysOffWhateverElseHolds() {
        #expect(state(.off) == .off)
        #expect(state(.off, conflict: .passed) == .off)
        #expect(state(.off, conflict: .problem("Four-finger swipes switch full-screen apps.")) == .off)
    }

    /// Miri read the macOS settings and found no conflict, so the selected swipe is on with no test. An old test that
    /// no longer matches does not matter.
    @Test func readableSettingsWithoutAConflictTurnTheSwipeOnWithoutATest() {
        #expect(state(verification: nil, conflict: .passed) == .enabled(verifiedAt: nil))
        #expect(state(.three, verification: nil, conflict: .passed) == .enabled(verifiedAt: nil))
        #expect(state(.three, reversed: true, conflict: .passed) == .enabled(verifiedAt: nil))
    }

    @Test func aMatchingUserTestTurnsTheSwipeOnWhenDetectionIsUnavailable() {
        #expect(state(conflict: Self.unreadable) == .enabled(verifiedAt: Self.tested))
    }

    @Test func anUntestedSwipeStaysOffWhenDetectionIsUnavailable() {
        #expect(state(verification: nil) == .needsTest(fingers: .four, reason: .neverTested))
        #expect(
            state(verification: nil, conflict: .notChecked("Miri could not check."))
                == .needsTest(fingers: .four, reason: .neverTested))
        #expect(state(.three, verification: nil) == .needsTest(fingers: .three, reason: .neverTested))
    }

    @Test func needsTestCarriesSelectedFingersForDirectVerificationTransition() {
        let cases: [(StripGesture, GestureFingers, GestureVerification?, GestureState.TestReason)] = [
            (.three, .three, nil, .neverTested),
            (.four, .four, nil, .neverTested),
            (.three, .three, Self.fourFingers, .fingersChanged),
            (.four, .four, Self.fourFingers, .directionChanged),
        ]
        for (preference, expectedFingers, verification, expectedReason) in cases {
            let evaluated = state(
                preference, reversed: expectedReason == .directionChanged, verification: verification)
            guard case .needsTest(let fingers, let reason) = evaluated else {
                Issue.record("Expected .needsTest for \(preference), got \(evaluated)")
                continue
            }
            #expect(fingers == expectedFingers)
            #expect(reason == expectedReason)
            let candidate = GestureVerification(
                fingers: fingers, reversed: expectedReason == .directionChanged, environment: Self.environment,
                date: Self.tested)
            #expect(
                state(preference, reversed: candidate.reversed, verification: candidate)
                    == .enabled(verifiedAt: Self.tested))
        }
    }

    @Test func aConfirmedConflictBlocksEvenAPassedUserTest() {
        let conflict = SetupStatus.problem("Four-finger swipes switch full-screen apps.")
        #expect(state(conflict: conflict) == .conflict("Four-finger swipes switch full-screen apps."))
        #expect(
            state(verification: nil, conflict: conflict) == .conflict("Four-finger swipes switch full-screen apps."))
    }

    @Test func changingTheFingerCountOrDirectionNeedsANewTest() {
        #expect(state(.three) == .needsTest(fingers: .three, reason: .fingersChanged))
        #expect(state(reversed: true) == .needsTest(fingers: .four, reason: .directionChanged))
        let reversed = GestureVerification(
            fingers: .four, reversed: true, environment: Self.environment, date: Self.tested)
        #expect(state(reversed: true, verification: reversed) == .enabled(verifiedAt: Self.tested))
    }

    @Test func upgradingMacOSNeedsANewTest() {
        #expect(
            state(environment: environment(macOS: "Version 27.1 (Build 27B50)"))
                == .needsTest(fingers: .four, reason: .macOSChanged))
    }

    /// A test saved before the engine stopped counting recorded its engine revision. It still turns the swipe on.
    @Test func aTestSavedWithAnEngineRevisionStillCounts() throws {
        let saved = Data(
            #"{"date":800000000,"environment":{"engineRevision":"a15682f","gestureSettings":{"fourFingerSwipe":0,"threeFingerDrag":false,"threeFingerSwipe":2},"macOSVersion":"Version 27.0 (Build 27A100)"},"fingers":4,"reversed":false}"#
                .utf8)
        let verification = try JSONDecoder().decode(GestureVerification.self, from: saved)
        #expect(state(verification: verification) == .enabled(verifiedAt: Self.tested))
    }

    @Test func aDetectedMacOSGestureChangeNeedsANewTest() {
        #expect(
            state(environment: environment { $0.fourFingerSwipe = 2 }, conflict: .problem("switches apps"))
                == .conflict("switches apps"))
        #expect(
            state(environment: environment { $0.threeFingerSwipe = 0 })
                == .needsTest(fingers: .four, reason: .gestureSettingsChanged))
        #expect(
            state(environment: environment { $0.threeFingerDrag = true })
                == .needsTest(fingers: .four, reason: .gestureSettingsChanged))
    }

    @Test func aSettingMiriCannotReadIsNotReportedAsChanged() {
        let unreadableNow = environment {
            $0.threeFingerSwipe = nil
            $0.threeFingerDrag = nil
        }
        #expect(state(environment: unreadableNow, conflict: Self.unreadable) == .enabled(verifiedAt: Self.tested))
        let unreadableAtTest = GestureVerification(
            fingers: .four, reversed: false,
            environment: GestureEnvironment(
                macOSVersion: Self.environment.macOSVersion,
                gestureSettings: GestureSettingsSnapshot(
                    threeFingerSwipe: nil, fourFingerSwipe: nil, threeFingerDrag: nil)
            ), date: Self.tested)
        #expect(state(verification: unreadableAtTest) == .enabled(verifiedAt: Self.tested))
    }
}

struct StripMovementTests {
    /// An engine query snapshot with one window per entry on the active row of workspace 7.
    private func snapshot(
        _ windows: [(id: Int, x: Int, width: Int)], activeRow: Int = 1, focusedWindowId: Int32? = nil
    ) -> EngineQueryState {
        let rows = windows.map { window in
            EngineQueryState.Window(
                windowId: Int32(window.id),
                bundleId: "com.apple.TextEdit",
                appName: "TextEdit",
                title: "Notes",
                focused: false,
                floating: false,
                visible: true,
                frame: EngineQueryState.Frame(x: window.x, y: 33, width: window.width, height: 800),
                displayId: 1)
        }
        return EngineQueryState(
            active: EngineQueryState.Active(
                displayId: 1,
                nativeWorkspaceId: 7,
                virtualWorkspaceNumber: UInt32(activeRow),
                focusedWindowId: focusedWindowId),
            virtualWorkspaces: [
                EngineQueryState.Workspace(
                    number: 1, nativeWorkspaceId: 7, active: activeRow == 1, windows: rows),
                EngineQueryState.Workspace(
                    number: 2, nativeWorkspaceId: 7, active: activeRow == 2, windows: []),
            ],
            timestamp: 1_760_000_000)
    }

    @Test func seesTheStripMoveLeftAndRightEvenWhenFocusChanges() {
        let start = snapshot([(1, 8, 600), (2, 616, 600)], focusedWindowId: 1)
        let left = snapshot([(1, -120, 600), (2, 488, 600)], focusedWindowId: 2)
        #expect(StripMovement.between(start, left) == .left)
        #expect(StripMovement.between(left, start) == .right)
    }

    @Test func ignoresAStillStripAResizeThatPushesNeighborsAndAnotherWorkspace() {
        let start = snapshot([(1, 8, 600), (2, 616, 600)])
        #expect(StripMovement.between(start, start) == nil)
        let resized = snapshot([(1, 8, 700), (2, 716, 600)])
        #expect(StripMovement.between(start, resized) == nil)
        let grownOnly = snapshot([(1, 8, 700), (2, 616, 600)])
        #expect(StripMovement.between(start, grownOnly) == nil)
        let otherRow = snapshot([(1, -120, 600), (2, 488, 600)], activeRow: 2)
        #expect(StripMovement.between(start, otherRow) == nil)
    }

    @Test func ignoresWindowsThatAppearOrHaveNoFrame() {
        let start = snapshot([(1, 8, 600)])
        let added = snapshot([(1, 8, 600), (2, 616, 600)])
        #expect(StripMovement.between(start, added) == nil)
        let noFrame = EngineQueryState(
            active: EngineQueryState.Active(nativeWorkspaceId: 7, virtualWorkspaceNumber: 1),
            virtualWorkspaces: [
                EngineQueryState.Workspace(
                    number: 1, nativeWorkspaceId: 7, active: true,
                    windows: [EngineQueryState.Window(windowId: 1, frame: nil)])
            ])
        #expect(StripMovement.between(start, noFrame) == nil)
    }
}
