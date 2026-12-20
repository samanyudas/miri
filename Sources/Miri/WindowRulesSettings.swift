import AppKit
import MiriCore
import SwiftUI

struct WindowRulesSettings: View {
    private enum ActiveSheet: Identifiable {
        case pickWindow([OpenWindowSnapshot])
        case edit(WindowRule?, [OpenWindowSnapshot])

        var id: String {
            switch self {
            case .pickWindow: "pickWindow"
            case .edit(let rule, _): "edit-\(rule?.id ?? "new")"
            }
        }
    }

    let model: AppModel
    @State private var activeSheet: ActiveSheet?
    @State private var ruleToDelete: WindowRule?
    @State private var connectedDisplays = AccessibilityWindows.connectedDisplays()

    var body: some View {
        SettingsPage(
            title: String(localized: "Window Rules"),
            subtitle: String(
                localized:
                    "Float or keep tiled every window of an app, or only one kind of window. Narrower rules win; order below breaks ties."
            ),
            trailing: {
                HStack(spacing: 8) {
                    Button("Pick Window…") {
                        Task {
                            let windows = await OpenWindowInspector.capture(client: model.engineClient)
                            activeSheet = .pickWindow(windows)
                        }
                    }
                    .controlSize(.large)
                    .buttonBorderShape(.roundedRectangle)
                    Button("Add App Rule…") {
                        Task {
                            let windows = await OpenWindowInspector.capture(client: model.engineClient)
                            activeSheet = .edit(nil, windows)
                        }
                    }
                    .controlSize(.large)
                    .prominentButton()
                    .buttonBorderShape(.roundedRectangle)
                }
            }
        ) {
            ConfigurationIssueNotice(model: model)
            let rules = model.windowRules?.rules ?? []
            if rules.isEmpty {
                SettingsGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No window rules yet")
                            .font(.rowTitle.weight(.semibold))
                            .foregroundStyle(Palette.primaryText)
                        Text(
                            "Pick an open window to let Miri suggest a rule for that kind of window, or add a rule for an entire app."
                        )
                        .font(.detail)
                        .foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                SettingsSection(String(localized: "Rules")) {
                    ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
                        ruleRow(rule, index: index, count: rules.count)
                    }
                }
                Text(
                    "Changes apply to open matching windows right away. A manual Float or Tile choice on an open window takes priority until you cancel it or close the window."
                )
                .font(.detail)
                .foregroundStyle(Palette.secondaryText)
                .padding(.horizontal, 2)
            }
        }
        .sheet(item: $activeSheet) { sheet in
            let allRules = model.windowRules?.allConfiguredRules ?? []
            switch sheet {
            case .pickWindow(let openWindows):
                PickOpenWindowSheet(
                    existingRules: allRules,
                    openWindows: openWindows,
                    displays: connectedDisplays,
                    widthPresets: model.settings.widthPresets,
                    onSave: { rule in
                        model.saveWindowRule(rule)
                        activeSheet = nil
                    },
                    onFloatOnce: { window in
                        model.floatWindowOnce(window)
                        activeSheet = nil
                    },
                    onCancel: { activeSheet = nil }
                )
            case .edit(let rule, let openWindows):
                WindowRuleEditorSheet(
                    initialRule: rule,
                    existingRules: allRules,
                    openWindows: openWindows,
                    displays: connectedDisplays,
                    widthPresets: model.settings.widthPresets,
                    onSave: { updated in
                        model.saveWindowRule(updated)
                        activeSheet = nil
                    },
                    onCancel: { activeSheet = nil }
                )
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) {
            _ in
            connectedDisplays = AccessibilityWindows.connectedDisplays()
        }
        .alert(
            String(localized: "Remove window rule?"),
            isPresented: Binding(get: { ruleToDelete != nil }, set: { if !$0 { ruleToDelete = nil } }),
            presenting: ruleToDelete
        ) { rule in
            Button("Remove", role: .destructive) {
                model.removeWindowRule(id: rule.id)
                ruleToDelete = nil
            }
            Button("Cancel", role: .cancel) { ruleToDelete = nil }
        } message: { _ in
            Text(
                "Open windows matching this rule will update immediately using any remaining rules and normal defaults."
            )
        }
    }

