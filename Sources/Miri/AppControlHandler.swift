import AppKit
import MiriCore

/// Dispatches local `miri` CLI control requests onto `AppModel` and `WindowPresenter` on the main actor.
@MainActor
final class AppControlHandler {
    private static let lifecycleBudget: Duration = .seconds(4)
    private static let lifecyclePollStep: Duration = .milliseconds(50)
    private static let readinessProbeTimeout: Duration = .milliseconds(500)
    private static let licenseRequiredMessage = "Miri requires an active license. Open Miri to activate."

    private let model: AppModel
    private let presenter: WindowPresenter
    private let screenRecordingGranted: () -> Bool
    private let requestQuit: @Sendable () -> Void

    init(
        model: AppModel,
        presenter: WindowPresenter,
        screenRecordingGranted: @escaping () -> Bool = { SetupProbe.screenRecordingGranted },
        requestQuit: @escaping @Sendable () -> Void = {
            // Wake the main run loop from the background socket thread, then schedule termination on the run loop
            // instead of calling NSApp.terminate directly inside a main-queue callout (which deadlocks
            // EngineProcess's main-queue exit callback during .terminateLater; see App.swift).
            DispatchQueue.main.async {
                RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
            }
        }
    ) {
        self.model = model
        self.presenter = presenter
        self.screenRecordingGranted = screenRecordingGranted
        self.requestQuit = requestQuit
    }

    func handle(_ request: AppControlRequest) async -> AppControlDispatchResult {
        switch request {
        case .quit:
            return handleQuit()
        case .status:
            return AppControlDispatchResult(handleStatus())
        case .start:
            return AppControlDispatchResult(await handleStart())
        case .stop:
            return AppControlDispatchResult(await handleStop())
        case .restart:
            return AppControlDispatchResult(await handleRestart())
        case .open(let target):
            return AppControlDispatchResult(handleOpen(target))
        case .settingsList, .settingsGet, .settingsSet, .settingsReset,
            .rulesList, .rulesAdd, .rulesUpdate, .rulesRemove, .rulesMove,
            .shortcutsList, .shortcutsAdd, .shortcutsRemove, .shortcutsMove,
            .shortcutsExclude, .shortcutsUnexclude, .shortcutsReset:
            return AppControlDispatchResult(handleConfig(request))
        }
    }

    // MARK: - Lifecycle

    private func handleStatus() -> AppControlResponse {
        model.refreshSetup()
        let (engineStateName, enginePID, engineFailure): (String, Int32?, String?) =
            switch model.engineState {
            case .running(let pid): (model.isEngineStopping ? "stopping" : "running", pid, nil)
            case .restarting: ("restarting", nil, nil)
            case .failed(let reason): ("failed", nil, reason)
            case .stopped: ("stopped", nil, nil)
            }
        let licenseState = model.isLicenseBlockingStart ? "blocked" : "allowed"
        let bundleID = model.bundle.bundleIdentifier ?? AppIdentity.releaseBundleID
        let blockers = model.startBlockers.map(Self.setupCheckJSON)
        let checks = model.visibleSetupChecks.map(Self.setupCheckJSON)
        return MiriCLIConfig.jsonResponse([
            "app_running": .bool(true),
            "bundle_id": .string(bundleID),
            "app_version": .string(model.shortVersion),
            "engine_state": .string(engineStateName),
            "engine_pid": enginePID.map { .int(Int($0)) } ?? .null,
            "engine_failure": engineFailure.map(MiriCLIJSON.string) ?? .null,
            "stopped_by_user": .bool(model.stoppedByUser),
            "license_state": .string(licenseState),
            "start_blockers": .array(blockers),
            "setup_checks": .array(checks),
            "configuration_issue": model.configurationIssue.map { .string($0.description) } ?? .null,
            "config_path": .string(model.paths.configuration.path),
        ])
    }

