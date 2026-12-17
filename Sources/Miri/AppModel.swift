import AppKit
import Carbon.HIToolbox
import MiriCore
import Observation
import ServiceManagement

@Observable final class AppModel {
    typealias ScreenRecordingFeature = MiriCore.ScreenRecordingFeature

    static let stoppedKey = "managementStopped"
    /// True while an engine is running without having completed recovery, so a force-quit or crash recovers on relaunch.
    static let recoveryPendingKey = "windowRecoveryPending"
    /// Timestamp of the last automatic relaunch triggered to clear macOS's stale per-PID Accessibility revocation cache.
    static let lastTrustRelaunchKey = "lastTrustRelaunchAt"
    static let setupPollInterval: Duration = .seconds(2)
    /// How often Miri verifies Accessibility trust while window management is active or restarting.
    static let accessibilityPollInterval: Duration = .milliseconds(500)
    static let gestureVerificationKey = "gestureVerification"
    static let initialSetupKey = "initialSetupDone"
    /// How often Miri rereads the macOS gesture settings while a strip swipe is selected.
    static let gesturePollInterval: Duration = .seconds(5)

    let paths: EnginePaths
    let engineClient: EngineClient
    let log: RotatingLog
    let menuIconAnimator: MenuIconAnimator
    let updater: AppUpdater
    private(set) var engineState: EngineState = .stopped {
        didSet {
            syncMenuIcon()
            miriDock?.sync()
        }
    }
    /// The Dock icon follows every new value, from launch, a file edit, or Settings, so a login launch follows it too.
    private(set) var settings = MiriSettings() {
        didSet {
            showDockIcon(settings.showInDock)
            miriDock?.sync()
        }
    }
    var settingsPage: SettingsView.Page {
        didSet { defaults.set(settingsPage.rawValue, forKey: SettingsView.pageKey) }
    }
    private(set) var screenNames: [String] = NSScreen.screens.map(\.localizedName)
    private(set) var configurationIssue: ConfigurationIssue?
    private(set) var shortcuts: Shortcuts?
    private(set) var windowRules: WindowRules?
    private(set) var keptDefaults: [KeptDefault] = []
    private(set) var keyLayout: KeyLayout
    private(set) var setupChecks: [SetupCheck] = []
    /// Why management is not running when the user did not stop it, such as missing permission.
    private(set) var startBlockers: [SetupCheck] = [] {
        didSet { if startBlockers != oldValue { syncMenuIcon() } }
    }
    private(set) var loginItemNotice: LoginItemNotice?
    /// The user's explicit Stop. It persists across launches until the user starts management again.
    private(set) var stoppedByUser: Bool
    /// The confirmed gesture test. It is app state, so editing the configuration file cannot mark a swipe as tested.
    private(set) var gestureVerification: GestureVerification?
    private(set) var gestureEnvironment: GestureEnvironment
    let engineRevision: String?
    private(set) var gestureTestFingers: GestureFingers?
    private var screenRecordingTracker = ScreenRecordingAccessTracker()
    let license: LicenseManager
    @ObservationIgnored var onLicenseGateChanged: ((LicenseGateState) -> Void)?

    @ObservationIgnored private let store: ConfigurationStore
    @ObservationIgnored private let supervisor: EngineSupervisor
    @ObservationIgnored private var watcher: ConfigurationWatcher?
    @ObservationIgnored private var setupPoll: Task<Void, Never>?
    @ObservationIgnored private var trustResumeTask: Task<Void, Never>?
    @ObservationIgnored private var trustRegrantProbeTask: Task<Void, Never>?
    @ObservationIgnored private var accessibilityPoll: Task<Void, Never>?
    @ObservationIgnored private var accessibilityObserver: NSObjectProtocol?
    @ObservationIgnored private var keyboardLayoutObserver: NSObjectProtocol?
    @ObservationIgnored private var gesturePoll: Task<Void, Never>?
    @ObservationIgnored private var isQuitting = false
    @ObservationIgnored private var trustTracker = AccessibilityTrustTracker()
    @ObservationIgnored private let applicationShortcuts = ApplicationShortcuts()
    @ObservationIgnored private var miriDock: MiriDockController?
    @ObservationIgnored private lazy var settingsGuide = SettingsGuideController()
    @ObservationIgnored private var findWindow: () -> Void = {}
    @ObservationIgnored private let defaults = UserDefaults.standard

