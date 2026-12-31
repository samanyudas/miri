import AppKit
import MiriCore
import ServiceManagement

extension AppModel {
    private func presentSettingsGuide(target: SettingsGuideTarget, isResolved: @escaping () -> Bool) {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        settingsGuide.show(
            target: target,
            macOSMajorVersion: version.majorVersion,
            macOSMinorVersion: version.minorVersion,
            isResolved: isResolved)
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
        presentSettingsGuide(target: .loginItems(enable: settings.launchAtLogin)) { [weak self] in
            guard let self else { return true }
            self.refreshLoginItemStatus()
            return self.loginItemNotice == nil
        }
    }

    func openScreenRecordingSettings() {
        NSWorkspace.shared.open(SetupChecker.screenRecordingURL)
        presentSettingsGuide(target: .screenRecording) { [weak self] in
            guard let self else { return true }
            self.refreshSetup()
            return self.screenRecordingGranted
        }
    }

    func openSystemSettings(for check: SetupCheck) {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        if check.id == .accessibility,
            AccessibilityPane(macOSMajorVersion: version.majorVersion, macOSMinorVersion: version.minorVersion)
                .requiresSystemPrompt
        {
            SetupProbe.promptAccessibilityTrust()
        }
        if let url = check.settingsURL {
            NSWorkspace.shared.open(url)
        }
        guard let target = SettingsGuideTarget(check: check) else { return }
        presentSettingsGuide(target: target) { [weak self] in
            guard let self else { return true }
            self.refreshSetup()
            let current = self.visibleSetupChecks.first { $0.id == check.id }
            return current?.status != check.status || current?.settingsURL != check.settingsURL
        }
    }

    /// Reads macOS setup state into `setupChecks` and `gestureEnvironment` without reconciling `settings` or
    /// `gestureVerification`, used during `launch()` before `reloadConfiguration()` loads `config.toml`.
    func observeSetup() {
        var observation = SetupProbe.observe()
        if !observation.accessibilityTrusted { engineLacksAccessibility = false }
        if engineLacksAccessibility { observation.accessibilityTrusted = false }
        if observation.hasTrackpad != hasTrackpad { hasTrackpad = observation.hasTrackpad }
        if observation.accessibilityTrusted {
            trustTracker.recordInProcessTrusted()
        }
        let checks = SetupChecker.evaluate(observation)
        if checks != setupChecks { setupChecks = checks }
        let gestureSettings = GestureSettingsSnapshot(observation)
        if gestureSettings != gestureEnvironment.gestureSettings {
            gestureEnvironment.gestureSettings = gestureSettings
        }
    }

    func refreshSetup() {
        let granted = SetupProbe.screenRecordingGranted
        if granted != screenRecordingGranted { screenRecordingGranted = granted }
        let revoked = screenRecordingTracker.revokedFeatures(
            screenRecordingGranted: granted, settings: settings)
        if !revoked.isEmpty {
            update { settings in
                for feature in revoked { settings[keyPath: feature.keyPath] = false }
            }
        }
        observeSetup()
        dropStaleGestureVerification()
        applyGestureFingers()
    }

    private func refreshGestureSettings() {
        guard !setupChecks.isEmpty else {
            refreshSetup()
            return
        }
        let trackpadConnected = SetupProbe.hasConnectedTrackpad
        if trackpadConnected != hasTrackpad { hasTrackpad = trackpadConnected }
        let snapshot = SetupProbe.observeTrackpadGestures()
        guard snapshot != gestureEnvironment.gestureSettings else { return }
        gestureEnvironment.gestureSettings = snapshot
        let updated =
            setupChecks.filter { !$0.isGestureCheck }
            + SetupChecker.evaluateGestures(snapshot)
        if updated != setupChecks { setupChecks = updated }
        dropStaleGestureVerification()
        applyGestureFingers()
    }

    // MARK: Initial setup

    /// Launch arguments win over saved defaults, so `-initialSetupDone NO` shows setup again after it was finished.
    var needsInitialSetup: Bool { !defaults.bool(forKey: Self.initialSetupKey) }

    func finishInitialSetup() {
        defaults.set(true, forKey: Self.initialSetupKey)
    }

    /// Selects four fingers when a trackpad is connected and the user has not chosen a finger count yet.
    /// This alone does not turn the swipe on. Only readable non-conflicting settings or a confirmed gesture test do.
    func recommendStripGesture() {
        let trackpadConnected = SetupProbe.hasConnectedTrackpad
        if trackpadConnected != hasTrackpad { hasTrackpad = trackpadConnected }
        let recommended = SetupChecker.recommendedStripGesture(
            current: settings.stripGesture, hasTrackpad: trackpadConnected)
        if recommended != settings.stripGesture {
            update { $0.stripGesture = recommended }
        }
    }