    private func handleStart() async -> AppControlResponse {
        guard !model.isLicenseBlockingStart else {
            return MiriCLIConfig.errorResponse(Self.licenseRequiredMessage)
        }
        if case .running(let pid) = model.engineState, !model.stoppedByUser, !model.isEngineStopping {
            return MiriCLIConfig.jsonResponse([
                "status": .string("already_running"),
                "engine_state": .string("running"),
                "engine_pid": .int(Int(pid)),
            ])
        }
        let stoppingPID: Int32? =
            if model.isEngineStopping, case .running(let pid) = model.engineState { pid } else { nil }
        let deadline = ContinuousClock.now + Self.lifecycleBudget
        model.start()
        return await finishStartOrRestart(isRestart: false, priorPID: stoppingPID, deadline: deadline)
    }

    private func handleStop() async -> AppControlResponse {
        if model.stoppedByUser && !model.engineState.isRunning && model.startBlockers.isEmpty {
            return MiriCLIConfig.jsonResponse([
                "status": .string("already_stopped"),
                "engine_state": .string("stopped"),
            ])
        }
        let deadline = ContinuousClock.now + Self.lifecycleBudget
        model.stop()
        await waitUntil(deadline: deadline) {
            !self.model.engineState.isRunning
        }
        let stillRunning = model.engineState.isRunning
        return MiriCLIConfig.jsonResponse([
            "status": .string(stillRunning ? "stopping" : "stopped"),
            "engine_state": .string(stillRunning ? "stopping" : Self.engineStateName(model.engineState)),
        ])
    }

    private func handleRestart() async -> AppControlResponse {
        guard !model.isLicenseBlockingStart else {
            return MiriCLIConfig.errorResponse(Self.licenseRequiredMessage)
        }
        let previousPID: Int32? =
            if case .running(let pid) = model.engineState { pid } else { nil }
        let deadline = ContinuousClock.now + Self.lifecycleBudget
        model.restart()
        return await finishStartOrRestart(isRestart: true, priorPID: previousPID, deadline: deadline)
    }

    private func startBlockerError(verb: String) -> AppControlResponse? {
        guard !model.startBlockers.isEmpty else { return nil }
        let names = model.startBlockers.map(\.title).joined(separator: ", ")
        return MiriCLIConfig.errorResponse(
            "Cannot \(verb) window management because setup blockers are active: \(names).")
    }

    private func finishStartOrRestart(
        isRestart: Bool,
        priorPID: Int32?,
        deadline: ContinuousClock.Instant
    ) async -> AppControlResponse {
        let verb = isRestart ? "restart" : "start"
        let readyStatus = isRestart ? "restarted" : "started"
        let pendingStatus = isRestart ? "restarting" : "starting"

        if let blocked = startBlockerError(verb: verb) { return blocked }
        await waitUntil(deadline: deadline) {
            if !self.model.startBlockers.isEmpty { return true }
            switch self.model.engineState {
            case .running(let pid):
                return !self.model.isEngineStopping && (priorPID == nil || pid != priorPID)
            case .failed:
                return true
            case .restarting, .stopped:
                return false
            }
        }
        if case .running(let pid) = model.engineState, !model.isEngineStopping, priorPID == nil || pid != priorPID {
            // Share the same total deadline and re-check live state afterward so a crash, stop, or timeout
            // during readiness probing never reports a false success.
            let ready = await waitUntilEngineReady(expectedPID: pid, deadline: deadline)
            if let blocked = startBlockerError(verb: verb) { return blocked }
            if ready, case .running(let currentPID) = model.engineState, !model.isEngineStopping, currentPID == pid {
                return MiriCLIConfig.jsonResponse([
                    "status": .string(readyStatus),
                    "engine_state": .string("running"),
                    "engine_pid": .int(Int(currentPID)),
                ])
            }
        }
        if let blocked = startBlockerError(verb: verb) { return blocked }
        switch model.engineState {
        case .running(let pid):
            let stateText = model.isEngineStopping ? "stopping" : "running"
            return MiriCLIConfig.jsonResponse([
                "status": .string(pendingStatus),
                "engine_state": .string(stateText),
                "engine_pid": .int(Int(pid)),
            ])
        case .failed(let reason):
            return MiriCLIConfig.errorResponse("Window management failed to \(verb): \(reason)")
        case .restarting:
            return MiriCLIConfig.jsonResponse([
                "status": .string(pendingStatus),
                "engine_state": .string("restarting"),
                "engine_pid": .null,
            ])
        case .stopped:
            return MiriCLIConfig.errorResponse(
                "Window management did not \(verb). Run 'miri status' to inspect setup checks.")
        }
    }

