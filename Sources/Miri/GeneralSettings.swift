import AppKit
import MiriCore
import SwiftUI

struct GeneralSettings: View {
    let model: AppModel

    var body: some View {
        SettingsPage(
            title: String(localized: "General"),
            subtitle: String(localized: "Closing this window keeps Miri in the menu bar.")
        ) {
            ConfigurationIssueNotice(model: model)
            status
            SettingsSection(String(localized: "Startup")) {
                SettingsRow(
                    title: String(localized: "Launch at login"),
                    detail: String(localized: "If you stopped Miri before logging out, it stays stopped.")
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
                    detail:
                        String(
                            localized:
                                "Moving the pointer onto a window gives it keyboard focus without scrolling the strip."
                        )
                ) {
                    RowSwitch(
                        label: String(localized: "Focus window under pointer"),
                        isOn: model.setting(\.focusFollowsMouse))
                }
                SettingsRow(
                    title: String(localized: "Move the pointer to windows that Miri focuses"),
                    detail:
                        String(
                            localized:
                                "Focus shortcuts, display focus, and workspace switches move it to the window's centre. Clicks and Cmd-Tab leave it in place."
                        )
                ) {
                    RowSwitch(
                        label: String(localized: "Move the pointer to windows that Miri focuses"),
                        isOn: model.setting(\.mouseFollowsFocus))
                }
            }
            SettingsSection(String(localized: "Configuration file")) {
                SettingsRow(
                    title: (model.paths.configuration.path as NSString).abbreviatingWithTildeInPath,
                    detail: String(
                        localized: "Changes here apply right away. Settings from other tools are not touched."),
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
                eyebrow: String(localized: "Restarting"), eyebrowColor: Palette.orange, title: model.statusText,
                detail:
                    String(
                        localized:
                            "The engine stopped unexpectedly. Your windows are back on screen, and Miri restarts it in a moment."
                    ),
                statusValue: model.statusText, tint: Palette.warningTint
            ) {
                StripPicture(displayCount: model.screenNames.count, faded: true)
            }
        case .failed(let reason):
            Banner(
                kind: .error, title: model.statusText, detail: reason,
                accessibilityValue: model.statusText
            ) {
                Button("Show Logs in Finder") { model.showLogsInFinder() }
                Button("Restart Engine") { model.restart() }
                    .prominentButton()
            }
        case .stopped where !model.startBlockers.isEmpty:
            if let blocker = model.startBlockers.first {
                Banner(
                    kind: .warning, title: String(localized: "Waiting for setup"),
                    detail:
                        String(
                            localized:
                                "Waiting for the \u{201C}\(blocker.title)\u{201D} check. \(AppModel.startsWhenReadySentence)"
                        ),
                    accessibilityValue: model.statusText
                ) {
                    Button(AppModel.cancelAutomaticStartTitle) { model.stop() }
                    Button("Open Setup") { model.settingsPage = .setup }
                        .prominentButton()
                }
            }
        case .stopped:
            Banner(
                kind: .neutral, title: String(localized: "Window management is stopped"),
                // Only a stop the user chose is remembered across log-ins, so only that one promises it.
                detail: model.stoppedByUser
                    ? String(localized: "Your windows stay where they are. Miri stays stopped until you start it.")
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
                        resetCopyTask?.cancel()
                        resetCopyTask = Task {
                            // Timer: reset the transient "Copied" button confirmation label.
                            try? await Task.sleep(for: .seconds(2))
                            if !Task.isCancelled { copiedCommand = false }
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
        .onDisappear {
            resetCopyTask?.cancel()
            resetCopyTask = nil
            copiedCommand = false
        }
    }
}
