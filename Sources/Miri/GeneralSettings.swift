import AppKit
import MiriCore
import SwiftUI

struct ConfigurationIssueNotice: View {
    let model: AppModel

    var body: some View {
        if let issue = model.configurationIssue {
            Banner(
                kind: .warning, title: String(localized: "The configuration file has a problem"),
                detail: String(localized: "\(issue.description) Miri does not change the file until it is fixed.")
            ) {
                Button("Show Configuration File in Finder") {
                    SetupProbe.revealInFinder(model.paths.configuration)
                }
            }
        }
    }
}

// MARK: - General

struct GeneralSettings: View {
    let model: AppModel
    @Binding var page: SettingsView.Page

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
                        SetupProbe.revealInFinder(model.paths.configuration)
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
                    Button("Open Setup") { page = .setup }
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

    /// Names the displays Miri manages, such as "Built-in Retina Display and LG 27UK850, one strip per Space."
    private var displaysSentence: String {
        guard !model.screenNames.isEmpty else { return String(localized: "One strip per Space.") }
        return String(localized: "\(model.screenNames.formatted(.list(type: .and))), one strip per Space.")
    }
}

/// A decorative sketch of one strip per display, up to two, with one column picked out in the accent color.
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

struct ShowInDockRow: View {
    let model: AppModel

    var body: some View {
        SettingsRow(
            title: String(localized: "Show in Dock"),
            detail: String(localized: "When off, open Miri from its menu bar icon.")
        ) {
            RowSwitch(label: String(localized: "Show in Dock"), isOn: model.setting(\.showInDock))
        }
    }
}