    private func handleQuit() -> AppControlDispatchResult {
        let response = MiriCLIConfig.jsonResponse(["status": .string("quitting")])
        // Schedule termination strictly after the socket reply is flushed and closed.
        return AppControlDispatchResult(response, afterSend: requestQuit)
    }

    private func waitUntil(deadline: ContinuousClock.Instant, condition: () -> Bool) async {
        while !condition(), ContinuousClock.now < deadline {
            // Poll: EngineSupervisor transitions asynchronously via child exit callbacks with no completion hook.
            try? await Task.sleep(for: Self.lifecyclePollStep)
        }
    }

    private func waitUntilEngineReady(expectedPID: Int32, deadline: ContinuousClock.Instant) async -> Bool {
        while ContinuousClock.now < deadline {
            guard case .running(let pid) = model.engineState, pid == expectedPID, !model.isEngineStopping else {
                return false
            }
            let remaining = deadline - ContinuousClock.now
            guard remaining > .zero else { return false }
            let probeTimeout = min(remaining, Self.readinessProbeTimeout)
            do {
                _ = try await model.engineClient.queryState(timeout: probeTimeout)
                guard case .running(let afterPID) = model.engineState,
                    afterPID == expectedPID,
                    !model.isEngineStopping
                else {
                    return false
                }
                return true
            } catch {
                guard ContinuousClock.now < deadline else { return false }
                // Poll: wait briefly until the engine binds its Mach service.
                try? await Task.sleep(for: Self.lifecyclePollStep)
            }
        }
        return false
    }

    // MARK: - App UI

    private func handleOpen(_ target: AppControlOpenTarget) -> AppControlResponse {
        switch target {
        case .findWindow:
            guard !model.isLicenseBlockingStart else {
                return MiriCLIConfig.errorResponse(Self.licenseRequiredMessage)
            }
            guard model.engineState.isRunning else {
                return MiriCLIConfig.errorResponse(MiriCLI.notManagingWindowsMessage)
            }
            presenter.windowPicker.present()
            return MiriCLIConfig.jsonResponse(["opened": .string("find_window")])
        case .cheatSheet:
            guard !model.isLicenseBlockingStart else {
                return MiriCLIConfig.errorResponse(Self.licenseRequiredMessage)
            }
            guard model.engineState.isRunning else {
                return MiriCLIConfig.errorResponse(MiriCLI.notManagingWindowsMessage)
            }
            if model.cheatSheet?.isVisible != true {
                model.toggleCheatSheet()
            }
            return MiriCLIConfig.jsonResponse(["opened": .string("cheat_sheet")])
        case .diagnostics:
            guard !model.isLicenseBlockingStart else {
                return MiriCLIConfig.errorResponse(Self.licenseRequiredMessage)
            }
            presenter.show(.diagnostics)
            return MiriCLIConfig.jsonResponse(["opened": .string("diagnostics")])
        case .settings(let page):
            if model.isLicenseBlockingStart {
                if page == .license {
                    presenter.show(.licenseGate)
                    return MiriCLIConfig.jsonResponse(["opened": .string("license_gate")])
                }
                return MiriCLIConfig.errorResponse(
                    "Miri requires an active license. Run 'miri open settings license' or open Miri to activate.")
            }
            if let page {
                presenter.showSettings(Self.settingsTab(for: page))
                return MiriCLIConfig.jsonResponse([
                    "opened": .string("settings"),
                    "page": .string(page.rawValue),
                ])
            }
            presenter.show(.settings)
            return MiriCLIConfig.jsonResponse([
                "opened": .string("settings"),
                "page": .string(Self.controlPage(for: model.settingsPage).rawValue),
            ])
        }
    }

