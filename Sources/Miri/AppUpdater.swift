import AppKit
import Combine
import MiriCore
import Observation
import Sparkle

/// Owns Sparkle 2 updates for direct DMG installs and stays inert for Homebrew and developer builds.
@Observable final class AppUpdater {
    let installChannel: AppInstallChannel
    let isSparkleConfigured: Bool
    private(set) var canCheckForUpdates = false
    private(set) var automaticallyChecksForUpdates = true
    private(set) var automaticallyDownloadsUpdates = false

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var userDriverDelegate: SparkleUserDriverDelegate?
    @ObservationIgnored private var cancellables: Set<AnyCancellable> = []

    var supportsSparkle: Bool {
        installChannel == .direct && isSparkleConfigured
    }

    init(bundle: Bundle = .main, startUpdater: Bool = true) {
        let channel = AppInstallChannel.detect(
            bundleIdentifier: bundle.bundleIdentifier,
            bundleURL: bundle.bundleURL)
        installChannel = channel

        let feedURL =
            (bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let publicKey =
            (bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let configured = !feedURL.isEmpty && !publicKey.isEmpty
        isSparkleConfigured = configured

        guard startUpdater, channel == .direct, configured else {
            return
        }

        let driverDelegate = SparkleUserDriverDelegate()
        let updaterController = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: driverDelegate)
        userDriverDelegate = driverDelegate
        controller = updaterController
        let updater = updaterController.updater
        automaticallyChecksForUpdates = updater.automaticallyChecksForUpdates
        automaticallyDownloadsUpdates = updater.automaticallyDownloadsUpdates
        canCheckForUpdates = updater.canCheckForUpdates

        updater.publisher(for: \.canCheckForUpdates)
            .sink { [weak self] value in
                self?.canCheckForUpdates = value
            }
            .store(in: &cancellables)
        updater.publisher(for: \.automaticallyChecksForUpdates)
            .sink { [weak self] value in
                self?.automaticallyChecksForUpdates = value
            }
            .store(in: &cancellables)
        updater.publisher(for: \.automaticallyDownloadsUpdates)
            .sink { [weak self] value in
                self?.automaticallyDownloadsUpdates = value
            }
            .store(in: &cancellables)
    }

    func setAutomaticallyChecksForUpdates(_ enabled: Bool) {
        automaticallyChecksForUpdates = enabled
        controller?.updater.automaticallyChecksForUpdates = enabled
        if !enabled {
            automaticallyDownloadsUpdates = false
            controller?.updater.automaticallyDownloadsUpdates = false
        }
    }

    func setAutomaticallyDownloadsUpdates(_ enabled: Bool) {
        automaticallyDownloadsUpdates = enabled
        controller?.updater.automaticallyDownloadsUpdates = enabled
        if enabled && !automaticallyChecksForUpdates {
            automaticallyChecksForUpdates = true
            controller?.updater.automaticallyChecksForUpdates = true
        }
    }

    func checkForUpdates() {
        guard let controller, canCheckForUpdates else { return }
        // Menu-bar apps (LSUIElement) must activate ignoring other apps so Sparkle opens in front.
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    func copyHomebrewUpgradeCommand() {
        guard case .homebrew(let command) = installChannel else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
    }
}

/// Raises Sparkle's update windows and modal alerts to `.floating` so they appear above Miri's floating Settings window.
private final class SparkleUserDriverDelegate: NSObject, SPUStandardUserDriverDelegate {
    private let sparkleBundle = Bundle(for: SPUStandardUpdaterController.self)
    private var modalAlertDepth = 0

    override init() {
        super.init()
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didChangeOcclusionStateNotification,
        ]
        for name in names {
            center.addObserver(self, selector: #selector(handleWindowNotification(_:)), name: name, object: nil)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private nonisolated func handleWindowNotification(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        Self.onMain { [weak self] in self?.elevateIfNeeded(window) }
    }

    nonisolated func standardUserDriverWillShowModalAlert() {
        Self.onMain { [weak self] in
            self?.modalAlertDepth += 1
            NSApp.activate(ignoringOtherApps: true)
            self?.scheduleModalElevation()
        }
    }

    nonisolated func standardUserDriverDidShowModalAlert() {
        Self.onMain { [weak self] in
            guard let self else { return }
            self.modalAlertDepth = max(0, self.modalAlertDepth - 1)
        }
    }

    private func scheduleModalElevation() {
        // Run in `.common` modes so elevation executes once `runModal()` has presented `NSApp.modalWindow`.
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let modalWindow = NSApp.modalWindow else { return }
                self.elevateIfNeeded(modalWindow)
            }
        }
    }

    private func elevateIfNeeded(_ window: NSWindow) {
        let isOwnedBySparkle =
            window.windowController.map { Bundle(for: type(of: $0)) == sparkleBundle } ?? false
        let isMiriWindow =
            window.frameAutosaveName.hasPrefix(AppIdentity.windowAutosavePrefix)
            || Bundle(for: type(of: window)) == Bundle.main
        guard
            UpdateWindowPolicy.shouldElevateWindow(
                isVisible: window.isVisible,
                isOwnedBySparkleBundle: isOwnedBySparkle,
                isActiveModalAlert: modalAlertDepth > 0 && window === NSApp.modalWindow,
                isAttachedSheet: window.sheetParent != nil,
                isMiriWindow: isMiriWindow,
                currentLevel: window.level.rawValue,
                floatingLevel: NSWindow.Level.floating.rawValue)
        else { return }
        window.level = .floating
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.orderFrontRegardless()
    }

    private nonisolated static func onMain(_ work: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(work)
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated(work) }
        }
    }
}