    private func ruleRow(_ rule: WindowRule, index: Int, count: Int) -> some View {
        let app: InstalledApp? =
            switch rule.bundleFilter {
            case .any: nil
            case .exact(let bundleID): InstalledApp.resolve(bundleID: bundleID)
            }
        return HStack(spacing: 12) {
            if let icon = app?.icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(app?.name ?? String(localized: "Any App"))
                    .font(.rowTitle.weight(.medium))
                    .foregroundStyle(Palette.primaryText)
                Text(Self.matcherSummary(rule.matcher))
                    .font(.detail)
                    .foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                if let placement = rule.placement {
                    RuleBadge(
                        text: placement == .float
                            ? String(localized: "Float") : String(localized: "Keep tiled"))
                }
                if rule.openInBackground {
                    RuleBadge(text: String(localized: "Open in background"))
                }
                if let display = rule.display {
                    RuleBadge(text: DisplayTargetPicker.label(for: display, displays: connectedDisplays))
                }
                if let initialWidth = rule.effectiveInitialWidth {
                    RuleBadge(text: InitialWidthPicker.badgeLabel(for: initialWidth))
                }
            }
            HStack(spacing: 2) {
                Button {
                    model.moveWindowRule(id: rule.id, offset: -1)
                } label: {
                    Image(systemName: "chevron.up")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .disabled(index == 0)
                .help("Move rule up")
                .accessibilityLabel("Move rule up")

                Button {
                    model.moveWindowRule(id: rule.id, offset: 1)
                } label: {
                    Image(systemName: "chevron.down")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .disabled(index >= count - 1)
                .help("Move rule down")
                .accessibilityLabel("Move rule down")

                Button {
                    Task {
                        let windows = await OpenWindowInspector.capture(client: model.engineClient)
                        activeSheet = .edit(rule, windows)
                    }
                } label: {
                    Image(systemName: "pencil")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .help("Edit rule")
                .accessibilityLabel("Edit rule")

                Button {
                    ruleToDelete = rule
                } label: {
                    Image(systemName: "trash")
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .help("Remove rule")
                .accessibilityLabel("Remove rule")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    fileprivate static func matcherSummary(_ matcher: WindowRule.Matcher) -> String {
        switch matcher {
        case .allWindows: String(localized: "All windows of this app")
        case .identifier(let id): String(localized: "Window identifier: \(id)")
        case .subrole(let subrole): String(localized: "Window type: \(subrole)")
        case .exactTitle(let title): String(localized: "Title is \u{201C}\(title)\u{201D}")
        case .titleContains(let needle): String(localized: "Title contains \u{201C}\(needle)\u{201D}")
        }
    }
}

private struct DisplayTargetPicker: View {
    @Binding var selection: WindowRule.DisplayTarget?
    let displays: [ConnectedDisplay]

    var body: some View {
        SettingsRow(title: String(localized: "Display")) {
            Picker("Display", selection: $selection) {
                Text("Any display").tag(WindowRule.DisplayTarget?.none)
                ForEach(Self.options(saved: selection, displays: displays), id: \.target) { option in
                    Text(option.label).tag(Optional(option.target))
                }
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("miri.rules.display")
        }
    }

    static func label(for target: WindowRule.DisplayTarget, displays: [ConnectedDisplay]) -> String {
        switch target {
        case .builtIn: String(localized: "Built-in display")
        case .external: String(localized: "External display")
        case .main: String(localized: "Main display")
        case .named(let name): WindowRule.DisplayTarget.displayLabel(for: name, among: displays)
        }
    }

    private static func options(saved: WindowRule.DisplayTarget?, displays: [ConnectedDisplay]) -> [DisplayTargetOption]
    {
        var options: [DisplayTargetOption] = [
            DisplayTargetOption(target: .builtIn, label: String(localized: "Built-in display")),
            DisplayTargetOption(target: .external, label: String(localized: "External display")),
            DisplayTargetOption(target: .main, label: String(localized: "Main display")),
        ]
        options.append(contentsOf: WindowRule.DisplayTarget.connectedOptions(from: displays, preserving: saved))
        if let saved, !options.contains(where: { $0.target == saved }) {
            options.append(DisplayTargetOption(target: saved, label: label(for: saved, displays: displays)))
        }
        return options
    }
}

private struct InitialWidthPicker: View {
    @Binding var selection: WindowRule.InitialWidth?
    let preserved: WindowRule.InitialWidth?
    let presets: [Double]

    var body: some View {
        SettingsRow(title: String(localized: "Initial width")) {
            Picker("Initial width", selection: $selection) {
                Text("Default width").tag(WindowRule.InitialWidth?.none)
                ForEach(
                    WindowRule.InitialWidth.offeredOptions(
                        presets: presets, preserving: preserved, selected: selection),
                    id: \.self
                ) { option in
                    Text(Self.label(for: option)).tag(Optional(option))
                }
            }
            .labelsHidden()
            .fixedSize()
            .accessibilityIdentifier("miri.rules.initial_width")
        }
    }

    static func label(for width: WindowRule.InitialWidth) -> String {
        switch width {
        case .ratio(let ratio):
            widthPercentText(ratio)
        case .complementFocused:
            String(localized: "Fill remaining space")
        }
    }

    static func badgeLabel(for width: WindowRule.InitialWidth) -> String {
        switch width {
        case .ratio(let ratio):
            let formatted = widthPercentText(ratio)
            return String(localized: "Width \(formatted)")
        case .complementFocused:
            return String(localized: "Fill remaining space")
        }
    }
}

private enum PlacementChoice: CaseIterable {
    case float
    case keepTiled
    case unchanged

    init(placement: WindowRule.Placement?, defaultForNew: Bool = false) {
        switch placement {
        case .float: self = .float
        case .keepTiled: self = .keepTiled
        case nil: self = defaultForNew ? .float : .unchanged
        }
    }

    var placement: WindowRule.Placement? {
        switch self {
        case .float: .float
        case .keepTiled: .keepTiled
        case .unchanged: nil
        }
    }

    var title: String {
        switch self {
        case .float: String(localized: "Float")
        case .keepTiled: String(localized: "Keep tiled")
        case .unchanged: String(localized: "No change")
        }
    }

    var accessibilityID: String {
        switch self {
        case .float: "miri.rules.placement.float"
        case .keepTiled: "miri.rules.placement.keep_tiled"
        case .unchanged: "miri.rules.placement.unchanged"
        }
    }
}

private struct PlacementCardsSection: View {
    @Binding var selection: PlacementChoice
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(String(localized: "Placement"))
            HStack(spacing: 8) {
                ForEach(PlacementChoice.allCases, id: \.self) { choice in
                    card(for: choice)
                }
            }
            .onMoveCommand(perform: move)
        }
    }

    private func card(for choice: PlacementChoice) -> some View {
        let selected = selection == choice
        return Button {
            selection = choice
        } label: {
            VStack(spacing: 7) {
                glyph(for: choice)
                    .environment(\.layoutDirection, .leftToRight)
                    .accessibilityHidden(true)
                Text(choice.title)
                    .font(.detail.weight(.semibold))
                    .foregroundStyle(Palette.primaryText)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(selected ? Palette.accentTint : Palette.group, in: .rect(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        selected ? Palette.accent : Palette.groupRing,
                        lineWidth: selected ? (contrast == .increased ? 2 : 1.5) : 1
                    )
            )
            .contentShape(.rect)
        }
        .buttonStyle(PressScaleButtonStyle(reduceMotion: reduceMotion))
        .accessibilityLabel(choice.title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier(choice.accessibilityID)
    }

    private func glyph(for choice: PlacementChoice) -> some View {
        ZStack {
            HStack(spacing: 3) {
                switch choice {
                case .float:
                    RoundedRectangle(cornerRadius: 2).fill(Palette.gray.opacity(0.35))
                    RoundedRectangle(cornerRadius: 2).fill(Palette.gray.opacity(0.35))
                case .keepTiled:
                    RoundedRectangle(cornerRadius: 2).fill(Palette.gray.opacity(0.35))
                    RoundedRectangle(cornerRadius: 2).fill(Palette.accent)
                    RoundedRectangle(cornerRadius: 2).fill(Palette.gray.opacity(0.35))
                case .unchanged:
                    RoundedRectangle(cornerRadius: 2).fill(Palette.gray.opacity(0.35))
                    RoundedRectangle(cornerRadius: 2).fill(Palette.gray.opacity(0.35))
                    RoundedRectangle(cornerRadius: 2).fill(Palette.gray.opacity(0.35))
                }
            }
            .padding(4)
            if choice == .float {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Palette.accent)
                    .frame(width: 24, height: 15)
                    .shadow(color: .black.opacity(0.22), radius: 2.5, y: 1)
            }
        }
        .frame(width: 52, height: 30)
        .background(Palette.track, in: .rect(cornerRadius: 5))
    }

    private func move(_ direction: MoveCommandDirection) {
        let cases = PlacementChoice.allCases
        guard let index = cases.firstIndex(of: selection) else { return }
        switch direction {
        case .left where index > 0: selection = cases[index - 1]
        case .right where index < cases.count - 1: selection = cases[index + 1]
        default: break
        }
    }
}

private struct MoreOptionsCard: View {
    @Binding var isExpanded: Bool
    @Binding var openInBackground: Bool
    @Binding var display: WindowRule.DisplayTarget?
    @Binding var initialWidth: WindowRule.InitialWidth?
    let placement: PlacementChoice
    let preservedInitialWidth: WindowRule.InitialWidth?
    let displays: [ConnectedDisplay]
    let widthPresets: [Double]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SettingsGroup {
            Button {
                if reduceMotion {
                    isExpanded.toggle()
                } else {
                    withAnimation(.easeOut(duration: 0.16)) { isExpanded.toggle() }
                }
            } label: {
                HStack(spacing: 8) {
                    Text("More options")
                        .font(.rowTitle.weight(.medium))
                        .foregroundStyle(Palette.primaryText)
                    Spacer(minLength: 8)
                    if !isExpanded {
                        collapsedSummary
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.secondaryText)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(minHeight: 42)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("miri.rules.more_options")
            .accessibilityValue(isExpanded ? String(localized: "Expanded") : String(localized: "Collapsed"))

            if isExpanded {
                SettingsRow(title: String(localized: "Open in background")) {
                    RowSwitch(label: String(localized: "Open in background"), isOn: $openInBackground)
                        .accessibilityIdentifier("miri.rules.open_in_background")
                }
                DisplayTargetPicker(selection: $display, displays: displays)
                if placement != .float {
                    InitialWidthPicker(
                        selection: $initialWidth,
                        preserved: preservedInitialWidth,
                        presets: widthPresets)
                }
            }
        }
    }

    @ViewBuilder private var collapsedSummary: some View {
        let badges = activeBadges
        if badges.isEmpty {
            Text(
                placement == .float
                    ? String(localized: "Display, background")
                    : String(localized: "Display, background, width")
            )
            .font(.detail)
            .foregroundStyle(Palette.secondaryText)
            .lineLimit(1)
        } else {
            HStack(spacing: 5) {
                ForEach(badges, id: \.self) { badge in
                    RuleStatusPill(text: badge, emphasized: true)
                }
            }
        }
    }

    private var activeBadges: [String] {
        var result: [String] = []
        if openInBackground { result.append(String(localized: "Background")) }
        if let display { result.append(DisplayTargetPicker.label(for: display, displays: displays)) }
        if placement != .float, let initialWidth {
            result.append(InitialWidthPicker.label(for: initialWidth))
        }
        return result
    }
}

private struct RuleActionSection: View {
    @Binding var placement: PlacementChoice
    @Binding var openInBackground: Bool
    @Binding var display: WindowRule.DisplayTarget?
    @Binding var initialWidth: WindowRule.InitialWidth?
    @Binding var showMoreOptions: Bool
    var preservedInitialWidth: WindowRule.InitialWidth?
    let displays: [ConnectedDisplay]
    let widthPresets: [Double]
    let candidate: WindowRule?
    var emptyPreviewPrompt: String?
    var replacingRuleID: String?
    let existingRules: [WindowRule]
    let openWindows: [OpenWindowSnapshot]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PlacementCardsSection(selection: $placement)
            MoreOptionsCard(
                isExpanded: $showMoreOptions,
                openInBackground: $openInBackground,
                display: $display,
                initialWidth: $initialWidth,
                placement: placement,
                preservedInitialWidth: preservedInitialWidth,
                displays: displays,
                widthPresets: widthPresets)
            RulePreviewList(
                items: previewItems,
                emptyMessage: emptyPreviewMessage)
        }
    }

    private var previewItems: [WindowRulePreviewItem] {
        guard let candidate else { return [] }
        return WindowRules.preview(
            saving: candidate,
            replacing: replacingRuleID,
            in: existingRules,
            openWindows: openWindows)
    }

    private var emptyPreviewMessage: String {
        if candidate == nil, let emptyPreviewPrompt {
            return emptyPreviewPrompt
        }
        return String(
            localized: "No currently open windows match this rule. It will apply when matching windows open."
        )
    }
}

private struct RuleBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.small.weight(.medium))
            .foregroundStyle(Palette.primaryText)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Palette.chip, in: .rect(cornerRadius: 5))
    }
}

private struct RuleStatusPill: View {
    let text: String
    var emphasized = false