    // MARK: - Settings, Rules & Shortcuts (shared planner + live AppModel mutations)

    private var updaterState: MiriCLIUpdaterState {
        MiriCLIUpdaterState(
            supported: model.updater.supportsSparkle,
            autoCheckUpdates: model.updater.automaticallyChecksForUpdates,
            autoInstallUpdates: model.updater.automaticallyDownloadsUpdates)
    }

    private func handleConfig(_ request: AppControlRequest) -> AppControlResponse {
        let snapshot = MiriCLIConfigSnapshot(
            appliedLive: true,
            configPath: model.paths.configuration.path,
            keyLayout: model.keyLayout,
            updater: updaterState,
            configurationIssue: model.configurationIssue,
            settings: model.settings,
            hasReadableSettings: true,
            windowRules: model.windowRules,
            shortcuts: model.shortcuts)

        switch MiriCLIConfig.plan(request, snapshot: snapshot) {
        case .respond(let response):
            return response

        case .setUpdater(let key, let enabled):
            guard model.updater.supportsSparkle else {
                return MiriCLIConfig.errorResponse("'\(key.rawValue)' is only available on direct DMG release builds.")
            }
            let before = key.readJSONValue(from: model.settings, updater: updaterState)
            switch key {
            case .autoCheckUpdates: model.updater.setAutomaticallyChecksForUpdates(enabled)
            case .autoInstallUpdates: model.updater.setAutomaticallyDownloadsUpdates(enabled)
            default: break
            }
            let after = key.readJSONValue(from: model.settings, updater: updaterState)
            return MiriCLIConfig.settingMutationResponse(
                key: key, value: after, changed: before != after, appliedLive: true)

        case .saveSetting(let key, let candidate, let changed, let isReset):
            if let feature = Self.screenRecordingFeature(for: key) {
                let wantsEnabled = candidate[keyPath: feature.keyPath]
                let granted = screenRecordingGranted()
                // A reset only restores the default, which may be on and wait for the permission.
                if wantsEnabled && !granted && !isReset {
                    return MiriCLIConfig.errorResponse(
                        "Screen Recording permission is required to enable '\(key.rawValue)'. Grant permission in System Settings > Privacy & Security > Screen & System Audio Recording or toggle it in Settings > Layout."
                    )
                }
                if wantsEnabled { model.screenRecordingGranted = granted }
                // Nothing here asks for the permission, so update tracker state without prompting.
                _ = model.screenRecordingTracker.recordToggle(feature, wanted: wantsEnabled, granted: wantsEnabled)
            }
            if changed {
                let saved =
                    key == .launchAtLogin
                    ? model.setLaunchAtLogin(candidate.launchAtLogin)
                    : model.update { $0 = candidate }
                guard saved else {
                    return MiriCLIConfig.errorResponse(
                        model.configurationIssue?.description ?? "Could not save setting.")
                }
            }
            return MiriCLIConfig.settingMutationResponse(
                key: key,
                value: key.readJSONValue(from: model.settings, updater: updaterState),
                changed: changed,
                appliedLive: true,
                extra: settingMutationExtras(for: key))

        case .resetAllSettings:
            let defaults = MiriSettings()
            let launchChanged = model.settings.launchAtLogin != defaults.launchAtLogin
            var changed = model.settings != defaults
            if changed {
                _ = model.screenRecordingTracker.recordToggle(.sharedEdgeSlices, wanted: false, granted: false)
                _ = model.screenRecordingTracker.recordToggle(.slideWindowPictures, wanted: false, granted: false)
                _ = model.screenRecordingTracker.recordToggle(.overviewPreviews, wanted: false, granted: false)
                guard model.update({ $0 = defaults }) else {
                    return MiriCLIConfig.errorResponse(
                        model.configurationIssue?.description ?? "Could not reset settings.")
                }
                if launchChanged {
                    model.syncLoginItem()
                }
            }
            if model.updater.supportsSparkle {
                if !model.updater.automaticallyChecksForUpdates || model.updater.automaticallyDownloadsUpdates {
                    model.updater.setAutomaticallyChecksForUpdates(true)
                    model.updater.setAutomaticallyDownloadsUpdates(false)
                    changed = true
                }
            }
            return MiriCLIConfig.settingsResetAllResponse(changed: changed, appliedLive: true)

        case .saveRule(let rule, let existingID):
            let beforeIDs = Set(model.windowRules?.rules.map(\.id) ?? [])
            guard model.saveWindowRule(rule) else {
                return MiriCLIConfig.errorResponse(
                    model.configurationIssue?.description ?? "Could not save window rule.")
            }
            let saved: WindowRule? =
                if let existingID {
                    model.windowRules?.rules.first { $0.id == existingID } ?? rule
                } else {
                    model.windowRules?.rules.first { !beforeIDs.contains($0.id) }
                }
            guard let saved else {
                return MiriCLIConfig.errorResponse(
                    model.configurationIssue?.description ?? "Could not save window rule.")
            }
            return MiriCLIConfig.ruleSavedResponse(saved, appliedLive: true)

        case .removeRule(let id):
            guard model.removeWindowRule(id: id) else {
                return MiriCLIConfig.errorResponse(
                    model.configurationIssue?.description ?? "Could not remove window rule.")
            }
            return MiriCLIConfig.ruleRemovedResponse(id: id, appliedLive: true)

        case .moveRule(let id, let offset):
            guard model.moveWindowRule(id: id, offset: offset) else {
                return MiriCLIConfig.errorResponse(
                    model.configurationIssue?.description ?? "Could not move window rule.")
            }
            return MiriCLIConfig.ruleMovedResponse(
                id: id, changed: true, rules: model.windowRules?.rules ?? [], appliedLive: true)

        case .addShortcut(let action, let chord, let allowSystemConflict):
            let outcome = model.addShortcut(chord, to: action, allowingSystemConflict: allowSystemConflict)
            return formatShortcutOutcome(outcome, action: action, chord: chord, movedFrom: nil)

        case .moveShortcut(let action, let ownerAction, let chord, let allowSystemConflict):
            let outcome = model.moveShortcut(
                chord, from: ownerAction, to: action, allowingSystemConflict: allowSystemConflict)
            return formatShortcutOutcome(outcome, action: action, chord: chord, movedFrom: ownerAction)

        case .removeShortcuts(let action, let chords):
            for existing in chords {
                guard case .added = model.removeShortcut(existing, from: action) else {
                    return MiriCLIConfig.errorResponse(
                        model.configurationIssue?.description ?? "Could not remove shortcut.")
                }
            }
            return MiriCLIConfig.shortcutRemovedResponse(
                action: action, chords: model.shortcuts?.chords(for: action) ?? [],
                changed: true, appliedLive: true)

        case .setShortcutExclusion(let chord, let bundleID, let adding, let before):
            let outcome =
                adding
                ? model.addShortcutExclusion(bundleID, for: chord)
                : model.removeShortcutExclusion(bundleID, for: chord)
            guard case .added = outcome else {
                return MiriCLIConfig.errorResponse(
                    model.configurationIssue?.description ?? "Could not update shortcut exclusion.")
            }
            let after = model.shortcuts?.excludedApps(for: chord) ?? before
            return MiriCLIConfig.shortcutExclusionResponse(
                chord: chord, bundleID: bundleID, excludedApps: after,
                changed: after != before, appliedLive: true)

        case .resetShortcuts:
            guard case .added = model.resetShortcuts() else {
                return MiriCLIConfig.errorResponse(
                    model.configurationIssue?.description ?? "Could not reset shortcuts.")
            }
            return MiriCLIConfig.shortcutsResetResponse(appliedLive: true)
        }
    }

