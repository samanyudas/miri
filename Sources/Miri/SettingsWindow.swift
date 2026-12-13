import AppKit
import MiriCore
import SwiftUI

struct SettingsView: View {
    enum Page: String, CaseIterable {
        case setup, general, layout, windowRules, shortcuts, gestures, diagnostics, license

        var title: String {
            switch self {
            case .setup: String(localized: "Setup")
            case .general: String(localized: "General")
            case .layout: String(localized: "Layout")
            case .windowRules: String(localized: "Window Rules")
            case .shortcuts: String(localized: "Shortcuts")
            case .gestures: String(localized: "Gestures")
            case .diagnostics: String(localized: "Diagnostics")
            case .license: String(localized: "License")
            }
        }

        var symbol: String {
            switch self {
            case .setup: "checkmark"
            case .general: "power"
            case .layout: "rectangle.split.3x1.fill"
            case .windowRules: "macwindow.on.rectangle"
            case .shortcuts: "keyboard"
            case .gestures: "hand.draw"
            case .diagnostics: "waveform.path.ecg"
            case .license: "key"
            }
        }
    }

    /// The user defaults key that remembers the page, so Settings reopens where it was left.
    static let pageKey = "settingsTab"

    @Bindable var model: AppModel

    var body: some View {
        // The reader stays inside the safe area, so it measures the title bar that the content runs under.
        GeometryReader { window in
            HStack(spacing: 0) {
                SettingsSidebar(model: model, page: $model.settingsPage)
                Group {
                    switch model.settingsPage {
                    case .setup: SetupSettings(model: model, page: $model.settingsPage)
                    case .general: GeneralSettings(model: model, page: $model.settingsPage)
                    case .layout: LayoutSettings(model: model)
                    case .windowRules: WindowRulesSettings(model: model)
                    case .shortcuts: ShortcutsSettings(model: model)
                    case .gestures: GestureSettings(model: model)
                    case .diagnostics: DiagnosticsSettings(model: model)
                    case .license: LicenseSettings(license: model.license)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.titleBarHeight, window.safeAreaInsets.top)
            }
            // The view fills the window frame set by WindowPresenter, under the title bar too.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
        }
        .background(Palette.content)
    }
}

struct SettingsSidebar: View {
    let model: AppModel
    @Binding var page: SettingsView.Page
    @FocusState private var focusedPage: SettingsView.Page?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            identity
                .padding(.top, 58)
                .padding(.bottom, 18)
            VStack(spacing: 2) {
                ForEach(SettingsView.Page.allCases, id: \.self) { item in
                    SidebarRow(page: item, selected: page == item, badge: badge(for: item)) { page = item }
                        .focused($focusedPage, equals: item)
                        // The up and down arrows change the page, as in a macOS sidebar, and take the focus along.
                        .onMoveCommand(perform: movePage)
                }
            }
            Spacer(minLength: 16)
            footer
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 14)
        .frame(width: 216)
        .frame(maxHeight: .infinity)
        .background(Palette.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle().fill(Palette.sidebarBorder).frame(width: 1)
        }
    }

    private func movePage(_ direction: MoveCommandDirection) {
        let pages = SettingsView.Page.allCases
        // Move from the row that has the keyboard focus, which Tab can put on a row other than the selected one.
        guard let index = pages.firstIndex(of: focusedPage ?? page) else { return }
        switch direction {
        case .up where index > 0: page = pages[index - 1]
        case .down where index < pages.count - 1: page = pages[index + 1]
        default: return
        }
        focusedPage = page
    }

    private var identity: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 36, height: 36)
                .padding(-2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Miri")
                    .font(.sidebarName)
                    .tracking(-0.15)
                    .foregroundStyle(Palette.primaryText)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Circle().fill(model.stateColor).frame(width: 7, height: 7)
                    // A longer state, such as Stopped after engine failures, wraps to a second line.
                    Text(model.sidebarStatus)
                        .font(.small)
                        .foregroundStyle(Palette.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 8)
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            managementButton
            Text(versionLine)
                .font(.small)
                .foregroundStyle(Palette.tertiaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 8)
    }

    /// The one control that starts, stops, or restarts window management from any page.
    @ViewBuilder private var managementButton: some View {
        switch model.engineState {
        case .running, .restarting:
            sidebarButton(String(localized: "Stop Window Management")) { model.stop() }
        case .failed:
            sidebarButton(String(localized: "Restart Engine")) { model.restart() }
        case .stopped where !model.startBlockers.isEmpty:
            sidebarButton(AppModel.cancelAutomaticStartTitle) { model.stop() }
        case .stopped:
            sidebarButton(String(localized: "Start Window Management")) { model.start() }
        }
    }

    /// Uses the same title as the page and menu buttons, so the action has one name everywhere.
    /// A drawn button, because the system bordered fill nearly matches the sidebar gray and keeps one line.
    private func sidebarButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.detail.weight(.medium))
                .foregroundStyle(Palette.primaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(SidebarButtonStyle())
    }

    private var versionLine: String {
        let engine = model.engineRevision.map { String($0.prefix(7)) } ?? String(localized: "unknown")
        return String(localized: "Version \(AppModel.shortVersion) · Engine \(engine)")
    }

    private func badge(for page: SettingsView.Page) -> Int {
        page == .setup ? model.setupReviewCount : 0
    }
}

