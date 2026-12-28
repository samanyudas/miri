import Foundation
import Testing

@testable import Miri
@testable import MiriCore

@Suite struct AppControlHandlerTests {
    private func makeIsolatedHandler() throws -> (
        handler: AppControlHandler,
        model: AppModel,
        tempDir: URL,
        suiteName: String,
        didQuit: () -> Bool
    ) {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "miri-handler-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let suiteName = "io.github.samanyudas.miri.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.set(true, forKey: "managementStopped")

        let model = AppModel(
            startUpdater: false,
            supportDirectory: tempDir,
            defaults: defaults)
        model.reloadConfiguration(syncLoginItemIfChanged: false)
        let presenter = WindowPresenter(model: model)
        var quitRequested = false
        let handler = AppControlHandler(
            model: model,
            presenter: presenter,
            requestQuit: { quitRequested = true })
        return (handler, model, tempDir, suiteName, { quitRequested })
    }

    @Test func handlesStatusSettingsRulesShortcutsStopAndQuitAgainstIsolatedAppModel() throws {
        let fixture = try makeIsolatedHandler()
        defer {
            try? FileManager.default.removeItem(at: fixture.tempDir)
            UserDefaults.standard.removePersistentDomain(forName: fixture.suiteName)
        }
        let handler = fixture.handler

        // Status reports app running, stopped engine, and isolated config path.
        let statusRes = handler.handle(.status)
        #expect(statusRes.exitCode == 0)
        let statusObj = try #require(
            try JSONSerialization.jsonObject(with: Data(statusRes.stdout.utf8)) as? [String: Any])
        #expect(statusObj["app_running"] as? Bool == true)
        #expect(statusObj["engine_state"] as? String == "stopped")
        #expect(statusObj["stopped_by_user"] as? Bool == true)
        #expect(statusObj["config_path"] as? String == fixture.model.paths.configuration.path)

        // Settings set/get/reset apply live to AppModel and persist to config.toml.
        let setRes = handler.handle(.settingsSet(key: "inner_gap", value: "16"))
        #expect(setRes.exitCode == 0)
        #expect(fixture.model.settings.innerGap == 16)
        let setObj = try #require(try JSONSerialization.jsonObject(with: Data(setRes.stdout.utf8)) as? [String: Any])
        #expect(setObj["applied_live"] as? Bool == true)
        #expect(setObj["changed"] as? Bool == true)

        let getRes = handler.handle(.settingsGet(key: "inner_gap"))
        #expect(getRes.exitCode == 0)
        let getObj = try #require(try JSONSerialization.jsonObject(with: Data(getRes.stdout.utf8)) as? [String: Any])
        #expect(getObj["value"] as? Int == 16)

        let resetRes = handler.handle(.settingsReset(key: "inner_gap"))
        #expect(resetRes.exitCode == 0)
        #expect(fixture.model.settings.innerGap == MiriSettings().innerGap)

        // Rules add/update/move/remove mutate live windowRules.
        let addRule = handler.handle(
            .rulesAdd(AppControlRuleMutation(bundleID: "com.apple.Calculator", placement: .float)))
        #expect(addRule.exitCode == 0)
        let addRuleObj = try #require(
            try JSONSerialization.jsonObject(with: Data(addRule.stdout.utf8)) as? [String: Any])
        let ruleID = try #require((addRuleObj["rule"] as? [String: Any])?["id"] as? String)
        #expect(fixture.model.windowRules?.rules.contains(where: { $0.id == ruleID }) == true)

        let removeRule = handler.handle(.rulesRemove(id: ruleID))
        #expect(removeRule.exitCode == 0)
        #expect(fixture.model.windowRules?.rules.contains(where: { $0.id == ruleID }) == false)

        // Shortcuts add/exclude/remove work live.
        let addShortcut = handler.handle(
            .shortcutsAdd(action: "window_center", chord: "ctrl+alt+shift-z", allowSystemConflict: true))
        #expect(addShortcut.exitCode == 0)
        let removeShortcut = handler.handle(.shortcutsRemove(action: "window_center", chord: "ctrl+alt+shift-z"))
        #expect(removeShortcut.exitCode == 0)

        // Stop when already stopped reports already_stopped.
        let stopRes = handler.handle(.stop)
        #expect(stopRes.exitCode == 0)
        #expect(stopRes.stdout.contains("\"already_stopped\""))

        // Quit invokes the injected quit callback cleanly without terminating the test runner.
        let quitRes = handler.handle(.quit)
        #expect(quitRes.exitCode == 0)
        #expect(quitRes.stdout.contains("\"quitting\""))
        #expect(fixture.didQuit() == true)
    }
}