    // MARK: Strip gestures

    var gestureState: GestureState { gestureState(for: settings) }

    /// The setup check that reports macOS gestures clashing with a finger count, or `nil` before the first check.
    func gestureCheck(for fingers: GestureFingers) -> SetupCheck? {
        setupChecks.first { $0.id == fingers.setupCheck }
    }

    /// Why the gesture test cannot start, or `nil` when it can. Miri offers the test only when it cannot read the macOS
    /// gesture settings.
    var gestureTestBlocker: String? {
        guard engineState.isRunning else { return String(localized: "Start window management to test the swipe.") }
        return nil
    }

    func beginGestureTest() throws(GestureTestBlocked) -> GestureVerification {
        refreshSetup()
        if let blocker = gestureTestBlocker { throw GestureTestBlocked(message: blocker) }
        // The settings can become readable while the test sheet is open, so a Try Again checks the state again.
        let fingers: GestureFingers
        switch gestureState {
        case .needsTest(let selectedFingers, _):
            fingers = selectedFingers
        case .conflict(let message): throw GestureTestBlocked(message: message)
        case .enabled:
            throw GestureTestBlocked(
                message: String(localized: "Miri checked your macOS trackpad gestures and found no conflict."))
        case .off:
            throw GestureTestBlocked(message: String(localized: "Choose three or four fingers to test the swipe."))
        }
        gestureTestFingers = fingers
        applyGestureFingers()
        return GestureVerification(
            fingers: fingers, reversed: settings.reverseSwipe, environment: gestureEnvironment, date: .now)
    }

    /// Ends a gesture test. The swipe stays on only when the saved result turns it on.
    func finishGestureTest(_ result: GestureTestResult) {
        gestureTestFingers = nil
        switch result {
        case .confirmed(let verification): saveGestureVerification(verification)
        case .failed: saveGestureVerification(nil)
        case .cancelled: applyGestureFingers()
        }
    }

    /// A change that needs a new test also ends the old result, so changing back cannot turn the swipe on untested.
    /// While the swipe is Off, the tested finger count stands in for it, so other changes made while Off still count.
    func dropStaleGestureVerification() {
        guard let verification = gestureVerification else { return }
        let reason = verification.retestReason(
            fingers: settings.stripGesture.fingers ?? verification.fingers, reversed: settings.reverseSwipe,
            environment: gestureEnvironment)
        if reason != nil { saveGestureVerification(nil) }
    }

    private func saveGestureVerification(_ verification: GestureVerification?) {
        gestureVerification = verification
        if let verification, let data = try? JSONEncoder().encode(verification) {
            defaults.set(data, forKey: Self.gestureVerificationKey)
        } else {
            defaults.removeObject(forKey: Self.gestureVerificationKey)
        }
        applyGestureFingers()
    }

    private func gestureState(for settings: MiriSettings) -> GestureState {
        let conflict =
            settings.stripGesture.fingers.flatMap { gestureCheck(for: $0)?.status }
            ?? .unableToVerify(String(localized: "Miri has not checked the macOS gesture settings yet."))
        return GestureState.evaluate(
            preference: settings.stripGesture, reversed: settings.reverseSwipe, verification: gestureVerification,
            environment: gestureEnvironment, conflict: conflict)
    }

    func activeGestureFingers(for settings: MiriSettings) -> GestureFingers? {
        if let gestureTestFingers { return gestureTestFingers }
        return gestureState(for: settings).isEnabled ? settings.stripGesture.fingers : nil
    }

    func applyGestureFingers() {
        do {
            let wrote = try store.applyGestureFingers(reduceMotion: reduceMotion)
            if wrote, store.issue == nil { configurationIssue = nil }
        } catch {
            configurationIssue = error
        }
    }

    /// Rereads the macOS gesture settings while a swipe is selected, so a change made in System Settings turns the
    /// swipe off without waiting for a relaunch.
    func watchGestureSettings() {
        gesturePoll = Task { [weak self] in
            while !Task.isCancelled {
                // Poll: trackpad gesture defaults have no cross-process change notification.
                try? await Task.sleep(for: Self.gesturePollInterval)
                guard let self, !Task.isCancelled else { return }
                if self.settings.stripGesture != .off || self.settings.overviewFingers != nil {
                    self.refreshGestureSettings()
                }
            }
        }
    }
}