    var body: some View {
        Text(text)
            .font(.small.weight(.medium))
            .foregroundStyle(emphasized ? Palette.accentText : Palette.secondaryText)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(emphasized ? Palette.accentTint : Palette.chip, in: .rect(cornerRadius: 5))
    }
}

private struct WindowAppIcon: View {
    let bundleID: String
    var size: CGFloat = 18

    var body: some View {
        if let icon = InstalledApp.resolve(bundleID: bundleID).icon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "macwindow")
                .font(.system(size: size * 0.65, weight: .medium))
                .foregroundStyle(Palette.secondaryText)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

private struct PickedWindowPill: View {
    let window: OpenWindowSnapshot

    var body: some View {
        let app = InstalledApp.resolve(bundleID: window.bundleID)
        let appName = app.name.isEmpty ? window.appName : app.name
        let title = window.title.isEmpty ? appName : window.title
        HStack(spacing: 7) {
            WindowAppIcon(bundleID: window.bundleID, size: 16)
            Text(title)
                .font(.small.weight(.medium))
                .foregroundStyle(Palette.primaryText)
                .lineLimit(1)
            if title != appName {
                Text(verbatim: "·")
                    .font(.small)
                    .foregroundStyle(Palette.tertiaryText)
                    .accessibilityHidden(true)
                Text(appName)
                    .font(.small)
                    .foregroundStyle(Palette.secondaryText)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Palette.chip, in: .rect(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.groupRing, lineWidth: 1))
    }
}

private struct SheetFooterBar<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Palette.divider).frame(height: 1)
            ButtonRow(leading: { leading }, content: { trailing })
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(Palette.content)
        }
    }
}

