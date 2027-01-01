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
        // Grows with a longer translation, so the status and the notice each stay on one line.
        .frame(minWidth: 292, maxWidth: 400)
        // The menu bar window keeps its first width unless the content insists on its own.
        .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder private var licenseBlockedContent: some View {
        titleAndStatus(model.statusText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 13)
            .padding(.top, 11)
            .padding(.bottom, 9)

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
        if !model.desktops.isEmpty {
            popoverDivider
            PopoverDesktops(
                desktops: model.desktops,
                reduceMotion: model.reduceMotion,
                goTo: { desktop in openAfterDismiss { model.goToDesktop(desktop) } },
                add: { openAfterDismiss { model.addDesktop() } })
        }
        popoverDivider
        actionRows
        popoverDivider
        footer
    }

    private var header: some View {
        HStack(spacing: 10) {
            titleAndStatus(headerStatus)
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
        .padding(.top, 11)
        .padding(.bottom, 9)
    }

    /// Says what happened. The notice below it says what to do.
    private var headerStatus: String {
        if case .failed = model.engineState, !model.stoppedAfterClash { return String(localized: "Stopped") }
        return model.sidebarStatus
    }

    /// The app icon beside a title over its status.
    private func titleAndStatus(_ status: String) -> some View {
        HStack(spacing: 10) {
            MiriAppIcon(size: 30, inset: -2)
            VStack(alignment: .leading, spacing: 1) {
                Text("Miri")
                    .font(.body.weight(.medium))
                Text(status)
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var contextualNotice: some View {
        if let issue = model.configurationIssue {
            PopoverNotice(title: issue.menuSummary) {
                Button("View Error…") { openAfterDismiss { presenter.showSettings(.general) } }
            }
            .help(issue.description)
        }

        switch model.engineState {
        case .failed(let reason):
            PopoverNotice(
                isError: !model.stoppedAfterClash,
                title: model.stoppedAfterClash
                    ? String(localized: "Quit the other app") : String(localized: "Engine stopped")
            ) {
                Button("Restart Engine") { model.restart() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("miri.menu.restart")
            }
            .help(reason)
        case .stopped where !model.startBlockers.isEmpty:
            if let blocker = model.startBlockers.first {
                PopoverNotice(title: blocker.title) {
                    if blocker.id == .accessibility {
                        Button("Open Settings…") { openAfterDismiss { model.openSystemSettings(for: blocker) } }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("miri.menu.allow")
                    } else {
                        Button("Open Setup") { openAfterDismiss { presenter.showSettings(.setup) } }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .help(AppModel.startsWhenReadySentence)
            }
        case .running, .restarting, .stopped:
            let count = model.setupReviewCount
            if count > 0 {
                // The catalog holds the singular and plural forms.
                PopoverNotice(title: String(localized: "\(count) setup issues")) {
                    Button("Open Setup") { openAfterDismiss { presenter.showSettings(.setup) } }
                        .accessibilityIdentifier("miri.menu.setup")
                }
            }
        }
    }

    private func shortcutLabel(for action: ShortcutAction) -> String? {
        guard let chord = model.shortcuts?.chords(for: action).first else { return nil }
        return model.keyLayout.label(for: chord)
    }

    private var actionRows: some View {
        VStack(spacing: 2) {
            PopoverActionRow(
                title: String(localized: "Find a Window…"),
                systemImage: "magnifyingglass",
                shortcut: shortcutLabel(for: .findWindow),
                accessibilityID: "miri.menu.find_window",
                reduceMotion: model.reduceMotion
            ) {
                openAfterDismiss { presenter.windowPicker.show() }
            }
            .disabled(!model.engineState.isRunning)

            PopoverActionRow(
                title: String(localized: "Window Overview"),
                systemImage: "rectangle.grid.3x1",
                shortcut: shortcutLabel(for: .engine(command: "overview")),
                accessibilityID: "miri.menu.overview",
                reduceMotion: model.reduceMotion
            ) {
                openAfterDismiss { model.toggleOverview() }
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
            if case .stopped = model.engineState, !model.startBlockers.isEmpty {
                Button(AppModel.cancelAutomaticStartTitle) { model.stop() }
            }
            Divider()
            if case .failed = model.engineState {
                Button("Show Logs in Finder") { openAfterDismiss { model.showLogsInFinder() } }
            }
            Button("Review Diagnostics…") {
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
        // The catalog holds the singular and plural forms.
        return count == 0
            ? String(localized: "Setup Checker…") : String(localized: "Setup Checker… (\(count) issues)")
    }

    /// Runs a window-opening action on the next main-queue turn so dismissing the popover cannot steal activation back.
    private func openAfterDismiss(_ action: @escaping @MainActor () -> Void) {
        dismiss()
        DispatchQueue.main.async {
            MainActor.assumeIsolated(action)
        }
    }
}

struct PopoverDesktops: View {
    let desktops: [VirtualDesktop]
    let reduceMotion: Bool
    let goTo: (VirtualDesktop) -> Void
    let add: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Desktops")
                .font(.small.weight(.semibold))
                .foregroundStyle(Palette.secondaryText)
                .accessibilityAddTraits(.isHeader)
            FlowLayout(spacing: 5) {
                ForEach(desktops) { desktop in
                    PopoverDesktopPill(
                        label: Text(verbatim: String(desktop.number)),
                        name: desktop.name,
                        isInView: desktop.isInView,
                        accessibilityID: "miri.menu.desktop.\(desktop.number)",
                        reduceMotion: reduceMotion
                    ) {
                        goTo(desktop)
                    }
                }
                PopoverDesktopPill(
                    label: Text(Image(systemName: "plus")),
                    name: String(localized: "Add desktop"),
                    isInView: false,
                    accessibilityID: "miri.menu.desktop.add",
                    reduceMotion: reduceMotion,
                    action: add)
            }
            // A fixed width, because the popover measures its content at the ideal width, where nothing wraps.
            .frame(width: 266, alignment: .leading)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
    }
}

private struct PopoverDesktopPill: View {
    let label: Text
    let name: String
    let isInView: Bool
    let accessibilityID: String
    let reduceMotion: Bool
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.colorSchemeContrast) private var contrast

    private var fill: Color {
        isInView ? Palette.accentFill : Color.primary.opacity(hovered ? 0.14 : 0.08)
    }

    var body: some View {
        Button {
            hovered = false
            action()
        } label: {
            label
                .font(.detail.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(isInView ? .white : Palette.primaryText)
                .padding(.horizontal, 6)
                .frame(minWidth: 28, minHeight: 24)
                .background(fill, in: .rect(cornerRadius: 6))
                .overlay {
                    if contrast == .increased {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.primaryText, lineWidth: 1)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
                .contentShape(.rect(cornerRadius: 6))
        }
        .buttonStyle(PressScaleButtonStyle(reduceMotion: reduceMotion))
        .modifier(PopoverFocusRing(cornerRadius: 6))
        .onHover { hovered = $0 }
        .onDisappear { hovered = false }
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isInView ? .isSelected : [])
        .accessibilityIdentifier(accessibilityID)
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

    var body: some View {
        Button {
            hovered = false
            action()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: systemImage)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .frame(width: 18)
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
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
            .modifier(PopoverHoverPill(cornerRadius: 8, hovered: hovered && isEnabled, reduceMotion: reduceMotion))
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
                .font(.detail)
                .fixedSize()
        }
        .foregroundStyle(hovered ? Palette.primaryText : Palette.secondaryText)
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .padding(.vertical, 4)
        .modifier(PopoverHoverPill(cornerRadius: 7, hovered: hovered, reduceMotion: reduceMotion))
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
                    .font(.detail)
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
            .modifier(PopoverHoverPill(cornerRadius: 7, hovered: hovered, reduceMotion: reduceMotion))
        }
        .buttonStyle(PressScaleButtonStyle(reduceMotion: reduceMotion))
        .modifier(PopoverFocusRing(cornerRadius: 7))
        .onHover { hovered = $0 }
        .onDisappear { hovered = false }
        .accessibilityIdentifier(accessibilityID)
    }
}

private struct PopoverHoverPill: ViewModifier {
    let cornerRadius: CGFloat
    let hovered: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .background(hovered ? Color.primary.opacity(0.09) : .clear, in: .rect(cornerRadius: cornerRadius))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .contentShape(.rect(cornerRadius: cornerRadius))
    }
}

/// One line that names what to fix, with the button that fixes it. A long translation puts the button below.
private struct PopoverNotice<Actions: View>: View {
    var isError = false
    let title: String
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: isError ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .symbolRenderingMode(.multicolor)
                .frame(width: 18)
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(title).lineLimit(1)
                    Spacer(minLength: 8)
                    actions.fixedSize()
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).fixedSize(horizontal: false, vertical: true)
                    actions.fixedSize()
                }
            }
            .controlSize(.small)
        }
        .font(.body)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 13)
        .padding(.bottom, 11)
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
            return Color.accentColor.opacity(hovered ? 0.88 : 1)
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
