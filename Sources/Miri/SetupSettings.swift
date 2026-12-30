import MiriCore
import SwiftUI

struct SetupSettings: View {
    let model: AppModel

    var body: some View {
        SettingsPage(title: String(localized: "Setup")) {
            // The button says Checked for a moment, so a check that changed nothing still shows it ran.
            TransientActionButton(
                title: String(localized: "Check Again"),
                confirmedTitle: String(localized: "Checked"),
                systemImage: "arrow.clockwise",
                confirmedSystemImage: "checkmark"
            ) {
                model.refreshSetup()
                let count = model.setupReviewCount
                AccessibilityNotification.Announcement(
                    count == 0
                        ? String(localized: "Checked. No issues found.")
                        // The catalog holds the singular and plural forms.
                        : String(localized: "Checked. \(count) setup issues.")
                ).post()
            }
        } content: {
            if !model.startBlockers.isEmpty {
                Banner(
                    kind: .warning, title: String(localized: "Waiting for setup"),
                    detail: AppModel.startsWhenReadySentence)
            }
            let checks = model.visibleSetupChecks
            let required = checks.filter(\.blocksStart)
            // Problems first, so the rows that need attention are not hidden between passing ones.
            let others = checks.filter { !$0.blocksStart }
            let recommended = others.filter(\.needsAttention) + others.filter { !$0.needsAttention }
            if !required.isEmpty {
                SettingsSection(String(localized: "Required to start")) {
                    ForEach(required) { check in
                        SetupCheckItem(check: check, model: model, inRequiredSection: true)
                    }
                }
            }
            if !recommended.isEmpty {
                SettingsSection(String(localized: "Recommended")) {
                    ForEach(recommended) { check in
                        SetupCheckItem(check: check, model: model, openGestures: { model.settingsPage = .gestures })
                    }
                }
            }
        }
        .onAppear { model.refreshSetup() }
    }
}

extension SetupCheck {
    fileprivate var needsAttention: Bool { status != .passed }
}
