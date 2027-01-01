import AppKit
import Carbon.HIToolbox
import MiriCore
import Observation

/// Navigation tabs in Miri Settings.
enum SettingsTab: String, CaseIterable {
    /// The user defaults key that remembers the page, so Settings reopens where it was left.
    fileprivate static let defaultsKey = "settingsTab"

    case setup, general, layout, windowRules, shortcuts, gestures, diagnostics, license

    var title: String {
        switch self {
        case .setup: String(localized: "Setup")
        case .general: String(localized: "General")
        case .layout: String(localized: "Layout")
        case .windowRules: String(localized: "Window Rules")
        case .shortcuts: String(localized: "Shortcuts")
        case .gestures: String(localized: "Gestures")
        case .diagnostics: String(localized: "Diagnostics")
        case .license: String(localized: "License")
        }
    }

    var symbol: String {
        switch self {
        case .setup: "checkmark"
        case .general: "power"
        case .layout: "rectangle.split.3x1.fill"
        case .windowRules: "macwindow.on.rectangle"
        case .shortcuts: "keyboard"
        case .gestures: "hand.draw"
        case .diagnostics: "waveform.path.ecg"
        case .license: "key"
        }
    }
}

@Observable final class AppModel {
    private static let stoppedKey = "managementStopped"
    /// True while an engine is running without having completed recovery, so a force-quit or crash recovers on relaunch.
    private static let recoveryPendingKey = "windowRecoveryPending"
    /// Timestamp of the last automatic relaunch triggered to clear macOS's stale per-PID Accessibility revocation cache.
    private static let lastTrustRelaunchKey = "lastTrustRelaunchAt"
    private static let setupPollInterval: Duration = .seconds(2)
    /// How often Miri verifies Accessibility trust while window management is active or restarting.
    /// `com.apple.accessibility.api` and the engine's own 500 ms revocation exit handle instant transitions.
    private static let accessibilityPollInterval: Duration = .seconds(1)
    static let gestureVerificationKey = "gestureVerification"
    static let initialSetupKey = "initialSetupDone"
    /// How often Miri rereads the macOS gesture settings while a strip swipe is selected.
    static let gesturePollInterval: Duration = .seconds(5)

    enum ShortcutAddOutcome {
        case added
        case rejected(ShortcutRejection)
        case systemConflict(SystemShortcut)
        /// The file could not be saved. `configurationIssue` says why.
        case failed
    }

    enum GestureTestResult {
        /// The user confirmed the strip followed their fingers.
        case confirmed(GestureVerification)
        /// The test failed, was inconclusive, or the user said it did not work.
        case failed
        case cancelled
    }

    @ObservationIgnored let bundle: Bundle
    let paths: EnginePaths
    let engineClient: EngineClient
    let log: RotatingLog
    let menuIconAnimator: MenuIconAnimator
    let updater: AppUpdater
    private(set) var engineState: EngineState = .stopped {
        didSet {
            syncMenuIcon()
            syncEngineEventSubscription()
            miriDock?.sync()
            cheatSheet?.sync()
        }
    }
    /// The Dock icon follows every new value, from launch, a file edit, or Settings, so a login launch follows it too.
    var settings = MiriSettings() {
        didSet {
            showDockIcon(settings.showInDock)
            miriDock?.sync()
            cheatSheet?.sync()
        }
    }
    var settingsPage: SettingsTab {
        didSet { defaults.set(settingsPage.rawValue, forKey: SettingsTab.defaultsKey) }
    }
    /// The desktops of the display with the keyboard, or empty when it has one.
    private(set) var desktops: [VirtualDesktop] = []
    private(set) var screenNames: [String] = NSScreen.screens.map(\.localizedName)
    var configurationIssue: ConfigurationIssue?
    var shortcuts: Shortcuts?
    var windowRules: WindowRules?
    var keptDefaults: [KeptDefault] = []
    var keyLayout: KeyLayout
    var setupChecks: [SetupCheck] = []
    var hasTrackpad = true
    /// Why management is not running when the user did not stop it, such as missing permission.
    private(set) var startBlockers: [SetupCheck] = [] {
        didSet { if startBlockers != oldValue { syncMenuIcon() } }
    }
    var loginItemNotice: LoginItemNotice?
    /// The user's explicit Stop. It persists across launches until the user starts management again.
    private(set) var stoppedByUser: Bool
    /// The confirmed gesture test. It is app state, so editing the configuration file cannot mark a swipe as tested.
    var gestureVerification: GestureVerification?
    var gestureEnvironment: GestureEnvironment
    let engineRevision: String?
    var gestureTestFingers: GestureFingers?
    var screenRecordingTracker = ScreenRecordingAccessTracker()
    /// Whether macOS allowed Screen Recording when Miri last checked its setup.
    var screenRecordingGranted = SetupProbe.screenRecordingGranted
    let license: LicenseManager
    let licensePricing: LicensePricingStore
    let licenseDeepLink = LicenseDeepLinkHandler()
    @ObservationIgnored var onLicenseGateChanged: ((LicenseGateState) -> Void)?

