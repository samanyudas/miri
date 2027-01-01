import MiriCore
import SwiftUI

/// The window Miri opens on first launch. It shows what blocks window management and recommends the strip swipe.
/// The postponed shortcut tour (#81) is deliberately not here.
struct InitialSetupView: View {
    let model: AppModel
    @Environment(\.presenter) private var presenter
    @State private var testing = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 22) {
                header
                if let notice = model.effectiveLicenseNotice, notice.severity == .success {
                    Banner(kind: notice.severity.noticeKind, title: notice.title, detail: notice.detail)
                }
                ConfigurationIssueNotice(model: model)
                SettingsSection(String(localized: "Window management")) {
                    status
                    ForEach(Array(model.startBlockers.enumerated()), id: \.element.id) { index, check in
                        SetupCheckItem(
                            check: check, model: model,
                            prominentSettingsButton: index == 0)
                    }
                }
                if model.hasTrackpad {
                    swipe
                }
                SettingsSection(String(localized: "Dock")) { ShowInDockRow(model: model) }
            }
            .padding(.horizontal, 40)
            .padding(.top, 52)
            .padding(.bottom, 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
            footer
        }
        // The window takes the height of its content, so it fits with or without blocking checks and never scrolls.
        .frame(width: 600)
        .frame(maxHeight: .infinity)
        .ignoresSafeArea()
        .background(Palette.content)
        .onAppear { model.refreshSetup() }
        .sheet(isPresented: $testing) { GestureTestSheet(model: model) }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            MiriAppIcon(size: 64, inset: -4)
            VStack(alignment: .leading, spacing: 6) {
                Text("Welcome to Miri")
                    .font(.pageTitle)
                    .foregroundStyle(Palette.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Text("Miri lines up the windows on each display side by side in a strip that you scroll.")
                    .font(.rowTitle)
                    .foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var status: some View {
        HStack(spacing: 12) {
            NoticeGlyph(kind: stateKind, size: 18)
            VStack(alignment: .leading, spacing: 2) {
                // The blocking checks are listed right below, so the title does not repeat the first one.
                Text(statusTitle)
                    .font(.rowTitle.weight(.medium))
                    .accessibilityLabel(stateKind.spokenPrefix + statusTitle)
                    .foregroundStyle(Palette.primaryText)
                    .modifier(StatusValue(value: model.statusText))
                Text(statusDetail)
                    .font(.detail)
                    .foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if canStart {
                // Starting is the next step here, so it is the prominent button and Return presses it.
                Button("Start Window Management") { model.start() }
                    .prominentButton()
                    .keyboardShortcut(.defaultAction)
            } else if case .failed = model.engineState {
                Button("Restart Engine") { model.restart() }
                    .prominentButton()
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 50)
    }

    /// The notice kind of the state, so its glyph and spoken prefix match the Settings banners.
    private var stateKind: NoticeKind {
        switch model.engineState {
        case .running: .success
        case .restarting: .warning
        case .failed: model.failureKind
        case .stopped: model.startBlockers.isEmpty ? .neutral : .warning
        }
    }

    private var statusTitle: String {
        model.startBlockers.isEmpty ? model.statusText : String(localized: "Waiting for setup")
    }

    private var canStart: Bool { model.engineState == .stopped && model.startBlockers.isEmpty }

    /// Whether the footer dismiss button should be prominent and take Return: only when no start, restart, or setup
    /// blocker button already owns the primary action.
    static func footerIsProminent(engineState: EngineState, startBlockersEmpty: Bool) -> Bool {
        guard startBlockersEmpty else { return false }
        switch engineState {
        case .failed, .stopped: return false
        case .running, .restarting: return true
        }
    }

    private var footerShouldBeProminent: Bool {
        Self.footerIsProminent(engineState: model.engineState, startBlockersEmpty: model.startBlockers.isEmpty)
    }

    private var statusDetail: String {
        switch model.engineState {
        case .running: String(localized: "Keyboard shortcuts work now.")
        case .restarting: String(localized: "The engine is restarting. Keyboard shortcuts resume when it is ready.")
        case .failed:
            model.stoppedAfterClash
                ? EngineSupervisor.windowConflictFailureReason
                : String(localized: "Restart the engine to manage windows again. Settings > Diagnostics has the log.")
        case .stopped where !model.startBlockers.isEmpty: AppModel.startsWhenReadySentence
        case .stopped: String(localized: "Keyboard shortcuts work once window management starts.")
        }
    }

    private var swipe: some View {
        SettingsSection(String(localized: "Strip swipe")) {
            StripSwipeFingersRow(model: model)
            if case .needsTest = model.gestureState {
                SettingsRow(title: String(localized: "Swipe test"), detail: testDetail) {
                    GestureTestButton(blocker: model.gestureTestBlocker) { testing = true }
                }
            }
            StripSwipeConflictRow(model: model)
        }
    }

    /// Why the swipe needs a test, or why the test is not available yet, as on the Gestures page.
    private var testDetail: String {
        model.gestureTestBlocker ?? String(localized: "The swipe stays off until you test it.")
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text("You can change all of this later in Settings.")
                .font(.detail)
                .foregroundStyle(Palette.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
            let dismissTitle =
                model.startBlockers.isEmpty ? String(localized: "Done") : String(localized: "Close")
            if footerShouldBeProminent {
                Button(dismissTitle) { presenter?.close(.initialSetup) }
                    .prominentButton()
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(dismissTitle) { presenter?.close(.initialSetup) }
            }
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 16)
        .overlay(alignment: .top) { Rectangle().fill(Palette.divider).frame(height: 1) }
    }
}
