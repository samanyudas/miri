import AppKit
import ApplicationServices
import MiriCore
import SwiftUI

@main
enum MiriEntry {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.count == 2, arguments[0] == TrustProbeContract.flag {
            let outputURL = URL(fileURLWithPath: arguments[1]).resolvingSymlinksInPath()
            let parentURL = outputURL.deletingLastPathComponent().resolvingSymlinksInPath()
            let tempRoot = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            guard outputURL.lastPathComponent == TrustProbeContract.fileName,
                parentURL.lastPathComponent.hasPrefix(TrustProbeContract.directoryPrefix),
                parentURL.deletingLastPathComponent().path == tempRoot.path
            else {
                exit(2)
            }
            let payload = Data(
                (AXIsProcessTrusted() ? TrustProbeContract.trustedPayload : TrustProbeContract.untrustedPayload).utf8)
            do {
                try payload.write(to: outputURL, options: .atomic)
                exit(0)
            } catch {
                exit(1)
            }
        }
        MiriApp.main()
    }
}

struct MiriApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: delegate.model, presenter: delegate.presenter)
        } label: {
            if let desktop = delegate.model.menuBarDesktop {
                HStack(spacing: 3) {
                    delegate.model.menuIcon
                    Text(verbatim: String(desktop.number)).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Text(verbatim: "Miri, \(desktop.name)"))  // Not interface text
            } else {
                delegate.model.menuIcon
                    .accessibilityLabel("Miri")
            }
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let selftestArguments: [String]?
    let model: AppModel
    private var experiment: PermissionExperiment?
    lazy var presenter = WindowPresenter(model: model)
    private var menuBarPress: NSObject?
    private var didFinishLaunching = false
    private var pendingURLs: [URL] = []
    private var quitting = false
    private var terminationSignal: DispatchSourceSignal?
    private var controlServer: UnixAppControlServer?

    override init() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        // Arguments that start with a single dash are user defaults overrides, such as `-managementStopped YES`.
        selftestArguments = arguments.first?.hasPrefix("--") == true ? arguments : nil
        model = AppModel(startUpdater: selftestArguments == nil)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        quitOnTerminationSignal()
        if let arguments = selftestArguments {
            runSelftest(arguments)
            return
        }
        model.onLicenseGateChanged = { [weak self] state in self?.presenter.applyLicenseGate(state) }
        model.openSetup = { [weak self] in self?.presenter.showSettings(.setup) }
        model.launch { [weak self] in self?.presenter.windowPicker.show() }
        startControlServer()
        if #available(macOS 27.0, *) {
            let press = MenuBarPress()
            menuBarPress = press
            // SwiftUI creates the menu bar item during this same launch step.
            DispatchQueue.main.async { press.attach() }
        }
        presenter.applyLicenseGate(model.license.gateState)
        didFinishLaunching = true
        if !pendingURLs.isEmpty {
            let urls = pendingURLs
            pendingURLs.removeAll()
            presenter.openLicenseDeepLinkURLs(urls)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard selftestArguments == nil else { return }
        guard didFinishLaunching else {
            pendingURLs.append(contentsOf: urls)
            return
        }
        presenter.openLicenseDeepLinkURLs(urls)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows {
            presenter.show(.settings)
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let experiment, experiment.isChecking {
            experiment.quit()
            return .terminateCancel
        }
        guard !quitting else { return .terminateLater }
        quitting = true
        controlServer?.stop()
        controlServer = nil
        model.prepareToQuit { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    private func startControlServer() {
        let bundleID = model.bundle.bundleIdentifier ?? AppIdentity.releaseBundleID
        let socketPath = AppControlPaths.socketPath(supportDirectory: model.paths.support, bundleID: bundleID)
        let handler = AppControlHandler(model: model, presenter: presenter)
        let server = UnixAppControlServer(
            socketPath: socketPath,
            dispatchHandler: { request in
                await handler.handle(request)
            })
        do {
            try server.start()
            controlServer = server
        } catch {
            model.log.append(Data("Miri: app control socket unavailable: \(String(describing: error))\n".utf8))
        }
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
        let runner = PermissionExperiment()
        experiment = runner
        runner.check(targetPid: pid) { result in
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
