import Foundation

/// Layout features that need the macOS Screen Recording permission.
public enum ScreenRecordingFeature: Hashable, CaseIterable, Sendable {
    case sharedEdgeSlices
    case slideWindowPictures
    case overviewPreviews

    public var keyPath: WritableKeyPath<MiriSettings, Bool> {
        switch self {
        case .sharedEdgeSlices: \.sharedEdgeSlices
        case .slideWindowPictures: \.slideWindowPictures
        case .overviewPreviews: \.overviewPreviews
        }
    }

    /// Whether the setting may stay on without the permission, as one that is on by default does. The engine then goes
    /// without the pictures, and uses them once macOS allows it.
    public var waitsForPermission: Bool { self == .overviewPreviews }

    /// Whether the feature works now.
    public func isOn(settings: MiriSettings, granted: Bool) -> Bool {
        settings[keyPath: keyPath] && (granted || !waitsForPermission)
    }
}

/// Tracks which Screen Recording features were refused by macOS or revoked while enabled.
public struct ScreenRecordingAccessTracker: Equatable, Sendable {
    private var refusedFeatures: Set<ScreenRecordingFeature> = []

    public init() {}

    public func needsPermission(_ feature: ScreenRecordingFeature, settings: MiriSettings, granted: Bool) -> Bool {
        refusedFeatures.contains(feature) && !feature.isOn(settings: settings, granted: granted)
    }

    /// Returns what to save for the switch.
    public mutating func recordToggle(
        _ feature: ScreenRecordingFeature,
        wanted: Bool,
        granted: Bool
    ) -> Bool {
        let enabled = wanted && granted
        if wanted && !enabled {
            refusedFeatures.insert(feature)
        } else {
            refusedFeatures.remove(feature)
        }
        return enabled || (wanted && feature.waitsForPermission)
    }

    public mutating func revokedFeatures(
        screenRecordingGranted: Bool,
        settings: MiriSettings
    ) -> [ScreenRecordingFeature] {
        guard !screenRecordingGranted else { return [] }
        let revoked = ScreenRecordingFeature.allCases.filter {
            settings[keyPath: $0.keyPath] && !$0.waitsForPermission
        }
        if !revoked.isEmpty {
            refusedFeatures.formUnion(revoked)
        }
        return revoked
    }
}

/// Pure frontmost-app exclusion filter for Miri's Carbon application shortcuts (`Stop` and `Find a Window`).
public enum ApplicationShortcutFilter {
    public static func activeChords(
        from chords: [Chord],
        exclusions: [Chord: Set<String>],
        frontmostBundleIdentifier: String?
    ) -> [Chord] {
        guard let frontmost = frontmostBundleIdentifier else { return chords }
        return chords.filter { chord in
            guard let excluded = exclusions[chord] else { return true }
            return !excluded.contains(frontmost)
        }
    }
}

/// Which background Accessibility trust monitor loop `AppModel` should run.
public enum AccessibilityMonitorMode: Equatable, Sendable {
    /// No background Accessibility polling is needed (ADR 0002 low-idle design).
    case none
    /// Fast polling while an engine is active or stopping (including during Quit) to meet the 2 s revocation deadline.
    case activeEngine
    /// Low-frequency polling while stopped with stranded windows awaiting recovery and Accessibility currently revoked.
    case pendingRecovery
}

/// What `AppModel.checkAccessibilityTrust()` should do when Accessibility trust is inspected.
public enum AccessibilityRevocationAction: Equatable, Sendable {
    case none
    /// Tighten an in-flight engine stop (Quit or user Stop) to `EngineSupervisor.revocationStopTimeout`.
    case tightenStop
    /// Enforce the license gate using the revocation stop timeout while an engine is active or stopping.
    case enforceLicenseBlock
    /// Stop the active or restarting engine with the revocation stop timeout and wait for setup.
    case enforceRevoked
    /// Refresh setup checks while the engine is already stopped or failed.
    case refreshSetup
}

/// Pure engine-lifecycle gating predicates shared by `AppModel` and `EngineLifecycle.tla`.
public enum EngineLifecycleDecision {
    public static func shouldStartEngine(
        isQuitting: Bool,
        stoppedByUser: Bool,
        isLicenseBlockingStart: Bool,
        hasStartBlockers: Bool,
        accessibilityTrusted: Bool,
        hasCompetingManager: @autoclosure () -> Bool = false
    ) -> Bool {
        !isQuitting && !stoppedByUser && !isLicenseBlockingStart && !hasStartBlockers && accessibilityTrusted
            && !hasCompetingManager()
    }