    init(bundle: Bundle = .main, startUpdater: Bool = true) {
        let identifier = bundle.bundleIdentifier ?? LicenseConfiguration.defaultBundleIdentifier
        let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Miri"  // Not interface text
        let support = URL.applicationSupportDirectory.appending(path: name, directoryHint: .isDirectory)
        paths = EnginePaths(
            executable: Self.engineExecutableURL(in: bundle), support: support,
            serviceName: identifier + ".engine")
        engineClient = EngineClient(paths: paths)
        log = RotatingLog(url: paths.logs.appending(path: "engine.log"))
        updater = AppUpdater(bundle: bundle, startUpdater: startUpdater)
        let layout = KeyLayout.current
        keyLayout = layout
        store = ConfigurationStore(url: paths.configuration, appBundleIdentifier: identifier, layout: layout)
        settingsPage =
            defaults.string(forKey: SettingsView.pageKey).flatMap(SettingsView.Page.init(rawValue:)) ?? .general
        let stopped = defaults.bool(forKey: Self.stoppedKey)
        stoppedByUser = stopped
        let licenseConfig = LicenseConfiguration.resolve(
            bundleIdentifier: bundle.bundleIdentifier,
            infoDictionary: bundle.infoDictionary ?? [:]
        )
        let hardwareUUID = DeviceIdentity.hardwareUUID()
        let licenseStorage = EncryptedFileLicenseStorage(
            fileURL: support.appending(path: "license.dat"),
            hardwareUUID: hardwareUUID,
            salt: identifier
        )
        let licenseManager = LicenseManager(
            configuration: licenseConfig,
            storage: licenseStorage,
            revokedStore: UserDefaultsRevokedLicenseStore(defaults: defaults),
            hardwareUUID: hardwareUUID,
            appVersion: Self.shortVersion
        )
        license = licenseManager
        menuIconAnimator = MenuIconAnimator(
            initialState: (stopped || licenseManager.isBlockingStart) ? .stopped : .managing,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        gestureVerification = defaults.data(forKey: Self.gestureVerificationKey).flatMap {
            try? JSONDecoder().decode(GestureVerification.self, from: $0)
        }
        engineRevision = Self.bundledEngineRevision(in: bundle)
        gestureEnvironment = GestureEnvironment(
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            gestureSettings: GestureSettingsSnapshot(threeFingerSwipe: nil, fourFingerSwipe: nil, threeFingerDrag: nil))
        let defaults = self.defaults
        supervisor = EngineSupervisor(
            launcher: ProcessEngineLauncher(paths: paths, log: log),
            recoverWindows: { Self.recoverWindows(clearing: defaults) })
        supervisor.shouldStart = { [weak self] in
            guard let self else { return false }
            return EngineLifecycleDecision.shouldStartEngine(
                isQuitting: self.isQuitting,
                stoppedByUser: self.stoppedByUser,
                isLicenseBlockingStart: self.isLicenseBlockingStart,
                hasStartBlockers: !self.startBlockers.isEmpty,
                accessibilityTrusted: SetupProbe.accessibilityTrusted,
                hasCompetingManager: SetupProbe.hasCompetingManager)
        }
        supervisor.onChange = { [weak self] state in
            guard let self else { return }
            if state.isRunning {
                self.defaults.set(true, forKey: Self.recoveryPendingKey)
            }
            self.engineState = state
            self.syncAccessibilityMonitor()
        }
        supervisor.onStartBlocked = { [weak self] in
            guard let self, !self.isQuitting, !self.stoppedByUser, !self.isLicenseBlockingStart else { return }
            self.enforceAccessibilityRevoked()
        }
        license.onGateChange = { [weak self] state in
            self?.handleLicenseGateChange(state)
        }
        store.gestureFingers = { [weak self] settings in
            MainActor.assumeIsolated { self?.activeGestureFingers(for: settings) }
        }
    }

    static func engineExecutableURL(in bundle: Bundle = .main) -> URL {
        bundle.bundleURL.appending(path: "Contents/Helpers/miri-engine")
    }

    static func engineRevisionURL(in bundle: Bundle = .main) -> URL {
        bundle.bundleURL.appending(path: "Contents/Resources/engine-revision.txt")
    }

    static func bundledEngineRevision(in bundle: Bundle = .main) -> String? {
        (try? String(contentsOf: engineRevisionURL(in: bundle), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func launch(findWindow: @escaping () -> Void) {
        self.findWindow = findWindow
        miriDock = MiriDockController(model: self)
        let stoppedOrphans = stopOrphanedEngines()
        let hadInterruptedSession = defaults.bool(forKey: Self.recoveryPendingKey)
        // The first write of the file needs the gesture settings and conflicts, so the swipe stays on across launches.
        // Reconcile gestureVerification only after `reloadConfiguration()` loads `config.toml`, otherwise unloaded
        // defaults (`reverseSwipe == false`) wipe a saved reversed gesture verification on every launch.
        observeSetup()
        let hasCompetingManager = setupChecks.contains { $0.id == .competingManagers && $0.isBlocking }
        if WindowRecovery.shouldRecoverOnLaunch(
            stoppedOrphans: stoppedOrphans,
            hadInterruptedSession: hadInterruptedSession,
            hasCompetingManager: hasCompetingManager)
        {
            Self.recoverWindows(clearing: defaults)
        }
        reloadConfiguration()
        watcher = ConfigurationWatcher(url: paths.configuration) { [weak self] in self?.reloadConfiguration() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.reloadConfiguration()
                self.menuIconAnimator.syncReduceMotion(self.reduceMotion)
                self.miriDock?.sync()
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.registerApplicationShortcuts() } }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.screenNames = NSScreen.screens.map(\.localizedName)
                self?.miriDock?.sync()
            }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: NSApp, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshLoginItemStatus() }
        }
        keyboardLayoutObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil,
            queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.keyboardLayoutChanged() } }
        accessibilityObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.handleAccessibilityTrustChange()
                // macOS can post the notification slightly before AXIsProcessTrusted() updates.
                Task { [weak self] in
                    // Delay: macOS can post the trust notification slightly before AXIsProcessTrusted() updates.
                    try? await Task.sleep(for: .milliseconds(150))
                    self?.handleAccessibilityTrustChange()
                }
            }
        }
        syncLoginItem()
        watchGestureSettings()
        if !stoppedByUser { start() } else { refreshSetup() }
        if license.configuration.enforcementActive {
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { _ = self?.license.checkLease() }
            }
        }
        license.startMonitoring()
    }

    var isLicenseBlockingStart: Bool { license.isBlockingStart }

    private func handleLicenseGateChange(_ state: LicenseGateState) {
        guard !isQuitting else { return }
        switch state {
        case .blocked:
            enforceLicenseBlock()
        case .allowed:
            if !stoppedByUser && (!engineState.isRunning || supervisor.isStopping) { start() }
            syncMenuIcon()
        }
        onLicenseGateChanged?(state)
    }

    private func enforceLicenseBlock() {
        cancelSetupPoll()
        switch engineState {
        case .running, .restarting: supervisor.stop()
        case .stopped, .failed: break
        }
        syncMenuIcon()
    }

    /// Runs window recovery and clears the pending flag only when Accessibility trust lets recovery inspect windows.
    private static func recoverWindows(clearing defaults: UserDefaults) {
        let trusted = WindowRestorer.isTrusted
        WindowRestorer.recover()
        if trusted { defaults.set(false, forKey: Self.recoveryPendingKey) }
    }

    /// Stops engines that an earlier Miri left running when it died. Returns whether any orphaned engine was stopped.
    private func stopOrphanedEngines() -> Bool {
        let orphans = OrphanedEngines.find()
        guard !orphans.isEmpty else { return false }
        log.append(Data("--- Miri stopped engines left running without an app: \(orphans) ---\n".utf8))
        OrphanedEngines.stop(orphans, timeout: EngineSupervisor.stopTimeout)
        return true
    }

    private func syncFromStore(clearingIssue: Bool = false) {
        settings = store.settings
        configurationIssue = clearingIssue ? nil : store.issue
        shortcuts = store.shortcuts
        windowRules = store.windowRules
        keptDefaults = store.keptDefaults
    }

    func reloadConfiguration() {
        let previousLaunchAtLogin = settings.launchAtLogin
        store.load(reduceMotion: reduceMotion)
        syncFromStore()
        registerApplicationShortcuts()
        dropStaleGestureVerification()
        if watcher != nil, settings.launchAtLogin != previousLaunchAtLogin {
            syncLoginItem()
        }
    }

    private func registerApplicationShortcuts() {
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let stop = ApplicationShortcutFilter.activeChords(
            from: store.stopChordsToRegister,
            exclusions: store.stopChordExclusions,
            frontmostBundleIdentifier: frontmost
        ).map { chord -> (Chord, () -> Void) in
            (chord, { [weak self] in self?.stopFromShortcut() })
        }
        let find = ApplicationShortcutFilter.activeChords(
            from: store.findWindowChordsToRegister,
            exclusions: store.findWindowChordExclusions,
            frontmostBundleIdentifier: frontmost
        ).map { ($0, findWindow) }
        applicationShortcuts.register(stop + find, layout: keyLayout)
    }

    private func keyboardLayoutChanged() {
        guard !isQuitting else { return }
        let layout = KeyLayout.current
        guard layout != keyLayout else { return }
        keyLayout = layout
        store.layout = layout
        reloadConfiguration()
        // The engine reads the layout only when it starts, so it restarts to bind the same keys as Stop and the recorder.
        if EngineLifecycleDecision.shouldRestartOnKeyboardLayoutChange(
            isQuitting: isQuitting,
            engineIsRunning: engineState.isRunning,
            stoppedByUser: stoppedByUser,
            isLicenseBlockingStart: isLicenseBlockingStart,
            hasStartBlockers: !startBlockers.isEmpty)
        {
            if SetupProbe.accessibilityTrusted {
                supervisor.restartManually()
            } else {
                enforceAccessibilityRevoked()
            }
        }
    }

    enum ShortcutAddOutcome {
        case added
        case rejected(ShortcutRejection)
        case systemConflict(SystemShortcut)
        /// The file could not be saved. `configurationIssue` says why.
        case failed
    }

    func addShortcut(_ chord: Chord, to action: ShortcutAction, allowingSystemConflict: Bool = false)
        -> ShortcutAddOutcome
    {
        guard let shortcuts else { return .failed }
        if let rejection = shortcuts.rejection(adding: chord, to: action) {
            return .rejected(rejection)
        }
        if !allowingSystemConflict,
            let conflict = SystemShortcuts.load(layout: keyLayout).conflict(for: chord)
        {
            return .systemConflict(conflict)
        }
        return apply(.add(chord, to: action))
    }

    func moveShortcut(
        _ chord: Chord, from owner: ShortcutAction, to action: ShortcutAction, allowingSystemConflict: Bool = false
    ) -> ShortcutAddOutcome {
        guard shortcuts != nil else { return .failed }
        if !allowingSystemConflict,
            let conflict = SystemShortcuts.load(layout: keyLayout).conflict(for: chord)
        {
            return .systemConflict(conflict)
        }
        return apply(.move(chord, from: owner, to: action))
    }

    func removeShortcut(_ chord: Chord, from action: ShortcutAction) {
        _ = apply(.remove(chord, from: action))
    }

    func addShortcutExclusion(_ bundleID: String, for chord: Chord) {
        _ = apply(.addExclusion(bundleID: bundleID, for: chord))
    }

    func removeShortcutExclusion(_ bundleID: String, for chord: Chord) {
        _ = apply(.removeExclusion(bundleID: bundleID, for: chord))
    }

    func resetShortcuts() {
        _ = apply(.resetToDefaults)
    }

    func saveWindowRule(_ rule: WindowRule) {
        applyWindowRule(.save(rule))
    }

    func removeWindowRule(id: String) {
        applyWindowRule(.remove(id: id))
    }

    func moveWindowRule(id: String, offset: Int) {
        applyWindowRule(.move(id: id, offset: offset))
    }

    /// Floats one open window once by its native window ID without creating a rule.
    func floatWindowOnce(_ window: OpenWindowSnapshot) {
        guard case .running = engineState, window.id != 0, !window.isFloating else { return }
        let client = engineClient
        let targetID = window.id
        let log = self.log
        Task {
            do {
                try await client.floatWindow(id: targetID)
            } catch {
                log.append(Data("Miri: floatWindow(\(targetID)) failed: \(error.localizedDescription)\n".utf8))
            }
        }
    }

    private func applyWindowRule(_ edit: WindowRuleEdit) {
        do {
            try store.apply(edit)
            syncFromStore(clearingIssue: true)
        } catch {
            reloadConfiguration()
            configurationIssue = configurationIssue ?? error
        }
    }

    private func apply(_ edit: ShortcutEdit) -> ShortcutAddOutcome {
        do {
            try store.apply(edit)
            syncFromStore(clearingIssue: true)
            registerApplicationShortcuts()
            return .added
        } catch let rejection as ShortcutRejection {
            return .rejected(rejection)
        } catch {
            let issue = error as? ConfigurationIssue ?? .notEditable(String(describing: error))
            reloadConfiguration()
            configurationIssue = configurationIssue ?? issue
            return .failed
        }
    }

    func update(_ change: (inout MiriSettings) -> Void) {
        do {
            try store.update(reduceMotion: reduceMotion, change)
            syncFromStore(clearingIssue: true)
            dropStaleGestureVerification()
        } catch {
            reloadConfiguration()
            configurationIssue = configurationIssue ?? error
        }
    }

    /// The app starts without a Dock icon, from `LSUIElement`, so a hidden icon never shows during a launch.
    private func showDockIcon(_ shown: Bool) {
        let policy: NSApplication.ActivationPolicy = shown ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        let wasActive = NSApp.isActive
        NSApp.setActivationPolicy(policy)
        // Hiding the icon from Settings must keep Settings in front. A file edit made in another app must not take focus.
        // The policy change can hand the front to another app, and the plain activate() did not take it back after an
        // Accessibility press, as VoiceOver sends.
        if wasActive { NSApp.activate(ignoringOtherApps: true) }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        update { $0.launchAtLogin = enabled }
        syncLoginItem()
    }

    func refreshLoginItemStatus() {
        loginItemNotice = LoginItemPolicy.notice(
            enabled: settings.launchAtLogin,
            inApplicationsFolder: Self.isInApplicationsFolder,
            status: Self.loginItemStatus(SMAppService.mainApp.status))
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
        let version = ProcessInfo.processInfo.operatingSystemVersion
        settingsGuide.show(
            target: .loginItems(enable: settings.launchAtLogin),
            macOSMajorVersion: version.majorVersion,
            macOSMinorVersion: version.minorVersion
        ) { [weak self] in
            guard let self else { return true }
            self.refreshLoginItemStatus()
            return self.loginItemNotice == nil
        }
    }

    func openScreenRecordingSettings() {
        if let url = SetupChecker.screenRecordingURL {
            NSWorkspace.shared.open(url)
        }
        let version = ProcessInfo.processInfo.operatingSystemVersion
        settingsGuide.show(
            target: .screenRecording,
            macOSMajorVersion: version.majorVersion,
            macOSMinorVersion: version.minorVersion
        ) {
            SetupProbe.screenRecordingGranted
        }
    }

    func openSystemSettings(for check: SetupCheck) {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        if check.id == .accessibility,
            SettingsGuideContent.requiresAccessibilitySystemPrompt(
                macOSMajorVersion: version.majorVersion, macOSMinorVersion: version.minorVersion)
        {
            SetupProbe.promptAccessibilityTrust()
        }
        if let url = check.settingsURL {
            NSWorkspace.shared.open(url)
        }
        guard let target = SettingsGuideTarget(check: check) else { return }
        settingsGuide.show(
            target: target,
            macOSMajorVersion: version.majorVersion,
            macOSMinorVersion: version.minorVersion
        ) { [weak self] in
            guard let self else { return true }
            self.refreshSetup()
            let current = self.setupChecks.first { $0.id == check.id }
            return current?.status != check.status || current?.settingsURL != check.settingsURL
        }
    }

    func needsScreenRecordingPermission(_ feature: ScreenRecordingFeature) -> Bool {
        screenRecordingTracker.needsPermission(feature, settings: settings)
    }

    func setScreenRecordingFeature(_ feature: ScreenRecordingFeature, wanted: Bool) {
        let granted = wanted ? SetupProbe.requestScreenRecording() : false
        let on = screenRecordingTracker.recordToggle(feature, wanted: wanted, granted: granted)
        update { $0[keyPath: feature.keyPath] = on }
    }

    /// Reads macOS setup state into `setupChecks` and `gestureEnvironment` without reconciling `settings` or
    /// `gestureVerification`, used during `launch()` before `reloadConfiguration()` loads `config.toml`.
    private func observeSetup() {
        let observation = SetupProbe.observe()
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
        let revoked = screenRecordingTracker.revokedFeatures(
            screenRecordingGranted: SetupProbe.screenRecordingGranted, settings: settings)
        if !revoked.isEmpty {
            update { settings in
                for feature in revoked { settings[keyPath: feature.keyPath] = false }
            }
        }
        observeSetup()
        dropStaleGestureVerification()
        applyGestureFingers()
    }

    /// Rereads only the macOS trackpad gesture preferences and updates gesture checks when they change.
    func refreshGestureSettings() {
        guard !setupChecks.isEmpty else {
            refreshSetup()
            return
        }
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

    /// Selects four fingers unless the user already chose a finger count. This alone does not turn the swipe on. Only
    /// a confirmed gesture test, or a saved one that still matches, turns it on.
    func recommendStripGesture() {
        if settings.stripGesture == .off { update { $0.stripGesture = .four } }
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

    enum GestureTestResult {
        /// The user confirmed the strip followed their fingers.
        case confirmed(GestureVerification)
        /// The test failed, was inconclusive, or the user said it did not work.
        case failed
        case cancelled
    }

    func beginGestureTest() throws(GestureTestBlocked) -> GestureVerification {
        refreshSetup()
        if let blocker = gestureTestBlocker { throw GestureTestBlocked(message: blocker) }
        // The settings can become readable while the test sheet is open, so a Try Again checks the state again.
        switch gestureState {
        case .needsTest: break
        case .conflict(let message): throw GestureTestBlocked(message: message)
        case .enabled:
            throw GestureTestBlocked(
                message: String(localized: "Miri checked your macOS trackpad gestures and found no conflict."))
        case .off:
            throw GestureTestBlocked(message: String(localized: "Choose three or four fingers to test the swipe."))
        }
        guard let fingers = settings.stripGesture.fingers else {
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
    private func dropStaleGestureVerification() {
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

    private func activeGestureFingers(for settings: MiriSettings) -> GestureFingers? {
        if let gestureTestFingers { return gestureTestFingers }
        return gestureState(for: settings).isEnabled ? settings.stripGesture.fingers : nil
    }

    private func applyGestureFingers() {
        do {
            let wrote = try store.applyGestureFingers(reduceMotion: reduceMotion)
            if wrote, store.issue == nil { configurationIssue = nil }
        } catch {
            configurationIssue = error
        }
    }

    /// Rereads the macOS gesture settings while a swipe is selected, so a change made in System Settings turns the
    /// swipe off without waiting for a relaunch.
    private func watchGestureSettings() {
        gesturePoll = Task { [weak self] in
            while !Task.isCancelled {
                // Poll: trackpad gesture defaults have no cross-process change notification.
                try? await Task.sleep(for: Self.gesturePollInterval)
                guard let self, !Task.isCancelled else { return }
                if self.settings.stripGesture != .off { self.refreshGestureSettings() }
            }
        }
    }

    /// Starts management, or waits and rechecks while a setup problem blocks it.
    func start() {
        guard !isQuitting else { return }
        trustResumeTask?.cancel()
        trustResumeTask = nil
        trustRegrantProbeTask?.cancel()
        trustRegrantProbeTask = nil
        stoppedByUser = false
        defaults.set(false, forKey: Self.stoppedKey)
        guard !isLicenseBlockingStart else {
            if !license.reconcileGate() { enforceLicenseBlock() }
            return
        }
        if license.configuration.enforcementActive, license.gateState == .blocked {
            _ = license.checkLease()
            return
        }
        if engineState.isRunning && !supervisor.isStopping { return }
        refreshSetup()
        startBlockers = setupChecks.filter(\.isBlocking)
        guard startBlockers.isEmpty else {
            supervisor.stop()
            pollSetupUntilReady()
            return
        }
        if !supervisor.isStopping, defaults.bool(forKey: Self.recoveryPendingKey) {
            Self.recoverWindows(clearing: defaults)
        }
        setupPoll?.cancel()
        setupPoll = nil
        reloadConfiguration()
        supervisor.restartManually()
    }

    func stop() {
        stoppedByUser = true
        defaults.set(true, forKey: Self.stoppedKey)
        cancelSetupPoll()
        supervisor.stop()
    }

    func stopFromShortcut() {
        guard !stoppedByUser else { return }
        stop()
    }

    func restart() {
        guard !isQuitting else { return }
        stoppedByUser = false
        defaults.set(false, forKey: Self.stoppedKey)
        guard !isLicenseBlockingStart else {
            if !license.reconcileGate() { enforceLicenseBlock() }
            return
        }
        refreshSetup()
        let blockers = setupChecks.filter(\.isBlocking)
        guard blockers.isEmpty else {
            startBlockers = blockers
            let timeout =
                blockers.contains { $0.id == .accessibility }
                ? EngineSupervisor.revocationStopTimeout : EngineSupervisor.stopTimeout
            supervisor.stop(timeout: timeout)
            pollSetupUntilReady()
            return
        }
        if engineState.isRunning {
            cancelSetupPoll()
            supervisor.restartManually()
        } else {
            start()
        }
    }

    /// Stops the engine and recovers windows before the app exits. It does not change the saved stopped state.
    func prepareToQuit(completion: @escaping () -> Void) {
        isQuitting = true
        if let accessibilityObserver {
            DistributedNotificationCenter.default().removeObserver(accessibilityObserver)
            self.accessibilityObserver = nil
        }
        if let keyboardLayoutObserver {
            DistributedNotificationCenter.default().removeObserver(keyboardLayoutObserver)
            self.keyboardLayoutObserver = nil
        }
        accessibilityPoll?.cancel()
        accessibilityPoll = nil
        settingsGuide.close()
        miriDock?.teardown()
        license.stopMonitoring()
        gesturePoll?.cancel()
        gesturePoll = nil
        cancelSetupPoll()
        supervisor.stop(completion: completion)
    }

    func diagnostics() async -> String {
        refreshSetup()
        let info = Bundle.main.infoDictionary ?? [:]
        let version = "\(Self.shortVersion) (\(info["CFBundleVersion"] as? String ?? "?"))"
        let main = NSScreen.screens.first
        let mainMaxY = main?.frame.maxY ?? 0
        let displays = NSScreen.screens.map { screen in
            let ax = AccessibilityWindows.axFrame(for: screen.frame, mainMaxY: mainMaxY)
            return DiagnosticsReport.Display(
                width: Int(ax.width), height: Int(ax.height), scale: screen.backingScaleFactor,
                x: Int(ax.minX), y: Int(ax.minY), isMain: screen == main)
        }
        let pids = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .map(\.processIdentifier)
        return await Self.renderDiagnostics(
            appVersion: version, engineRevision: engineRevision ?? "unknown",
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            displays: displays, engineState: engineState, setupChecks: setupChecks,
            configurationIssue: configurationIssue, log: log,
            homeDirectory: NSHomeDirectory(), userNames: [NSUserName(), NSFullUserName()],
            pids: pids)
    }

    @concurrent private static func renderDiagnostics(
        appVersion: String, engineRevision: String, macOSVersion: String,
        displays: [DiagnosticsReport.Display], engineState: EngineState, setupChecks: [SetupCheck],
        configurationIssue: ConfigurationIssue?, log: RotatingLog,
        homeDirectory: String, userNames: [String], pids: [pid_t]
    ) async -> String {
        let report = DiagnosticsReport(
            appVersion: appVersion, engineRevision: engineRevision,
            macOSVersion: macOSVersion, architecture: "arm64",
            displays: displays, engineState: engineState, setupChecks: setupChecks,
            configurationIssue: configurationIssue, log: log.tail(maximum: 16_384),
            crashSummaries: CrashReportSummary.recentSummaries())
        let redactor = Redactor(
            homeDirectory: homeDirectory, userNames: userNames,
            sensitiveStrings: AccessibilityWindows.openWindowTitles(for: pids))
        return report.rendered(with: redactor)
    }

    private func syncAccessibilityMonitor() {
        switch engineState {
        case .running, .restarting:
            guard !isQuitting, accessibilityPoll == nil else { return }
            accessibilityPoll = Task { [weak self] in
                while !Task.isCancelled {
                    // Poll: fallback check when TCC revokes Accessibility without posting the distributed notification.
                    try? await Task.sleep(for: Self.accessibilityPollInterval)
                    guard let self, !Task.isCancelled else { return }
                    self.checkAccessibilityTrust()
                }
            }
        case .stopped, .failed:
            accessibilityPoll?.cancel()
            accessibilityPoll = nil
        }
    }

    private func handleAccessibilityTrustChange() {
        guard !isQuitting else { return }
        if !SetupProbe.accessibilityTrusted {
            checkAccessibilityTrust()
            // System Accessibility notifications only fire on Settings changes, so probe even on first-run setup
            // in case an upgraded or stale TCC entry still reports false in-process.
            if setupPoll != nil, !engineState.isRunning, !stoppedByUser, !isLicenseBlockingStart {
                probeAccessibilityRegrantOutOfProcess(trigger: .notification)
            }
            return
        }
        trustTracker.recordInProcessTrusted()
        if !engineState.isRunning, defaults.bool(forKey: Self.recoveryPendingKey) {
            refreshSetup()
            let hasCompetingManager = setupChecks.contains { $0.id == .competingManagers && $0.isBlocking }
            if !hasCompetingManager {
                Self.recoverWindows(clearing: defaults)
            }
        }
        guard setupPoll != nil, !engineState.isRunning || supervisor.isStopping, !stoppedByUser, !isLicenseBlockingStart
        else { return }
        refreshSetup()
        startBlockers = setupChecks.filter(\.isBlocking)
        if startBlockers.isEmpty {
            setupPoll?.cancel()
            setupPoll = nil
            start()
        }
    }

    private func checkAccessibilityTrust() {
        guard !isQuitting else { return }
        guard !SetupProbe.accessibilityTrusted else { return }
        guard !isLicenseBlockingStart else {
            if !license.reconcileGate() { enforceLicenseBlock() }
            return
        }
        switch engineState {
        case .running, .restarting:
            if stoppedByUser {
                supervisor.stop(timeout: EngineSupervisor.revocationStopTimeout)
            } else {
                enforceAccessibilityRevoked()
            }
        case .stopped, .failed:
            refreshSetup()
        }
    }

    private func enforceAccessibilityRevoked() {
        guard !isQuitting, !stoppedByUser else { return }
        guard !isLicenseBlockingStart else {
            if !license.reconcileGate() { enforceLicenseBlock() }
            return
        }
        refreshSetup()
        let blockers = setupChecks.filter(\.isBlocking)
        guard !blockers.isEmpty else {
            // Trust returned between shouldStart() and refreshSetup(); schedule a non-reentrant resume if stopped.
            if case .stopped = engineState {
                scheduleTrustResume()
            }
            return
        }
        trustResumeTask?.cancel()
        trustResumeTask = nil
        startBlockers = blockers
        let timeout =
            blockers.contains { $0.id == .accessibility }
            ? EngineSupervisor.revocationStopTimeout : EngineSupervisor.stopTimeout
        supervisor.stop(timeout: timeout)
        pollSetupUntilReady()
    }

    private func scheduleTrustResume() {
        guard trustResumeTask == nil else { return }
        trustResumeTask = Task { [weak self] in
            // Delay: debounce relaunch briefly after mid-session Accessibility re-grant settles.
            try? await Task.sleep(for: .milliseconds(200))
            guard let self else { return }
            self.trustResumeTask = nil
            guard !Task.isCancelled, !self.isQuitting, !self.stoppedByUser, !self.isLicenseBlockingStart
            else { return }
            if !self.engineState.isRunning || self.supervisor.isStopping {
                self.start()
            }
        }
    }

    private func pollSetupUntilReady() {
        guard setupPoll == nil else { return }
        setupPoll = Task { [weak self] in
            while !Task.isCancelled {
                // Poll: recheck setup blockers while waiting for automatic start.
                try? await Task.sleep(for: Self.setupPollInterval)
                guard let self, !Task.isCancelled, !self.stoppedByUser, !self.isQuitting else { return }
                if self.isLicenseBlockingStart {
                    if !self.license.reconcileGate() { self.cancelSetupPoll() }
                    return
                }
                guard !self.engineState.isRunning || self.supervisor.isStopping else { continue }
                self.refreshSetup()
                self.startBlockers = self.setupChecks.filter(\.isBlocking)
                if self.startBlockers.isEmpty {
                    self.setupPoll = nil
                    self.start()
                    return
                }
                if self.trustTracker.hadAccessibilityTrust, !SetupProbe.accessibilityTrusted,
                    self.startBlockers.contains(where: { $0.id == .accessibility })
                {
                    self.probeAccessibilityRegrantOutOfProcess(trigger: .poll)
                }
            }
        }
    }

    private func probeAccessibilityRegrantOutOfProcess(trigger: AccessibilityRelaunchPolicy.ProbeTrigger) {
        let now = Date().timeIntervalSince1970
        let lastRelaunch = defaults.object(forKey: Self.lastTrustRelaunchKey) as? TimeInterval
        guard
            trustTracker.beginProbeIfAllowed(
                trigger: trigger,
                probeInFlight: trustRegrantProbeTask != nil,
                inProcessTrusted: SetupProbe.accessibilityTrusted,
                isRunning: engineState.isRunning,
                isWaitingForSetup: setupPoll != nil,
                isQuitting: isQuitting,
                stoppedByUser: stoppedByUser,
                isLicenseBlockingStart: isLicenseBlockingStart,
                lastRelaunchAt: lastRelaunch,
                now: now)
        else { return }
        trustRegrantProbeTask = Task { [weak self] in
            let outOfProcessTrusted = await SetupProbe.probeAccessibilityTrustOutOfProcess()
            guard let self else { return }
            self.trustRegrantProbeTask = nil
            guard !Task.isCancelled else { return }
            if SetupProbe.accessibilityTrusted {
                self.trustTracker.recordInProcessTrusted()
                self.handleAccessibilityTrustChange()
                return
            }
            guard outOfProcessTrusted == true else {
                self.trustTracker.recordNegativeProbe(at: Date().timeIntervalSince1970)
                return
            }
            let relaunchNow = Date().timeIntervalSince1970
            let relaunchLast = self.defaults.object(forKey: Self.lastTrustRelaunchKey) as? TimeInterval
            guard
                self.trustTracker.beginRelaunchIfAllowed(
                    inProcessTrusted: SetupProbe.accessibilityTrusted,
                    outOfProcessTrusted: true,
                    isRunning: self.engineState.isRunning,
                    isWaitingForSetup: self.setupPoll != nil,
                    isQuitting: self.isQuitting,
                    stoppedByUser: self.stoppedByUser,
                    isLicenseBlockingStart: self.isLicenseBlockingStart,
                    lastRelaunchAt: relaunchLast,
                    now: relaunchNow)
            else { return }
            self.defaults.set(relaunchNow, forKey: Self.lastTrustRelaunchKey)
            if SetupProbe.relaunchCurrentApp() {
                NSApp.terminate(nil)
            } else {
                self.trustTracker.recordRelaunchFailed()
            }
        }
    }

    private func cancelSetupPoll() {
        trustResumeTask?.cancel()
        trustResumeTask = nil
        trustRegrantProbeTask?.cancel()
        trustRegrantProbeTask = nil
        trustTracker.resetProbeHistory()
        setupPoll?.cancel()
        setupPoll = nil
        startBlockers = []
    }

    private func syncMenuIcon() {
        if let target = EngineLifecycleDecision.menuIconTarget(
            engineState: engineState,
            isLicenseBlockingStart: isLicenseBlockingStart,
            hasStartBlockers: !startBlockers.isEmpty)
        {
            menuIconAnimator.transition(to: target, reduceMotion: reduceMotion)
        }
    }

    /// Whether this copy of Miri runs from an Applications folder, where macOS can register it as a login item.
    static var isInApplicationsFolder: Bool {
        let applications = FileManager.default.urls(for: .applicationDirectory, in: .allDomainsMask)
        return applications.contains { Bundle.main.bundleURL.path.hasPrefix($0.path + "/") }
    }

    private static func loginItemStatus(_ status: SMAppService.Status) -> LoginItemServiceStatus {
        switch status {
        case .notRegistered: .notRegistered
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        case .notFound: .notFound
        @unknown default: .notFound
        }
    }

    /// Registers the login item only from an Applications folder, so a build in a work folder never adds one.
    private func syncLoginItem() {
        let inApplications = Self.isInApplicationsFolder
        let service = SMAppService.mainApp
        let action = LoginItemPolicy.action(
            enabled: settings.launchAtLogin,
            inApplicationsFolder: inApplications,
            status: Self.loginItemStatus(service.status))
        var failure: String?
        do {
            switch action {
            case .none:
                break
            case .register:
                try service.register()
            case .unregister:
                try service.unregister()
            }
        } catch {
            let statusAfter = Self.loginItemStatus(service.status)
            if !(settings.launchAtLogin && statusAfter == .requiresApproval) {
                failure = error.localizedDescription
            }
        }
        loginItemNotice = LoginItemPolicy.notice(
            enabled: settings.launchAtLogin,
            inApplicationsFolder: inApplications,
            status: Self.loginItemStatus(service.status),
            failure: failure)
    }
}

struct GestureTestBlocked: Error {
    let message: String
}

/// Calls `onChange` after the file is written, replaced, or deleted. It reopens the file after atomic replacement.
final class ConfigurationWatcher {
    private let url: URL
    private let onChange: () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var pendingReload: Task<Void, Never>?
    private var pendingReplace = false

    init(url: URL, onChange: @escaping () -> Void) {
        self.url = url
        self.onChange = onChange
        watch()
    }

    deinit {
        pendingReload?.cancel()
        source?.cancel()
    }

    private func watch() {
        source?.cancel()
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else {
            pendingReload?.cancel()
            pendingReload = Task { [weak self] in
                // Poll: wait for a deleted configuration file to reappear before reinstalling the vnode watcher.
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                self?.watch()
            }
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .extend, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            if !source.data.isDisjoint(with: [.delete, .rename]) {
                self.pendingReplace = true
            }
            self.pendingReload?.cancel()
            // Let the writer finish before reading.
            self.pendingReload = Task { [weak self] in
                // Delay: debounce atomic config.toml writes so the writer finishes before Miri reads it.
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self else { return }
                let replaced = self.pendingReplace
                self.pendingReplace = false
                if replaced { self.watch() }
                self.onChange()
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }
}