    @ObservationIgnored let store: ConfigurationStore
    @ObservationIgnored let supervisor: EngineSupervisor
    @ObservationIgnored private var watcher: ConfigurationWatcher?
    @ObservationIgnored private var setupPoll: Task<Void, Never>?
    /// The engine found Accessibility missing while macOS still reports trust to this older process.
    /// Holds until a fresh process reports trust, or macOS reports the missing permission here too.
    @ObservationIgnored var engineLacksAccessibility = false
    private var accessibilityTrusted: Bool { SetupProbe.accessibilityTrusted && !engineLacksAccessibility }
    @ObservationIgnored private var trustResumeTask: Task<Void, Never>?
    @ObservationIgnored private var trustRegrantProbeTask: Task<Void, Never>?
    @ObservationIgnored private var trustRegrantProbeGeneration: UInt64 = 0
    @ObservationIgnored private var accessibilityPoll: Task<Void, Never>?
    @ObservationIgnored private var accessibilityPollMode: AccessibilityMonitorMode = .none
    @ObservationIgnored private var workspaceObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var appObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var distributedObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var accessibilityObserver: NSObjectProtocol?
    @ObservationIgnored var gesturePoll: Task<Void, Never>?
    @ObservationIgnored private(set) var isQuitting = false
    @ObservationIgnored var trustTracker = AccessibilityTrustTracker()
    @ObservationIgnored let applicationShortcuts = ApplicationShortcuts()
    @ObservationIgnored private var engineEventSubscription: Task<Void, Never>?
    @ObservationIgnored private var engineEventSubscriptionPID: Int32?
    @ObservationIgnored private var desktopsRefresh: Task<Void, Never>?
    @ObservationIgnored private var miriDock: MiriDockController?
    @ObservationIgnored var cheatSheet: CheatSheetController?
    @ObservationIgnored var isRecordingShortcut = false {
        didSet {
            if isRecordingShortcut != oldValue {
                cheatSheet?.sync()
            }
        }
    }
    @ObservationIgnored lazy var settingsGuide = SettingsGuideController()
    @ObservationIgnored lazy var conflictBanner = ConflictBannerController()
    @ObservationIgnored var openSetup: () -> Void = {}
    @ObservationIgnored var findWindow: () -> Void = {}
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored let enableGlobalHotKeys: Bool

    var isEngineStopping: Bool { supervisor.isStopping }