    public static func shouldRestartOnKeyboardLayoutChange(
        isQuitting: Bool,
        engineIsRunning: Bool,
        stoppedByUser: Bool,
        isLicenseBlockingStart: Bool,
        hasStartBlockers: Bool
    ) -> Bool {
        !isQuitting && engineIsRunning && !stoppedByUser && !isLicenseBlockingStart && !hasStartBlockers
    }

    /// Whether the engine gets time to bring back the windows of hidden desktops before another window manager takes
    /// over. Without Accessibility it cannot move them.
    public static func canReturnHiddenWindows(
        accessibilityTrusted: Bool,
        mayHaveHiddenWindows: @autoclosure () -> Bool
    ) -> Bool {
        accessibilityTrusted && mayHaveHiddenWindows()
    }

    public static func stopTimeout(accessibilityTrusted: Bool) -> Duration {
        accessibilityTrusted ? EngineSupervisor.stopTimeout : EngineSupervisor.revocationStopTimeout
    }

    public static func accessibilityMonitorMode(
        engineState: EngineState,
        isStopping: Bool,
        isQuitting: Bool,
        isWaitingForSetup: Bool,
        hasPendingRecovery: Bool
    ) -> AccessibilityMonitorMode {
        if isQuitting {
            return isStopping ? .activeEngine : .none
        }
        switch engineState {
        case .running, .restarting:
            return .activeEngine
        case .stopped, .failed:
            if !isWaitingForSetup, hasPendingRecovery {
                return .pendingRecovery
            }
            return .none
        }
    }

    public static func revocationAction(
        accessibilityTrusted: Bool,
        isQuitting: Bool,
        isStopping: Bool,
        engineState: EngineState,
        stoppedByUser: Bool,
        isLicenseBlockingStart: Bool
    ) -> AccessibilityRevocationAction {
        guard !accessibilityTrusted else { return .none }
        if isQuitting {
            return isStopping ? .tightenStop : .none
        }
        if isLicenseBlockingStart {
            return .enforceLicenseBlock
        }
        switch engineState {
        case .running, .restarting:
            return stoppedByUser ? .tightenStop : .enforceRevoked
        case .stopped, .failed:
            return .refreshSetup
        }
    }

    public static func shouldStopForCompetingManager(
        hasCompetingManager: Bool,
        isQuitting: Bool,
        stoppedByUser: Bool,
        isLicenseBlockingStart: Bool,
        engineState: EngineState
    ) -> Bool {
        guard hasCompetingManager, !isQuitting, !stoppedByUser, !isLicenseBlockingStart else { return false }
        switch engineState {
        case .running, .restarting:
            return true
        case .stopped, .failed:
            return false
        }
    }

    public static func menuIconTarget(
        engineState: EngineState,
        isLicenseBlockingStart: Bool,
        hasStartBlockers: Bool
    ) -> MenuIconState? {
        switch engineState {
        case .running, .restarting:
            return .managing
        case .stopped where isLicenseBlockingStart || !hasStartBlockers:
            return .stopped
        case .failed, .stopped:
            return nil
        }
    }
}

/// Pure coordinator for mid-session Accessibility trust tracking and macOS 27 out-of-process re-grant probing.
public struct AccessibilityTrustTracker: Sendable {
    public enum ProbeTrigger: Sendable {
        case notification
        case poll
    }

    public static let defaultCooldown: TimeInterval = 10
    public static let defaultInitialPollBackoff: TimeInterval = 5
    public static let defaultMaximumPollBackoff: TimeInterval = 30

    public private(set) var hadAccessibilityTrust = false
    private var isRelaunchingForTrust = false
    private var lastOutOfProcessProbeAt: TimeInterval?
    private var consecutiveNegativeTrustProbes = 0
    public let cooldown: TimeInterval
    public let initialPollBackoff: TimeInterval
    public let maximumPollBackoff: TimeInterval

    public init(
        cooldown: TimeInterval = defaultCooldown,
        initialPollBackoff: TimeInterval = defaultInitialPollBackoff,
        maximumPollBackoff: TimeInterval = defaultMaximumPollBackoff
    ) {
        self.cooldown = cooldown
        self.initialPollBackoff = initialPollBackoff
        self.maximumPollBackoff = maximumPollBackoff
    }

