import AppKit
import MiriCore

/// Dispatches local `miri` CLI control requests onto `AppModel` and `WindowPresenter` on the main actor.
@MainActor
final class AppControlHandler {
    private static let lifecycleBudget: Duration = .seconds(4)
    private static let lifecyclePollStep: Duration = .milliseconds(50)
    private static let readinessProbeTimeout: Duration = .milliseconds(500)

    private let model: AppModel
    private let presenter: WindowPresenter
    private let requestQuit: @Sendable () -> Void

    init(
        model: AppModel,
        presenter: WindowPresenter,
        requestQuit: @escaping @Sendable () -> Void = {
            DispatchQueue.main.async {
                RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
            }
        }
    ) {
        self.model = model
        self.presenter = presenter
        self.requestQuit = requestQuit
    }

    func handle(_ request: AppControlRequest) async -> AppControlDispatchResult {
        switch request {
        case .status:
            return AppControlDispatchResult(handleStatus())
        case .start:
            return AppControlDispatchResult(await handleStart())
        case .stop:
            return AppControlDispatchResult(await handleStop())
        case .restart:
            return AppControlDispatchResult(await handleRestart())
        case .quit:
            return handleQuit()
        case .open(let target):
            return AppControlDispatchResult(handleOpen(target))
        case .settingsList:
            return AppControlDispatchResult(handleSettingsList())
        case .settingsGet(let key):
            return AppControlDispatchResult(handleSettingsGet(key))
        case .settingsSet(let key, let value):
            return AppControlDispatchResult(handleSettingsSet(key, value: value))
        case .settingsReset(let key):
            return AppControlDispatchResult(handleSettingsReset(key))
        case .rulesList:
            return AppControlDispatchResult(handleRulesList())
        case .rulesAdd(let mutation):
            return AppControlDispatchResult(handleRulesAdd(mutation))
        case .rulesUpdate(let id, let mutation):
            return AppControlDispatchResult(handleRulesUpdate(id: id, mutation: mutation))
        case .rulesRemove(let id):
            return AppControlDispatchResult(handleRulesRemove(id: id))
        case .rulesMove(let id, let offset):
            return AppControlDispatchResult(handleRulesMove(id: id, offset: offset))
        case .shortcutsList:
            return AppControlDispatchResult(handleShortcutsList())
        case .shortcutsAdd(let action, let chord, let allowSystemConflict):
            return AppControlDispatchResult(
                handleShortcutsMutation(
                    rawAction: action, rawChord: chord, move: false, allowSystemConflict: allowSystemConflict))
        case .shortcutsMove(let action, let chord, let allowSystemConflict):
            return AppControlDispatchResult(
                handleShortcutsMutation(
                    rawAction: action, rawChord: chord, move: true, allowSystemConflict: allowSystemConflict))
        case .shortcutsRemove(let action, let chord):
            return AppControlDispatchResult(handleShortcutsRemove(rawAction: action, rawChord: chord))
        case .shortcutsExclude(let chord, let bundleID):
            return AppControlDispatchResult(
                handleShortcutExclusion(rawChord: chord, bundleID: bundleID, adding: true))
        case .shortcutsUnexclude(let chord, let bundleID):
            return AppControlDispatchResult(
                handleShortcutExclusion(rawChord: chord, bundleID: bundleID, adding: false))
        case .shortcutsReset:
            return AppControlDispatchResult(handleShortcutsReset())
        }
    }

    // MARK: - Lifecycle

    private func handleStatus() -> AppControlResponse {
        model.refreshSetup()
        let (engineStateName, enginePID, engineFailure): (String, Int32?, String?) =
            switch model.engineState {
            case .running(let pid): ("running", pid, nil)
            case .restarting: ("restarting", nil, nil)
            case .failed(let reason): ("failed", nil, reason)
            case .stopped: ("stopped", nil, nil)
            }
        let licenseState = model.isLicenseBlockingStart ? "blocked" : "allowed"
        let bundleID = model.bundle.bundleIdentifier ?? AppIdentity.releaseBundleID
        let blockers = model.startBlockers.map(Self.setupCheckJSON)
        let checks = model.visibleSetupChecks.map(Self.setupCheckJSON)
        return MiriCLIConfig.encodeJSON(
            .object([
                "version": .int(MiriCLIConfig.schemaVersion),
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
            ]))
    }