extension SheetFooterBar where Leading == EmptyView {
    init(@ViewBuilder trailing: () -> Trailing) {
        self.init(leading: { EmptyView() }, trailing: trailing)
    }
}

private struct PickOpenWindowSheet: View {
    private enum FallbackChoice {
        case allWindows
        case titleContains
        case floatOnce
    }

    let existingRules: [WindowRule]
    let openWindows: [OpenWindowSnapshot]
    let displays: [ConnectedDisplay]
    let widthPresets: [Double]
    let onSave: (WindowRule) -> Void
    let onFloatOnce: (OpenWindowSnapshot) -> Void
    let onCancel: () -> Void

    @State private var picked: OpenWindowSnapshot?
    @State private var fallbackChoice: FallbackChoice = .allWindows
    @State private var titleContainsText = ""
    @State private var placementSelection: PlacementChoice = .float
    @State private var openInBackground = false
    @State private var display: WindowRule.DisplayTarget?
    @State private var initialWidth: WindowRule.InitialWidth?
    @State private var showMoreOptions = false
    @FocusState private var titleFieldFocused: Bool

    var body: some View {
        Group {
            if let window = picked {
                configureView(for: window)
            } else {
                windowListView
            }
        }
        .background(Palette.content)
    }

    private var windowListView: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Pick an Open Window")
                    .font(.heroTitle)
                    .foregroundStyle(Palette.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Text("Choose an open window as an example. Miri will suggest a rule for that kind of window.")
                    .font(.detail)
                    .foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 14)