    public func isInCooldown(lastRelaunchAt: TimeInterval?, now: TimeInterval) -> Bool {
        guard let lastRelaunchAt, now >= lastRelaunchAt else { return false }
        return now - lastRelaunchAt < cooldown
    }

    /// Backoff interval between fallback poll probes (`5 s -> 10 s -> 20 s -> 30 s` by default) so leaving
    /// Accessibility off does not continuously launch background probe instances.
    public func pollInterval(afterNegativeProbes count: Int) -> TimeInterval {
        let shift = min(max(count, 0), 10)
        return min(initialPollBackoff * Double(1 << shift), maximumPollBackoff)
    }

    public mutating func recordInProcessTrusted() {
        hadAccessibilityTrust = true
        lastOutOfProcessProbeAt = nil
        consecutiveNegativeTrustProbes = 0
    }

    public mutating func resetProbeHistory() {
        lastOutOfProcessProbeAt = nil
        consecutiveNegativeTrustProbes = 0
    }

    private func allowsTrustRecovery(
        inProcessTrusted: Bool,
        isRunning: Bool,
        isWaitingForSetup: Bool,
        isQuitting: Bool,
        stoppedByUser: Bool,
        isLicenseBlockingStart: Bool,
        hasPendingRecovery: Bool,
        lastRelaunchAt: TimeInterval?,
        now: TimeInterval
    ) -> Bool {
        let wantsAutomaticStart = isWaitingForSetup && !stoppedByUser && !isLicenseBlockingStart
        return !inProcessTrusted && !isRunning && (wantsAutomaticStart || hasPendingRecovery)
            && !isQuitting && !isInCooldown(lastRelaunchAt: lastRelaunchAt, now: now)
    }

    public mutating func beginProbeIfAllowed(
        trigger: ProbeTrigger,
        probeInFlight: Bool,
        inProcessTrusted: Bool,
        isRunning: Bool,
        isWaitingForSetup: Bool,
        isQuitting: Bool,
        stoppedByUser: Bool,
        isLicenseBlockingStart: Bool,
        hasPendingRecovery: Bool = false,
        lastRelaunchAt: TimeInterval?,
        now: TimeInterval
    ) -> Bool {
        guard !isRelaunchingForTrust, !probeInFlight,
            allowsTrustRecovery(
                inProcessTrusted: inProcessTrusted,
                isRunning: isRunning,
                isWaitingForSetup: isWaitingForSetup,
                isQuitting: isQuitting,
                stoppedByUser: stoppedByUser,
                isLicenseBlockingStart: isLicenseBlockingStart,
                hasPendingRecovery: hasPendingRecovery,
                lastRelaunchAt: lastRelaunchAt,
                now: now)
        else { return false }
        if trigger == .poll, let lastProbeAt = lastOutOfProcessProbeAt, now >= lastProbeAt,
            now - lastProbeAt < pollInterval(afterNegativeProbes: consecutiveNegativeTrustProbes)
        {
            return false
        }
        lastOutOfProcessProbeAt = now
        return true
    }

    public mutating func recordNegativeProbe(at now: TimeInterval) {
        consecutiveNegativeTrustProbes += 1
        lastOutOfProcessProbeAt = now
    }

    public mutating func beginRelaunchIfAllowed(
        inProcessTrusted: Bool,
        outOfProcessTrusted: Bool,
        isRunning: Bool,
        isWaitingForSetup: Bool,
        isQuitting: Bool,
        stoppedByUser: Bool,
        isLicenseBlockingStart: Bool,
        hasPendingRecovery: Bool = false,
        lastRelaunchAt: TimeInterval?,
        now: TimeInterval
    ) -> Bool {
        guard !isRelaunchingForTrust, outOfProcessTrusted,
            allowsTrustRecovery(
                inProcessTrusted: inProcessTrusted,
                isRunning: isRunning,
                isWaitingForSetup: isWaitingForSetup,
                isQuitting: isQuitting,
                stoppedByUser: stoppedByUser,
                isLicenseBlockingStart: isLicenseBlockingStart,
                hasPendingRecovery: hasPendingRecovery,
                lastRelaunchAt: lastRelaunchAt,
                now: now)
        else { return false }
        isRelaunchingForTrust = true
        return true
    }

    public mutating func recordRelaunchFailed() {
        isRelaunchingForTrust = false
    }
}