    private func settingMutationExtras(for key: MiriCLISettingKey) -> [String: MiriCLIJSON] {
        switch key {
        case .launchAtLogin:
            return [
                "login_item_notice": model.loginItemNotice.map { .string($0.message) } ?? .null
            ]
        case .stripGesture, .reverseSwipe:
            let state = model.gestureState
            let (stateName, detail): (String, String?) =
                switch state {
                case .off: ("off", nil)
                case .enabled: ("enabled", nil)
                case .needsTest: ("needs_test", nil)
                case .conflict(let message): ("conflict", message)
                }
            return [
                "gesture_active": .bool(model.activeGestureFingers(for: model.settings) != nil),
                "gesture_state": .string(stateName),
                "gesture_detail": detail.map(MiriCLIJSON.string) ?? .null,
            ]
        case .overviewGesture:
            // A clash does not undo the choice, so the message only warns.
            let clash: String? =
                if case .problem(let message) = model.overviewGestureCheck?.status { message } else { nil }
            return ["gesture_detail": clash.map(MiriCLIJSON.string) ?? .null]
        default:
            return [:]
        }
    }

    private func formatShortcutOutcome(
        _ outcome: AppModel.ShortcutAddOutcome,
        action: ShortcutAction,
        chord: Chord,
        movedFrom: ShortcutAction?
    ) -> AppControlResponse {
        switch outcome {
        case .added:
            return MiriCLIConfig.shortcutMutationResponse(
                action: action, chord: chord, chords: model.shortcuts?.chords(for: action) ?? [],
                changed: true, appliedLive: true, movedFrom: movedFrom)
        case .rejected(let rejection):
            return MiriCLIConfig.errorResponse(
                MiriCLIConfig.formatShortcutRejection(rejection, chord: chord, targetAction: action))
        case .systemConflict(let conflict):
            return MiriCLIConfig.errorResponse(
                MiriCLIConfig.systemShortcutConflictMessage(chord: chord, name: conflict.name))
        case .failed:
            return MiriCLIConfig.errorResponse(model.configurationIssue?.description ?? "Could not save shortcut.")
        }
    }