    private func handleStart() async -> AppControlResponse {
        guard !model.isLicenseBlockingStart else {
            // Not interface text
            return Self.errorResponse("Miri requires an active license. Open Miri to activate.")
        }
        if case .running(let pid) = model.engineState, !model.stoppedByUser, !model.isEngineStopping {
            return MiriCLIConfig.encodeJSON(
                .object([
                    "version": .int(MiriCLIConfig.schemaVersion),
                    "status": .string("already_running"),
                    "engine_state": .string("running"),
                    "engine_pid": .int(Int(pid)),
                ]))
        }
        let stoppingPID: Int32? =
            if model.isEngineStopping, case .running(let pid) = model.engineState { pid } else { nil }
        let deadline = ContinuousClock.now + Self.lifecycleBudget
        model.start()
        if !model.startBlockers.isEmpty {
            let names = model.startBlockers.map(\.title).joined(separator: ", ")
            // Not interface text
            return Self.errorResponse(
                "Cannot start window management because setup blockers are active: \(names).")
        }
        await waitUntil(deadline: deadline) {
            if !self.model.startBlockers.isEmpty { return true }
            switch self.model.engineState {
            case .running(let pid):
                return !self.model.isEngineStopping && (stoppingPID == nil || pid != stoppingPID)
            case .failed:
                return true
            case .restarting, .stopped:
                return false
            }
        }
        if !model.startBlockers.isEmpty {
            let names = model.startBlockers.map(\.title).joined(separator: ", ")
            // Not interface text
            return Self.errorResponse(
                "Cannot start window management because setup blockers are active: \(names).")
        }
        switch model.engineState {
        case .running(let pid):
            let isFreshEngine = !model.isEngineStopping && (stoppingPID == nil || pid != stoppingPID)
            if isFreshEngine {
                await waitUntilEngineReady(deadline: deadline)
                return MiriCLIConfig.encodeJSON(
                    .object([
                        "version": .int(MiriCLIConfig.schemaVersion),
                        "status": .string("started"),
                        "engine_state": .string("running"),
                        "engine_pid": .int(Int(pid)),
                    ]))
            }
            return MiriCLIConfig.encodeJSON(
                .object([
                    "version": .int(MiriCLIConfig.schemaVersion),
                    "status": .string("starting"),
                    "engine_state": .string("restarting"),
                    "engine_pid": .null,
                ]))
        case .failed(let reason):
            // Not interface text
            return Self.errorResponse("Window management failed to start: \(reason)")
        case .restarting:
            return MiriCLIConfig.encodeJSON(
                .object([
                    "version": .int(MiriCLIConfig.schemaVersion),
                    "status": .string("starting"),
                    "engine_state": .string("restarting"),
                    "engine_pid": .null,
                ]))
        case .stopped:
            // Not interface text
            return Self.errorResponse("Window management did not start. Run 'miri status' to inspect setup checks.")
        }
    }

    private func handleStop() async -> AppControlResponse {
        if model.stoppedByUser && !model.engineState.isRunning && model.startBlockers.isEmpty {
            return MiriCLIConfig.encodeJSON(
                .object([
                    "version": .int(MiriCLIConfig.schemaVersion),
                    "status": .string("already_stopped"),
                    "engine_state": .string("stopped"),
                ]))
        }
        let deadline = ContinuousClock.now + Self.lifecycleBudget
        model.stop()
        await waitUntil(deadline: deadline) {
            !self.model.engineState.isRunning
        }
        let stillRunning = model.engineState.isRunning
        return MiriCLIConfig.encodeJSON(
            .object([
                "version": .int(MiriCLIConfig.schemaVersion),
                "status": .string(stillRunning ? "stopping" : "stopped"),
                "engine_state": .string(stillRunning ? "stopping" : Self.engineStateName(model.engineState)),
            ]))
    }

