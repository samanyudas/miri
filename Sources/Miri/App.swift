import AppKit
import MiriCore
import SwiftUI

@main
struct MiriApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: delegate.model, presenter: delegate.presenter)
        } label: {
            delegate.model.menuIcon
                .accessibilityLabel("Miri")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    let experiment = PermissionExperiment()
    lazy var presenter = WindowPresenter(model: model)
    private var quitting = false
    private var terminationSignal: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        quitOnTerminationSignal()
        let arguments = Array(CommandLine.arguments.dropFirst())
        // Arguments that start with a single dash are user defaults overrides, such as `-managementStopped YES`.
        guard let command = arguments.first, command.hasPrefix("--") else {
            model.onLicenseStateChanged = { [weak self] in
                guard let self else { return }
                if self.model.isLicenseBlockingStart {
                    self.presenter.closeAppWindows()
                    self.presenter.show(.licenseGate)
                } else {
                    self.presenter.close(.licenseGate)
                    if self.model.needsInitialSetup {
                        self.model.recommendStripGesture()
                        self.presenter.show(.initialSetup)
                    }
                }
            }
            model.launch { [weak self] in self?.presenter.windowPicker.show() }
            if model.isLicenseBlockingStart {
                presenter.show(.licenseGate)
            } else if model.needsInitialSetup {
                model.recommendStripGesture()
                presenter.show(.initialSetup)
            }
            return
        }
        runSelftest(arguments)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows {
            presenter.show(model.isLicenseBlockingStart ? .licenseGate : .settings)
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if case .checking = experiment.state {
            experiment.quit()
            return .terminateCancel
        }
        guard !quitting else { return .terminateLater }
        quitting = true
        model.prepareToQuit { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    /// `kill` sends SIGTERM, which by default ends the app at once, before the engine stops and windows recover.
    private func quitOnTerminationSignal() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        // Terminating inside this main-queue callout would wait for the engine's exit, which also needs the main
        // queue, so the quit would never finish. The run loop calls terminate after the callout returns.
        // RunLoop.main runs the block on the main thread, but its closure type does not say so.
        source.setEventHandler { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }
        source.resume()
        terminationSignal = source
    }

    /// Selftest commands for scripts/test-permission-prototype.sh and scripts/test-window-recovery.sh.
    private func runSelftest(_ arguments: [String]) {
        guard arguments.count == 4, ["--permission-observation", "--recovery-selftest"].contains(arguments[0]),
            arguments[2] == "--target-pid", let pid = Int32(arguments[3]), pid > 0
        else {
            exit(2)
        }
        let destination = URL(fileURLWithPath: arguments[1])
        if arguments[0] == "--recovery-selftest" {
            do {
                try JSONEncoder().encode(RecoverySelftest.run(targetPid: pid)).write(to: destination, options: .atomic)
            } catch { exit(1) }
            exit(0)
        }
        do {
            try Data(String(getpid()).utf8).write(to: destination.appendingPathExtension("pid"), options: .atomic)
        } catch { exit(1) }
        experiment.check(targetPid: pid) { result in
            do {
                let data: Data
                switch result {
                case .success(let report): data = try JSONEncoder().encode(report)
                case .failure(let error):
                    data = try JSONSerialization.data(withJSONObject: [
                        "schemaVersion": 1, "failure": error.localizedDescription,
                        "appPid": getpid(), "permissionAttribution": "unresolved",
                    ])
                }
                try data.write(to: destination, options: .atomic)
            } catch {
                exit(1)
            }
            exit(0)
        }
    }
}
