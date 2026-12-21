import AppKit
import MiriCore
import SwiftUI

struct MenuContent: View {
    let model: AppModel
    let presenter: WindowPresenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.isLicenseBlockingStart {
                licenseBlockedContent
            } else {
                normalContent
            }
        }
        .frame(minWidth: 274, idealWidth: 280, maxWidth: 336)
    }

    @ViewBuilder private var licenseBlockedContent: some View {
        HStack(spacing: 10) {
            MiriAppIcon(size: 30, inset: -2)
            VStack(alignment: .leading, spacing: 1.5) {
                Text("Miri")
                    .font(.rowTitle.weight(.semibold))
                    .tracking(-0.15)
                    .foregroundStyle(Palette.primaryText)
                statusBadge(text: model.statusText, color: Palette.orange, active: false)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 13)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .accessibilityElement(children: .combine)

        popoverDivider

        VStack(spacing: 2) {
            PopoverActionRow(
                title: String(localized: "Activate Miri…"),
                systemImage: "key",
                shortcut: nil,
                accessibilityID: "miri.menu.activate",
                reduceMotion: model.reduceMotion
            ) {
                openAfterDismiss { presenter.show(.licenseGate) }
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 6)

        popoverDivider

        HStack {
            Spacer(minLength: 0)
            quitButton
        }
        .padding(.horizontal, 7)
        .padding(.top, 5)
        .padding(.bottom, 6)
    }

    @ViewBuilder private var normalContent: some View {
        header
        contextualNotice
        popoverDivider
        actionRows
        popoverDivider
        footer
    }

    private var header: some View {
        HStack(spacing: 10) {
            MiriAppIcon(size: 30, inset: -2)
            VStack(alignment: .leading, spacing: 1.5) {
                Text("Miri")
                    .font(.rowTitle.weight(.semibold))
                    .tracking(-0.15)
                    .foregroundStyle(Palette.primaryText)
                statusBadge(
                    text: model.sidebarStatus,
                    color: model.stateColor,
                    active: model.engineState.isRunning
                )
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 10)
            Toggle(isOn: managementBinding) {
                Text("Window management")
            }
            .labelsHidden()
            .toggleStyle(PopoverSwitchStyle(reduceMotion: model.reduceMotion))
            .accessibilityLabel(String(localized: "Window management"))
            .accessibilityIdentifier("miri.menu.toggle")
        }
        .padding(.horizontal, 13)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private func statusBadge(text: String, color: Color, active: Bool) -> some View {
        HStack(alignment: .center, spacing: 5) {
            ZStack {
                if active {
                    Circle()
                        .fill(color.opacity(0.24))
                        .frame(width: 11, height: 11)
                }
                Circle()
                    .fill(color)
                    .frame(width: 6.5, height: 6.5)
            }
            .frame(width: 11, height: 11)
            .animation(model.reduceMotion ? nil : .easeOut(duration: 0.18), value: active)
            Text(text)
                .font(.small)
                .monospacedDigit()
                .foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var contextualNotice: some View {
        if let issue = model.configurationIssue {
            PopoverAlertCard(kind: .warning) {
                HStack(spacing: 8) {
                    Text(issue.menuSummary)
                        .font(.small)
                        .foregroundStyle(Palette.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(issue.description)
                    Spacer(minLength: 4)
                    PopoverPillButton(title: String(localized: "Settings…"), reduceMotion: model.reduceMotion) {
                        openAfterDismiss { presenter.showSettings(.general) }
                    }
                }
            }
        }

        switch model.engineState {
        case .failed(let reason):
            PopoverAlertCard(kind: .error) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(reason)
                        .font(.small.weight(.medium))
                        .foregroundStyle(Palette.errorText)
                        .fixedSize(horizontal: false, vertical: true)
                    FlowLayout(spacing: 6) {
                        PopoverPillButton(
                            title: String(localized: "Restart Engine"),
                            prominent: true,
                            reduceMotion: model.reduceMotion
                        ) {
                            model.restart()
                        }
                        .accessibilityIdentifier("miri.menu.restart")
                        PopoverPillButton(
                            title: String(localized: "Show Logs in Finder"),
                            reduceMotion: model.reduceMotion
                        ) {
                            openAfterDismiss { model.showLogsInFinder() }
                        }
                    }
                }
            }
        case .stopped where !model.startBlockers.isEmpty:
            PopoverAlertCard(kind: .warning) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.statusText)
                        .font(.small.weight(.medium))
                        .foregroundStyle(Palette.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(AppModel.startsWhenReadySentence)
                        .font(.small)
                        .foregroundStyle(Palette.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                    FlowLayout(spacing: 6) {
                        PopoverPillButton(
                            title: String(localized: "Open Setup"),
                            prominent: true,
                            reduceMotion: model.reduceMotion
                        ) {
                            openAfterDismiss { presenter.showSettings(.setup) }
                        }
                        PopoverPillButton(
                            title: AppModel.cancelAutomaticStartTitle,
                            reduceMotion: model.reduceMotion
                        ) {
                            model.stop()
                        }
                    }
                }
            }
        case .running, .restarting, .stopped:
            let count = model.setupReviewCount
            if count > 0 {
                PopoverAlertCard(kind: .warning) {
                    HStack(spacing: 8) {
                        Text(String(localized: "Setup Checker… (\(count) to review)"))
                            .font(.small.weight(.medium))
                            .foregroundStyle(Palette.warningText)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        PopoverPillButton(title: String(localized: "Open Setup"), reduceMotion: model.reduceMotion) {
                            openAfterDismiss { presenter.showSettings(.setup) }
                        }
                        .accessibilityIdentifier("miri.menu.setup")
                    }
                }
            }
        }
    }

    private var findWindowShortcutLabel: String? {
        guard let chord = model.shortcuts?.chords(for: .findWindow).first else { return nil }
        return model.keyLayout.label(for: chord)
    }

    private var actionRows: some View {
        VStack(spacing: 2) {
            PopoverActionRow(
                title: String(localized: "Find a Window…"),
                systemImage: "magnifyingglass",
                shortcut: findWindowShortcutLabel,
                accessibilityID: "miri.menu.find_window",
                reduceMotion: model.reduceMotion
            ) {
                openAfterDismiss { presenter.windowPicker.show() }
            }
            .disabled(!model.engineState.isRunning)

            PopoverActionRow(
                title: String(localized: "Settings…"),
                systemImage: "gearshape",
                shortcut: "⌘,",  // Not interface text
                accessibilityID: "miri.menu.settings",
                reduceMotion: model.reduceMotion
            ) {
                openAfterDismiss { presenter.show(.settings) }
            }
            .keyboardShortcut(",", modifiers: .command)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 6)
    }

    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                moreMenu
                Spacer(minLength: 12)
                quitButton
            }
            VStack(alignment: .leading, spacing: 2) {
                moreMenu
                quitButton
            }
        }
        .padding(.horizontal, 7)
        .padding(.top, 5)
        .padding(.bottom, 6)
    }

    private var moreMenu: some View {
        Menu {
            Button("Restart Engine") { model.restart() }
                .disabled(!canRestartEngine)
            Button(setupCheckerTitle) {
                openAfterDismiss { presenter.showSettings(.setup) }
            }
            Divider()
            Button("Copy Diagnostics…") {
                openAfterDismiss { presenter.show(.diagnostics) }
            }
            if model.updater.supportsSparkle {
                Button("Check for Updates…") {
                    openAfterDismiss { model.updater.checkForUpdates() }
                }
                .disabled(!model.updater.canCheckForUpdates)
            }
            Button("Send Feedback…") {
                openAfterDismiss { NSWorkspace.shared.open(Feedback.email) }
            }
        } label: {
            PopoverFooterMoreLabel(reduceMotion: model.reduceMotion)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .tint(Palette.secondaryText)
        .fixedSize()
        .accessibilityLabel(String(localized: "More options"))
        .accessibilityIdentifier("miri.menu.more")
    }

    private var quitButton: some View {
        PopoverFooterButton(
            title: String(localized: "Quit Miri"),
            shortcut: "⌘Q",  // Not interface text
            accessibilityID: "miri.menu.quit",
            reduceMotion: model.reduceMotion
        ) {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q", modifiers: .command)
    }

    private var popoverDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(contrast == .increased ? 0.24 : 0.08))
            .frame(height: 1)
            .padding(.horizontal, 13)
    }

    private var isManagementOn: Bool {
        guard !model.stoppedByUser else { return false }
        switch model.engineState {
        case .running, .restarting: return true
        case .stopped, .failed: return false
        }
    }

    private var canRestartEngine: Bool {
        if case .failed = model.engineState { return true }
        return model.engineState.isRunning
    }

    private var managementBinding: Binding<Bool> {
        Binding(
            get: { isManagementOn },
            set: { enabled in
                if enabled {
                    model.start()
                } else {
                    model.stop()
                }
            }
        )
    }

    /// Names how many setup checks to review, with the same count as the Setup badge in Settings.
    private var setupCheckerTitle: String {
        let count = model.setupReviewCount
        return count == 0
            ? String(localized: "Setup Checker…") : String(localized: "Setup Checker… (\(count) to review)")
    }

    /// Runs a window-opening action on the next main-queue turn so dismissing the popover cannot steal activation back.
    private func openAfterDismiss(_ action: @escaping @MainActor () -> Void) {
        dismiss()
        DispatchQueue.main.async {
            MainActor.assumeIsolated(action)
        }
    }
}