            if openWindows.isEmpty {
                Text("No open windows from other apps were found.")
                    .font(.rowTitle)
                    .foregroundStyle(Palette.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 20)
            } else {
                ScrollView {
                    SettingsGroup {
                        ForEach(Array(openWindows.enumerated()), id: \.offset) { _, window in
                            let app = InstalledApp.resolve(bundleID: window.bundleID)
                            Button {
                                select(window)
                            } label: {
                                HStack(spacing: 10) {
                                    WindowAppIcon(bundleID: window.bundleID, size: 22)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(window.title.isEmpty ? app.name : window.title)
                                            .font(.rowTitle.weight(.medium))
                                            .foregroundStyle(Palette.primaryText)
                                            .lineLimit(1)
                                        Text(app.name)
                                            .font(.small)
                                            .foregroundStyle(Palette.secondaryText)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 8)
                                    if window.isFloating {
                                        RuleStatusPill(text: String(localized: "Floating"))
                                    }
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Palette.tertiaryText)
                                        .accessibilityHidden(true)
                                }
                                .padding(.horizontal, 13)
                                .padding(.vertical, 9)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(window.title.isEmpty ? app.name : window.title)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)
                }
            }

            SheetFooterBar {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .frame(width: 504, height: 460)
    }

    @ViewBuilder
    private func configureView(for window: OpenWindowSnapshot) -> some View {
        let suggestion = WindowRuleSuggestion.suggest(for: window, among: openWindows)
        let candidate = candidateRule(for: window, suggestion: suggestion)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("New Rule from Window")
                    .font(.heroTitle)
                    .foregroundStyle(Palette.primaryText)
                    .accessibilityAddTraits(.isHeader)
                PickedWindowPill(window: window)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 14)

