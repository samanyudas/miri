import Foundation
import Testing

@testable import MiriCore

@Suite("AppLifecyclePolicy")
struct AppLifecyclePolicyTests {
    @Test func screenRecordingTrackerRecordsRefusalsAndRevocations() {
        var tracker = ScreenRecordingAccessTracker()
        var settings = MiriSettings()

        let enabledOnRefusal = tracker.recordToggle(.sharedEdgeSlices, wanted: true, granted: false)
        #expect(!enabledOnRefusal)
        #expect(tracker.needsPermission(.sharedEdgeSlices, settings: settings))

        let enabledOnGrant = tracker.recordToggle(.sharedEdgeSlices, wanted: true, granted: true)
        #expect(enabledOnGrant)
        settings.sharedEdgeSlices = true
        #expect(!tracker.needsPermission(.sharedEdgeSlices, settings: settings))

        let revoked = tracker.revokedFeatures(screenRecordingGranted: false, settings: settings)
        #expect(revoked == [.sharedEdgeSlices])
        settings.sharedEdgeSlices = false
        #expect(tracker.needsPermission(.sharedEdgeSlices, settings: settings))
    }

    @Test func applicationShortcutFilterExcludesFrontmostAppOnly() {
        let stopA = Chord([.control, .option], "q")
        let stopB = Chord([.control, .option], "w")
        let exclusions = [stopA: Set(["com.apple.Terminal"])]

        #expect(
            ApplicationShortcutFilter.activeChords(
                from: [stopA, stopB], exclusions: exclusions, frontmostBundleIdentifier: "com.apple.Terminal")
                == [stopB])
        #expect(
            ApplicationShortcutFilter.activeChords(
                from: [stopA, stopB], exclusions: exclusions, frontmostBundleIdentifier: "com.apple.Safari")
                == [stopA, stopB])
        #expect(
            ApplicationShortcutFilter.activeChords(
                from: [stopA, stopB], exclusions: exclusions, frontmostBundleIdentifier: nil) == [stopA, stopB])
    }

    @Test func engineLifecycleDecisionsMatchGateInvariants() {
        #expect(
            EngineLifecycleDecision.shouldStartEngine(
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: false,
                hasStartBlockers: false, accessibilityTrusted: true))
        #expect(
            !EngineLifecycleDecision.shouldStartEngine(
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: true,
                hasStartBlockers: false, accessibilityTrusted: true))
        #expect(
            !EngineLifecycleDecision.shouldStartEngine(
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: false,
                hasStartBlockers: false, accessibilityTrusted: true, hasCompetingManager: true))
        #expect(
            SetupChecker.hasCompetingManager(runningBundleIdentifiers: ["bobko.aerospace"], runningProcessNames: []))
        #expect(SetupChecker.hasCompetingManager(runningBundleIdentifiers: [], runningProcessNames: ["yabai"]))
        #expect(
            !SetupChecker.hasCompetingManager(
                runningBundleIdentifiers: ["com.apple.Safari"], runningProcessNames: ["zsh"]))
        #expect(
            !EngineLifecycleDecision.shouldRestartOnKeyboardLayoutChange(
                isQuitting: false, engineIsRunning: true, stoppedByUser: false,
                isLicenseBlockingStart: false, hasStartBlockers: true))
        #expect(
            EngineLifecycleDecision.menuIconTarget(
                engineState: .running(pid: 1), isLicenseBlockingStart: false, hasStartBlockers: false) == .managing)
        #expect(
            EngineLifecycleDecision.menuIconTarget(
                engineState: .stopped, isLicenseBlockingStart: false, hasStartBlockers: true) == nil)
        #expect(
            EngineLifecycleDecision.menuIconTarget(
                engineState: .stopped, isLicenseBlockingStart: true, hasStartBlockers: true) == .stopped)
    }

    @Test func accessibilityTrustTrackerCoordinatesProbesBackoffAndRelaunch() {
        var tracker = AccessibilityTrustTracker()
        tracker.recordInProcessTrusted()
        #expect(tracker.hadAccessibilityTrust)

        let started = tracker.beginProbeIfAllowed(
            trigger: .notification, probeInFlight: false, inProcessTrusted: false,
            isRunning: false, isWaitingForSetup: true, isQuitting: false,
            stoppedByUser: false, isLicenseBlockingStart: false, lastRelaunchAt: nil, now: 100)
        #expect(started)
        #expect(tracker.lastOutOfProcessProbeAt == 100)

        tracker.recordNegativeProbe(at: 101)
        #expect(tracker.consecutiveNegativeTrustProbes == 1)

        let relaunch = tracker.beginRelaunchIfAllowed(
            inProcessTrusted: false, outOfProcessTrusted: true, isRunning: false,
            isWaitingForSetup: true, isQuitting: false, stoppedByUser: false,
            isLicenseBlockingStart: false, lastRelaunchAt: nil, now: 110)
        #expect(relaunch)
        #expect(tracker.isRelaunchingForTrust)

        // Second relaunch attempt while already relaunching must be blocked.
        let secondRelaunch = tracker.beginRelaunchIfAllowed(
            inProcessTrusted: false, outOfProcessTrusted: true, isRunning: false,
            isWaitingForSetup: true, isQuitting: false, stoppedByUser: false,
            isLicenseBlockingStart: false, lastRelaunchAt: nil, now: 111)
        #expect(!secondRelaunch)

        tracker.recordRelaunchFailed()
        #expect(!tracker.isRelaunchingForTrust)
    }
}
