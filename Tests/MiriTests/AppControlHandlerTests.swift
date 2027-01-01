import Foundation
import Synchronization
import Testing

@testable import Miri
@testable import MiriCore

@Suite struct AppControlHandlerTests {
    private final class QuitFlag: Sendable {
        let requested = Mutex(false)
    }

    private func makeIsolatedHandler(licenseEnforced: Bool = false, screenRecordingGranted: Bool = true) throws -> (
        handler: AppControlHandler,
        model: AppModel,
        tempDir: URL,
        suiteName: String,
        quitFlag: QuitFlag
    ) {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "miri-handler-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let suiteName = "io.github.samanyudas.miri.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.set(true, forKey: "managementStopped")

        let licenseConfig = LicenseConfiguration(
            environment: .sandbox,
            clientAPIKey: licenseEnforced ? "test-client-key" : nil,
            productID: nil,
            enforcementActive: licenseEnforced)
        let model = AppModel(
            startUpdater: false,
            supportDirectory: tempDir,
            defaults: defaults,
            licenseConfiguration: licenseConfig,
            enableGlobalHotKeys: false)
        model.reloadConfiguration(syncLoginItemIfChanged: false)
        let presenter = WindowPresenter(model: model)
        let quitFlag = QuitFlag()
        let handler = AppControlHandler(
            model: model,
            presenter: presenter,
            screenRecordingGranted: { screenRecordingGranted },
            requestQuit: { quitFlag.requested.withLock { $0 = true } })
        return (handler, model, tempDir, suiteName, quitFlag)
    }

    /// A dock that is always shown must not open with the desktops of the engine before a restart.
    @Test func aStoppedEngineTakesItsDesktopsOutOfTheDock() throws {
        let fixture = try makeIsolatedHandler()
        defer {
            try? FileManager.default.removeItem(at: fixture.tempDir)
            UserDefaults.standard.removePersistentDomain(forName: fixture.suiteName)
        }
        let dock = MiriDockController(model: fixture.model)
        dock.latestSnapshot = MiriDockSnapshot(
            displayId: 9, nativeWorkspaceId: 1, focusedWindowId: nil, columns: [], visibleColumnRange: nil,
            desktops: [
                VirtualDesktop(number: 1, isInView: false, isEmpty: false),
                VirtualDesktop(number: 2, isInView: true, isEmpty: true),
            ])
        dock.commitLatestSnapshotToView()
        #expect(dock.state.snapshot.hasContent)
        // The model does not run an engine, so this is the same path as a stop.
        dock.sync()
        #expect(!dock.latestSnapshot.hasContent)
        #expect(!dock.state.snapshot.hasContent)
    }

    @Test func handlesStatusSettingsRulesShortcutsOpenStartFailureStopAndDeferredQuit() async throws {
        let fixture = try makeIsolatedHandler()
        defer {
            try? FileManager.default.removeItem(at: fixture.tempDir)
            UserDefaults.standard.removePersistentDomain(forName: fixture.suiteName)
        }
        let handler = fixture.handler

        // Status reports app running, stopped engine, and isolated config path.
        let statusRes = await handler.handle(.status).response
        #expect(statusRes.exitCode == 0)
        let statusObj = try #require(
            try JSONSerialization.jsonObject(with: Data(statusRes.stdout.utf8)) as? [String: Any])
        #expect(statusObj["app_running"] as? Bool == true)
        #expect(statusObj["engine_state"] as? String == "stopped")
        #expect(statusObj["stopped_by_user"] as? Bool == true)
        #expect(statusObj["config_path"] as? String == fixture.model.paths.configuration.path)

        // open find-window and open cheat-sheet reject cleanly when engine is stopped.
        let findWhileStopped = await handler.handle(.open(.findWindow)).response
        #expect(findWhileStopped.exitCode == 1)
        #expect(findWhileStopped.stderr.contains("Miri is not managing windows"))

        let cheatWhileStopped = await handler.handle(.open(.cheatSheet)).response
        #expect(cheatWhileStopped.exitCode == 1)
        #expect(cheatWhileStopped.stderr.contains("Miri is not managing windows"))

