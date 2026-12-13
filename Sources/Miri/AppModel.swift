import AppKit
import Carbon.HIToolbox
import MiriCore
import Observation
import ServiceManagement

@Observable final class AppModel {
    enum ScreenRecordingFeature: Hashable, CaseIterable {
        case sharedEdgeSlices
        case slideWindowPictures

        var keyPath: WritableKeyPath<MiriSettings, Bool> {
            switch self {
            case .sharedEdgeSlices: \.sharedEdgeSlices
            case .slideWindowPictures: \.slideWindowPictures
            }
        }
    }

    static let stoppedKey = "managementStopped"
    /// True while an engine is running without having completed recovery, so a force-quit or crash recovers on relaunch.
    static let recoveryPendingKey = "windowRecoveryPending"
    static let setupPollInterval: Duration = .seconds(2)
    static let gestureVerificationKey = "gestureVerification"
    static let initialSetupKey = "initialSetupDone"
    static let revokedLicenseInstanceKey = "revokedLicenseInstanceID"
    /// How often Miri rereads the macOS gesture settings while a strip swipe is selected.
    static let gesturePollInterval: Duration = .seconds(5)

    let paths: EnginePaths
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
    private var refusedScreenRecordingFeatures: Set<ScreenRecordingFeature> = []
    private(set) var storedLicense: StoredLicense?
    private(set) var licenseBusy = false
    private(set) var licenseCleanupPending = false
    private(set) var revokedLicenseInstanceID: String?
    private(set) var licenseNotice: (kind: NoticeKind, title: String, detail: String)?
    let kelviqEnvironment: KelviqEnvironment
    let kelviqClientAPIKey: String?
    let kelviqProductID: String?
    let licenseEnforcementActive: Bool
    @ObservationIgnored private let licenseStorage: any LicenseStorage
    @ObservationIgnored private let hardwareUUID: String
    @ObservationIgnored private var pendingUnsavedLicenses: [String: StoredLicense] = [:]
    @ObservationIgnored private var licenseLeaseTimer: Timer?
    @ObservationIgnored private var licenseOperationGeneration = 0
    @ObservationIgnored private var wasLicenseBlockingStart = false
    @ObservationIgnored var onLicenseStateChanged: (() -> Void)?

    @ObservationIgnored private let store: ConfigurationStore
    @ObservationIgnored private var supervisor: EngineSupervisor!
    @ObservationIgnored private var watcher: ConfigurationWatcher?
    @ObservationIgnored private var setupPoll: Task<Void, Never>?
    @ObservationIgnored private var gesturePoll: Task<Void, Never>?
    @ObservationIgnored private let applicationShortcuts = ApplicationShortcuts()
    @ObservationIgnored private var miriDock: MiriDockController?
    @ObservationIgnored private lazy var settingsGuide = SettingsGuideController()
    @ObservationIgnored private var findWindow: () -> Void = {}
    @ObservationIgnored private let defaults = UserDefaults.standard

