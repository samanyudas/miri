import AppKit
import MiriCore
import ServiceManagement

extension AppModel {
    private func syncFromStore() {
        settings = store.settings
        configurationIssue = store.issue
        shortcuts = store.shortcuts
        windowRules = store.windowRules
        keptDefaults = store.keptDefaults
        cheatSheet?.refreshIfVisible()
    }

    func reloadConfiguration(syncLoginItemIfChanged: Bool = true) {
        guard !isQuitting else { return }
        let previousLaunchAtLogin = settings.launchAtLogin
        store.load(reduceMotion: reduceMotion)
        syncFromStore()
        registerApplicationShortcuts()
        dropStaleGestureVerification()
        if syncLoginItemIfChanged, settings.launchAtLogin != previousLaunchAtLogin {
            syncLoginItem()
        }
    }

    func registerApplicationShortcuts() {
        guard enableGlobalHotKeys else { return }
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
        let cheatSheet = ApplicationShortcutFilter.activeChords(
            from: store.cheatSheetChordsToRegister,
            exclusions: store.cheatSheetChordExclusions,
            frontmostBundleIdentifier: frontmost
        ).map { chord -> (Chord, () -> Void) in
            (chord, { [weak self] in self?.toggleCheatSheet() })
        }
        applicationShortcuts.register(stop + find + cheatSheet, layout: keyLayout)
    }

