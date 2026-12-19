import Foundation

/// Screen-recording-backed layout features that require opt-in macOS Screen Recording permission.
public enum ScreenRecordingFeature: Hashable, CaseIterable, Sendable {
    case sharedEdgeSlices
    case slideWindowPictures

    public var keyPath: WritableKeyPath<MiriSettings, Bool> {
        switch self {
        case .sharedEdgeSlices: \.sharedEdgeSlices
        case .slideWindowPictures: \.slideWindowPictures
        }
    }
}

/// Tracks which opt-in Screen Recording features were refused by macOS or revoked while enabled.
public struct ScreenRecordingAccessTracker: Equatable, Sendable {
    private var refusedFeatures: Set<ScreenRecordingFeature> = []

    public init() {}

    public func needsPermission(_ feature: ScreenRecordingFeature, settings: MiriSettings) -> Bool {
        refusedFeatures.contains(feature) && !settings[keyPath: feature.keyPath]
    }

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
        return enabled
    }

    public mutating func revokedFeatures(
        screenRecordingGranted: Bool,
        settings: MiriSettings
    ) -> [ScreenRecordingFeature] {
        guard !screenRecordingGranted else { return [] }
        let revoked = ScreenRecordingFeature.allCases.filter { settings[keyPath: $0.keyPath] }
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

/// Decides whether Miri may probe Accessibility trust out of process and relaunch itself after macOS caches a revoked
/// Accessibility grant on the live process while a fresh Launch Services instance already sees trust restored.
public struct AccessibilityRelaunchPolicy: Sendable {
    public enum ProbeTrigger: Sendable {
        case notification
        case poll
    }

    public static let defaultCooldown: TimeInterval = 10
    public static let defaultInitialPollBackoff: TimeInterval = 5
    public static let defaultMaximumPollBackoff: TimeInterval = 30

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

    public func shouldProbe(
        trigger: ProbeTrigger,
        inProcessTrusted: Bool,
        isRunning: Bool,
        isWaitingForSetup: Bool,
        isQuitting: Bool,
        stoppedByUser: Bool,
        isLicenseBlockingStart: Bool,
        lastRelaunchAt: TimeInterval?,
        lastProbeAt: TimeInterval?,
        consecutiveNegativeProbes: Int,
        now: TimeInterval
    ) -> Bool {
        guard !inProcessTrusted, !isRunning, isWaitingForSetup,
            !isQuitting, !stoppedByUser, !isLicenseBlockingStart,
            !isInCooldown(lastRelaunchAt: lastRelaunchAt, now: now)
        else { return false }
        switch trigger {
        case .notification:
            return true
        case .poll:
            guard let lastProbeAt, now >= lastProbeAt else { return true }
            return now - lastProbeAt >= pollInterval(afterNegativeProbes: consecutiveNegativeProbes)
        }
    }

    public func shouldRelaunch(
        inProcessTrusted: Bool,
        outOfProcessTrusted: Bool,
        isRunning: Bool,
        isWaitingForSetup: Bool,
        isQuitting: Bool,
        stoppedByUser: Bool,
        isLicenseBlockingStart: Bool,
        lastRelaunchAt: TimeInterval?,
        now: TimeInterval
    ) -> Bool {
        guard !inProcessTrusted, outOfProcessTrusted,
            !isRunning, isWaitingForSetup,
            !isQuitting, !stoppedByUser, !isLicenseBlockingStart
        else { return false }
        return !isInCooldown(lastRelaunchAt: lastRelaunchAt, now: now)
    }
}

/// Pure coordinator for mid-session Accessibility trust tracking and macOS 27 out-of-process re-grant probing.
public struct AccessibilityTrustTracker: Sendable {
    public private(set) var hadAccessibilityTrust = false
    private var isRelaunchingForTrust = false
    private var lastOutOfProcessProbeAt: TimeInterval?
    private var consecutiveNegativeTrustProbes = 0
    public let policy: AccessibilityRelaunchPolicy

    public init(policy: AccessibilityRelaunchPolicy = AccessibilityRelaunchPolicy()) {
        self.policy = policy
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

    public mutating func beginProbeIfAllowed(
        trigger: AccessibilityRelaunchPolicy.ProbeTrigger,
        probeInFlight: Bool,
        inProcessTrusted: Bool,
        isRunning: Bool,
        isWaitingForSetup: Bool,
        isQuitting: Bool,
        stoppedByUser: Bool,
        isLicenseBlockingStart: Bool,
        lastRelaunchAt: TimeInterval?,
        now: TimeInterval
    ) -> Bool {
        guard !isRelaunchingForTrust, !probeInFlight else { return false }
        guard
            policy.shouldProbe(
                trigger: trigger,
                inProcessTrusted: inProcessTrusted,
                isRunning: isRunning,
                isWaitingForSetup: isWaitingForSetup,
                isQuitting: isQuitting,
                stoppedByUser: stoppedByUser,
                isLicenseBlockingStart: isLicenseBlockingStart,
                lastRelaunchAt: lastRelaunchAt,
                lastProbeAt: lastOutOfProcessProbeAt,
                consecutiveNegativeProbes: consecutiveNegativeTrustProbes,
                now: now)
        else { return false }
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
        lastRelaunchAt: TimeInterval?,
        now: TimeInterval
    ) -> Bool {
        guard !isRelaunchingForTrust else { return false }
        guard
            policy.shouldRelaunch(
                inProcessTrusted: inProcessTrusted,
                outOfProcessTrusted: outOfProcessTrusted,
                isRunning: isRunning,
                isWaitingForSetup: isWaitingForSetup,
                isQuitting: isQuitting,
                stoppedByUser: stoppedByUser,
                isLicenseBlockingStart: isLicenseBlockingStart,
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
