import MiriCore
import SwiftUI

struct SetupSettings: View {
    let model: AppModel
    @State private var checked = false
    @State private var resetChecked: Task<Void, Never>?

    var body: some View {
        SettingsPage(
            title: String(localized: "Setup"),
            subtitle:
                String(
                    localized:
                        "Miri checks your Mac for anything that blocks window management. It never changes your settings for you."
                )
        ) {
            Button(checked ? "Checked" : "Check Again", systemImage: checked ? "checkmark" : "arrow.clockwise") {
                model.refreshSetup()
                let count = model.setupReviewCount
                AccessibilityNotification.Announcement(
                    count == 0
                        ? String(localized: "Checked. Nothing to review.")
                        : String(localized: "Checked. \(count) to review.")
                ).post()
                // The button says Checked for a moment, so a check that changed nothing still shows it ran.
                checked = true
                // A second press restarts the two seconds instead of ending them early.
                resetChecked?.cancel()
                resetChecked = Task {
                    // Timer: restore "Check Again" label after transient "Checked" confirmation.
                    try? await Task.sleep(for: .seconds(2))
                    if !Task.isCancelled { checked = false }
                }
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
        .onDisappear {
            resetChecked?.cancel()
            resetChecked = nil
            checked = false
        }
    }
}

extension SetupCheck {
    fileprivate var needsAttention: Bool { status != .passed }
}