private struct PopoverActionRow: View {
    let title: String
    let systemImage: String
    let shortcut: String?
    let accessibilityID: String
    let reduceMotion: Bool
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Button {
            hovered = false
            action()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: systemImage)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(hovered && isEnabled ? Palette.primaryText : Palette.primaryText.opacity(0.88))
                    .frame(width: 24, height: 24)
                    .background(
                        hovered && isEnabled ? Color.primary.opacity(0.14) : Color.primary.opacity(0.08),
                        in: .rect(cornerRadius: 6)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(
                                Color.primary.opacity(contrast == .increased ? 0.28 : 0.06),
                                lineWidth: contrast == .increased ? 1 : 0.5
                            )
                    }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .font(.rowTitle)
                        .foregroundStyle(Palette.primaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if let shortcut {
                        Text(KeyLayout.isolated(shortcut))
                            .font(.detail)
                            .monospacedDigit()
                            .foregroundStyle(Palette.tertiaryText)
                            .lineLimit(1)
                            .fixedSize()
                            .frame(minWidth: 22, alignment: .trailing)
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 31, alignment: .leading)
            .background(
                hovered && isEnabled ? Color.primary.opacity(0.09) : .clear,
                in: .rect(cornerRadius: 8)
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .contentShape(.rect(cornerRadius: 8))
        }
        .buttonStyle(PressScaleButtonStyle(reduceMotion: reduceMotion))
        .modifier(PopoverFocusRing(cornerRadius: 8))
        .opacity(isEnabled ? 1 : 0.42)
        .onHover { hovered = $0 }
        .onDisappear { hovered = false }
        .accessibilityIdentifier(accessibilityID)
    }
}