        // Settings set/get/reset apply live to AppModel and include honest extras.
        let setRes = await handler.handle(.settingsSet(key: "inner_gap", value: "16")).response
        #expect(setRes.exitCode == 0)
        #expect(fixture.model.settings.innerGap == 16)
        let setObj = try #require(try JSONSerialization.jsonObject(with: Data(setRes.stdout.utf8)) as? [String: Any])
        #expect(setObj["applied_live"] as? Bool == true)
        #expect(setObj["changed"] as? Bool == true)

        let loginSet = await handler.handle(.settingsSet(key: "launch_at_login", value: "false")).response
        #expect(loginSet.exitCode == 0)
        let loginObj = try #require(
            try JSONSerialization.jsonObject(with: Data(loginSet.stdout.utf8)) as? [String: Any])
        #expect(loginObj.keys.contains("login_item_notice"))

        let gestureSet = await handler.handle(.settingsSet(key: "strip_gesture", value: "three")).response
        #expect(gestureSet.exitCode == 0)
        let gestureObj = try #require(
            try JSONSerialization.jsonObject(with: Data(gestureSet.stdout.utf8)) as? [String: Any])
        #expect(gestureObj["gesture_active"] is Bool)
        #expect(gestureObj["gesture_state"] is String)

        let overviewSet = await handler.handle(.settingsSet(key: "overview_gesture", value: "three")).response
        #expect(overviewSet.exitCode == 0)
        #expect(fixture.model.settings.overviewFingers == .three)
        let overviewObj = try #require(
            try JSONSerialization.jsonObject(with: Data(overviewSet.stdout.utf8)) as? [String: Any])
        #expect(overviewObj["value"] as? String == "three")
        #expect(overviewObj.keys.contains("gesture_detail"))

        let getRes = await handler.handle(.settingsGet(key: "inner_gap")).response
        #expect(getRes.exitCode == 0)
        let getObj = try #require(try JSONSerialization.jsonObject(with: Data(getRes.stdout.utf8)) as? [String: Any])
        #expect(getObj["value"] as? Int == 16)
        #expect(getObj["configuration_issue"] is NSNull)

        let resetRes = await handler.handle(.settingsReset(key: "inner_gap")).response
        #expect(resetRes.exitCode == 0)
        #expect(fixture.model.settings.innerGap == MiriSettings().innerGap)

        // Rules add/move(Int.max)/remove mutate live windowRules safely without overflow.
        let addRule1 = await handler.handle(
            .rulesAdd(AppControlRuleMutation(bundleID: "com.apple.Calculator", placement: .float))
        ).response
        let addRule2 = await handler.handle(
            .rulesAdd(AppControlRuleMutation(bundleID: "com.apple.Safari", placement: .keepTiled))
        ).response
        #expect(addRule1.exitCode == 0 && addRule2.exitCode == 0)
        let rule1Obj = try #require(
            try JSONSerialization.jsonObject(with: Data(addRule1.stdout.utf8)) as? [String: Any])
        let rule2Obj = try #require(
            try JSONSerialization.jsonObject(with: Data(addRule2.stdout.utf8)) as? [String: Any])
        let ruleID1 = try #require((rule1Obj["rule"] as? [String: Any])?["id"] as? String)
        let ruleID2 = try #require((rule2Obj["rule"] as? [String: Any])?["id"] as? String)

        let extremeMove = await handler.handle(.rulesMove(id: ruleID2, offset: Int.max)).response
        #expect(extremeMove.exitCode == 0)
        let extremeObj = try #require(
            try JSONSerialization.jsonObject(with: Data(extremeMove.stdout.utf8)) as? [String: Any])
        #expect(extremeObj["changed"] as? Bool == false)

        let removeRule1 = await handler.handle(.rulesRemove(id: ruleID1)).response
        let removeRule2 = await handler.handle(.rulesRemove(id: ruleID2)).response
        #expect(removeRule1.exitCode == 0 && removeRule2.exitCode == 0)

        // Shortcuts exclude rejects unbound chord; bound add/exclude/remove work live.
        let unboundEx = await handler.handle(
            .shortcutsExclude(chord: "ctrl+alt+shift-z", bundleID: "com.apple.Terminal")
        ).response
        #expect(unboundEx.exitCode == 1)
        #expect(unboundEx.stderr.contains("not assigned"))

        let addShortcut = await handler.handle(
            .shortcutsAdd(action: "window_center", chord: "ctrl+alt+shift-z", allowSystemConflict: true)
        ).response
        #expect(addShortcut.exitCode == 0)
        let removeShortcut = await handler.handle(
            .shortcutsRemove(action: "window_center", chord: "ctrl+alt+shift-z")
        ).response
        #expect(removeShortcut.exitCode == 0)

        // Start fails cleanly (exit 1) when no real bundled engine binary exists in the test bundle.
        let startRes = await handler.handle(.start).response
        #expect(startRes.exitCode == 1)

        // Stop succeeds and restores stoppedByUser.
        let stopRes = await handler.handle(.stop).response
        #expect(stopRes.exitCode == 0)

        // Quit returns afterSend without having called requestQuit prematurely.
        let quitResult = await handler.handle(.quit)
        #expect(quitResult.response.exitCode == 0)
        #expect(quitResult.response.stdout.contains("\"quitting\""))
        #expect(fixture.quitFlag.requested.withLock { $0 } == false)
        let afterSend = try #require(quitResult.afterSend)
        afterSend()
        #expect(fixture.quitFlag.requested.withLock { $0 } == true)
    }

    @Test func liveMutationsReturnExitOneWhenConfigFileIsStaleOrCorrupt() async throws {
        let fixture = try makeIsolatedHandler()
        defer {
            try? FileManager.default.removeItem(at: fixture.tempDir)
            UserDefaults.standard.removePersistentDomain(forName: fixture.suiteName)
        }
        let handler = fixture.handler

        // Seed 2 rules and a custom shortcut before corrupting config.toml externally.
        let r1 = await handler.handle(
            .rulesAdd(AppControlRuleMutation(bundleID: "com.example.one", placement: .float))
        ).response
        let r2 = await handler.handle(
            .rulesAdd(AppControlRuleMutation(bundleID: "com.example.two", placement: .keepTiled))
        ).response
        let id1 = try #require(
            ((try JSONSerialization.jsonObject(with: Data(r1.stdout.utf8)) as? [String: Any])?["rule"]
                as? [String: Any])?["id"] as? String)
        let id2 = try #require(
            ((try JSONSerialization.jsonObject(with: Data(r2.stdout.utf8)) as? [String: Any])?["rule"]
                as? [String: Any])?["id"] as? String)
        let added = await handler.handle(
            .shortcutsAdd(action: "window_center", chord: "ctrl+alt+shift-z", allowSystemConflict: true)
        ).response
        #expect(added.exitCode == 0)

        let configURL = fixture.model.paths.configuration
        let validSnapshot = try Data(contentsOf: configURL)

        func corruptFile() throws {
            try "not valid toml = = = [".write(to: configURL, atomically: true, encoding: .utf8)
        }

        func restoreAndReload() throws {
            try validSnapshot.write(to: configURL, options: .atomic)
            fixture.model.reloadConfiguration(syncLoginItemIfChanged: false)
        }

        // Every live mutation must fail with exit 1 when commit sees a modified/corrupt file on disk.
        try corruptFile()
        #expect((await handler.handle(.rulesMove(id: id2, offset: -1)).response).exitCode == 1)

        try restoreAndReload()
        try corruptFile()
        #expect(
            (await handler.handle(.shortcutsRemove(action: "window_center", chord: "ctrl+alt+shift-z")).response)
                .exitCode == 1)

        try restoreAndReload()
        try corruptFile()
        #expect(
            (await handler.handle(.shortcutsExclude(chord: "ctrl+alt+shift-z", bundleID: "com.apple.Terminal")).response)
                .exitCode == 1)

        try restoreAndReload()
        try corruptFile()
        #expect((await handler.handle(.shortcutsReset).response).exitCode == 1)

        try restoreAndReload()
        try corruptFile()
        #expect((await handler.handle(.rulesRemove(id: id1)).response).exitCode == 1)

        // Live settings list surfaces configuration_issue instead of hiding it.
        let listAfterCorrupt = await handler.handle(.settingsList).response
        #expect(listAfterCorrupt.exitCode == 0)
        let listObj = try #require(
            try JSONSerialization.jsonObject(with: Data(listAfterCorrupt.stdout.utf8)) as? [String: Any])
        #expect(listObj["configuration_issue"] as? String != nil)
    }

    @Test func unlicensedHandlerRejectsStartRestartAndNonLicenseOpenTargets() async throws {
        let fixture = try makeIsolatedHandler(licenseEnforced: true)
        defer {
            try? FileManager.default.removeItem(at: fixture.tempDir)
            UserDefaults.standard.removePersistentDomain(forName: fixture.suiteName)
        }
        let handler = fixture.handler

        for request: AppControlRequest in [
            .start,
            .restart,
            .open(.findWindow),
            .open(.cheatSheet),
            .open(.diagnostics),
            .open(.settings(page: nil)),
            .open(.settings(page: .layout)),
        ] {
            let res = await handler.handle(request).response
            #expect(res.exitCode == 1, "Expected license rejection for \(request)")
            #expect(res.stderr.contains("requires an active license"))
        }
    }

    /// The overview's pictures are on by default and wait for Screen Recording, so a reset must not need it.
    @Test func resettingOverviewPicturesNeedsNoScreenRecording() async throws {
        let fixture = try makeIsolatedHandler(screenRecordingGranted: false)
        defer {
            try? FileManager.default.removeItem(at: fixture.tempDir)
            UserDefaults.standard.removePersistentDomain(forName: fixture.suiteName)
        }
        let handler = fixture.handler

        let off = await handler.handle(.settingsSet(key: "overview_previews", value: "false")).response
        #expect(off.exitCode == 0)
        #expect(!fixture.model.settings.overviewPreviews)
        let reset = await handler.handle(.settingsReset(key: "overview_previews")).response
        #expect(reset.exitCode == 0, "\(reset.stderr)")
        #expect(fixture.model.settings.overviewPreviews)

        // Turning them on by hand still needs it.
        let on = await handler.handle(.settingsSet(key: "overview_previews", value: "true")).response
        #expect(on.exitCode == 1)
        #expect(on.stderr.contains("Screen Recording permission is required"))
    }

    @Test func everySettingKeyAppliesResetsAndRoundTripsThroughSettingSpec() throws {
        let nonDefaultValues: [MiriCLISettingKey: String] = [
            .launchAtLogin: "false",
            .showInDock: "false",
            .focusFollowsMouse: "true",
            .mouseFollowsFocus: "true",
            .autoCheckUpdates: "false",
            .autoInstallUpdates: "true",
            .innerGap: "18",
            .outerGap: "20",
            .widthPresets: "[0.3, 0.7]",
            .newWindowWidth: "app",
            .stackLimit: "fit",
            .stackLayout: "full-height",
            .maximizedWindowSide: "left",
            .focusOnClose: "right",
            .autoCenter: "wide",
            .focusBorder: "true",
            .focusBorderColor: "#112233",
            .focusBorderWidth: "3.5",
            .animations: "false",
            .sharedEdgeSlices: "true",
            .slideWindowPictures: "true",
            .overviewPreviews: "false",
            .dimInactiveWindows: "true",
            .dimInactivePercent: "45",
            .dimFloatingWindows: "true",
            .miriDock: "false",
            .miriDockPlacement: "top-left",
            .miriDockVisibility: "always",
            .miriDockHideDelayMs: "1500",
            .miriDockDimInactive: "true",
            .keepEmptyDesktops: "false",
            .desktopNumberOnSwitch: "true",
            .menuBarDesktopNumber: "true",
            .displayLayoutPolicy: "keep",
            .portableDisplayTransfer: "true",
            .cheatSheetHold: "false",
            .stripGesture: "four",
            .reverseSwipe: "true",
            .stripScrolling: "window",
            .swipeTarget: "focused",
            .overviewGesture: "three",
        ]
        #expect(Set(nonDefaultValues.keys) == Set(MiriCLISettingKey.allCases))

        let defaults = MiriSettings()
        for key in MiriCLISettingKey.allCases {
            var candidate = defaults
            let raw = try #require(nonDefaultValues[key])
            try key.apply(raw, to: &candidate)
            if !key.isUpdaterSetting {
                #expect(candidate != defaults, "Expected \(key.rawValue) apply(\(raw)) to change MiriSettings")
                #expect(key.readJSONValue(from: candidate) != key.defaultJSONValue())
                key.reset(in: &candidate)
                #expect(candidate == defaults, "Expected \(key.rawValue) reset to restore defaults")
                #expect(key.readJSONValue(from: candidate) == key.defaultJSONValue())
            }
        }
    }
}
