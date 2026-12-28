import AppKit
import MiriCore

/// Dispatches local `miri` CLI control requests onto `AppModel` and `WindowPresenter` on the main actor.
@MainActor
final class AppControlHandler {
    private let model: AppModel
    private let presenter: WindowPresenter
    private let requestQuit: () -> Void

    init(
        model: AppModel,
        presenter: WindowPresenter,
        requestQuit: @escaping () -> Void = {
            RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        }
    ) {
        self.model = model
        self.presenter = presenter
        self.requestQuit = requestQuit
    }

    func handle(_ request: AppControlRequest) -> AppControlResponse {
        switch request {
        case .status:
            return handleStatus()
        case .start:
            return handleStart()
        case .stop:
            return handleStop()
        case .restart:
            return handleRestart()
        case .quit:
            return handleQuit()
        case .open(let target):
            return handleOpen(target)
        case .settingsList:
            return handleSettingsList()
        case .settingsGet(let key):
            return handleSettingsGet(key)
        case .settingsSet(let key, let value):
            return handleSettingsSet(key, value: value)
        case .settingsReset(let key):
            return handleSettingsReset(key)
        case .rulesList:
            return handleRulesList()
        case .rulesAdd(let mutation):
            return handleRulesAdd(mutation)
        case .rulesUpdate(let id, let mutation):
            return handleRulesUpdate(id: id, mutation: mutation)
        case .rulesRemove(let id):
            return handleRulesRemove(id: id)
        case .rulesMove(let id, let offset):
            return handleRulesMove(id: id, offset: offset)
        case .shortcutsList:
            return handleShortcutsList()
        case .shortcutsAdd(let action, let chord, let allowSystemConflict):
            return handleShortcutsMutation(
                rawAction: action, rawChord: chord, move: false, allowSystemConflict: allowSystemConflict)
        case .shortcutsMove(let action, let chord, let allowSystemConflict):
            return handleShortcutsMutation(
                rawAction: action, rawChord: chord, move: true, allowSystemConflict: allowSystemConflict)
        case .shortcutsRemove(let action, let chord):
            return handleShortcutsRemove(rawAction: action, rawChord: chord)
        case .shortcutsExclude(let chord, let bundleID):
            return handleShortcutExclusion(rawChord: chord, bundleID: bundleID, adding: true)
        case .shortcutsUnexclude(let chord, let bundleID):
            return handleShortcutExclusion(rawChord: chord, bundleID: bundleID, adding: false)
        case .shortcutsReset:
            return handleShortcutsReset()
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

    private func handleStart() -> AppControlResponse {
        guard !model.isLicenseBlockingStart else {
            // Not interface text
            return .failure(stderr: "Error: Miri requires an active license. Open Miri to activate.\n")
        }
        if model.engineState.isRunning && !model.stoppedByUser {
            return MiriCLIConfig.encodeJSON(
                .object([
                    "version": .int(MiriCLIConfig.schemaVersion),
                    "status": .string("already_running"),
                    "engine_state": .string("running"),
                ]))
        }
        model.start()
        if !model.startBlockers.isEmpty {
            let names = model.startBlockers.map(\.title).joined(separator: ", ")
            // Not interface text
            return .failure(
                stderr: "Error: Cannot start window management because setup blockers are active: \(names).\n")
        }
        let stateName = Self.engineStateName(model.engineState)
        return MiriCLIConfig.encodeJSON(
            .object([
                "version": .int(MiriCLIConfig.schemaVersion),
                "status": .string("started"),
                "engine_state": .string(stateName),
            ]))
    }

    private func handleStop() -> AppControlResponse {
        if model.stoppedByUser && !model.engineState.isRunning && model.startBlockers.isEmpty {
            return MiriCLIConfig.encodeJSON(
                .object([
                    "version": .int(MiriCLIConfig.schemaVersion),
                    "status": .string("already_stopped"),
                    "engine_state": .string("stopped"),
                ]))
        }
        model.stop()
        return MiriCLIConfig.encodeJSON(
            .object([
                "version": .int(MiriCLIConfig.schemaVersion),
                "status": .string("stopped"),
                "engine_state": .string(Self.engineStateName(model.engineState)),
            ]))
    }

    private func handleRestart() -> AppControlResponse {
        guard !model.isLicenseBlockingStart else {
            // Not interface text
            return .failure(stderr: "Error: Miri requires an active license. Open Miri to activate.\n")
        }
        model.restart()
        if !model.startBlockers.isEmpty {
            let names = model.startBlockers.map(\.title).joined(separator: ", ")
            // Not interface text
            return .failure(
                stderr: "Error: Cannot restart window management because setup blockers are active: \(names).\n")
        }
        return MiriCLIConfig.encodeJSON(
            .object([
                "version": .int(MiriCLIConfig.schemaVersion),
                "status": .string("restarted"),
                "engine_state": .string(Self.engineStateName(model.engineState)),
            ]))
    }

    private func handleQuit() -> AppControlResponse {
        requestQuit()
        return MiriCLIConfig.encodeJSON(
            .object([
                "version": .int(MiriCLIConfig.schemaVersion),
                "status": .string("quitting"),
            ]))
    }

    // MARK: - App UI

    private func handleOpen(_ target: AppControlOpenTarget) -> AppControlResponse {
        switch target {
        case .findWindow:
            guard !model.isLicenseBlockingStart else {
                // Not interface text
                return .failure(stderr: "Error: Miri requires an active license. Open Miri to activate.\n")
            }
            presenter.windowPicker.show()
            return MiriCLIConfig.encodeJSON(
                .object([
                    "version": .int(MiriCLIConfig.schemaVersion),
                    "opened": .string("find_window"),
                ]))
        case .cheatSheet:
            guard !model.isLicenseBlockingStart else {
                // Not interface text
                return .failure(stderr: "Error: Miri requires an active license. Open Miri to activate.\n")
            }
            guard model.engineState.isRunning else {
                // Not interface text
                return .failure(stderr: "Error: \(MiriCLI.notManagingWindowsMessage)\n")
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
            presenter.show(.diagnostics)
            return MiriCLIConfig.encodeJSON(
                .object([
                    "version": .int(MiriCLIConfig.schemaVersion),
                    "opened": .string("diagnostics"),
                ]))
        case .settings(let page):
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
                appliedLive: true))
    }

    private func handleSettingsGet(_ rawKey: String) -> AppControlResponse {
        guard let key = MiriCLISettingKey.parse(rawKey) else {
            return .failure(exitCode: MiriCLI.exitUsageError, stderr: MiriCLIConfig.unknownSettingMessage(rawKey))
        }
        return MiriCLIConfig.encodeJSON(
            MiriCLIConfig.settingGetJSON(key: key, settings: model.settings, updater: updaterState))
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
                // Not interface text
                return .failure(exitCode: MiriCLI.exitUsageError, stderr: "Error: \(error.message)\n")
            }
            guard model.updater.supportsSparkle else {
                // Not interface text
                return .failure(
                    stderr: "Error: '\(key.rawValue)' is only available on direct DMG release builds.\n")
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
            // Not interface text
            return .failure(exitCode: MiriCLI.exitUsageError, stderr: "Error: \(error.message)\n")
        }

        if key.requiresScreenRecording {
            let wantsEnabled =
                (key == .sharedEdgeSlices && candidate.sharedEdgeSlices)
                || (key == .slideWindowPictures && candidate.slideWindowPictures)
            if wantsEnabled && !SetupProbe.screenRecordingGranted {
                // Not interface text
                return .failure(
                    stderr:
                        "Error: Screen Recording permission is required to enable '\(key.rawValue)'. Grant permission in System Settings > Privacy & Security > Screen & System Audio Recording or toggle it in Settings > Layout.\n"
                )
            }
        }

        let before = model.settings
        let changed = candidate != before
        if changed {
            if key == .launchAtLogin {
                model.setLaunchAtLogin(candidate.launchAtLogin)
            } else {
                model.update { $0 = candidate }
            }
            if let issue = model.configurationIssue, model.settings != candidate {
                // Not interface text
                return .failure(stderr: "Error: \(issue.description)\n")
            }
        }
        return MiriCLIConfig.encodeJSON(
            MiriCLIConfig.settingMutationJSON(
                key: key,
                value: key.readJSONValue(from: model.settings, updater: updaterState),
                changed: changed,
                appliedLive: true))
    }

    private func handleSettingsReset(_ rawKey: String?) -> AppControlResponse {
        if let rawKey {
            guard let key = MiriCLISettingKey.parse(rawKey) else {
                return .failure(exitCode: MiriCLI.exitUsageError, stderr: MiriCLIConfig.unknownSettingMessage(rawKey))
            }
            if key.isUpdaterSetting {
                guard model.updater.supportsSparkle else {
                    // Not interface text
                    return .failure(
                        stderr: "Error: '\(key.rawValue)' is only available on direct DMG release builds.\n")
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
            let changed = candidate != model.settings
            if changed {
                if key == .launchAtLogin {
                    model.setLaunchAtLogin(candidate.launchAtLogin)
                } else {
                    model.update { $0 = candidate }
                }
                if let issue = model.configurationIssue, model.settings != candidate {
                    // Not interface text
                    return .failure(stderr: "Error: \(issue.description)\n")
                }
            }
            return MiriCLIConfig.encodeJSON(
                MiriCLIConfig.settingMutationJSON(
                    key: key,
                    value: key.readJSONValue(from: model.settings, updater: updaterState),
                    changed: changed,
                    appliedLive: true))
        }

        let defaults = MiriSettings()
        let launchChanged = model.settings.launchAtLogin != defaults.launchAtLogin
        var changed = model.settings != defaults
        if changed {
            model.update { $0 = defaults }
            if launchChanged {
                model.syncLoginItem()
            }
            if let issue = model.configurationIssue, model.settings != defaults {
                return Self.errorResponse(issue.description)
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
        model.saveWindowRule(rule)
        guard let created = model.windowRules?.rules.first(where: { !beforeIDs.contains($0.id) }) else {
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
        model.saveWindowRule(updated)
        if let issue = model.configurationIssue, model.windowRules?.rules.first(where: { $0.id == id }) != updated {
            return Self.errorResponse(issue.description)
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
        model.removeWindowRule(id: id)
        if model.windowRules?.rules.contains(where: { $0.id == id }) == true {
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
        guard let rules = model.windowRules else {
            // Not interface text
            return Self.errorResponse(model.configurationIssue?.description ?? "Could not read configuration.")
        }
        guard let index = rules.rules.firstIndex(where: { $0.id == id }) else {
            // Not interface text
            return Self.errorResponse("Window rule '\(id)' was not found. Run 'miri rules list' to inspect IDs.")
        }
        let target = index + offset
        let changed = rules.rules.indices.contains(target) && target != index
        if changed {
            model.moveWindowRule(id: id, offset: offset)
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
            model.removeShortcut(existing, from: action)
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
        let before = shortcuts.excludedApps(for: chord)
        let alreadyExcluded = before.contains(trimmedBundle)
        let changed = adding ? !alreadyExcluded : alreadyExcluded
        if changed {
            if adding {
                model.addShortcutExclusion(trimmedBundle, for: chord)
            } else {
                model.removeShortcutExclusion(trimmedBundle, for: chord)
            }
        }
        let after = model.shortcuts?.excludedApps(for: chord) ?? before
        return MiriCLIConfig.encodeJSON(
            .object([
                "version": .int(MiriCLIConfig.schemaVersion),
                "chord": .string(chord.description),
                "bundle_id": .string(trimmedBundle),
                "excluded_apps": .array(after.map(MiriCLIJSON.string)),
                "changed": .bool(changed),
                "applied_live": .bool(true),
            ]))
    }

    private func handleShortcutsReset() -> AppControlResponse {
        guard model.shortcuts != nil else {
            // Not interface text
            return Self.errorResponse(model.configurationIssue?.description ?? "Could not read configuration.")
        }
        model.resetShortcuts()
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
            "blocks_start": .bool(check.blocksStart),
            "detail": detail.map(MiriCLIJSON.string) ?? .null,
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