private struct PopoverFooterMoreLabel: View {
    let reduceMotion: Bool
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 12, weight: .medium))
            Text("More options")
                .font(.detail.weight(.medium))
                .fixedSize()
        }
        .foregroundStyle(hovered ? Palette.primaryText : Palette.secondaryText)
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .padding(.vertical, 4)
        .background(hovered ? Color.primary.opacity(0.09) : .clear, in: .rect(cornerRadius: 7))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
        .contentShape(.rect(cornerRadius: 7))
        .onHover { hovered = $0 }
        .onDisappear { hovered = false }
    }
}

private struct PopoverFooterButton: View {
    let title: String
    let shortcut: String
    let accessibilityID: String
    let reduceMotion: Bool
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button {
            hovered = false
            action()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.detail.weight(.medium))
                    .foregroundStyle(hovered ? Palette.primaryText : Palette.secondaryText)
                    .fixedSize()
                Text(shortcut)
                    .font(.detail)
                    .monospacedDigit()
                    .foregroundStyle(Palette.tertiaryText)
                    .frame(minWidth: 22, alignment: .leading)
            }
            .padding(.leading, 8)
            .padding(.trailing, 6)
            .padding(.vertical, 4)
            .background(hovered ? Color.primary.opacity(0.09) : .clear, in: .rect(cornerRadius: 7))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .contentShape(.rect(cornerRadius: 7))
        }
        .buttonStyle(PressScaleButtonStyle(reduceMotion: reduceMotion))
        .modifier(PopoverFocusRing(cornerRadius: 7))
        .onHover { hovered = $0 }
        .onDisappear { hovered = false }
        .accessibilityIdentifier(accessibilityID)
    }
}