    private func handleRestart() async -> AppControlResponse {
        guard !model.isLicenseBlockingStart else {
            // Not interface text
            return Self.errorResponse("Miri requires an active license. Open Miri to activate.")
        }
        let previousPID: Int32? =
            if case .running(let pid) = model.engineState { pid } else { nil }
        let deadline = ContinuousClock.now + Self.lifecycleBudget
        model.restart()
        if !model.startBlockers.isEmpty {
            let names = model.startBlockers.map(\.title).joined(separator: ", ")
            // Not interface text
            return Self.errorResponse(
                "Cannot restart window management because setup blockers are active: \(names).")
        }
        await waitUntil(deadline: deadline) {
            if !self.model.startBlockers.isEmpty { return true }
            switch self.model.engineState {
            case .running(let pid):
                return !self.model.isEngineStopping && (previousPID == nil || pid != previousPID)
            case .failed:
                return true
            case .restarting, .stopped:
                return false
            }
        }
        if !model.startBlockers.isEmpty {
            let names = model.startBlockers.map(\.title).joined(separator: ", ")
            // Not interface text
            return Self.errorResponse(
                "Cannot restart window management because setup blockers are active: \(names).")
        }
        switch model.engineState {
        case .running(let pid):
            let isNewEngine = !model.isEngineStopping && (previousPID == nil || pid != previousPID)
            if isNewEngine {
                // Share the same total deadline so restart never outruns the client socket timeout.
                await waitUntilEngineReady(deadline: deadline)
                return MiriCLIConfig.encodeJSON(
                    .object([
                        "version": .int(MiriCLIConfig.schemaVersion),
                        "status": .string("restarted"),
                        "engine_state": .string("running"),
                        "engine_pid": .int(Int(pid)),
                    ]))
            }
            return MiriCLIConfig.encodeJSON(
                .object([
                    "version": .int(MiriCLIConfig.schemaVersion),
                    "status": .string("restarting"),
                    "engine_state": .string("restarting"),
                    "engine_pid": .null,
                ]))
        case .failed(let reason):
            // Not interface text
            return Self.errorResponse("Window management failed to restart: \(reason)")
        case .restarting:
            return MiriCLIConfig.encodeJSON(
                .object([
                    "version": .int(MiriCLIConfig.schemaVersion),
                    "status": .string("restarting"),
                    "engine_state": .string("restarting"),
                    "engine_pid": .null,
                ]))
        case .stopped:
            // Not interface text
            return Self.errorResponse(
                "Window management did not restart. Run 'miri status' to inspect setup checks.")
        }
    }

    private func handleQuit() -> AppControlDispatchResult {
        let response = MiriCLIConfig.encodeJSON(
            .object([
                "version": .int(MiriCLIConfig.schemaVersion),
                "status": .string("quitting"),
            ]))
        // Schedule termination strictly after the socket reply is flushed and closed.
        return AppControlDispatchResult(response, afterSend: requestQuit)
    }

    private func waitUntil(deadline: ContinuousClock.Instant, condition: () -> Bool) async {
        while !condition(), ContinuousClock.now < deadline {
            // Poll: EngineSupervisor transitions asynchronously via child exit callbacks with no completion hook.
            try? await Task.sleep(for: Self.lifecyclePollStep)
        }
    }

    private func waitUntilEngineReady(deadline: ContinuousClock.Instant) async {
        while ContinuousClock.now < deadline {
            guard model.engineState.isRunning, !model.isEngineStopping else { return }
            let remaining = deadline - ContinuousClock.now
            guard remaining > .zero else { return }
            let probeTimeout = min(remaining, Self.readinessProbeTimeout)
            do {
                _ = try await model.engineClient.queryState(timeout: probeTimeout)
                return
            } catch {
                guard ContinuousClock.now < deadline else { return }
                // Poll: wait briefly until the engine binds its Mach service.
                try? await Task.sleep(for: Self.lifecyclePollStep)
            }
        }
    }

    // MARK: - App UI