    init(
        bundle: Bundle = .main,
        startUpdater: Bool = true,
        supportDirectory: URL? = nil,
        defaults: UserDefaults = .standard,
        licenseConfiguration: LicenseConfiguration? = nil,
        enableGlobalHotKeys: Bool = true
    ) {
        self.bundle = bundle
        self.defaults = defaults
        self.enableGlobalHotKeys = enableGlobalHotKeys
        let identifier = bundle.bundleIdentifier ?? AppIdentity.releaseBundleID
        let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Miri"  // Not interface text
        let support =
            supportDirectory
            ?? URL.applicationSupportDirectory.appending(path: name, directoryHint: .isDirectory)
        paths = EnginePaths(
            executable: Self.engineExecutableURL(in: bundle), support: support,
            serviceName: AppIdentity.engineServiceName(for: identifier))
        engineClient = EngineClient(machService: paths.serviceName)
        log = RotatingLog(url: paths.logs.appending(path: "engine.log"))
        updater = AppUpdater(bundle: bundle, startUpdater: startUpdater)
        let layout = KeyLayout.current
        keyLayout = layout
        store = ConfigurationStore(url: paths.configuration, appBundleIdentifier: identifier, layout: layout)
        settingsPage =
            defaults.string(forKey: SettingsTab.defaultsKey).flatMap(SettingsTab.init(rawValue:)) ?? .general
        let stopped = defaults.bool(forKey: Self.stoppedKey)
        stoppedByUser = stopped
        let licenseConfig =
            licenseConfiguration
            ?? LicenseConfiguration.resolve(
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
            appVersion: Self.shortVersion(in: bundle)
        )
        license = licenseManager
        licensePricing = LicensePricingStore(
            configuration: licenseConfig,
            cache: UserDefaultsLicensePricingCache(defaults: defaults)
        )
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
            recoverWindows: { Self.recoverWindows(clearing: defaults) },
            resetBrightness: { Self.resetBrightnessAfterConflict(clearing: defaults) },
            canReturnHiddenWindows: {
                EngineLifecycleDecision.canReturnHiddenWindows(
                    accessibilityTrusted: SetupProbe.accessibilityTrusted,
                    mayHaveHiddenWindows: WindowRestorer.mayHaveHiddenWindows())
            })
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
        supervisor.onPermissionMissing = { [weak self] in
            guard let self, !self.isQuitting, !self.stoppedByUser, !self.isLicenseBlockingStart else { return }
            self.engineLacksAccessibility = true
            // Recovery at this exit trusted the app's cached answer and cleared the flag, but could not move windows.
            self.defaults.set(true, forKey: Self.recoveryPendingKey)
            self.enforceAccessibilityRevoked()
        }
        supervisor.onWindowConflict = { [weak self] in
            guard let self, !self.isQuitting, !self.stoppedByUser, !self.isLicenseBlockingStart else { return }
            self.showConflictBanner(.externalWindowConflict)
        }
        license.onGateChange = { [weak self] state in
            self?.handleLicenseGateChange(state)
        }
        store.gestureFingers = { [weak self] settings in
            MainActor.assumeIsolated { self?.activeGestureFingers(for: settings) }
        }
    }

    static func engineExecutableURL(in bundle: Bundle = .main) -> URL {
        bundle.bundleURL.appending(path: "Contents/Helpers").appending(path: AppIdentity.engineExecutableName)
    }

    static func engineRevisionURL(in bundle: Bundle = .main) -> URL {
        bundle.bundleURL.appending(path: "Contents/Resources/engine-revision.txt")
    }

    private static func bundledEngineRevision(in bundle: Bundle = .main) -> String? {
        (try? String(contentsOf: engineRevisionURL(in: bundle), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func shortVersion(in bundle: Bundle = .main) -> String {
        bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    }

    var shortVersion: String { Self.shortVersion(in: bundle) }

    var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func launch(findWindow: @escaping () -> Void) {
        self.findWindow = findWindow
        miriDock = MiriDockController(model: self)
        cheatSheet = CheatSheetController(model: self)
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
        reloadConfiguration(syncLoginItemIfChanged: false)
        watcher = ConfigurationWatcher(url: paths.configuration) { [weak self] in self?.reloadConfiguration() }
        installObservers()
        syncLoginItem()
        watchGestureSettings()
        if !stoppedByUser { start() } else { refreshSetup() }
        syncAccessibilityMonitor()
        license.startMonitoring()
    }

    private func installObservers() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.reloadConfiguration()
                    self.menuIconAnimator.syncReduceMotion(self.reduceMotion)
                    self.miriDock?.sync()
                    self.cheatSheet?.sync()
                }
            })
        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.registerApplicationShortcuts()
                    self?.cheatSheet?.refreshIfVisible()
                }
            })
        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.recoverWindowsBehindFullScreen() }
            })
        workspaceObservers.append(
            workspaceCenter.addObserver(
                forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
            ) { [weak self] notification in
                let launched = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let bundleId = launched?.bundleIdentifier
                let executableName = launched?.executableURL?.lastPathComponent
                let matchesKnownCompetitor =
                    launched == nil
                    || bundleId.map(SetupChecker.competingBundleIdentifiers.contains) == true
                    || executableName.map(SetupChecker.competingProcessNames.contains) == true
                guard matchesKnownCompetitor else { return }
                MainActor.assumeIsolated { self?.checkCompetingManagers() }
            })
        if license.configuration.enforcementActive {
            workspaceObservers.append(
                workspaceCenter.addObserver(
                    forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { _ = self?.license.checkLease() }
                })
        }

        let appCenter = NotificationCenter.default
        appObservers.append(
            appCenter.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.screenNames = NSScreen.screens.map(\.localizedName)
                    self?.miriDock?.sync()
                    self?.cheatSheet?.refreshIfVisible()
                }
            })
        appObservers.append(
            appCenter.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: NSApp, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refreshLoginItemStatus()
                    self?.refreshSetup()
                }
            })

        let distributedCenter = DistributedNotificationCenter.default()
        distributedObservers.append(
            distributedCenter.addObserver(
                forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil,
                queue: .main
            ) { [weak self] _ in MainActor.assumeIsolated { self?.keyboardLayoutChanged() } })
        accessibilityObserver = distributedCenter.addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.handleAccessibilityTrustChange()
                Task { [weak self] in
                    // Delay: macOS can post the trust notification slightly before AXIsProcessTrusted() updates.
                    try? await Task.sleep(for: .milliseconds(150))
                    self?.handleAccessibilityTrustChange()
                }
            }
        }
    }

    private func removeNonAccessibilityObservers() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers { workspaceCenter.removeObserver(observer) }
        workspaceObservers.removeAll()
        let appCenter = NotificationCenter.default
        for observer in appObservers { appCenter.removeObserver(observer) }
        appObservers.removeAll()
        let distributedCenter = DistributedNotificationCenter.default()
        for observer in distributedObservers { distributedCenter.removeObserver(observer) }
        distributedObservers.removeAll()
    }

    private func removeAccessibilityObserver() {
        guard let accessibilityObserver else { return }
        DistributedNotificationCenter.default().removeObserver(accessibilityObserver)
        self.accessibilityObserver = nil
    }

    var isLicenseBlockingStart: Bool { license.isBlockingStart }

    var effectiveLicenseNotice: LicenseNotice? { licenseDeepLink.notice ?? license.notice }

    private func ensureLicenseAllowsStart() -> Bool {
        guard !isLicenseBlockingStart else {
            if !license.reconcileGate() { enforceLicenseBlock() }
            return false
        }
        return true
    }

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

    private var hasPendingWindowRecovery: Bool {
        defaults.bool(forKey: Self.recoveryPendingKey)
    }

    private func enforceLicenseBlock() {
        cancelSetupPoll(cancelTrustProbe: !hasPendingWindowRecovery)
        switch engineState {
        case .running, .restarting:
            supervisor.stop(
                timeout: EngineLifecycleDecision.stopTimeout(
                    accessibilityTrusted: SetupProbe.accessibilityTrusted))
        case .stopped, .failed: break
        }
        syncAccessibilityMonitor()
        syncMenuIcon()
    }

    /// Runs window recovery and clears the pending flag only when Accessibility trust lets recovery inspect windows.
    private static func recoverWindows(clearing defaults: UserDefaults) {
        let trusted = AccessibilityWindows.isTrusted
        WindowRestorer.recover()
        if trusted { defaults.set(false, forKey: Self.recoveryPendingKey) }
    }

    private func recoverWindowsBehindFullScreen() {
        guard
            WindowRecovery.shouldLookAgain(
                missedWindowsBehindFullScreen: WindowRestorer.missedWindowsBehindFullScreen,
                engineIsRunning: engineState.isRunning, isQuitting: isQuitting,
                hasCompetingManager: SetupProbe.hasCompetingManager)
        else { return }
        Self.recoverWindows(clearing: defaults)
    }

    /// Resets window dimming without moving windows when Miri yields to a competing window manager or clash.
    private static func resetBrightnessAfterConflict(clearing defaults: UserDefaults) {
        WindowRestorer.resetBrightness()
        WindowRestorer.missedWindowsBehindFullScreen = false
        defaults.set(false, forKey: Self.recoveryPendingKey)
    }

    /// Stops engines that an earlier Miri left running when it died. Returns whether any orphaned engine was stopped.
    private func stopOrphanedEngines() -> Bool {
        let orphans = OrphanedEngines.find()
        guard !orphans.isEmpty else { return false }
        log.append(Data("--- Miri stopped engines left running without an app: \(orphans) ---\n".utf8))
        OrphanedEngines.stop(orphans, timeout: EngineSupervisor.stopTimeout)
        return true
    }

    /// The app starts without a Dock icon, from `LSUIElement`, so a hidden icon never shows during a launch.
    private func showDockIcon(_ shown: Bool) {
        guard let app = NSApp else { return }
        let policy: NSApplication.ActivationPolicy = shown ? .regular : .accessory
        guard app.activationPolicy() != policy else { return }
        let wasActive = app.isActive
        app.setActivationPolicy(policy)
        // Hiding the icon from Settings must keep Settings in front. A file edit made in another app must not take focus.
        // The policy change can hand the front to another app, and the plain activate() did not take it back after an
        // Accessibility press, as VoiceOver sends.
        if wasActive { app.activate(ignoringOtherApps: true) }
    }

    private static func stopTimeout(for blockers: [SetupCheck]) -> Duration {
        EngineLifecycleDecision.stopTimeout(
            accessibilityTrusted: !blockers.contains { $0.id == .accessibility })
    }

    /// Starts management, or waits and rechecks while a setup problem blocks it.
    func start() {
        guard !isQuitting else { return }
        conflictBanner.close()
        trustResumeTask?.cancel()
        trustResumeTask = nil
        cancelTrustRegrantProbe()
        stoppedByUser = false
        defaults.set(false, forKey: Self.stoppedKey)
        guard ensureLicenseAllowsStart() else { return }
        if engineState.isRunning && !supervisor.isStopping { return }
        refreshSetup()
        startBlockers = setupChecks.filter(\.isBlocking)
        guard startBlockers.isEmpty else {
            supervisor.stop(timeout: Self.stopTimeout(for: startBlockers))
            pollSetupUntilReady()
            return
        }
        if !supervisor.isStopping, hasPendingWindowRecovery {
            Self.recoverWindows(clearing: defaults)
        }
        setupPoll?.cancel()
        setupPoll = nil
        reloadConfiguration()
        restartEngine()
    }

    func stop() {
        conflictBanner.close()
        stoppedByUser = true
        defaults.set(true, forKey: Self.stoppedKey)
        cancelSetupPoll(cancelTrustProbe: !hasPendingWindowRecovery)
        supervisor.stop(
            timeout: EngineLifecycleDecision.stopTimeout(accessibilityTrusted: SetupProbe.accessibilityTrusted))
        syncAccessibilityMonitor()
    }

    func stopFromShortcut() {
        guard !stoppedByUser else { return }
        stop()
    }

    func toggleCheatSheet() {
        guard engineState.isRunning else { return }
        cheatSheet?.toggle()
    }

    private func syncEngineEventSubscription() {
        guard case .running(let pid) = engineState, !isQuitting else {
            stopEngineEventSubscription()
            return
        }
        if engineEventSubscription != nil && engineEventSubscriptionPID == pid {
            return
        }
        stopEngineEventSubscription()
        engineEventSubscriptionPID = pid
        let client = engineClient
        let onDisconnect: @Sendable () -> Void = { [weak self] in
            guard let model = self else { return }
            Task { @MainActor in
                model.cheatSheet?.handleEventStreamDisconnected()
            }
        }
        engineEventSubscription = Task { [weak self] in
            for await event in client.subscribeEvents(onDisconnect: onDisconnect) {
                guard !Task.isCancelled, let self else { break }
                self.handleEngineEvent(event)
            }
        }
        refreshDesktops()
    }

    private func stopEngineEventSubscription() {
        engineEventSubscription?.cancel()
        engineEventSubscription = nil
        engineEventSubscriptionPID = nil
        desktopsRefresh?.cancel()
        desktops = []
    }

    /// Asks the engine for the desktops once a run of events ends, so a moving strip costs one question.
    private func refreshDesktops() {
        desktopsRefresh?.cancel()
        let client = engineClient
        desktopsRefresh = Task { [weak self] in
            do {
                // Delay: waits for the events to end, and each new event starts the wait again.
                try await Task.sleep(for: .milliseconds(30))
                let desktops = try await client.queryState().desktopsToShow
                guard !Task.isCancelled, let self, self.desktops != desktops else { return }
                self.desktops = desktops
            } catch {
                // The next event asks again.
            }
        }
    }

    private func handleEngineEvent(_ event: MiriDockEngineEvent) {
        switch event {
        case .cheatSheetHold(let visible, let shift, let command):
            cheatSheet?.handleHoldEvent(visible: visible, shift: shift, command: command)
        case .desktopsChanged:
            refreshDesktops()
            miriDock?.handleEngineEvent(event)
        case .windowFocused, .onScreenChanged, .layoutChanged:
            miriDock?.handleEngineEvent(event)
        }
    }

    func restart() {
        guard !isQuitting else { return }
        conflictBanner.close()
        guard engineState.isRunning else {
            start()
            return
        }
        stoppedByUser = false
        defaults.set(false, forKey: Self.stoppedKey)
        guard ensureLicenseAllowsStart() else { return }
        refreshSetup()
        let blockers = setupChecks.filter(\.isBlocking)
        guard blockers.isEmpty else {
            startBlockers = blockers
            trustResumeTask?.cancel()
            trustResumeTask = nil
            cancelTrustRegrantProbe()
            supervisor.stop(timeout: Self.stopTimeout(for: blockers))
            pollSetupUntilReady()
            return
        }
        cancelSetupPoll()
        restartEngine()
    }

    private func restartEngine() {
        supervisor.restartManually()
        // An engine that still ends for another window manager starts no new one. Setup polling does, once it can.
        if supervisor.isYielding { pollSetupUntilReady() }
        syncAccessibilityMonitor()
    }

    /// Stops the engine and recovers windows before the app exits. It does not change the saved stopped state.
    func prepareToQuit(completion: @escaping () -> Void) {
        isQuitting = true
        watcher = nil
        removeNonAccessibilityObservers()
        settingsGuide.close()
        conflictBanner.close()
        stopEngineEventSubscription()
        cheatSheet?.teardown()
        miriDock?.teardown()
        license.stopMonitoring()
        licensePricing.cancel()
        gesturePoll?.cancel()
        gesturePoll = nil
        cancelSetupPoll()
        let timeout = EngineLifecycleDecision.stopTimeout(accessibilityTrusted: SetupProbe.accessibilityTrusted)
        supervisor.stop(timeout: timeout) { [weak self] in
            self?.removeAccessibilityObserver()
            self?.syncAccessibilityMonitor()
            completion()
        }
        syncAccessibilityMonitor()
        if !supervisor.isStopping {
            removeAccessibilityObserver()
        }
    }

    private func attemptPendingWindowRecoveryIfPossible() {
        guard !isQuitting, !engineState.isRunning, hasPendingWindowRecovery, accessibilityTrusted else { return }
        trustTracker.recordInProcessTrusted()
        refreshSetup()
        let hasCompetingManager = setupChecks.contains { $0.id == .competingManagers && $0.isBlocking }
        if !hasCompetingManager {
            Self.recoverWindows(clearing: defaults)
        }
    }

    private func syncAccessibilityMonitor() {
        attemptPendingWindowRecoveryIfPossible()
        let desired = EngineLifecycleDecision.accessibilityMonitorMode(
            engineState: engineState,
            isStopping: supervisor.isStopping,
            isQuitting: isQuitting,
            isWaitingForSetup: setupPoll != nil,
            hasPendingRecovery: hasPendingWindowRecovery)
        guard desired != accessibilityPollMode || (desired != .none && accessibilityPoll == nil) else { return }
        accessibilityPoll?.cancel()
        accessibilityPoll = nil
        accessibilityPollMode = desired
        switch desired {
        case .none:
            return
        case .activeEngine:
            accessibilityPoll = Task { [weak self] in
                var tick = 0
                while !Task.isCancelled {
                    // Poll: fallback Accessibility check and periodic off-main-actor CLI competing-WM check (yabai, paneru).
                    try? await Task.sleep(for: Self.accessibilityPollInterval)
                    guard let self, !Task.isCancelled else { return }
                    self.checkAccessibilityTrust()
                    tick += 1
                    if tick.isMultiple(of: 4) {
                        await self.checkCompetingCLIProcesses()
                    }
                }
            }
        case .pendingRecovery:
            accessibilityPoll = Task { [weak self] in
                while !Task.isCancelled {
                    // Poll: fallback check for Accessibility re-grant or competing-manager exit while stranded windows await recovery.
                    try? await Task.sleep(for: Self.setupPollInterval)
                    guard let self, !Task.isCancelled else { return }
                    if self.accessibilityTrusted {
                        self.handleAccessibilityTrustChange()
                        if !self.hasPendingWindowRecovery || self.accessibilityPollMode != .pendingRecovery {
                            return
                        }
                        continue
                    }
                    guard !self.isQuitting, !self.engineState.isRunning, self.setupPoll == nil,
                        self.hasPendingWindowRecovery
                    else {
                        self.syncAccessibilityMonitor()
                        return
                    }
                    self.probeAccessibilityRegrantOutOfProcess(trigger: .poll)
                }
            }
        }
    }

    private func handleAccessibilityTrustChange() {
        if isQuitting {
            checkAccessibilityTrust()
            return
        }
        if !accessibilityTrusted {
            checkAccessibilityTrust()
            syncAccessibilityMonitor()
            // System Accessibility notifications only fire on Settings changes, so probe on first-run setup
            // or while stranded windows await recovery in case macOS 27's live-PID TCC cache still reports false.
            probeAccessibilityRegrantOutOfProcess(trigger: .notification)
            return
        }
        trustTracker.recordInProcessTrusted()
        attemptPendingWindowRecoveryIfPossible()
        syncAccessibilityMonitor()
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
        switch EngineLifecycleDecision.revocationAction(
            accessibilityTrusted: SetupProbe.accessibilityTrusted,
            isQuitting: isQuitting,
            isStopping: supervisor.isStopping,
            engineState: engineState,
            stoppedByUser: stoppedByUser,
            isLicenseBlockingStart: isLicenseBlockingStart)
        {
        case .none:
            break
        case .tightenStop:
            supervisor.stop(timeout: EngineSupervisor.revocationStopTimeout)
        case .enforceLicenseBlock:
            _ = ensureLicenseAllowsStart()
        case .enforceRevoked:
            enforceAccessibilityRevoked()
        case .refreshSetup:
            refreshSetup()
        }
    }

    private func checkCompetingManagers() {
        guard
            EngineLifecycleDecision.shouldStopForCompetingManager(
                hasCompetingManager: true,
                isQuitting: isQuitting,
                stoppedByUser: stoppedByUser,
                isLicenseBlockingStart: isLicenseBlockingStart,
                engineState: engineState)
        else { return }
        let names = SetupProbe.runningCompetingManagers
        guard !names.isEmpty else { return }
        enforceCompetingManager(names: names)
    }

    private func checkCompetingCLIProcesses() async {
        guard
            EngineLifecycleDecision.shouldStopForCompetingManager(
                hasCompetingManager: true,
                isQuitting: isQuitting,
                stoppedByUser: stoppedByUser,
                isLicenseBlockingStart: isLicenseBlockingStart,
                engineState: engineState)
        else { return }
        let names = await SetupProbe.detectCompetingCLIProcesses()
        guard !Task.isCancelled, !names.isEmpty else { return }
        guard
            EngineLifecycleDecision.shouldStopForCompetingManager(
                hasCompetingManager: true,
                isQuitting: isQuitting,
                stoppedByUser: stoppedByUser,
                isLicenseBlockingStart: isLicenseBlockingStart,
                engineState: engineState)
        else { return }
        enforceCompetingManager(names: names)
    }

    private func enforceCompetingManager(names: [String]) {
        guard !isQuitting, !stoppedByUser else { return }
        guard ensureLicenseAllowsStart() else { return }
        refreshSetup()
        let blockers = setupChecks.filter(\.isBlocking)
        guard !blockers.isEmpty else { return }
        trustResumeTask?.cancel()
        trustResumeTask = nil
        startBlockers = blockers
        let wasYielding = supervisor.isYielding
        supervisor.stop(timeout: Self.stopTimeout(for: blockers), recoverWindows: false)
        pollSetupUntilReady()
        // The notice is already up when the same window manager is found again while the engine ends.
        guard !wasYielding else { return }
        let formattedNames = ListFormatter.localizedString(byJoining: names)
        showConflictBanner(.competingManager(names: formattedNames))
    }

    private func showConflictBanner(_ notice: ConflictBannerNotice) {
        conflictBanner.show(notice, reduceMotion: reduceMotion) { [weak self] in
            guard let self else { return }
            switch notice {
            case .competingManager:
                self.openSetup()
            case .externalWindowConflict:
                self.restart()
            }
        }
    }

    func enforceAccessibilityRevoked() {
        guard !isQuitting, !stoppedByUser else { return }
        guard ensureLicenseAllowsStart() else { return }
        refreshSetup()
        let blockers = setupChecks.filter(\.isBlocking)
        guard !blockers.isEmpty else {
            // Trust returned between shouldStart() and refreshSetup(); schedule a non-reentrant resume if stopped.
            if case .stopped = engineState {
                scheduleTrustResume()
            }
            return
        }
        let wasPolling = setupPoll != nil
        let competing = blockers.contains { $0.id == .competingManagers }
        trustResumeTask?.cancel()
        trustResumeTask = nil
        startBlockers = blockers
        supervisor.stop(timeout: Self.stopTimeout(for: blockers), recoverWindows: !competing)
        pollSetupUntilReady()
        if competing, !wasPolling {
            let names = SetupProbe.runningCompetingManagers
            if !names.isEmpty {
                showConflictBanner(.competingManager(names: ListFormatter.localizedString(byJoining: names)))
            }
        }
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
                    if !self.license.reconcileGate() {
                        self.cancelSetupPoll(cancelTrustProbe: !self.hasPendingWindowRecovery)
                        self.syncAccessibilityMonitor()
                    }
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
                self.attemptPendingWindowRecoveryIfPossible()
                if self.trustTracker.hadAccessibilityTrust || self.hasPendingWindowRecovery,
                    !self.accessibilityTrusted,
                    self.startBlockers.contains(where: { $0.id == .accessibility })
                {
                    self.probeAccessibilityRegrantOutOfProcess(trigger: .poll)
                }
            }
        }
        syncAccessibilityMonitor()
    }

    private func probeAccessibilityRegrantOutOfProcess(trigger: AccessibilityTrustTracker.ProbeTrigger) {
        let now = Date().timeIntervalSince1970
        let lastRelaunch = defaults.object(forKey: Self.lastTrustRelaunchKey) as? TimeInterval
        guard
            trustTracker.beginProbeIfAllowed(
                trigger: trigger,
                probeInFlight: trustRegrantProbeTask != nil,
                inProcessTrusted: accessibilityTrusted,
                isRunning: engineState.isRunning,
                isWaitingForSetup: setupPoll != nil,
                isQuitting: isQuitting,
                stoppedByUser: stoppedByUser,
                isLicenseBlockingStart: isLicenseBlockingStart,
                hasPendingRecovery: hasPendingWindowRecovery,
                lastRelaunchAt: lastRelaunch,
                now: now)
        else { return }
        trustRegrantProbeGeneration &+= 1
        let generation = trustRegrantProbeGeneration
        trustRegrantProbeTask = Task { [weak self] in
            let outOfProcessTrusted = await SetupProbe.probeAccessibilityTrustOutOfProcess()
            guard let self else { return }
            guard !Task.isCancelled, self.trustRegrantProbeGeneration == generation else { return }
            self.trustRegrantProbeTask = nil
            if outOfProcessTrusted == true { self.engineLacksAccessibility = false }
            if self.accessibilityTrusted {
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
                    hasPendingRecovery: self.hasPendingWindowRecovery,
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

    private func cancelTrustRegrantProbe() {
        trustRegrantProbeGeneration &+= 1
        trustRegrantProbeTask?.cancel()
        trustRegrantProbeTask = nil
    }

    private func cancelSetupPoll(cancelTrustProbe: Bool = true) {
        trustResumeTask?.cancel()
        trustResumeTask = nil
        if cancelTrustProbe {
            cancelTrustRegrantProbe()
            trustTracker.resetProbeHistory()
        }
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
}

struct GestureTestBlocked: Error {
    let message: String
}