private struct PopoverAlertCard<Content: View>: View {
    enum Kind {
        case warning
        case error
    }

    let kind: Kind
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(kind == .error ? Palette.errorTint : Palette.warningTint, in: .rect(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(kind == .error ? Palette.errorBorder : Palette.warningBorder, lineWidth: 1)
            )
            .padding(.horizontal, 8)
            .padding(.bottom, 8)
    }
}

private struct PopoverPillButton: View {
    let title: String
    var prominent: Bool = false
    let reduceMotion: Bool
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button {
            hovered = false
            action()
        } label: {
            Text(title)
                .font(.small.weight(.semibold))
                .foregroundStyle(prominent ? Color.white : Palette.primaryText)
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(backgroundColor, in: .rect(cornerRadius: 7))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
                .contentShape(.rect(cornerRadius: 7))
        }
        .buttonStyle(PressScaleButtonStyle(reduceMotion: reduceMotion))
        .modifier(PopoverFocusRing(cornerRadius: 7))
        .fixedSize()
        .onHover { hovered = $0 }
        .onDisappear { hovered = false }
    }

    private var backgroundColor: Color {
        if prominent {
            return hovered ? Palette.accent : Palette.accentFill
        }
        return Color.primary.opacity(hovered ? 0.16 : 0.1)
    }
}

/// Keyboard-only focus ring matching `Design.swift`'s segmented control, so mouse clicks never flash a ring.
private struct PopoverFocusRing: ViewModifier {
    let cornerRadius: CGFloat
    @FocusState private var focused: Bool
    @State private var showsFocusRing = false

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius + 2)
                    .strokeBorder(Palette.accent.opacity(0.65), lineWidth: 2)
                    .padding(-2)
                    .opacity(focused && showsFocusRing ? 1 : 0)
                    .allowsHitTesting(false)
            }
            .focused($focused)
            .focusEffectDisabled()
            .onChange(of: focused) { showsFocusRing = focused && NSApp.currentEvent?.type == .keyDown }
    }
}

/// Control Center-style switch that stays vivid when the popover is non-activating, with tactile thumb press stretch.
private struct PopoverSwitchStyle: ToggleStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            EmptyView()
        }
        .buttonStyle(SwitchTrackButtonStyle(isOn: configuration.isOn, reduceMotion: reduceMotion))
        .modifier(PopoverFocusRing(cornerRadius: 11))
        .accessibilityAddTraits(.isToggle)
    }
}

private struct SwitchTrackButtonStyle: ButtonStyle {
    let isOn: Bool
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        SwitchTrackView(isOn: isOn, isPressed: configuration.isPressed, reduceMotion: reduceMotion)
    }
}

private struct SwitchTrackView: View {
    let isOn: Bool
    let isPressed: Bool
    let reduceMotion: Bool
    @State private var hovered = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let thumbWidth: CGFloat = isPressed && !reduceMotion ? 22 : 18
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule()
                .fill(trackFill)
                .frame(width: 38, height: 22)
                .overlay {
                    Capsule()
                        .strokeBorder(trackBorder, lineWidth: contrast == .increased ? 1.5 : 0.5)
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isOn)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            Capsule()
                .fill(Color.white)
                .shadow(color: Color.black.opacity(0.22), radius: 1.5, y: 0.5)
                .shadow(color: Color.black.opacity(0.14), radius: 4, y: 1.5)
                .frame(width: thumbWidth, height: 18)
                .padding(2)
                .animation(reduceMotion ? nil : .spring(duration: 0.28, bounce: 0), value: isOn)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isPressed)
        }
        .contentShape(.capsule)
        .onHover { hovered = $0 }
        .onDisappear { hovered = false }
    }

    private var trackFill: Color {
        if isOn {
            return hovered ? Palette.accentFill : Palette.accent
        }
        return Color.primary.opacity(hovered ? 0.24 : 0.18)
    }

    private var trackBorder: Color {
        if contrast == .increased {
            return Palette.primaryText
        }
        return isOn ? Color.white.opacity(0.16) : Color.primary.opacity(0.12)
    }
}