            VStack(alignment: .leading, spacing: 14) {
                switch suggestion {
                case .reliable(let matcher):
                    SettingsGroup {
                        SettingsRow(
                            title: WindowRulesSettings.matcherSummary(matcher),
                            detail: String(localized: "Suggested match")
                        ) {
                            EmptyView()
                        }
                    }
                case .unreliable:
                    SettingsGroup {
                        NoticeRow(
                            kind: .info,
                            text: String(
                                localized:
                                    "Miri could not find a reliable identifier, window type, or static title for this window. Choose how to proceed:"
                            )
                        )
                        SettingsRow(title: String(localized: "Match")) {
                            Picker("Match", selection: $fallbackChoice) {
                                Text("All windows of this app").tag(FallbackChoice.allWindows)
                                Text("Title contains").tag(FallbackChoice.titleContains)
                                Text("Float once").tag(FallbackChoice.floatOnce)
                            }
                            .labelsHidden()
                            .fixedSize()
                            .accessibilityIdentifier("miri.rules.scope")
                        }
                        if fallbackChoice == .titleContains {
                            TextField("Title contains", text: $titleContainsText, prompt: Text("Title contains"))
                                .labelsHidden()
                                .textFieldStyle(.plain)
                                .font(.rowTitle)
                                .fieldBox(focused: titleFieldFocused)
                                .focused($titleFieldFocused)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                        }
                    }
                }

                if suggestion != .unreliable || fallbackChoice != .floatOnce {
                    RuleActionSection(
                        placement: $placementSelection,
                        openInBackground: $openInBackground,
                        display: $display,
                        initialWidth: $initialWidth,
                        showMoreOptions: $showMoreOptions,
                        displays: displays,
                        widthPresets: widthPresets,
                        candidate: candidate,
                        existingRules: existingRules,
                        openWindows: openWindows)
                } else {
                    SettingsGroup {
                        NoticeRow(
                            kind: .info,
                            text: String(localized: "Floats this open window now without creating a saved rule.")
                        )
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 18)

            SheetFooterBar(
                leading: {
                    Button("Back") { picked = nil }
                },
                trailing: {
                    Button("Cancel", action: onCancel)
                        .keyboardShortcut(.cancelAction)
                    if suggestion == .unreliable && fallbackChoice == .floatOnce {
                        Button("Float Once") { onFloatOnce(window) }
                            .prominentButton()
                            .keyboardShortcut(.defaultAction)
                    } else {
                        Button("Save Rule") {
                            if let candidate { onSave(candidate) }
                        }
                        .prominentButton()
                        .disabled(candidate?.isValidToSave != true)
                        .keyboardShortcut(.defaultAction)
                    }
                })
        }
        .frame(width: 504)
    }

    private func select(_ window: OpenWindowSnapshot) {
        picked = window
        fallbackChoice = .allWindows
        titleContainsText = window.title
        placementSelection = .float
        openInBackground = false
        display = nil
        initialWidth = nil
        showMoreOptions = false
    }

    private func candidateRule(for window: OpenWindowSnapshot, suggestion: WindowRuleSuggestion) -> WindowRule? {
        let matcher: WindowRule.Matcher
        switch suggestion {
        case .reliable(let suggested):
            matcher = suggested
        case .unreliable:
            switch fallbackChoice {
            case .allWindows: matcher = .allWindows
            case .titleContains:
                matcher = .titleContains(titleContainsText.trimmingCharacters(in: .whitespacesAndNewlines))
            case .floatOnce: return nil
            }
        }
        return WindowRule(
            bundleID: window.bundleID,
            matcher: matcher,
            placement: placementSelection.placement,
            openInBackground: openInBackground,
            display: display,
            initialWidth: placementSelection == .float ? nil : initialWidth)
    }
}

private struct WindowRuleEditorSheet: View {
    private enum MatcherKind {
        case allWindows
        case identifier
        case subrole
        case exactTitle
        case titleContains
    }