    private func handleOpen(_ target: AppControlOpenTarget) -> AppControlResponse {
        switch target {
        case .findWindow:
            guard !model.isLicenseBlockingStart else {
                // Not interface text
                return Self.errorResponse("Miri requires an active license. Open Miri to activate.")
            }
            guard model.engineState.isRunning else {
                return Self.errorResponse(MiriCLI.notManagingWindowsMessage)
            }
            presenter.windowPicker.present()
            return MiriCLIConfig.encodeJSON(
                .object([
                    "version": .int(MiriCLIConfig.schemaVersion),
                    "opened": .string("find_window"),
                ]))
        case .cheatSheet:
            guard !model.isLicenseBlockingStart else {
                // Not interface text
                return Self.errorResponse("Miri requires an active license. Open Miri to activate.")
            }
            guard model.engineState.isRunning else {
                return Self.errorResponse(MiriCLI.notManagingWindowsMessage)
            }
            if model.cheatSheet?.isVisible != true {
                model.toggleCheatSheet()
            }
            return MiriCLIConfig.encodeJSON(
                .object([
                    "version": .int(MiriCLIConfig.schemaVersion),
                    "opened": .string("cheat_sheet"),
                ]))
        case .diagnostics:
            guard !model.isLicenseBlockingStart else {
                // Not interface text
                return Self.errorResponse("Miri requires an active license. Open Miri to activate.")
            }
            presenter.show(.diagnostics)
            return MiriCLIConfig.encodeJSON(
                .object([
                    "version": .int(MiriCLIConfig.schemaVersion),
                    "opened": .string("diagnostics"),
                ]))
        case .settings(let page):
            if model.isLicenseBlockingStart {
                if page == .license {
                    presenter.show(.licenseGate)
                    return MiriCLIConfig.encodeJSON(
                        .object([
                            "version": .int(MiriCLIConfig.schemaVersion),
                            "opened": .string("license_gate"),
                        ]))
                }
                // Not interface text
                return Self.errorResponse(
                    "Miri requires an active license. Run 'miri open settings license' or open Miri to activate.")
            }
            if let page {
                presenter.showSettings(Self.settingsTab(for: page))
                return MiriCLIConfig.encodeJSON(
                    .object([
                        "version": .int(MiriCLIConfig.schemaVersion),
                        "opened": .string("settings"),
                        "page": .string(page.rawValue),
                    ]))
            }
            presenter.show(.settings)
            return MiriCLIConfig.encodeJSON(
                .object([
                    "version": .int(MiriCLIConfig.schemaVersion),
                    "opened": .string("settings"),
                    "page": .string(Self.controlPage(for: model.settingsPage).rawValue),
                ]))
        }
    }

    // MARK: - Settings

    private var updaterState: MiriCLIUpdaterState {
        MiriCLIUpdaterState(
            supported: model.updater.supportsSparkle,
            autoCheckUpdates: model.updater.automaticallyChecksForUpdates,
            autoInstallUpdates: model.updater.automaticallyDownloadsUpdates)
    }

    private func handleSettingsList() -> AppControlResponse {
        MiriCLIConfig.encodeJSON(
            MiriCLIConfig.settingsListJSON(
                settings: model.settings,
                updater: updaterState,
                configPath: model.paths.configuration.path,
                appliedLive: true,
                configurationIssue: model.configurationIssue))
    }

    private func handleSettingsGet(_ rawKey: String) -> AppControlResponse {
        guard let key = MiriCLISettingKey.parse(rawKey) else {
            return .failure(exitCode: MiriCLI.exitUsageError, stderr: MiriCLIConfig.unknownSettingMessage(rawKey))
        }
        return MiriCLIConfig.encodeJSON(
            MiriCLIConfig.settingGetJSON(
                key: key,
                settings: model.settings,
                updater: updaterState,
                configurationIssue: model.configurationIssue))
    }

    private func handleSettingsSet(_ rawKey: String, value rawValue: String) -> AppControlResponse {
        guard let key = MiriCLISettingKey.parse(rawKey) else {
            return .failure(exitCode: MiriCLI.exitUsageError, stderr: MiriCLIConfig.unknownSettingMessage(rawKey))
        }
        if key.isUpdaterSetting {
            let enabled: Bool
            do {
                enabled = try MiriCLISettingKey.parseBool(rawValue, key: key.rawValue)
            } catch {
                return Self.errorResponse(error.message, exitCode: MiriCLI.exitUsageError)
            }
            guard model.updater.supportsSparkle else {
                // Not interface text
                return Self.errorResponse("'\(key.rawValue)' is only available on direct DMG release builds.")
            }
            let before = key.readJSONValue(from: model.settings, updater: updaterState)
            switch key {
            case .autoCheckUpdates: model.updater.setAutomaticallyChecksForUpdates(enabled)
            case .autoInstallUpdates: model.updater.setAutomaticallyDownloadsUpdates(enabled)
            default: break
            }
            let after = key.readJSONValue(from: model.settings, updater: updaterState)
            return MiriCLIConfig.encodeJSON(
                MiriCLIConfig.settingMutationJSON(
                    key: key, value: after, changed: before != after, appliedLive: true))
        }

        var candidate = model.settings
        do {
            try key.apply(rawValue, to: &candidate)
        } catch {
            return Self.errorResponse(error.message, exitCode: MiriCLI.exitUsageError)
        }

        if let feature = Self.screenRecordingFeature(for: key) {
            let wantsEnabled = candidate[keyPath: feature.keyPath]
            if wantsEnabled && !SetupProbe.screenRecordingGranted {
                // Not interface text
                return Self.errorResponse(
                    "Screen Recording permission is required to enable '\(key.rawValue)'. Grant permission in System Settings > Privacy & Security > Screen & System Audio Recording or toggle it in Settings > Layout."
                )
            }
            // Permission is already granted (or feature is being disabled), so update tracker state without prompting.
            _ = model.screenRecordingTracker.recordToggle(feature, wanted: wantsEnabled, granted: wantsEnabled)
        }

        let before = model.settings
        let changed = candidate != before
        if changed {
            let saved: Bool
            if key == .launchAtLogin {
                saved = model.setLaunchAtLogin(candidate.launchAtLogin)
            } else {
                saved = model.update { $0 = candidate }
            }
            guard saved else {
                // Not interface text
                return Self.errorResponse(model.configurationIssue?.description ?? "Could not save setting.")
            }
        }
        return MiriCLIConfig.encodeJSON(
            MiriCLIConfig.settingMutationJSON(
                key: key,
                value: key.readJSONValue(from: model.settings, updater: updaterState),
                changed: changed,
                appliedLive: true,
                extra: settingMutationExtras(for: key)))
    }

