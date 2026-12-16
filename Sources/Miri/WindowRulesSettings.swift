import AppKit
import ApplicationServices
import MiriCore
import SwiftUI

struct WindowRulesSettings: View {
    private enum ActiveSheet: Identifiable {
        case pickWindow([OpenWindowSnapshot])
        case addApp([OpenWindowSnapshot])
        case edit(WindowRule, [OpenWindowSnapshot])

        var id: String {
            switch self {
            case .pickWindow: "pickWindow"
            case .addApp: "addApp"
            case .edit(let rule, _): "edit-\(rule.id)"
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
                            activeSheet = .addApp(windows)
                        }
                    }
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accentFill)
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
            case .addApp(let openWindows):
                WindowRuleEditorSheet(
                    initialRule: nil,
                    existingRules: allRules,
                    openWindows: openWindows,
                    displays: connectedDisplays,
                    widthPresets: model.settings.widthPresets,
                    onSave: { rule in
                        model.saveWindowRule(rule)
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
        let app = rule.bundleID.isEmpty ? nil : InstalledApp.resolve(bundleID: rule.bundleID)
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

    static func matcherSummary(_ matcher: WindowRule.Matcher) -> String {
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
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Display")
                    .font(.rowTitle)
                Spacer()
                Picker("Display", selection: $selection) {
                    Text("Any display").tag(WindowRule.DisplayTarget?.none)
                    ForEach(Self.options(saved: selection, displays: displays), id: \.target) { option in
                        Text(option.label).tag(Optional(option.target))
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            Text(
                "Matching windows open on this display when it is connected. With Apply Window Rules, they also move there when displays change."
            )
            .font(.small)
            .foregroundStyle(Palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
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

    /// The display kinds, then each connected display (by UUID when multiple share a model name),
    /// then the saved display if it is not among the connected options.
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
    let isDisabled: Bool

    var body: some View {
        let effectiveSelection = Binding<WindowRule.InitialWidth?>(
            get: { isDisabled ? nil : selection },
            set: { selection = $0 })
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Initial width")
                    .font(.rowTitle)
                    .foregroundStyle(isDisabled ? Palette.secondaryText : Palette.primaryText)
                Spacer()
                Picker("Initial width", selection: effectiveSelection) {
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
                .disabled(isDisabled)
            }
            Text(
                isDisabled
                    ? String(localized: "Switch Placement to Keep tiled or No change to set an initial width.")
                    : String(
                        localized:
                            "Applies when matching tiled windows open. Fill remaining space uses the width left beside the focused window."
                    )
            )
            .font(.small)
            .foregroundStyle(Palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    static func label(for width: WindowRule.InitialWidth) -> String {
        switch width {
        case .ratio(let ratio):
            ratio.formatted(.percent.precision(.fractionLength(0...2)))
        case .complementFocused:
            String(localized: "Fill remaining space")
        }
    }

    static func badgeLabel(for width: WindowRule.InitialWidth) -> String {
        switch width {
        case .ratio(let ratio):
            let formatted = ratio.formatted(.percent.precision(.fractionLength(0...2)))
            return String(localized: "Width \(formatted)")
        case .complementFocused:
            return String(localized: "Fill remaining space")
        }
    }
}

private enum PlacementChoice: String, CaseIterable {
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
}

extension WindowRule {
    fileprivate var isValidToSave: Bool {
        guard !bundleID.isEmpty else { return false }
        switch matcher {
        case .allWindows: break
        case .identifier(let value), .subrole(let value), .exactTitle(let value), .titleContains(let value):
            if value.isEmpty { return false }
        }
        return placement != nil || openInBackground || display != nil || effectiveInitialWidth != nil
    }
}

private struct RuleActionSection: View {
    @Binding var placement: PlacementChoice
    @Binding var openInBackground: Bool
    @Binding var display: WindowRule.DisplayTarget?
    @Binding var initialWidth: WindowRule.InitialWidth?
    var preservedInitialWidth: WindowRule.InitialWidth?
    let displays: [ConnectedDisplay]
    let widthPresets: [Double]
    let candidate: WindowRule?
    var replacingRuleID: String?
    let existingRules: [WindowRule]
    let openWindows: [OpenWindowSnapshot]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Placement")
                        .font(.rowTitle)
                    Spacer()
                    Picker("Placement", selection: $placement) {
                        Text("Float").tag(PlacementChoice.float)
                        Text("Keep tiled").tag(PlacementChoice.keepTiled)
                        Text("No change").tag(PlacementChoice.unchanged)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 260)
                }
                Toggle("Open in background", isOn: $openInBackground)
                    .toggleStyle(.switch)
                DisplayTargetPicker(selection: $display, displays: displays)
                InitialWidthPicker(
                    selection: $initialWidth,
                    preserved: preservedInitialWidth,
                    presets: widthPresets,
                    isDisabled: placement == .float)
            }
            if let candidate {
                RulePreviewList(
                    items: WindowRules.preview(
                        saving: candidate,
                        replacing: replacingRuleID,
                        in: existingRules,
                        openWindows: openWindows))
            }
        }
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

private struct PickOpenWindowSheet: View {
    private enum FallbackChoice: String, CaseIterable {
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

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(picked == nil ? String(localized: "Pick an Open Window") : String(localized: "New Rule from Window"))
                .font(.heroTitle)
                .foregroundStyle(Palette.primaryText)

            if let window = picked {
                configureView(for: window)
            } else {
                windowListView
            }
        }
        .padding(22)
        .frame(width: 540, height: 500)
        .background(Palette.content)
    }

    private var windowListView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose an open window as an example. Miri will suggest a rule for that kind of window.")
                .font(.detail)
                .foregroundStyle(Palette.secondaryText)
            if openWindows.isEmpty {
                Text("No open windows from other apps were found.")
                    .font(.rowTitle)
                    .foregroundStyle(Palette.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(Array(openWindows.enumerated()), id: \.offset) { _, window in
                            let app = InstalledApp.resolve(bundleID: window.bundleID)
                            Button {
                                select(window)
                            } label: {
                                HStack(spacing: 10) {
                                    if let icon = app.icon {
                                        Image(nsImage: icon)
                                            .resizable()
                                            .frame(width: 22, height: 22)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(window.title.isEmpty ? app.name : window.title)
                                            .font(.rowTitle.weight(.medium))
                                            .foregroundStyle(Palette.primaryText)
                                            .lineLimit(1)
                                        Text(app.name)
                                            .font(.small)
                                            .foregroundStyle(Palette.secondaryText)
                                    }
                                    Spacer()
                                    if window.isFloating {
                                        RuleBadge(text: String(localized: "Floating"))
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(Palette.chip.opacity(0.6), in: .rect(cornerRadius: 7))
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(window.title.isEmpty ? app.name : window.title)
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    @ViewBuilder
    private func configureView(for window: OpenWindowSnapshot) -> some View {
        let suggestion = WindowRuleSuggestion.suggest(for: window, among: openWindows)
        let candidate = candidateRule(for: window, suggestion: suggestion)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch suggestion {
                case .reliable(let matcher):
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Suggested match")
                            .font(.small.weight(.semibold))
                            .foregroundStyle(Palette.secondaryText)
                        Text(WindowRulesSettings.matcherSummary(matcher))
                            .font(.rowTitle.weight(.medium))
                            .foregroundStyle(Palette.primaryText)
                    }
                case .unreliable:
                    VStack(alignment: .leading, spacing: 8) {
                        Text(
                            "Miri could not find a reliable identifier, window type, or static title for this window. Choose how to proceed:"
                        )
                        .font(.detail)
                        .foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        Picker("Match choice", selection: $fallbackChoice) {
                            Text("All windows of this app").tag(FallbackChoice.allWindows)
                            Text("Title contains").tag(FallbackChoice.titleContains)
                            Text("Float once").tag(FallbackChoice.floatOnce)
                        }
                        .pickerStyle(.radioGroup)
                        .labelsHidden()
                        if fallbackChoice == .titleContains {
                            TextField("Title contains", text: $titleContainsText)
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                }

                if suggestion != .unreliable || fallbackChoice != .floatOnce {
                    RuleActionSection(
                        placement: $placementSelection,
                        openInBackground: $openInBackground,
                        display: $display,
                        initialWidth: $initialWidth,
                        displays: displays,
                        widthPresets: widthPresets,
                        candidate: candidate,
                        existingRules: existingRules,
                        openWindows: openWindows)
                } else {
                    Text("Floats this open window now without creating a saved rule.")
                        .font(.detail)
                        .foregroundStyle(Palette.secondaryText)
                }
            }
        }
        HStack {
            Button("Back") { picked = nil }
            Spacer()
            Button("Cancel", action: onCancel)
                .keyboardShortcut(.cancelAction)
            if suggestion == .unreliable && fallbackChoice == .floatOnce {
                Button("Float Once") { onFloatOnce(window) }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accentFill)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Save Rule") {
                    if let candidate { onSave(candidate) }
                }
                .buttonStyle(.borderedProminent)
                .tint(Palette.accentFill)
                .disabled(candidate?.isValidToSave != true)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func select(_ window: OpenWindowSnapshot) {
        picked = window
        fallbackChoice = .allWindows
        titleContainsText = window.title
        placementSelection = .float
        openInBackground = false
        display = nil
        initialWidth = nil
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
    private enum MatcherKind: String, CaseIterable {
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
        _placementSelection = State(
            initialValue: PlacementChoice(placement: initialRule?.placement, defaultForNew: initialRule == nil))
        _openInBackground = State(initialValue: initialRule?.openInBackground ?? false)
        _display = State(initialValue: initialRule?.display)
        _initialWidth = State(initialValue: initialRule?.initialWidth)
    }

    var body: some View {
        let candidate = currentRule
        VStack(alignment: .leading, spacing: 16) {
            Text(initialRule == nil ? String(localized: "Add App Rule") : String(localized: "Edit Window Rule"))
                .font(.heroTitle)
                .foregroundStyle(Palette.primaryText)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Application")
                            .font(.small.weight(.semibold))
                            .foregroundStyle(Palette.secondaryText)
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
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Match")
                            .font(.small.weight(.semibold))
                            .foregroundStyle(Palette.secondaryText)
                        Picker("Match", selection: $matcherKind) {
                            Text("All windows of this app").tag(MatcherKind.allWindows)
                            Text("Title contains").tag(MatcherKind.titleContains)
                            Text("Exact title").tag(MatcherKind.exactTitle)
                            Text("Accessibility identifier").tag(MatcherKind.identifier)
                            Text("Window type").tag(MatcherKind.subrole)
                        }
                        .labelsHidden()
                        if matcherKind != .allWindows {
                            TextField("Match value", text: $matcherValue)
                                .textFieldStyle(.roundedBorder)
                        }
                    }

                    RuleActionSection(
                        placement: $placementSelection,
                        openInBackground: $openInBackground,
                        display: $display,
                        initialWidth: $initialWidth,
                        preservedInitialWidth: initialRule?.initialWidth,
                        displays: displays,
                        widthPresets: widthPresets,
                        candidate: candidate,
                        replacingRuleID: initialRule?.id,
                        existingRules: existingRules,
                        openWindows: openWindows)
                }
            }

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save Rule") { onSave(candidate) }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accentFill)
                    .disabled(!candidate.isValidToSave)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 540, height: 500)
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
    let items: [WindowRulePreviewItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "Matching open windows (\(items.count))"))
                .font(.small.weight(.semibold))
                .foregroundStyle(Palette.secondaryText)
            if items.isEmpty {
                Text("No currently open windows match this rule. It will apply when matching windows open.")
                    .font(.detail)
                    .foregroundStyle(Palette.secondaryText)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        HStack(spacing: 8) {
                            Text(item.window.title.isEmpty ? item.window.appName : item.window.title)
                                .font(.detail.weight(.medium))
                                .foregroundStyle(Palette.primaryText)
                                .lineLimit(1)
                            Spacer()
                            Text(statusText(for: item))
                                .font(.small)
                                .foregroundStyle(item.willChange ? Palette.accentText : Palette.secondaryText)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Palette.chip.opacity(0.6), in: .rect(cornerRadius: 6))
                    }
                }
            }
        }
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

/// Captures open windows of other apps from the running engine (`query state`) and enriches each with
/// `AXIdentifier` (and falls back to Accessibility directly if the engine is stopped).
enum OpenWindowInspector {
    static func capture(client: EngineClient) async -> [OpenWindowSnapshot] {
        let ownBundleID = Bundle.main.bundleIdentifier
        let engineWindows: [EngineQueryState.Window]?
        if let state = try? await client.queryState() {
            var seen: Set<Int32> = []
            engineWindows = state.virtualWorkspaces.flatMap(\.windows).filter {
                ($0.column != nil || $0.floating) && !$0.bundleId.isEmpty && $0.bundleId != ownBundleID
                    && seen.insert($0.windowId).inserted
            }
        } else {
            engineWindows = nil
        }

        return await MainActor.run {
            let axSnapshots = inspectViaAccessibility()
            guard let engineWindows, !engineWindows.isEmpty else {
                return axSnapshots
            }
            let axByID = Dictionary(
                axSnapshots.filter { $0.id != 0 }.map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first })
            // Only use (bundleID, title) fallback when that key is unique on BOTH sides and has no conflicting CGWindowID.
            let axGrouped = Dictionary(grouping: axSnapshots) { "\($0.bundleID)\0\($0.title)" }
            let engineGrouped = Dictionary(grouping: engineWindows) { "\($0.bundleId)\0\($0.title)" }
            return engineWindows.map { entry in
                let windowID = UInt32(bitPattern: entry.windowId)
                let key = "\(entry.bundleId)\0\(entry.title)"
                let uniqueByTitle: OpenWindowSnapshot? = {
                    guard engineGrouped[key]?.count == 1,
                        let matches = axGrouped[key], matches.count == 1,
                        matches[0].id == 0 || matches[0].id == windowID
                    else { return nil }
                    return matches[0]
                }()
                let ax = axByID[windowID] ?? uniqueByTitle
                return OpenWindowSnapshot(
                    id: windowID,
                    pid: ax?.pid ?? 0,
                    bundleID: entry.bundleId,
                    appName: entry.appName,
                    title: entry.title,
                    role: entry.role ?? ax?.role,
                    subrole: entry.subrole ?? ax?.subrole,
                    identifier: ax?.identifier,
                    isFloating: entry.floating,
                    autoFloats: entry.autoFloats ?? ax?.autoFloats ?? false,
                    manualOverride: entry.manualOverride)
            }
            .sorted {
                let appOrder = $0.appName.localizedStandardCompare($1.appName)
                if appOrder != .orderedSame { return appOrder == .orderedAscending }
                let titleOrder = $0.title.localizedStandardCompare($1.title)
                if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
                return $0.id < $1.id
            }
        }
    }

    private static func inspectViaAccessibility() -> [OpenWindowSnapshot] {
        AccessibilityWindows.openWindowsOfRegularApps(requiringBundleID: true).compactMap { app, window in
            guard let bundleID = app.bundleIdentifier, !bundleID.isEmpty else { return nil }
            let appName = app.localizedName ?? bundleID
            let role = AccessibilityWindows.attribute(kAXRoleAttribute, of: window) as? String
            let subrole = AccessibilityWindows.attribute(kAXSubroleAttribute, of: window) as? String
            let title = (AccessibilityWindows.attribute(kAXTitleAttribute, of: window) as? String) ?? ""
            // Not interface text
            let rawIdentifier = AccessibilityWindows.attribute("AXIdentifier", of: window) as? String
            let identifier = rawIdentifier?.isEmpty == false ? rawIdentifier : nil
            let autoFloats = AccessibilityWindows.isAttributeSettable(kAXSizeAttribute, of: window) == false
            return OpenWindowSnapshot(
                id: AccessibilityWindows.windowID(of: window),
                pid: app.processIdentifier,
                bundleID: bundleID,
                appName: appName,
                title: title,
                role: role,
                subrole: subrole,
                identifier: identifier,
                isFloating: false,
                autoFloats: autoFloats,
                hasLivePlacement: false)
        }
    }
}
