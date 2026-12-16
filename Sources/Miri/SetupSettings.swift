import AppKit
import MiriCore
import SwiftUI

struct SetupSettings: View {
    let model: AppModel
    @Binding var page: SettingsView.Page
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
                        SetupCheckItem(check: check, model: model, openGestures: { page = .gestures })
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

struct SetupCheckItem: View {
    let check: SetupCheck
    let model: AppModel
    /// Opens Settings > Gestures for a gesture check. Set Up Miri lists only start blockers, so it passes nothing.
    var openGestures: (() -> Void)?
    /// Whether the row sits under a "Required to start" label, which already says that it blocks start.
    var inRequiredSection = false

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
                            Button(label) {
                                model.openSystemSettings(for: check)
                            }
                            .help(help)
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
        case .passed: check.isGestureCheck ? String(localized: "No conflict found.") : nil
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