    private func handleSettingsReset(_ rawKey: String?) -> AppControlResponse {
        if let rawKey {
            guard let key = MiriCLISettingKey.parse(rawKey) else {
                return .failure(exitCode: MiriCLI.exitUsageError, stderr: MiriCLIConfig.unknownSettingMessage(rawKey))
            }
            if key.isUpdaterSetting {
                guard model.updater.supportsSparkle else {
                    // Not interface text
                    return Self.errorResponse("'\(key.rawValue)' is only available on direct DMG release builds.")
                }
                let before = key.readJSONValue(from: model.settings, updater: updaterState)
                switch key {
                case .autoCheckUpdates: model.updater.setAutomaticallyChecksForUpdates(true)
                case .autoInstallUpdates: model.updater.setAutomaticallyDownloadsUpdates(false)
                default: break
                }
                let after = key.readJSONValue(from: model.settings, updater: updaterState)
                return MiriCLIConfig.encodeJSON(
                    MiriCLIConfig.settingMutationJSON(
                        key: key, value: after, changed: before != after, appliedLive: true))
            }
            var candidate = model.settings
            key.reset(in: &candidate)
            if let feature = Self.screenRecordingFeature(for: key) {
                let wantsEnabled = candidate[keyPath: feature.keyPath]
                _ = model.screenRecordingTracker.recordToggle(feature, wanted: wantsEnabled, granted: wantsEnabled)
            }
            let changed = candidate != model.settings
            if changed {
                let saved: Bool
                if key == .launchAtLogin {
                    saved = model.setLaunchAtLogin(candidate.launchAtLogin)
                } else {
                    saved = model.update { $0 = candidate }
                }
                guard saved else {
                    // Not interface text
                    return Self.errorResponse(model.configurationIssue?.description ?? "Could not reset setting.")
                }
            }
            return MiriCLIConfig.encodeJSON(
                MiriCLIConfig.settingMutationJSON(
                    key: key,
                    value: key.readJSONValue(from: model.settings, updater: updaterState),
                    changed: changed,
                    appliedLive: true,
                    extra: settingMutationExtras(for: key)))
        }

        let defaults = MiriSettings()
        let launchChanged = model.settings.launchAtLogin != defaults.launchAtLogin
        var changed = model.settings != defaults
        if changed {
            _ = model.screenRecordingTracker.recordToggle(.sharedEdgeSlices, wanted: false, granted: false)
            _ = model.screenRecordingTracker.recordToggle(.slideWindowPictures, wanted: false, granted: false)
            guard model.update({ $0 = defaults }) else {
                // Not interface text
                return Self.errorResponse(model.configurationIssue?.description ?? "Could not reset settings.")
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
        return MiriCLIConfig.encodeJSON(
            .object([
                "version": .int(MiriCLIConfig.schemaVersion),
                "changed": .bool(changed),
                "applied_live": .bool(true),
            ]))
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
        default:
            return [:]
        }
    }

    // MARK: - Window Rules

    private func handleRulesList() -> AppControlResponse {
        guard let rules = model.windowRules else {
            // Not interface text
            return Self.errorResponse(model.configurationIssue?.description ?? "Could not read configuration.")
        }
        return MiriCLIConfig.encodeJSON(MiriCLIConfig.rulesListJSON(rules))
    }

    private func handleRulesAdd(_ mutation: AppControlRuleMutation) -> AppControlResponse {
        guard let existingRules = model.windowRules else {
            // Not interface text
            return Self.errorResponse(model.configurationIssue?.description ?? "Could not read configuration.")
        }
        let rule: WindowRule
        do {
            rule = try MiriCLIConfig.buildNewRule(from: mutation)
        } catch {
            return Self.errorResponse(error.message, exitCode: MiriCLI.exitUsageError)
        }
        let beforeIDs = Set(existingRules.rules.map(\.id))
        guard model.saveWindowRule(rule),
            let created = model.windowRules?.rules.first(where: { !beforeIDs.contains($0.id) })
        else {
            // Not interface text
            return Self.errorResponse(model.configurationIssue?.description ?? "Could not save window rule.")
        }
        return MiriCLIConfig.encodeJSON(
            .object([
                "version": .int(MiriCLIConfig.schemaVersion),
                "applied_live": .bool(true),
                "rule": MiriCLIConfig.ruleJSON(created, managed: true),
            ]))
    }

    private func handleRulesUpdate(id: String, mutation: AppControlRuleMutation) -> AppControlResponse {
        guard let rules = model.windowRules else {
            // Not interface text
            return Self.errorResponse(model.configurationIssue?.description ?? "Could not read configuration.")
        }
        guard let existing = rules.rules.first(where: { $0.id == id }) else {
            // Not interface text
            return Self.errorResponse("Window rule '\(id)' was not found. Run 'miri rules list' to inspect IDs.")
        }
        let updated: WindowRule
        do {
            updated = try MiriCLIConfig.buildUpdatedRule(existing: existing, mutation: mutation)
        } catch {
            return Self.errorResponse(error.message, exitCode: MiriCLI.exitUsageError)
        }
        guard model.saveWindowRule(updated) else {
            // Not interface text
            return Self.errorResponse(model.configurationIssue?.description ?? "Could not update window rule.")
        }
        let saved = model.windowRules?.rules.first(where: { $0.id == id }) ?? updated
        return MiriCLIConfig.encodeJSON(
            .object([
                "version": .int(MiriCLIConfig.schemaVersion),
                "applied_live": .bool(true),
                "rule": MiriCLIConfig.ruleJSON(saved, managed: true),
            ]))
    }

    private func handleRulesRemove(id: String) -> AppControlResponse {
        guard let rules = model.windowRules else {
            // Not interface text
            return Self.errorResponse(model.configurationIssue?.description ?? "Could not read configuration.")
        }
        guard rules.rules.contains(where: { $0.id == id }) else {
            // Not interface text
            return Self.errorResponse("Window rule '\(id)' was not found. Run 'miri rules list' to inspect IDs.")
        }
        guard model.removeWindowRule(id: id) else {
            // Not interface text
            return Self.errorResponse(model.configurationIssue?.description ?? "Could not remove window rule.")
        }
        return MiriCLIConfig.encodeJSON(
            .object([
                "version": .int(MiriCLIConfig.schemaVersion),
                "removed_id": .string(id),
                "applied_live": .bool(true),
            ]))
    }

    private func handleRulesMove(id: String, offset: Int) -> AppControlResponse {
        guard offset != 0 else {
            // Not interface text
            return Self.errorResponse("Move offset must be a non-zero integer.", exitCode: MiriCLI.exitUsageError)
        }
        guard let rules = model.windowRules else {
            // Not interface text
            return Self.errorResponse(model.configurationIssue?.description ?? "Could not read configuration.")
        }
        guard rules.rules.contains(where: { $0.id == id }) else {
            // Not interface text
            return Self.errorResponse("Window rule '\(id)' was not found. Run 'miri rules list' to inspect IDs.")
        }
        let changed = rules.moveTargetIndex(for: id, offset: offset) != nil
        if changed {
            guard model.moveWindowRule(id: id, offset: offset) else {
                // Not interface text
                return Self.errorResponse(model.configurationIssue?.description ?? "Could not move window rule.")
            }
        }
        return MiriCLIConfig.encodeJSON(
            .object([
                "version": .int(MiriCLIConfig.schemaVersion),
                "id": .string(id),
                "changed": .bool(changed),
                "applied_live": .bool(true),
                "rules": .array((model.windowRules?.rules ?? []).map { MiriCLIConfig.ruleJSON($0, managed: true) }),
            ]))
    }

    // MARK: - Shortcuts

    private func handleShortcutsList() -> AppControlResponse {
        guard let shortcuts = model.shortcuts else {
            // Not interface text
            return Self.errorResponse(model.configurationIssue?.description ?? "Could not read configuration.")
        }
        return MiriCLIConfig.encodeJSON(MiriCLIConfig.shortcutsListJSON(shortcuts))
    }

    private func handleShortcutsMutation(
        rawAction: String,
        rawChord: String,
        move: Bool,
        allowSystemConflict: Bool
    ) -> AppControlResponse {
        guard let shortcuts = model.shortcuts else {
            // Not interface text
            return Self.errorResponse(model.configurationIssue?.description ?? "Could not read configuration.")
        }
        guard let action = MiriCLIConfig.parseShortcutAction(rawAction) else {
            return .failure(exitCode: MiriCLI.exitUsageError, stderr: MiriCLIConfig.unknownActionMessage(rawAction))
        }
        let chord: Chord
        do {
            chord = try MiriCLIConfig.parseShortcutChord(rawChord, layout: model.keyLayout)
        } catch {
            return Self.errorResponse(error.message, exitCode: MiriCLI.exitUsageError)
        }

        if let rejection = shortcuts.rejection(adding: chord, to: action) {
            switch rejection {
            case .alreadyAssigned:
                return MiriCLIConfig.encodeJSON(
                    .object([
                        "version": .int(MiriCLIConfig.schemaVersion),
                        "action": .string(MiriCLIConfig.actionIdentifier(for: action)),
                        "chord": .string(chord.description),
                        "chords": .array(shortcuts.chords(for: action).map { .string($0.description) }),
                        "changed": .bool(false),
                        "applied_live": .bool(true),
                    ]))
            case .usedBy(let owner):
                if move, let ownerAction = owner.action {
                    let outcome = model.moveShortcut(
                        chord, from: ownerAction, to: action, allowingSystemConflict: allowSystemConflict)
                    return formatShortcutOutcome(
                        outcome, action: action, chord: chord, movedFrom: ownerAction)
                }
                let detail = MiriCLIConfig.formatShortcutRejection(
                    rejection, chord: chord, targetAction: action)
                return Self.errorResponse(detail)
            }
        }

        let outcome = model.addShortcut(chord, to: action, allowingSystemConflict: allowSystemConflict)
        return formatShortcutOutcome(outcome, action: action, chord: chord, movedFrom: nil)
    }

    private func formatShortcutOutcome(
        _ outcome: AppModel.ShortcutAddOutcome,
        action: ShortcutAction,
        chord: Chord,
        movedFrom: ShortcutAction?
    ) -> AppControlResponse {
        switch outcome {
        case .added:
            var payload: [String: MiriCLIJSON] = [
                "version": .int(MiriCLIConfig.schemaVersion),
                "action": .string(MiriCLIConfig.actionIdentifier(for: action)),
                "chord": .string(chord.description),
                "chords": .array((model.shortcuts?.chords(for: action) ?? []).map { .string($0.description) }),
                "changed": .bool(true),
                "applied_live": .bool(true),
            ]
            if let movedFrom {
                payload["moved_from"] = .string(MiriCLIConfig.actionIdentifier(for: movedFrom))
            }
            return MiriCLIConfig.encodeJSON(.object(payload))
        case .rejected(let rejection):
            let detail = MiriCLIConfig.formatShortcutRejection(
                rejection, chord: chord, targetAction: action)
            return Self.errorResponse(detail)
        case .systemConflict(let conflict):
            // Not interface text
            return Self.errorResponse(
                "Shortcut '\(chord.description)' conflicts with macOS shortcut '\(conflict.name)'. Re-run with --allow-system-conflict to override."
            )
        case .failed:
            // Not interface text
            return Self.errorResponse(model.configurationIssue?.description ?? "Could not save shortcut.")
        }
    }

    private func handleShortcutsRemove(rawAction: String, rawChord: String) -> AppControlResponse {
        guard let shortcuts = model.shortcuts else {
            // Not interface text
            return Self.errorResponse(model.configurationIssue?.description ?? "Could not read configuration.")
        }
        guard let action = MiriCLIConfig.parseShortcutAction(rawAction) else {
            return .failure(exitCode: MiriCLI.exitUsageError, stderr: MiriCLIConfig.unknownActionMessage(rawAction))
        }
        let chord: Chord
        do {
            chord = try MiriCLIConfig.parseShortcutChord(rawChord, layout: model.keyLayout)
        } catch {
            return Self.errorResponse(error.message, exitCode: MiriCLI.exitUsageError)
        }
        let matching = shortcuts.chords(for: action).filter { model.keyLayout.conflicts($0, chord) }
        for existing in matching {
            guard case .added = model.removeShortcut(existing, from: action) else {
                // Not interface text
                return Self.errorResponse(model.configurationIssue?.description ?? "Could not remove shortcut.")
            }
        }
        let updatedChords = model.shortcuts?.chords(for: action).map(\.description) ?? []
        return MiriCLIConfig.encodeJSON(
            .object([
                "version": .int(MiriCLIConfig.schemaVersion),
                "action": .string(MiriCLIConfig.actionIdentifier(for: action)),
                "chords": .array(updatedChords.map(MiriCLIJSON.string)),
                "changed": .bool(!matching.isEmpty),
                "applied_live": .bool(true),
            ]))
    }

    private func handleShortcutExclusion(rawChord: String, bundleID: String, adding: Bool) -> AppControlResponse {
        guard let shortcuts = model.shortcuts else {
            // Not interface text
            return Self.errorResponse(model.configurationIssue?.description ?? "Could not read configuration.")
        }
        let trimmedBundle = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBundle.isEmpty else {
            // Not interface text
            return Self.errorResponse("Bundle ID cannot be empty.", exitCode: MiriCLI.exitUsageError)
        }
        let chord: Chord
        do {
            chord = try MiriCLIConfig.parseShortcutChord(rawChord, layout: model.keyLayout)
        } catch {
            return Self.errorResponse(error.message, exitCode: MiriCLI.exitUsageError)
        }
        if adding, shortcuts.owner(of: chord) == nil {
            // Not interface text
            return Self.errorResponse(
                "Shortcut '\(chord.description)' is not assigned to any action. Assign it with 'miri shortcuts add <action> \(chord.description)' before excluding an app."
            )
        }
        let before = shortcuts.excludedApps(for: chord)
        let alreadyExcluded = before.contains(trimmedBundle)
        let changed = adding ? !alreadyExcluded : alreadyExcluded
        if changed {
            let outcome =
                adding
                ? model.addShortcutExclusion(trimmedBundle, for: chord)
                : model.removeShortcutExclusion(trimmedBundle, for: chord)
            guard case .added = outcome else {
                // Not interface text
                return Self.errorResponse(
                    model.configurationIssue?.description ?? "Could not update shortcut exclusion.")
            }
        }
        let after = model.shortcuts?.excludedApps(for: chord) ?? before
        return MiriCLIConfig.encodeJSON(
            .object([
                "version": .int(MiriCLIConfig.schemaVersion),
                "chord": .string(chord.description),
                "bundle_id": .string(trimmedBundle),
                "excluded_apps": .array(after.map(MiriCLIJSON.string)),
                "changed": .bool(after != before),
                "applied_live": .bool(true),
            ]))
    }

    private func handleShortcutsReset() -> AppControlResponse {
        guard model.shortcuts != nil else {
            // Not interface text
            return Self.errorResponse(model.configurationIssue?.description ?? "Could not read configuration.")
        }
        guard case .added = model.resetShortcuts() else {
            // Not interface text
            return Self.errorResponse(model.configurationIssue?.description ?? "Could not reset shortcuts.")
        }
        return MiriCLIConfig.encodeJSON(
            .object([
                "version": .int(MiriCLIConfig.schemaVersion),
                "reset": .bool(true),
                "applied_live": .bool(true),
            ]))
    }

    // MARK: - Helpers

    private static func errorResponse(_ message: String, exitCode: Int32 = MiriCLI.exitRuntimeError)
        -> AppControlResponse
    {
        // Not interface text
        .failure(exitCode: exitCode, stderr: "Error: \(message)\n")
    }

    private static func screenRecordingFeature(for key: MiriCLISettingKey) -> ScreenRecordingFeature? {
        switch key {
        case .sharedEdgeSlices: .sharedEdgeSlices
        case .slideWindowPictures: .slideWindowPictures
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
