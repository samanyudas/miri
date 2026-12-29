import MiriCore
import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        // The reader stays inside the safe area, so it measures the title bar that the content runs under.
        GeometryReader { window in
            HStack(spacing: 0) {
                SettingsSidebar(model: model, page: $model.settingsPage)
                Group {
                    switch model.settingsPage {
                    case .setup: SetupSettings(model: model)
                    case .general: GeneralSettings(model: model)
                    case .layout: LayoutSettings(model: model)
                    case .windowRules: WindowRulesSettings(model: model)
                    case .shortcuts: ShortcutsSettings(model: model)
                    case .gestures: GestureSettings(model: model)
                    case .diagnostics: DiagnosticsSettings(model: model)
                    case .license: LicenseSettings(license: model.license, deepLink: model.licenseDeepLink)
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

private struct SettingsSidebar: View {
    let model: AppModel
    @Binding var page: SettingsTab
    @FocusState private var focusedPage: SettingsTab?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            identity
                .padding(.top, 58)
                .padding(.bottom, 18)
            VStack(spacing: 2) {
                ForEach(SettingsTab.allCases, id: \.self) { item in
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
        let pages = SettingsTab.allCases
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
            MiriAppIcon(size: 36, inset: -2)
            VStack(alignment: .leading, spacing: 1) {
                Text("Miri")
                    .font(.sidebarName)
                    .tracking(-0.15)
                    .foregroundStyle(Palette.primaryText)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Circle().fill(model.stateColor).frame(width: 7, height: 7)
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
        return String(localized: "Version \(model.shortVersion) · Engine \(engine)")
    }

    private func badge(for page: SettingsTab) -> Int {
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
    let page: SettingsTab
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
        .accessibilityValue(badge > 0 ? String(localized: "\(badge) setup issues") : "")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