/// A button on the sidebar: a lighter surface inside a one-point ring.
/// The ring is a whole point wide, so it draws as an even line on a 1x display too, where a thinner ring blurs unevenly.
/// A title too long for one line, as in some translations, wraps inside the same shape.
private struct SidebarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 28)
            .background(
                configuration.isPressed ? Palette.sidebarButtonPressed : Palette.sidebarButton,
                in: .rect(cornerRadius: 6)
            )
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.groupRing, lineWidth: 1))
            .contentShape(.rect)
    }
}

private struct SidebarRow: View {
    let page: SettingsView.Page
    let selected: Bool
    let badge: Int
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: 9) {
                Image(systemName: page.symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(selected ? Palette.accentFill : Palette.iconTile, in: .rect(cornerRadius: 5))
                Text(page.title)
                    .font(.rowTitle.weight(selected ? .semibold : .regular))
                    .foregroundStyle(Palette.primaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if badge > 0 {
                    Text("\(badge)")
                        .font(.small.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Palette.badge, in: .capsule)
                }
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 30)
            .background(selected ? Palette.accentTint : .clear, in: .rect(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(page.title)
        // A handle that stays the same in every language, for the verify-miri test tool.
        .accessibilityIdentifier("miri.page.\(page.rawValue)")
        .accessibilityValue(badge > 0 ? "\(badge) to review" : "")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

extension AppModel {
    func setting<Value>(_ key: WritableKeyPath<MiriSettings, Value>) -> Binding<Value> {
        Binding(get: { self.settings[keyPath: key] }, set: { value in self.update { $0[keyPath: key] = value } })
    }

    /// Setup checks relevant to the user's selected strip gesture, hiding unused finger counts.
    var visibleSetupChecks: [SetupCheck] {
        SetupChecker.visibleChecks(setupChecks, stripGesture: settings.stripGesture)
    }

    /// How many setup checks to review: only the blockers while Miri waits for setup, otherwise every problem.
    /// The Setup badge and the menu use this count, so they never disagree with the waiting banner.
    var setupReviewCount: Int {
        if !startBlockers.isEmpty { return startBlockers.count }
        return visibleSetupChecks.filter { if case .problem = $0.status { true } else { false } }.count
    }

    /// What happens while Miri waits for setup, in the same words in Settings, Set Up Miri, and the menu.
    static let startsWhenReadySentence = String(localized: "Miri starts by itself when the required checks pass.")

    /// The action that keeps Miri stopped while it waits for setup, which would otherwise start it by itself.
    static let cancelAutomaticStartTitle = String(localized: "Cancel Automatic Start")

    /// A few words for the sidebar about whether Miri is managing windows.
    var sidebarStatus: String {
        switch engineState {
        case .running:
            let count = screenNames.count
            // The catalog holds the singular and plural forms.
            return String(localized: "Running · \(count) displays")
        case .restarting: return String(localized: "Restarting the engine")
        case .failed: return String(localized: "Stopped after engine failures")
        case .stopped:
            if !startBlockers.isEmpty { return String(localized: "Waiting for setup") }
            return stoppedByUser ? String(localized: "Stopped by you") : String(localized: "Stopped")
        }
    }

    var stateColor: Color {
        switch engineState {
        case .running: Palette.green
        case .restarting: Palette.orange
        case .failed: Palette.red
        case .stopped: startBlockers.isEmpty ? Palette.gray : Palette.orange
        }
    }
}

extension WindowPresenter {
    func showSettings(_ page: SettingsView.Page) {
        model.settingsPage = page
        show(.settings)
    }
}
