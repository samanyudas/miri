import MiriCore
import SwiftUI

struct LicenseStatusBanners: View {
    let license: LicenseManager
    let deepLink: LicenseDeepLinkHandler
    var showCleanupFallback = false
    @Environment(\.presenter) private var presenter

    private var displayedNotice: LicenseNotice? { deepLink.notice ?? license.notice }

    var body: some View {
        Group {
            if let replacement = deepLink.pendingReplacement {
                LicenseReplacementBanner(
                    replacement: replacement,
                    isBusy: license.isBusy,
                    onConfirm: {
                        deepLink.confirmReplacement(
                            license: license,
                            onActivationSucceeded: { presenter?.presentAfterDeepLinkActivation() }
                        )
                    },
                    onCancel: { deepLink.cancelReplacement() }
                )
            }
            if let notice = displayedNotice {
                Banner(kind: notice.severity.noticeKind, title: notice.title, detail: notice.detail) {
                    if license.cleanupPending && deepLink.notice == nil {
                        Button("Try Again") {
                            license.retryCleanup()
                        }
                    }
                }
            } else if showCleanupFallback && license.cleanupPending {
                Banner(
                    kind: .warning,
                    title: String(localized: "Could not clear saved license"),
                    detail: String(
                        localized:
                            "Miri could not remove the old license file from this Mac. Try again to enter a new key."
                    )
                ) {
                    Button("Try Again") {
                        license.retryCleanup()
                    }
                }
            }
        }
        .onChange(of: license.notice) { _, newValue in
            if newValue != nil { deepLink.clearNotice() }
        }
    }
}

struct ConfigurationIssueNotice: View {
    let model: AppModel

    var body: some View {
        if let issue = model.configurationIssue {
            let (title, detail): (String, String) =
                switch issue {
                case .unwritable(let reason):
                    (String(localized: "Could not save configuration"), reason)
                case .invalidTOML, .invalidValue, .unreadable, .notEditable:
                    (
                        String(localized: "Configuration file error"),
                        String(localized: "\(issue.description) Miri left the file untouched.")
                    )
                }
            Banner(kind: .warning, title: title, detail: detail) {
                Button("Show Configuration File in Finder") {
                    model.showConfigurationInFinder()
                }
            }
        }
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

struct SetupCheckItem: View {
    let check: SetupCheck
    let model: AppModel
    /// Opens Settings > Gestures for a gesture check. Set Up Miri lists only start blockers, so it passes nothing.
    var openGestures: (() -> Void)?
    /// Whether the row sits under a "Required to start" label, which already says that it blocks start.
    var inRequiredSection = false
    /// Emphasizes the System Settings action when this blocker is the primary next step in Initial Setup.
    var prominentSettingsButton = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            symbol
                .accessibilityHidden(true)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.rowTitle)
                    .foregroundStyle(Palette.primaryText)
                    .accessibilityValue(result)
                if let detail {
                    Text(detail)
                        .font(.detail)
                        .foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if check.status != .passed, check.isGestureCheck || check.settingsURL != nil {
                    ButtonRow {
                        if check.isGestureCheck, let openGestures {
                            Button("Open Gestures", action: openGestures)
                        }
                        if let label = check.settingsButtonTitle, let help = check.settingsButtonHelp {
                            if prominentSettingsButton {
                                Button(label) {
                                    model.openSystemSettings(for: check)
                                }
                                .prominentButton()
                                .help(help)
                            } else {
                                Button(label) {
                                    model.openSystemSettings(for: check)
                                }
                                .help(help)
                            }
                        }
                    }
                    .padding(.top, 8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(minHeight: 44)
        .help(check.status == .passed && check.isGestureCheck ? String(localized: "No conflict found.") : "")
        .accessibilityElement(children: .contain)
    }

    private var title: String {
        switch check.status {
        case .passed, .problem: check.title
        case .notChecked: String(localized: "\(check.title): Not checked")
        case .unableToVerify: String(localized: "\(check.title): Unable to verify")
        }
    }

    /// The result VoiceOver reads with the title, because the colored symbol is hidden from it.
    private var result: String {
        switch check.status {
        case .passed: check.isGestureCheck ? String(localized: "No conflict found") : String(localized: "Passed")
        case .problem: check.blocksStart ? String(localized: "Blocks start") : String(localized: "Recommended change")
        case .notChecked: String(localized: "Not checked")
        case .unableToVerify: String(localized: "Unable to verify")
        }
    }

    private var detail: String? {
        switch check.status {
        case .passed: nil
        case .problem(let text):
            check.blocksStart && !inRequiredSection ? String(localized: "Blocks start. \(text)") : text
        case .notChecked(let text), .unableToVerify(let text): text
        }
    }

    @ViewBuilder private var symbol: some View {
        switch check.status {
        case .passed:
            NoticeGlyph(kind: .success, size: 18)
        // A check that blocks start is an error, so it reads apart from a recommended change by color and shape.
        case .problem:
            NoticeGlyph(kind: check.blocksStart ? .error : .warning, size: 18)
        case .unableToVerify:
            Image(systemName: "questionmark")
                .font(.system(size: 10, weight: .heavy))
                .foregroundStyle(Palette.onStatus)
                .frame(width: 18, height: 18)
                .background(Palette.orange, in: .circle)
        case .notChecked:
            Image(systemName: "minus")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Palette.gray)
                .frame(width: 18, height: 18)
                .overlay(Circle().strokeBorder(Palette.gray, lineWidth: 1.2))
        }
    }
}