    let initialRule: WindowRule?
    let existingRules: [WindowRule]
    let openWindows: [OpenWindowSnapshot]
    let displays: [ConnectedDisplay]
    let widthPresets: [Double]
    let onSave: (WindowRule) -> Void
    let onCancel: () -> Void

    @State private var installedApps: [InstalledApp] = []
    @State private var bundleID: String
    @State private var matcherKind: MatcherKind
    @State private var matcherValue: String
    @State private var placementSelection: PlacementChoice
    @State private var openInBackground: Bool
    @State private var display: WindowRule.DisplayTarget?
    @State private var initialWidth: WindowRule.InitialWidth?
    @State private var showMoreOptions: Bool
    @FocusState private var matchFieldFocused: Bool

    init(
        initialRule: WindowRule?,
        existingRules: [WindowRule],
        openWindows: [OpenWindowSnapshot],
        displays: [ConnectedDisplay],
        widthPresets: [Double],
        onSave: @escaping (WindowRule) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.initialRule = initialRule
        self.existingRules = existingRules
        self.openWindows = openWindows
        self.displays = displays
        self.widthPresets = widthPresets
        self.onSave = onSave
        self.onCancel = onCancel
        _bundleID = State(initialValue: initialRule?.bundleID ?? "")
        let initialMatcher = initialRule?.matcher ?? .allWindows
        switch initialMatcher {
        case .allWindows:
            _matcherKind = State(initialValue: .allWindows)
            _matcherValue = State(initialValue: "")
        case .identifier(let id):
            _matcherKind = State(initialValue: .identifier)
            _matcherValue = State(initialValue: id)
        case .subrole(let subrole):
            _matcherKind = State(initialValue: .subrole)
            _matcherValue = State(initialValue: subrole)
        case .exactTitle(let title):
            _matcherKind = State(initialValue: .exactTitle)
            _matcherValue = State(initialValue: title)
        case .titleContains(let needle):
            _matcherKind = State(initialValue: .titleContains)
            _matcherValue = State(initialValue: needle)
        }
        let placement = PlacementChoice(placement: initialRule?.placement, defaultForNew: initialRule == nil)
        let bg = initialRule?.openInBackground ?? false
        let savedDisplay = initialRule?.display
        let savedWidth = initialRule?.initialWidth
        _placementSelection = State(initialValue: placement)
        _openInBackground = State(initialValue: bg)
        _display = State(initialValue: savedDisplay)
        _initialWidth = State(initialValue: savedWidth)
        _showMoreOptions = State(
            initialValue: bg || savedDisplay != nil || (placement != .float && savedWidth != nil))
    }

