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
        #expect(
            EngineLifecycleDecision.shouldStopForCompetingManager(
                hasCompetingManager: true, isQuitting: false, stoppedByUser: false,
                isLicenseBlockingStart: false, engineState: .running(pid: 1)))
        #expect(
            EngineLifecycleDecision.shouldStopForCompetingManager(
                hasCompetingManager: true, isQuitting: false, stoppedByUser: false,
                isLicenseBlockingStart: false, engineState: .restarting(crashes: 1)))
        #expect(
            !EngineLifecycleDecision.shouldStopForCompetingManager(
                hasCompetingManager: true, isQuitting: false, stoppedByUser: true,
                isLicenseBlockingStart: false, engineState: .running(pid: 1)))
        #expect(
            !EngineLifecycleDecision.shouldStopForCompetingManager(
                hasCompetingManager: true, isQuitting: false, stoppedByUser: false,
                isLicenseBlockingStart: false, engineState: .stopped))
        #expect(
            !EngineLifecycleDecision.shouldStopForCompetingManager(
                hasCompetingManager: false, isQuitting: false, stoppedByUser: false,
                isLicenseBlockingStart: false, engineState: .running(pid: 1)))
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

        tracker.recordNegativeProbe(at: 101)
        let throttledPoll = tracker.beginProbeIfAllowed(
            trigger: .poll, probeInFlight: false, inProcessTrusted: false,
            isRunning: false, isWaitingForSetup: true, isQuitting: false,
            stoppedByUser: false, isLicenseBlockingStart: false, lastRelaunchAt: nil, now: 102)
        #expect(!throttledPoll)

        let relaunch = tracker.beginRelaunchIfAllowed(
            inProcessTrusted: false, outOfProcessTrusted: true, isRunning: false,
            isWaitingForSetup: true, isQuitting: false, stoppedByUser: false,
            isLicenseBlockingStart: false, lastRelaunchAt: nil, now: 110)
        #expect(relaunch)

        let secondRelaunch = tracker.beginRelaunchIfAllowed(
            inProcessTrusted: false, outOfProcessTrusted: true, isRunning: false,
            isWaitingForSetup: true, isQuitting: false, stoppedByUser: false,
            isLicenseBlockingStart: false, lastRelaunchAt: nil, now: 111)
        #expect(!secondRelaunch)

        tracker.recordRelaunchFailed()
        let retryRelaunch = tracker.beginRelaunchIfAllowed(
            inProcessTrusted: false, outOfProcessTrusted: true, isRunning: false,
            isWaitingForSetup: true, isQuitting: false, stoppedByUser: false,
            isLicenseBlockingStart: false, lastRelaunchAt: nil, now: 112)
        #expect(retryRelaunch)
    }

    @Test func accessibilityMonitorModeCoversActiveStopsQuitAndPendingRecoveryWithoutIdlePolling() {
        #expect(
            EngineLifecycleDecision.accessibilityMonitorMode(
                engineState: .running(pid: 1), isStopping: false, isQuitting: false,
                isWaitingForSetup: false, hasPendingRecovery: true) == .activeEngine)
        #expect(
            EngineLifecycleDecision.accessibilityMonitorMode(
                engineState: .restarting(crashes: 1), isStopping: false, isQuitting: false,
                isWaitingForSetup: false, hasPendingRecovery: true) == .activeEngine)
        #expect(
            EngineLifecycleDecision.accessibilityMonitorMode(
                engineState: .running(pid: 1), isStopping: true, isQuitting: true,
                isWaitingForSetup: false, hasPendingRecovery: true) == .activeEngine)
        #expect(
            EngineLifecycleDecision.accessibilityMonitorMode(
                engineState: .stopped, isStopping: false, isQuitting: true,
                isWaitingForSetup: false, hasPendingRecovery: true) == .none)
        #expect(
            EngineLifecycleDecision.accessibilityMonitorMode(
                engineState: .stopped, isStopping: false, isQuitting: false,
                isWaitingForSetup: false, hasPendingRecovery: true) == .pendingRecovery)
        #expect(
            EngineLifecycleDecision.accessibilityMonitorMode(
                engineState: .failed("crash"), isStopping: false, isQuitting: false,
                isWaitingForSetup: false, hasPendingRecovery: true) == .pendingRecovery)
        // Low-idle ADR 0002: stop polling once recovery is cleared or setupPoll owns it.
        #expect(
            EngineLifecycleDecision.accessibilityMonitorMode(
                engineState: .stopped, isStopping: false, isQuitting: false,
                isWaitingForSetup: false, hasPendingRecovery: false) == .none)
        #expect(
            EngineLifecycleDecision.accessibilityMonitorMode(
                engineState: .stopped, isStopping: false, isQuitting: false,
                isWaitingForSetup: true, hasPendingRecovery: true) == .none)
    }

    @Test func revocationActionAndStopTimeoutTightenQuitLicenseAndUserStops() {
        #expect(EngineLifecycleDecision.stopTimeout(accessibilityTrusted: true) == EngineSupervisor.stopTimeout)
        #expect(
            EngineLifecycleDecision.stopTimeout(accessibilityTrusted: false) == EngineSupervisor.revocationStopTimeout)

        #expect(
            EngineLifecycleDecision.revocationAction(
                accessibilityTrusted: true, isQuitting: true, isStopping: true,
                engineState: .running(pid: 1), stoppedByUser: false, isLicenseBlockingStart: false) == .none)
        #expect(
            EngineLifecycleDecision.revocationAction(
                accessibilityTrusted: false, isQuitting: true, isStopping: true,
                engineState: .running(pid: 1), stoppedByUser: false, isLicenseBlockingStart: false) == .tightenStop)
        #expect(
            EngineLifecycleDecision.revocationAction(
                accessibilityTrusted: false, isQuitting: true, isStopping: false,
                engineState: .stopped, stoppedByUser: false, isLicenseBlockingStart: false) == .none)
        #expect(
            EngineLifecycleDecision.revocationAction(
                accessibilityTrusted: false, isQuitting: false, isStopping: true,
                engineState: .running(pid: 1), stoppedByUser: false, isLicenseBlockingStart: true)
                == .enforceLicenseBlock)
        #expect(
            EngineLifecycleDecision.revocationAction(
                accessibilityTrusted: false, isQuitting: false, isStopping: true,
                engineState: .running(pid: 1), stoppedByUser: true, isLicenseBlockingStart: false) == .tightenStop)
        #expect(
            EngineLifecycleDecision.revocationAction(
                accessibilityTrusted: false, isQuitting: false, isStopping: false,
                engineState: .running(pid: 1), stoppedByUser: false, isLicenseBlockingStart: false) == .enforceRevoked)
        #expect(
            EngineLifecycleDecision.revocationAction(
                accessibilityTrusted: false, isQuitting: false, isStopping: false,
                engineState: .stopped, stoppedByUser: true, isLicenseBlockingStart: false) == .refreshSetup)
    }

    @Test func accessibilityTrustTrackerProbesAndRelaunchesForPendingRecoveryAfterCancel() {
        var tracker = AccessibilityTrustTracker()
        tracker.recordInProcessTrusted()

        // Without pending recovery, Cancel Automatic Start blocks out-of-process probing and relaunch.
        let blockedProbe = tracker.beginProbeIfAllowed(
            trigger: .notification, probeInFlight: false, inProcessTrusted: false,
            isRunning: false, isWaitingForSetup: false, isQuitting: false,
            stoppedByUser: true, isLicenseBlockingStart: false, hasPendingRecovery: false,
            lastRelaunchAt: nil, now: 100)
        #expect(!blockedProbe)
        let blockedRelaunch = tracker.beginRelaunchIfAllowed(
            inProcessTrusted: false, outOfProcessTrusted: true, isRunning: false,
            isWaitingForSetup: false, isQuitting: false, stoppedByUser: true,
            isLicenseBlockingStart: false, hasPendingRecovery: false,
            lastRelaunchAt: nil, now: 100)
        #expect(!blockedRelaunch)

        // With pending recovery after Cancel Automatic Start, both notification and backed-off poll probes work.
        let allowedNotificationProbe = tracker.beginProbeIfAllowed(
            trigger: .notification, probeInFlight: false, inProcessTrusted: false,
            isRunning: false, isWaitingForSetup: false, isQuitting: false,
            stoppedByUser: true, isLicenseBlockingStart: false, hasPendingRecovery: true,
            lastRelaunchAt: nil, now: 100)
        #expect(allowedNotificationProbe)
        tracker.recordNegativeProbe(at: 101)
        let throttledRecoveryPoll = tracker.beginProbeIfAllowed(
            trigger: .poll, probeInFlight: false, inProcessTrusted: false,
            isRunning: false, isWaitingForSetup: false, isQuitting: false,
            stoppedByUser: true, isLicenseBlockingStart: false, hasPendingRecovery: true,
            lastRelaunchAt: nil, now: 105)
        #expect(!throttledRecoveryPoll)
        let allowedRecoveryPoll = tracker.beginProbeIfAllowed(
            trigger: .poll, probeInFlight: false, inProcessTrusted: false,
            isRunning: false, isWaitingForSetup: false, isQuitting: false,
            stoppedByUser: true, isLicenseBlockingStart: false, hasPendingRecovery: true,
            lastRelaunchAt: nil, now: 111)
        #expect(allowedRecoveryPoll)
        let allowedRecoveryRelaunch = tracker.beginRelaunchIfAllowed(
            inProcessTrusted: false, outOfProcessTrusted: true, isRunning: false,
            isWaitingForSetup: false, isQuitting: false, stoppedByUser: true,
            isLicenseBlockingStart: false, hasPendingRecovery: true,
            lastRelaunchAt: nil, now: 112)
        #expect(allowedRecoveryRelaunch)
    }
}
