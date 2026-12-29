import AppKit
import MiriCore
import SwiftUI

struct GeneralSettings: View {
    let model: AppModel

    var body: some View {
        SettingsPage(title: String(localized: "General")) {
            ConfigurationIssueNotice(model: model)
            status
            SettingsSection(String(localized: "Startup")) {
                SettingsRow(
                    title: String(localized: "Launch at login"),
                    detail: String(
                        localized:
                            "If you stopped window management before logging out, Miri still opens at login without arranging windows."
                    )
                ) {
                    RowSwitch(
                        label: String(localized: "Launch at login"),
                        isOn: Binding(get: { model.settings.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                }
                if let notice = model.loginItemNotice {
                    NoticeRow(kind: .warning, text: notice.message) {
                        switch notice {
                        case .notInApplications:
                            Button("Show Miri in Finder") {
                                SetupProbe.revealInFinder(Bundle.main.bundleURL)
                            }
                        case .needsLoginItems:
                            Button("Open Login Items") {
                                model.openLoginItemsSettings()
                            }
                        case .failed:
                            EmptyView()
                        }
                    }
                }
                ShowInDockRow(model: model)
            }
            UpdatesSettingsSection(updater: model.updater)
            SettingsSection(String(localized: "Pointer")) {
                SettingsRow(
                    title: String(localized: "Focus window under pointer"),
                    detail: String(localized: "Moves focus without scrolling the strip.")
                ) {
                    RowSwitch(
                        label: String(localized: "Focus window under pointer"),
                        isOn: model.setting(\.focusFollowsMouse))
                }
                SettingsRow(
                    title: String(localized: "Move pointer to focused window"),
                    detail: String(
                        localized: "Applies when a Miri command focuses a tiled window or switches displays.")
                ) {
                    RowSwitch(
                        label: String(localized: "Move pointer to focused window"),
                        isOn: model.setting(\.mouseFollowsFocus))
                }
            }
            SettingsSection(String(localized: "Configuration file")) {
                SettingsRow(
                    title: (model.paths.configuration.path as NSString).abbreviatingWithTildeInPath,
                    monospacedTitle: true
                ) {
                    Button("Show in Finder") {
                        model.showConfigurationInFinder()
                    }
                    .fixedSize()
                }
            }
        }
        .onAppear { model.refreshLoginItemStatus() }
    }

    @ViewBuilder private var status: some View {
        switch model.engineState {
        case .running:
            HeroCard(
                eyebrow: String(localized: "Running"), eyebrowColor: Palette.accentText, title: model.statusText,
                detail: displaysSentence, statusValue: model.statusText, tint: Palette.heroTint
            ) {
                StripPicture(displayCount: model.screenNames.count, faded: false)
            }
        case .restarting:
            HeroCard(
                eyebrow: String(localized: "Restarting"), eyebrowColor: Palette.orange,
                title: String(localized: "Engine stopped unexpectedly"),
                detail:
                    String(
                        localized:
                            "Your windows are back on screen. Miri will restart the engine in a moment."
                    ),
                statusValue: model.statusText, tint: Palette.warningTint
            ) {
                StripPicture(displayCount: model.screenNames.count, faded: true)
            }
        case .failed(let reason):
            Banner(
                kind: model.failureKind, title: model.statusText, detail: reason,
                accessibilityValue: model.statusText
            ) {
                Button("Show Logs in Finder") { model.showLogsInFinder() }
                Button("Restart Engine") { model.restart() }
                    .prominentButton()
            }
        case .stopped where !model.startBlockers.isEmpty:
            Banner(
                kind: .warning, title: model.statusText, detail: AppModel.startsWhenReadySentence,
                accessibilityValue: model.statusText
            ) {
                Button(AppModel.cancelAutomaticStartTitle) { model.stop() }
                Button("Open Setup") { model.settingsPage = .setup }
                    .prominentButton()
            }
        case .stopped:
            Banner(
                kind: .neutral, title: String(localized: "Window management is stopped"),
                // Only a stop the user chose is remembered across log-ins, so only that one promises it.
                detail: model.stoppedByUser
                    ? String(
                        localized:
                            "Your windows stay where they are. Window management stays stopped across logins until you start it again."
                    )
                    : String(localized: "Your windows stay where they are."),
                accessibilityValue: model.statusText
            ) {
                Button("Start Window Management") { model.start() }
                    .prominentButton()
            }
        }
    }

    private var displaysSentence: String {
        guard !model.screenNames.isEmpty else { return String(localized: "One strip per Space.") }
        return String(localized: "\(model.screenNames.formatted(.list(type: .and))), one strip per Space.")
    }
}

private struct StripPicture: View {
    let displayCount: Int
    let faded: Bool

    var body: some View {
        VStack(spacing: 6) {
            display(widths: [28, 62, 44, 44, 40], stacked: 2, highlighted: 1, height: 52)
            if displayCount > 1 {
                display(widths: [94, 60, 50], stacked: nil, highlighted: nil, height: 40)
            }
        }
        .frame(width: 200)
        // A picture of the screen keeps the screen's real left and right, also in Arabic.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    private func display(widths: [CGFloat], stacked: Int?, highlighted: Int?, height: CGFloat) -> some View {
        HStack(spacing: 4) {
            ForEach(widths.indices, id: \.self) { index in
                if index == stacked {
                    VStack(spacing: 2) {
                        tile(highlighted: false)
                        tile(highlighted: false)
                    }
                    .frame(width: widths[index])
                } else {
                    tile(highlighted: index == highlighted).frame(width: widths[index])
                }
            }
        }
        .padding(5)
        .frame(width: 200, height: height, alignment: .leading)
        .clipped()
        .background(Palette.group, in: .rect(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.heroTileBorder, lineWidth: 1))
    }

    private func tile(highlighted: Bool) -> some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(highlighted ? Palette.accent.opacity(faded ? 0.4 : 1) : Palette.heroTile)
    }
}

private struct UpdatesSettingsSection: View {
    let updater: AppUpdater
    @State private var copiedCommand = false
    @State private var resetCopyTask: Task<Void, Never>?

    var body: some View {
        SettingsSection(String(localized: "Updates")) {
            switch updater.installChannel {
            case .direct:
                if updater.isSparkleConfigured {
                    SettingsRow(title: String(localized: "Check for updates automatically")) {
                        RowSwitch(
                            label: String(localized: "Check for updates automatically"),
                            isOn: Binding(
                                get: { updater.automaticallyChecksForUpdates },
                                set: { updater.setAutomaticallyChecksForUpdates($0) }))
                    }
                    SettingsRow(title: String(localized: "Install updates automatically")) {
                        RowSwitch(
                            label: String(localized: "Install updates automatically"),
                            isOn: Binding(
                                get: { updater.automaticallyDownloadsUpdates },
                                set: { updater.setAutomaticallyDownloadsUpdates($0) })
                        )
                        .disabled(!updater.automaticallyChecksForUpdates)
                    }
                    SettingsRow(title: String(localized: "Software updates")) {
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
                    detail: command,
                    monospacedDetail: true
                ) {
                    Button(copiedCommand ? String(localized: "Copied") : String(localized: "Copy Command")) {
                        updater.copyHomebrewUpgradeCommand()
                        copiedCommand = true
                        resetCopyTask?.cancel()
                        resetCopyTask = Task {
                            // Timer: reset the transient "Copied" button confirmation label.
                            try? await Task.sleep(for: .seconds(2))
                            if !Task.isCancelled { copiedCommand = false }
                        }
                    }
                    .fixedSize()
                }
            case .developer:
                SettingsRow(
                    title: String(localized: "Developer build"),
                    detail: String(localized: "Automatic updates are off.")
                ) {
                    EmptyView()
                }
            }
        }
        .onDisappear {
            resetCopyTask?.cancel()
            resetCopyTask = nil
            copiedCommand = false
        }
    }
}
