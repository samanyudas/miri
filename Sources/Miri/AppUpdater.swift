import AppKit
import Combine
import MiriCore
import Observation
import Sparkle
import SwiftUI

/// Owns Sparkle 2 updates for direct DMG installs and stays inert for Homebrew and developer builds.
@Observable final class AppUpdater {
    let installChannel: AppInstallChannel
    let isSparkleConfigured: Bool
    private(set) var canCheckForUpdates = false
    private(set) var automaticallyChecksForUpdates = true
    private(set) var automaticallyDownloadsUpdates = false

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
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

        let updaterController = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil)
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
        // Menu-bar apps (LSUIElement) must activate so Sparkle's update window opens in front.
        NSApp.activate()
        controller.checkForUpdates(nil)
    }

    func copyHomebrewUpgradeCommand() {
        guard case .homebrew(let command) = installChannel else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
    }
}

struct UpdatesSettingsSection: View {
    let updater: AppUpdater
    @State private var copiedCommand = false

    var body: some View {
        SettingsSection(String(localized: "Updates")) {
            switch updater.installChannel {
            case .direct:
                if updater.isSparkleConfigured {
                    SettingsRow(
                        title: String(localized: "Check for updates automatically"),
                        detail: String(localized: "Checks daily for new versions of Miri.")
                    ) {
                        RowSwitch(
                            label: String(localized: "Check for updates automatically"),
                            isOn: Binding(
                                get: { updater.automaticallyChecksForUpdates },
                                set: { updater.setAutomaticallyChecksForUpdates($0) }))
                    }
                    SettingsRow(
                        title: String(localized: "Install updates automatically"),
                        detail: String(localized: "Downloads and installs updates silently in the background.")
                    ) {
                        RowSwitch(
                            label: String(localized: "Install updates automatically"),
                            isOn: Binding(
                                get: { updater.automaticallyDownloadsUpdates },
                                set: { updater.setAutomaticallyDownloadsUpdates($0) })
                        )
                        .disabled(!updater.automaticallyChecksForUpdates)
                    }
                    SettingsRow(
                        title: String(localized: "Software updates"),
                        detail: String(localized: "Manually check if a newer release is available.")
                    ) {
                        Button("Check for Updates…") {
                            updater.checkForUpdates()
                        }
                        .disabled(!updater.canCheckForUpdates)
                        .fixedSize()
                    }
                } else {
                    SettingsRow(
                        title: String(localized: "Automatic updates unavailable"),
                        detail: String(localized: "This build does not include a Sparkle update key.")
                    ) {
                        EmptyView()
                    }
                }
            case .homebrew(let command):
                SettingsRow(
                    title: String(localized: "Managed by Homebrew"),
                    detail: String(
                        localized: "Update Miri with Homebrew so your installation stays in sync."
                    )
                ) {
                    Button(copiedCommand ? String(localized: "Copied") : String(localized: "Copy Command")) {
                        updater.copyHomebrewUpgradeCommand()
                        copiedCommand = true
                        Task {
                            // Timer: reset the transient "Copied" button confirmation label.
                            try? await Task.sleep(for: .seconds(2))
                            copiedCommand = false
                        }
                    }
                    .fixedSize()
                }
                SettingsRow(
                    title: command,
                    detail: String(localized: "Run this command in Terminal to upgrade."),
                    monospacedTitle: true
                ) {
                    EmptyView()
                }
            case .developer:
                SettingsRow(
                    title: String(localized: "Developer build"),
                    detail: String(
                        localized: "Automatic updates stay off in Miri Developer so it never replaces Miri."
                    )
                ) {
                    EmptyView()
                }
            }
        }
    }
}