    // MARK: - Helpers

    private static func screenRecordingFeature(for key: MiriCLISettingKey) -> ScreenRecordingFeature? {
        switch key {
        case .sharedEdgeSlices: .sharedEdgeSlices
        case .slideWindowPictures: .slideWindowPictures
        case .overviewPreviews: .overviewPreviews
        default: nil
        }
    }

    private static func engineStateName(_ state: EngineState) -> String {
        switch state {
        case .running: "running"
        case .restarting: "restarting"
        case .failed: "failed"
        case .stopped: "stopped"
        }
    }

    private static func setupCheckJSON(_ check: SetupCheck) -> MiriCLIJSON {
        let (statusKind, detail): (String, String?) =
            switch check.status {
            case .passed: ("passed", nil)
            case .problem(let text): ("problem", text)
            case .notChecked(let text): ("not_checked", text)
            case .unableToVerify(let text): ("unable_to_verify", text)
            }
        return .object([
            "id": .string(check.id.rawValue),
            "title": .string(check.title),
            "status": .string(statusKind),
            "detail": detail.map(MiriCLIJSON.string) ?? .null,
            "blocks_start": .bool(check.blocksStart),
        ])
    }

    private static func settingsTab(for page: AppControlSettingsPage) -> SettingsTab {
        switch page {
        case .setup: .setup
        case .general: .general
        case .layout: .layout
        case .rules: .windowRules
        case .shortcuts: .shortcuts
        case .gestures: .gestures
        case .diagnostics: .diagnostics
        case .license: .license
        }
    }

    private static func controlPage(for tab: SettingsTab) -> AppControlSettingsPage {
        switch tab {
        case .setup: .setup
        case .general: .general
        case .layout: .layout
        case .windowRules: .rules
        case .shortcuts: .shortcuts
        case .gestures: .gestures
        case .diagnostics: .diagnostics
        case .license: .license
        }
    }
}