    init(bundle: Bundle = .main) {
        let identifier = bundle.bundleIdentifier ?? "io.github.samanyudas.miri"
        let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Miri"  // Not interface text
        let support = URL.applicationSupportDirectory.appending(path: name, directoryHint: .isDirectory)
        paths = EnginePaths(
            executable: Self.engineExecutableURL(in: bundle), support: support,
            serviceName: identifier + ".engine")
        log = RotatingLog(url: paths.logs.appending(path: "engine.log"))
        let isSelftest = CommandLine.arguments.dropFirst().first?.hasPrefix("--") == true
        updater = AppUpdater(bundle: bundle, startUpdater: !isSelftest)
        let layout = KeyLayout.current
        keyLayout = layout
        store = ConfigurationStore(url: paths.configuration, appBundleIdentifier: identifier, layout: layout)
        settingsPage =
            defaults.string(forKey: SettingsView.pageKey).flatMap(SettingsView.Page.init(rawValue:)) ?? .general
        let stopped = defaults.bool(forKey: Self.stoppedKey)
        stoppedByUser = stopped
        menuIconAnimator = MenuIconAnimator(
            initialState: stopped ? .stopped : .managing,
            reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let env = ProcessInfo.processInfo.environment
        let isDeveloperBuild = identifier == "io.github.samanyudas.miri.dev"
        let plistEnvironment = bundle.object(forInfoDictionaryKey: "KelviqEnvironment") as? String
        if isDeveloperBuild {
            kelviqEnvironment = KelviqEnvironment.fromEnvironment(env, fallback: plistEnvironment)
            kelviqClientAPIKey =
                env["KELVIQ_CLIENT_API_KEY"]
                ?? (bundle.object(forInfoDictionaryKey: "KelviqClientAPIKey") as? String)
            kelviqProductID =
                env["KELVIQ_PRODUCT_ID"]
                ?? (bundle.object(forInfoDictionaryKey: "KelviqProductID") as? String)
        } else {
            kelviqEnvironment = KelviqEnvironment.fromEnvironment(
                [:], fallback: plistEnvironment ?? KelviqEnvironment.production.rawValue)
            kelviqClientAPIKey = bundle.object(forInfoDictionaryKey: "KelviqClientAPIKey") as? String
            kelviqProductID = bundle.object(forInfoDictionaryKey: "KelviqProductID") as? String
        }
        let skipLicense = isDeveloperBuild && env["MIRI_SKIP_LICENSE"] == "1"
        let isDevWithoutKey = isDeveloperBuild && (kelviqClientAPIKey?.isEmpty ?? true)
        licenseEnforcementActive = !skipLicense && !isDevWithoutKey
        hardwareUUID = DeviceIdentity.hardwareUUID()
        licenseStorage = EncryptedFileLicenseStorage(
            fileURL: support.appending(path: "license.dat"),
            hardwareUUID: hardwareUUID,
            salt: identifier
        )
        let loadedLicense = licenseStorage.load()
        let savedRevokedID = defaults.string(forKey: Self.revokedLicenseInstanceKey)
        let resolvedStoredLicense: StoredLicense?
        let cleanupPending: Bool
        if let savedRevokedID, loadedLicense == nil || loadedLicense?.instanceId == savedRevokedID {
            if (try? licenseStorage.save(nil)) != nil {
                resolvedStoredLicense = nil
                revokedLicenseInstanceID = nil
                cleanupPending = false
                defaults.removeObject(forKey: Self.revokedLicenseInstanceKey)
            } else {
                resolvedStoredLicense = loadedLicense
                revokedLicenseInstanceID = savedRevokedID
                cleanupPending = true
            }
        } else {
            resolvedStoredLicense = loadedLicense
            revokedLicenseInstanceID = nil
            cleanupPending = false
            if savedRevokedID != nil {
                defaults.removeObject(forKey: Self.revokedLicenseInstanceKey)
            }
        }
        storedLicense = resolvedStoredLicense
        licenseCleanupPending = cleanupPending
        wasLicenseBlockingStart =
            licenseEnforcementActive
            && (cleanupPending
                || !LicenseAccessState.evaluate(
                    license: resolvedStoredLicense, currentHardwareUUID: hardwareUUID,
                    expectedEnvironment: kelviqEnvironment
                ).isAllowedToRun)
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
            shouldStart: { [weak self] in
                guard let self else { return false }
                return !self.stoppedByUser && !self.isLicenseBlockingStart && self.startBlockers.isEmpty
            })
        supervisor.onChange = { [weak self] state in
            guard let self else { return }
            if state.isRunning {
                self.defaults.set(true, forKey: Self.recoveryPendingKey)
            }
            self.engineState = state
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
        refreshSetup()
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
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil,
            queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.keyboardLayoutChanged() } }
        syncLoginItem()
        watchGestureSettings()
        if !stoppedByUser { start() } else { refreshSetup() }
        startLicenseLeaseMonitor()
        if let current = storedLicense, current.environment == kelviqEnvironment, kelviqClientAPIKey != nil {
            Task { [weak self] in await self?.validateLicense(silentOnNetworkError: true) }
        }
    }

    private func startLicenseLeaseMonitor() {
        guard licenseEnforcementActive else { return }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkLicenseLease() }
        }
        NotificationCenter.default.addObserver(
            forName: .NSSystemClockDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkLicenseLease() }
        }
        scheduleNextLicenseCheck()
    }

    private func scheduleNextLicenseCheck() {
        licenseLeaseTimer?.invalidate()
        licenseLeaseTimer = nil
        guard licenseEnforcementActive,
            let current = storedLicense,
            current.environment == kelviqEnvironment
        else { return }
        let now = Date()
        // Margin past the strict `elapsed > offlineLeaseDuration` check in LicenseAccessState.evaluate.
        let deadline = current.lastValidatedAt.addingTimeInterval(StoredLicense.offlineLeaseDuration + 0.05)
        let nextRefresh = current.lastValidatedAt.addingTimeInterval(12 * 3_600)
        let target: Date
        if now >= deadline {
            target = now.addingTimeInterval(1)
        } else if now >= nextRefresh {
            target = deadline
        } else {
            target = min(deadline, nextRefresh)
        }
        let interval = max(1, target.timeIntervalSince(now))
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkLicenseLease() }
        }
        RunLoop.main.add(timer, forMode: .common)
        licenseLeaseTimer = timer
    }

    private func enforceLicenseBlock() {
        cancelSetupPoll()
        switch engineState {
        case .running, .restarting: supervisor.stop()
        case .stopped, .failed: break
        }
        if !wasLicenseBlockingStart {
            wasLicenseBlockingStart = true
            licenseLeaseTimer?.invalidate()
            licenseLeaseTimer = nil
            onLicenseStateChanged?()
        }
    }

    private func checkLicenseLease() {
        guard licenseEnforcementActive else { return }
        let blockingNow = isLicenseBlockingStart
        if blockingNow {
            enforceLicenseBlock()
            return
        }
        let unblockedNow = wasLicenseBlockingStart
        wasLicenseBlockingStart = false
        if unblockedNow {
            if !stoppedByUser && !engineState.isRunning { start() }
            onLicenseStateChanged?()
        }
        if let current = storedLicense,
            current.environment == kelviqEnvironment,
            kelviqClientAPIKey != nil,
            !licenseBusy,
            Date().timeIntervalSince(current.lastValidatedAt) >= 12 * 3_600
        {
            Task { [weak self] in await self?.validateLicense(silentOnNetworkError: true) }
        }
        scheduleNextLicenseCheck()
    }

    var licenseAccessState: LicenseAccessState {
        LicenseAccessState.evaluate(
            license: storedLicense,
            currentHardwareUUID: hardwareUUID,
            expectedEnvironment: kelviqEnvironment
        )
    }

    var isLicenseBlockingStart: Bool {
        let isRevoked = storedLicense != nil && storedLicense?.instanceId == revokedLicenseInstanceID
        return licenseEnforcementActive && (licenseCleanupPending || isRevoked || !licenseAccessState.isAllowedToRun)
    }

    func checkoutURL(for plan: MiriLicensePlan) -> URL? {
        KelviqCheckoutLinks.checkoutURL(for: plan, environment: kelviqEnvironment, productID: kelviqProductID)
    }

    private func makeKelviqClient() throws -> KelviqLicenseClient {
        guard let apiKey = kelviqClientAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines), !apiKey.isEmpty else {
            throw KelviqLicenseError.missingAPIKey
        }
        return KelviqLicenseClient(environment: kelviqEnvironment, clientAPIKey: apiKey)
    }

    func activateLicense(key: String) async {
        guard !licenseBusy else { return }
        licenseOperationGeneration += 1
        licenseBusy = true
        licenseNotice = nil
        defer { licenseBusy = false }
        let normalizedKey = MiriLicenseKey.normalized(key).uppercased()
        let pendingKey = "\(kelviqEnvironment.rawValue)|\(normalizedKey)"  // Not interface text
        do {
            let saved: StoredLicense
            if let pending = pendingUnsavedLicenses[pendingKey] {
                saved = pending
            } else {
                let client = try makeKelviqClient()
                let instanceName = Host.current().localizedName ?? "Mac"  // Not interface text
                let response = try await client.activate(
                    licenseKey: key,
                    instanceName: instanceName,
                    metadata: [
                        "app": "Miri",  // Not interface text
                        "version": Self.shortVersion,
                        "os": ProcessInfo.processInfo.operatingSystemVersionString,
                    ]
                )
                saved = StoredLicense(
                    licenseKey: response.license.licenseKey,
                    instanceId: response.instanceId,
                    hardwareUUID: hardwareUUID,
                    planIdentifier: response.license.plan?.identifier,
                    planName: response.license.plan?.name,
                    customerEmail: response.license.customer?.email,
                    activationUsage: response.license.activationUsage,
                    activationLimit: response.license.activationLimit,
                    activatedAt: response.activatedAt,
                    expiresOn: response.expiresOn,
                    lastValidatedAt: Date(),
                    environment: kelviqEnvironment
                )
                pendingUnsavedLicenses[pendingKey] = saved
            }
            let wasBlocked = isLicenseBlockingStart
            try saveStoredLicense(saved)
            pendingUnsavedLicenses.removeValue(forKey: pendingKey)
            revokedLicenseInstanceID = nil
            defaults.removeObject(forKey: Self.revokedLicenseInstanceKey)
            licenseCleanupPending = false
            licenseNotice = nil
            wasLicenseBlockingStart = isLicenseBlockingStart
            scheduleNextLicenseCheck()
            if wasBlocked && !stoppedByUser && !engineState.isRunning { start() }
            if wasBlocked != isLicenseBlockingStart { onLicenseStateChanged?() }
        } catch let error as KelviqLicenseError {
            licenseNotice = Self.activationErrorNotice(for: error)
        } catch {
            licenseNotice = (.error, String(localized: "Couldn't activate license"), error.localizedDescription)
        }
    }

    private static func activationErrorNotice(for error: KelviqLicenseError) -> (NoticeKind, String, String) {
        switch error {
        case .rejected(let statusCode, let message):
            if message.localizedCaseInsensitiveContains("limit") {
                return (
                    .error,
                    String(localized: "Activation limit reached"),
                    String(localized: "Deactivate Miri on another Mac, then try again.")
                )
            }
            if statusCode == 404 || message.localizedCaseInsensitiveContains("not found") {  // Not interface text
                return (
                    .error,
                    String(localized: "License key not found"),
                    String(localized: "Check the key and try again.")
                )
            }
            return (.error, String(localized: "Couldn't activate license"), message)
        case .network:
            return (
                .error,
                String(localized: "Couldn't reach license server"),
                String(localized: "Check your internet connection and try again.")
            )
        default:
            return (.error, String(localized: "Couldn't activate license"), error.localizedDescription)
        }
    }

    func validateLicense(silentOnNetworkError: Bool = false) async {
        guard !licenseBusy, let current = storedLicense, current.environment == kelviqEnvironment else { return }
        let generation = licenseOperationGeneration
        licenseBusy = true
        if !silentOnNetworkError { licenseNotice = nil }
        defer { licenseBusy = false }
        do {
            let client = try makeKelviqClient()
            let result = try await client.validate(licenseKey: current.licenseKey, instanceId: current.instanceId)
            guard generation == licenseOperationGeneration, storedLicense?.instanceId == current.instanceId else {
                return
            }
            if result.valid {
                let updated = StoredLicense(
                    licenseKey: current.licenseKey,
                    instanceId: current.instanceId,
                    hardwareUUID: hardwareUUID,
                    planIdentifier: result.license?.plan?.identifier ?? current.planIdentifier,
                    planName: result.license?.plan?.name ?? current.planName,
                    customerEmail: result.license?.customer?.email ?? current.customerEmail,
                    activationUsage: result.license?.activationUsage ?? current.activationUsage,
                    activationLimit: result.license?.activationLimit ?? current.activationLimit,
                    activatedAt: current.activatedAt,
                    expiresOn: result.license?.expiresOn ?? current.expiresOn,
                    lastValidatedAt: Date(),
                    environment: kelviqEnvironment
                )
                let wasBlocked = isLicenseBlockingStart
                try saveStoredLicense(updated)
                wasLicenseBlockingStart = isLicenseBlockingStart
                scheduleNextLicenseCheck()
                if wasBlocked && !stoppedByUser && !engineState.isRunning { start() }
                if wasBlocked != isLicenseBlockingStart { onLicenseStateChanged?() }
                if !silentOnNetworkError {
                    licenseNotice = (
                        .success,
                        String(localized: "License verified"),
                        result.detail ?? String(localized: "Your license is active on this Mac.")
                    )
                }
            } else {
                if licenseEnforcementActive {
                    cancelSetupPoll()
                    supervisor.stop()
                }
                markRevokedAndClearLocal(instanceId: current.instanceId)
                wasLicenseBlockingStart = isLicenseBlockingStart
                scheduleNextLicenseCheck()
                licenseNotice = (
                    .warning,
                    String(localized: "License is no longer valid"),
                    result.detail ?? String(localized: "Code: \(result.code)")
                )
                onLicenseStateChanged?()
            }
        } catch let error as KelviqLicenseError {
            if case .network = error, silentOnNetworkError { return }
            licenseNotice = (.warning, String(localized: "Could not verify license"), error.localizedDescription)
        } catch {
            if !silentOnNetworkError {
                licenseNotice = (.warning, String(localized: "Could not verify license"), error.localizedDescription)
            }
        }
    }

    func deactivateLicense() async {
        guard !licenseBusy, let current = storedLicense else { return }
        licenseOperationGeneration += 1
        licenseBusy = true
        licenseNotice = nil
        defer { licenseBusy = false }
        do {
            let client = try makeKelviqClient()
            do {
                _ = try await client.deactivate(licenseKey: current.licenseKey, instanceId: current.instanceId)
            } catch KelviqLicenseError.rejected(let statusCode, _) where statusCode == 404 {
                // Instance already removed on Kelviq; safe to clear local record.
            }
            if licenseEnforcementActive {
                cancelSetupPoll()
                supervisor.stop()
            }
            if let cleanupError = markRevokedAndClearLocal(instanceId: current.instanceId) {
                throw cleanupError
            }
            wasLicenseBlockingStart = isLicenseBlockingStart
            scheduleNextLicenseCheck()
            licenseNotice = (
                .info,
                String(localized: "Mac deactivated"),
                String(localized: "This activation slot is now free to use on another Mac.")
            )
            onLicenseStateChanged?()
        } catch {
            wasLicenseBlockingStart = isLicenseBlockingStart
            scheduleNextLicenseCheck()
            licenseNotice = (.error, String(localized: "Deactivation failed"), error.localizedDescription)
            if isLicenseBlockingStart { onLicenseStateChanged?() }
        }
    }

    func retryLicenseCleanup() {
        do {
            try saveStoredLicense(nil)
            revokedLicenseInstanceID = nil
            defaults.removeObject(forKey: Self.revokedLicenseInstanceKey)
            licenseCleanupPending = false
            licenseNotice = nil
            wasLicenseBlockingStart = isLicenseBlockingStart
            scheduleNextLicenseCheck()
        } catch {
            licenseNotice = (.error, String(localized: "Deactivation failed"), error.localizedDescription)
        }
    }

    @discardableResult
    private func markRevokedAndClearLocal(instanceId: String) -> Error? {
        revokedLicenseInstanceID = instanceId
        defaults.set(instanceId, forKey: Self.revokedLicenseInstanceKey)
        do {
            try saveStoredLicense(nil)
            revokedLicenseInstanceID = nil
            defaults.removeObject(forKey: Self.revokedLicenseInstanceKey)
            licenseCleanupPending = false
            return nil
        } catch {
            licenseCleanupPending = true
            return error
        }
    }

    private func saveStoredLicense(_ license: StoredLicense?) throws {
        try licenseStorage.save(license)
        storedLicense = license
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

    func reloadConfiguration() {
        let previousLaunchAtLogin = settings.launchAtLogin
        store.load(reduceMotion: reduceMotion)
        settings = store.settings
        configurationIssue = store.issue
        shortcuts = store.shortcuts
        windowRules = store.windowRules
        keptDefaults = store.keptDefaults
        registerApplicationShortcuts()
        dropStaleGestureVerification()
        if watcher != nil, settings.launchAtLogin != previousLaunchAtLogin {
            syncLoginItem()
        }
    }

    private func registerApplicationShortcuts() {
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let allowed: ([Chord: Set<String>]) -> (Chord) -> Bool = { exclusions in
            { chord in
                guard let frontmost, let excluded = exclusions[chord] else { return true }
                return !excluded.contains(frontmost)
            }
        }
        let stop = store.stopChordsToRegister.filter(allowed(store.stopChordExclusions)).map {
            chord -> (Chord, () -> Void) in
            (chord, { [weak self] in self?.stopFromShortcut() })
        }
        let find = store.findWindowChordsToRegister.filter(allowed(store.findWindowChordExclusions)).map {
            ($0, findWindow)
        }
        applicationShortcuts.register(stop + find, layout: keyLayout)
    }

    private func keyboardLayoutChanged() {
        let layout = KeyLayout.current
        guard layout != keyLayout else { return }
        keyLayout = layout
        store.layout = layout
        reloadConfiguration()
        // The engine reads the layout only when it starts, so it restarts to bind the same keys as Stop and the recorder.
        if engineState.isRunning && !stoppedByUser && !isLicenseBlockingStart && startBlockers.isEmpty {
            supervisor.restartManually()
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
        let paths = self.paths
        let targetID = window.id
        Task {
            _ = await paths.request(["send-cmd", "window", "float", "id", String(targetID)])
        }
    }

    private func applyWindowRule(_ edit: WindowRuleEdit) {
        do {
            try store.apply(edit)
            configurationIssue = nil
            windowRules = store.windowRules
        } catch {
            reloadConfiguration()
            configurationIssue = configurationIssue ?? error
        }
    }

    private func apply(_ edit: ShortcutEdit) -> ShortcutAddOutcome {
        do {
            try store.apply(edit)
            configurationIssue = nil
            shortcuts = store.shortcuts
            windowRules = store.windowRules
            keptDefaults = store.keptDefaults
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
            settings = store.settings
            configurationIssue = nil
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
        if let url = SetupProbe.screenRecordingSettingsURL {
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
        refusedScreenRecordingFeatures.contains(feature) && !settings[keyPath: feature.keyPath]
    }

    func setScreenRecordingFeature(_ feature: ScreenRecordingFeature, wanted: Bool) {
        let on = wanted && SetupProbe.requestScreenRecording()
        if wanted && !on {
            refusedScreenRecordingFeatures.insert(feature)
        } else {
            refusedScreenRecordingFeatures.remove(feature)
        }
        update { $0[keyPath: feature.keyPath] = on }
    }

    func refreshSetup() {
        if !SetupProbe.screenRecordingGranted {
            let revoked = ScreenRecordingFeature.allCases.filter { settings[keyPath: $0.keyPath] }
            if !revoked.isEmpty {
                refusedScreenRecordingFeatures.formUnion(revoked)
                update { settings in
                    for feature in revoked { settings[keyPath: feature.keyPath] = false }
                }
            }
        }
        let observation = SetupProbe.observe()
        let checks = SetupChecker.evaluate(observation)
        if checks != setupChecks { setupChecks = checks }
        let gestureSettings = GestureSettingsSnapshot(observation)
        if gestureSettings != gestureEnvironment.gestureSettings {
            gestureEnvironment.gestureSettings = gestureSettings
        }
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
            setupChecks.filter { $0.id != .fourFingerGesture && $0.id != .threeFingerGesture }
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
        let fingers = settings.stripGesture.fingers!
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
                try? await Task.sleep(for: Self.gesturePollInterval)
                guard let self, !Task.isCancelled else { return }
                if self.settings.stripGesture != .off { self.refreshGestureSettings() }
            }
        }
    }

    /// Starts management, or waits and rechecks while a setup problem blocks it.
    func start() {
        stoppedByUser = false
        defaults.set(false, forKey: Self.stoppedKey)
        guard !isLicenseBlockingStart else {
            enforceLicenseBlock()
            return
        }
        if engineState.isRunning { return }
        refreshSetup()
        startBlockers = setupChecks.filter(\.isBlocking)
        guard startBlockers.isEmpty else {
            supervisor.stop()
            pollSetupUntilReady()
            return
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
        stoppedByUser = false
        defaults.set(false, forKey: Self.stoppedKey)
        guard !isLicenseBlockingStart else {
            enforceLicenseBlock()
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
        settingsGuide.close()
        miriDock?.teardown()
        licenseLeaseTimer?.invalidate()
        licenseLeaseTimer = nil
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
            let ax = SetupProbe.axFrame(for: screen.frame, mainMaxY: mainMaxY)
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
            configurationIssue: configurationIssue, log: log.tail(maximum: 16_384))
        let redactor = Redactor(
            homeDirectory: homeDirectory, userNames: userNames,
            sensitiveStrings: WindowRestorer.openWindowTitles(for: pids))
        return report.rendered(with: redactor)
    }

    private func pollSetupUntilReady() {
        guard setupPoll == nil else { return }
        setupPoll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.setupPollInterval)
                guard let self, !Task.isCancelled, !self.stoppedByUser else { return }
                if self.isLicenseBlockingStart {
                    self.cancelSetupPoll()
                    return
                }
                self.refreshSetup()
                self.startBlockers = self.setupChecks.filter(\.isBlocking)
                if self.startBlockers.isEmpty {
                    self.setupPoll = nil
                    self.start()
                    return
                }
            }
        }
    }

    private func cancelSetupPoll() {
        setupPoll?.cancel()
        setupPoll = nil
        startBlockers = []
    }

    private func syncMenuIcon() {
        switch engineState {
        case .running, .restarting:
            menuIconAnimator.transition(to: .managing, reduceMotion: reduceMotion)
        case .stopped where startBlockers.isEmpty:
            menuIconAnimator.transition(to: .stopped, reduceMotion: reduceMotion)
        case .failed, .stopped:
            break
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