    var body: some View {
        let candidate = currentRule
        let needsAppSelection = bundleID.isEmpty && initialRule?.bundleFilter != .any
        VStack(alignment: .leading, spacing: 0) {
            Text(initialRule == nil ? String(localized: "Add App Rule") : String(localized: "Edit Window Rule"))
                .font(.heroTitle)
                .foregroundStyle(Palette.primaryText)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 14)

            VStack(alignment: .leading, spacing: 14) {
                SettingsGroup {
                    SettingsRow(title: String(localized: "Application")) {
                        Picker("Application", selection: $bundleID) {
                            Text("Choose an app…").tag("")
                            ForEach(installedApps) { app in
                                Text(app.name).tag(app.bundleID)
                            }
                            if !bundleID.isEmpty && !installedApps.contains(where: { $0.bundleID == bundleID }) {
                                Text(bundleID).tag(bundleID)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .accessibilityIdentifier("miri.rules.application")
                    }
                    SettingsRow(title: String(localized: "Match")) {
                        Picker("Match", selection: $matcherKind) {
                            Text("All windows of this app").tag(MatcherKind.allWindows)
                            Text("Title contains").tag(MatcherKind.titleContains)
                            Text("Exact title").tag(MatcherKind.exactTitle)
                            Text("Accessibility identifier").tag(MatcherKind.identifier)
                            Text("Window type").tag(MatcherKind.subrole)
                        }
                        .labelsHidden()
                        .fixedSize()
                        .accessibilityIdentifier("miri.rules.match")
                    }
                    if matcherKind != .allWindows {
                        TextField("Match value", text: $matcherValue, prompt: Text("Match value"))
                            .labelsHidden()
                            .textFieldStyle(.plain)
                            .font(.rowTitle)
                            .fieldBox(focused: matchFieldFocused)
                            .focused($matchFieldFocused)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                    }
                }

                RuleActionSection(
                    placement: $placementSelection,
                    openInBackground: $openInBackground,
                    display: $display,
                    initialWidth: $initialWidth,
                    showMoreOptions: $showMoreOptions,
                    preservedInitialWidth: initialRule?.initialWidth,
                    displays: displays,
                    widthPresets: widthPresets,
                    candidate: needsAppSelection ? nil : candidate,
                    emptyPreviewPrompt: String(localized: "Choose an app to preview matching open windows."),
                    replacingRuleID: initialRule?.id,
                    existingRules: existingRules,
                    openWindows: openWindows)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 18)

            SheetFooterBar {
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save Rule") { onSave(candidate) }
                    .prominentButton()
                    .disabled(!candidate.isValidToSave)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 504)
        .background(Palette.content)
        .onAppear {
            if installedApps.isEmpty { installedApps = InstalledApp.allInstalled() }
        }
    }

    private var currentRule: WindowRule {
        let trimmed = matcherValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let matcher: WindowRule.Matcher =
            switch matcherKind {
            case .allWindows: .allWindows
            case .identifier: .identifier(trimmed)
            case .subrole: .subrole(trimmed)
            case .exactTitle: .exactTitle(trimmed)
            case .titleContains: .titleContains(trimmed)
            }
        return WindowRule(
            id: initialRule?.id ?? "",
            bundleID: bundleID,
            matcher: matcher,
            placement: placementSelection.placement,
            openInBackground: openInBackground,
            display: display,
            initialWidth: placementSelection == .float ? nil : initialWidth)
    }
}

private struct RulePreviewList: View {
    private static let collapsedLimit = 3

    let items: [WindowRulePreviewItem]
    let emptyMessage: String
    @State private var showAll = false

    var body: some View {
        let hiddenCount = max(0, items.count - Self.collapsedLimit)
        let visibleItems = showAll ? items : Array(items.prefix(Self.collapsedLimit))
        let changingCount = items.filter(\.willChange).count

        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(title: String(localized: "Matching open windows")) {
                if !items.isEmpty {
                    RuleStatusPill(
                        text: changingCount > 0
                            ? String(localized: "\(changingCount) of \(items.count) change")
                            : String(localized: "\(items.count) open"),
                        emphasized: changingCount > 0)
                }
            }
            SettingsGroup {
                if items.isEmpty {
                    Text(emptyMessage)
                        .font(.detail)
                        .foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    if showAll && items.count > Self.collapsedLimit {
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(Array(visibleItems.enumerated()), id: \.offset) { index, item in
                                    if index > 0 { Rectangle().fill(Palette.divider).frame(height: 1) }
                                    previewRow(for: item)
                                }
                            }
                        }
                        .frame(height: min(CGFloat(items.count) * 48, 192))
                    } else {
                        ForEach(Array(visibleItems.enumerated()), id: \.offset) { _, item in
                            previewRow(for: item)
                        }
                    }
                    if hiddenCount > 0 {
                        Button {
                            showAll.toggle()
                        } label: {
                            Text(
                                showAll
                                    ? String(localized: "Show fewer")
                                    : String(localized: "Show \(hiddenCount) more")
                            )
                            .font(.small.weight(.medium))
                            .foregroundStyle(Palette.accentText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("miri.rules.preview_toggle")
                    }
                }
            }
        }
        .onChange(of: items.count) {
            if items.count <= Self.collapsedLimit { showAll = false }
        }
    }

    private func previewRow(for item: WindowRulePreviewItem) -> some View {
        let app = InstalledApp.resolve(bundleID: item.window.bundleID)
        let appName = app.name.isEmpty ? item.window.appName : app.name
        let title = item.window.title.isEmpty ? appName : item.window.title
        return HStack(spacing: 10) {
            WindowAppIcon(bundleID: item.window.bundleID, size: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.detail.weight(.medium))
                    .foregroundStyle(Palette.primaryText)
                    .lineLimit(1)
                Text(appName)
                    .font(.small)
                    .foregroundStyle(Palette.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            RuleStatusPill(text: statusText(for: item), emphasized: item.willChange)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
    }

    private func statusText(for item: WindowRulePreviewItem) -> String {
        guard let willFloat = item.willFloat else {
            return String(localized: "Placement unknown")
        }
        if item.willChange {
            return willFloat ? String(localized: "Will float") : String(localized: "Will tile")
        }
        return willFloat ? String(localized: "Stays floating") : String(localized: "Stays tiled")
    }
}