    func keyboardLayoutChanged() {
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

    private func systemShortcutConflict(for chord: Chord, allowingSystemConflict: Bool) -> SystemShortcut? {
        guard !allowingSystemConflict else { return nil }
        return SystemShortcuts.load(layout: keyLayout).conflict(for: chord)
    }

    func addShortcut(_ chord: Chord, to action: ShortcutAction, allowingSystemConflict: Bool = false)
        -> ShortcutAddOutcome
    {
        guard let shortcuts else { return .failed }
        if let rejection = shortcuts.rejection(adding: chord, to: action) {
            return .rejected(rejection)
        }
        if let conflict = systemShortcutConflict(for: chord, allowingSystemConflict: allowingSystemConflict) {
            return .systemConflict(conflict)
        }
        return apply(.add(chord, to: action))
    }

    func moveShortcut(
        _ chord: Chord, from owner: ShortcutAction, to action: ShortcutAction, allowingSystemConflict: Bool = false
    ) -> ShortcutAddOutcome {
        guard shortcuts != nil else { return .failed }
        if let conflict = systemShortcutConflict(for: chord, allowingSystemConflict: allowingSystemConflict) {
            return .systemConflict(conflict)
        }
        return apply(.move(chord, from: owner, to: action))
    }

    @discardableResult
    func removeShortcut(_ chord: Chord, from action: ShortcutAction) -> ShortcutAddOutcome {
        apply(.remove(chord, from: action))
    }

    @discardableResult
    func addShortcutExclusion(_ bundleID: String, for chord: Chord) -> ShortcutAddOutcome {
        apply(.addExclusion(bundleID: bundleID, for: chord))
    }

    @discardableResult
    func removeShortcutExclusion(_ bundleID: String, for chord: Chord) -> ShortcutAddOutcome {
        apply(.removeExclusion(bundleID: bundleID, for: chord))
    }

    @discardableResult
    func resetShortcuts() -> ShortcutAddOutcome {
        apply(.resetToDefaults)
    }

    @discardableResult
    func saveWindowRule(_ rule: WindowRule) -> Bool {
        applyWindowRule(.save(rule))
    }

    @discardableResult
    func removeWindowRule(id: String) -> Bool {
        applyWindowRule(.remove(id: id))
    }

    @discardableResult
    func moveWindowRule(id: String, offset: Int) -> Bool {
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

    /// Opens the window overview, or closes an open one.
    func toggleOverview() {
        guard case .running = engineState else { return }
        let client = engineClient
        let log = self.log
        Task {
            do {
                try await client.toggleOverview()
            } catch {
                log.append(Data("Miri: toggleOverview failed: \(error.localizedDescription)\n".utf8))
            }
        }
    }

    func goToDesktop(_ desktop: VirtualDesktop) {
        sendDesktopOperation(desktop.goTo)
    }

    /// Adds a desktop after the last one and goes there.
    func addDesktop() {
        sendDesktopOperation(.virtualAdd)
    }

    private func sendDesktopOperation(_ operation: EngineWindowOperation) {
        guard case .running = engineState else { return }
        let client = engineClient
        let log = self.log
        Task {
            do {
                try await client.sendWindowOperation(operation)
            } catch {
                log.append(Data("Miri: \(operation) failed: \(error.localizedDescription)\n".utf8))
            }
        }
    }

    private func handleStoreFailure(_ issue: ConfigurationIssue) {
        reloadConfiguration()
        configurationIssue = configurationIssue ?? issue
    }

    @discardableResult
    private func applyWindowRule(_ edit: WindowRuleEdit) -> Bool {
        do {
            try store.apply(edit)
            syncFromStore()
            return true
        } catch {
            handleStoreFailure(error)
            return false
        }
    }

    private func apply(_ edit: ShortcutEdit) -> ShortcutAddOutcome {
        do {
            try store.apply(edit)
            syncFromStore()
            registerApplicationShortcuts()
            return .added
        } catch let rejection as ShortcutRejection {
            return .rejected(rejection)
        } catch {
            let issue = error as? ConfigurationIssue ?? .notEditable(String(describing: error))
            handleStoreFailure(issue)
            return .failed
        }
    }

    @discardableResult
    func update(_ change: (inout MiriSettings) -> Void) -> Bool {
        do {
            try store.update(reduceMotion: reduceMotion, change)
            syncFromStore()
            dropStaleGestureVerification()
            return true
        } catch {
            handleStoreFailure(error)
            return false
        }
    }

    // MARK: - Login item & Screen Recording

    @discardableResult
    func setLaunchAtLogin(_ enabled: Bool) -> Bool {
        let saved = update { $0.launchAtLogin = enabled }
        if saved {
            syncLoginItem()
        }
        return saved
    }

    func refreshLoginItemStatus() {
        loginItemNotice = LoginItemPolicy.notice(
            enabled: settings.launchAtLogin,
            inApplicationsFolder: isInApplicationsFolder,
            status: Self.loginItemStatus(SMAppService.mainApp.status))
    }

    func needsScreenRecordingPermission(_ feature: ScreenRecordingFeature) -> Bool {
        screenRecordingTracker.needsPermission(feature, settings: settings, granted: screenRecordingGranted)
    }

    func isScreenRecordingFeatureOn(_ feature: ScreenRecordingFeature) -> Bool {
        feature.isOn(settings: settings, granted: screenRecordingGranted)
    }

    func setScreenRecordingFeature(_ feature: ScreenRecordingFeature, wanted: Bool) {
        let granted = wanted ? SetupProbe.requestScreenRecording() : false
        if wanted { screenRecordingGranted = granted }
        let on = screenRecordingTracker.recordToggle(feature, wanted: wanted, granted: granted)
        update { $0[keyPath: feature.keyPath] = on }
    }

    /// Whether this copy of Miri runs from an Applications folder, where macOS can register it as a login item.
    private var isInApplicationsFolder: Bool {
        let applications = FileManager.default.urls(for: .applicationDirectory, in: .allDomainsMask)
        return applications.contains { bundle.bundleURL.path.hasPrefix($0.path + "/") }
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
    func syncLoginItem() {
        let inApplications = isInApplicationsFolder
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

    // MARK: - Diagnostics

    func diagnostics() async -> String {
        refreshSetup()
        let info = bundle.infoDictionary ?? [:]
        let version = "\(shortVersion) (\(info["CFBundleVersion"] as? String ?? "?"))"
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
        #if arch(arm64)
            let arch = "arm64"
        #elseif arch(x86_64)
            let arch = "x86_64"
        #else
            let arch = "unknown"
        #endif
        let report = DiagnosticsReport(
            appVersion: appVersion, engineRevision: engineRevision,
            macOSVersion: macOSVersion, architecture: arch,
            displays: displays, engineState: engineState, setupChecks: setupChecks,
            configurationIssue: configurationIssue, log: log.tail(maximum: 16_384),
            crashSummaries: CrashReportSummary.recentSummaries())
        let redactor = Redactor(
            homeDirectory: homeDirectory, userNames: userNames,
            sensitiveStrings: AccessibilityWindows.openWindowTitles(for: pids))
        return report.rendered(with: redactor)
    }
}
