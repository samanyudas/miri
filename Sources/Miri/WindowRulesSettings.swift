import AppKit
import ApplicationServices
import MiriCore
import SwiftUI

// Not interface text
@_silgen_name("_AXUIElementGetWindow")
private func axUIElementGetWindow(_ element: AXUIElement, _ out: UnsafeMutablePointer<CGWindowID>) -> AXError

// Not interface text
@_silgen_name("CGDisplayCreateUUIDFromDisplayID")
private func cgDisplayCreateUUIDFromDisplayID(_ display: CGDirectDisplayID) -> Unmanaged<CFUUID>?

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
                            let windows = await OpenWindowInspector.capture(paths: model.paths)
                            activeSheet = .pickWindow(windows)
                        }
                    }
                    .controlSize(.large)
                    .buttonBorderShape(.roundedRectangle)
                    Button("Add App Rule…") {
                        Task {
                            let windows = await OpenWindowInspector.capture(paths: model.paths)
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
                    onSave: { updated in
                        model.saveWindowRule(updated)
                        activeSheet = nil
                    },
                    onCancel: { activeSheet = nil }
                )
            }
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
        let app = InstalledApp.resolve(bundleID: rule.bundleID)
        return HStack(spacing: 12) {
            if let icon = app.icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.bundleID.isEmpty ? String(localized: "Any App") : app.name)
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
                    RuleBadge(text: DisplayTargetPicker.label(for: display))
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
                        let windows = await OpenWindowInspector.capture(paths: model.paths)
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

/// Chooses the display a rule sends its windows to: any display, a display kind, or a connected display.
private struct DisplayTargetPicker: View {
    @Binding var selection: WindowRule.DisplayTarget?

    var body: some View {
        let displays = Self.connectedDisplays()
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

    static func label(for target: WindowRule.DisplayTarget) -> String {
        label(for: target, displays: connectedDisplays())
    }

    private static func label(for target: WindowRule.DisplayTarget, displays: [ConnectedDisplay]) -> String {
        switch target {
        case .builtIn: String(localized: "Built-in display")
        case .external: String(localized: "External display")
        case .main: String(localized: "Main display")
        case .named(let name): WindowRule.DisplayTarget.displayLabel(for: name, among: displays)
        }
    }

    private static func connectedDisplays() -> [ConnectedDisplay] {
        NSScreen.screens.map { screen in
            // Not interface text
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            let id = number.map { CGDirectDisplayID($0.uint32Value) } ?? 0
            let uuid: String? =
                if id != 0, let cfUUID = cgDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() {
                    CFUUIDCreateString(nil, cfUUID) as String
                } else {
                    nil
                }
            return ConnectedDisplay(
                name: screen.localizedName,
                uuid: uuid,
                minX: screen.frame.minX,
                minY: screen.frame.minY,
                id: id)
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

/// Sheet for picking an open window as an example, showing Miri's suggested match or fallback choices and live preview.
private struct PickOpenWindowSheet: View {
    private enum FallbackChoice: String, CaseIterable {
        case allWindows
        case titleContains
        case floatOnce
    }

    let existingRules: [WindowRule]
    let openWindows: [OpenWindowSnapshot]
    let onSave: (WindowRule) -> Void
    let onFloatOnce: (OpenWindowSnapshot) -> Void
    let onCancel: () -> Void

    @State private var picked: OpenWindowSnapshot?
    @State private var fallbackChoice: FallbackChoice = .allWindows
    @State private var titleContainsText = ""
    @State private var placementSelection: PlacementChoice = .float
    @State private var openInBackground = false
    @State private var display: WindowRule.DisplayTarget?

    private enum PlacementChoice: String, CaseIterable {
        case float
        case keepTiled
        case unchanged

        var placement: WindowRule.Placement? {
            switch self {
            case .float: .float
            case .keepTiled: .keepTiled
            case .unchanged: nil
            }
        }
    }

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
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Placement")
                                .font(.rowTitle)
                            Spacer()
                            Picker("Placement", selection: $placementSelection) {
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
                        DisplayTargetPicker(selection: $display)
                    }
                    if let candidate {
                        RulePreviewList(
                            items: WindowRules.preview(
                                saving: candidate,
                                in: existingRules,
                                openWindows: openWindows))
                    }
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
                .disabled(!canSave(candidate))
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
            display: display)
    }

    private func canSave(_ candidate: WindowRule?) -> Bool {
        guard let candidate else { return false }
        if case .titleContains(let needle) = candidate.matcher, needle.isEmpty { return false }
        return candidate.placement != nil || candidate.openInBackground || candidate.display != nil
    }
}

/// Sheet for adding an app-level rule or editing an existing rule.
private struct WindowRuleEditorSheet: View {
    private enum MatcherKind: String, CaseIterable {
        case allWindows
        case identifier
        case subrole
        case exactTitle
        case titleContains
    }

    private enum PlacementChoice: String, CaseIterable {
        case float
        case keepTiled
        case unchanged

        var placement: WindowRule.Placement? {
            switch self {
            case .float: .float
            case .keepTiled: .keepTiled
            case .unchanged: nil
            }
        }
    }

    let initialRule: WindowRule?
    let existingRules: [WindowRule]
    let openWindows: [OpenWindowSnapshot]
    let onSave: (WindowRule) -> Void
    let onCancel: () -> Void

    @State private var installedApps: [InstalledApp] = []
    @State private var bundleID: String
    @State private var matcherKind: MatcherKind
    @State private var matcherValue: String
    @State private var placementSelection: PlacementChoice
    @State private var openInBackground: Bool
    @State private var display: WindowRule.DisplayTarget?

    init(
        initialRule: WindowRule?,
        existingRules: [WindowRule],
        openWindows: [OpenWindowSnapshot],
        onSave: @escaping (WindowRule) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.initialRule = initialRule
        self.existingRules = existingRules
        self.openWindows = openWindows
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
        switch initialRule?.placement {
        case .float:
            _placementSelection = State(initialValue: .float)
        case nil where initialRule == nil:
            _placementSelection = State(initialValue: .float)
        case .keepTiled:
            _placementSelection = State(initialValue: .keepTiled)
        case nil:
            _placementSelection = State(initialValue: .unchanged)
        }
        _openInBackground = State(initialValue: initialRule?.openInBackground ?? false)
        _display = State(initialValue: initialRule?.display)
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

                    HStack {
                        Text("Placement")
                            .font(.rowTitle)
                        Spacer()
                        Picker("Placement", selection: $placementSelection) {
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

                    DisplayTargetPicker(selection: $display)

                    RulePreviewList(
                        items: WindowRules.preview(
                            saving: candidate,
                            replacing: initialRule?.id,
                            in: existingRules,
                            openWindows: openWindows))
                }
            }

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Save Rule") { onSave(candidate) }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.accentFill)
                    .disabled(!canSave(candidate))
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
            display: display)
    }

    private func canSave(_ rule: WindowRule) -> Bool {
        guard !rule.bundleID.isEmpty else { return false }
        switch rule.matcher {
        case .allWindows: break
        case .identifier(let v), .subrole(let v), .exactTitle(let v), .titleContains(let v):
            if v.isEmpty { return false }
        }
        return rule.placement != nil || rule.openInBackground || rule.display != nil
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
    private struct EngineStateResponse: Decodable {
        struct Workspace: Decodable {
            struct WindowEntry: Decodable {
                let windowId: UInt32
                let bundleId: String
                let appName: String
                let title: String
                let role: String?
                let subrole: String?
                let floating: Bool
                let column: UInt32?
                let autoFloats: Bool?
                let manualOverride: Bool?
            }
            let windows: [WindowEntry]
        }
        let virtualWorkspaces: [Workspace]
    }

    static func capture(paths: EnginePaths) async -> [OpenWindowSnapshot] {
        let ownBundleID = Bundle.main.bundleIdentifier
        let engineWindows: [EngineStateResponse.Workspace.WindowEntry]?
        if let data = await paths.request(["query", "state", "--json"]) {
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            if let state = try? decoder.decode(EngineStateResponse.self, from: data) {
                var seen: Set<UInt32> = []
                engineWindows = state.virtualWorkspaces.flatMap(\.windows).filter {
                    ($0.column != nil || $0.floating) && $0.bundleId != ownBundleID
                        && seen.insert($0.windowId).inserted
                }
            } else {
                engineWindows = nil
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
                let key = "\(entry.bundleId)\0\(entry.title)"
                let uniqueByTitle: OpenWindowSnapshot? = {
                    guard engineGrouped[key]?.count == 1,
                        let matches = axGrouped[key], matches.count == 1,
                        matches[0].id == 0 || matches[0].id == entry.windowId
                    else { return nil }
                    return matches[0]
                }()
                let ax = axByID[entry.windowId] ?? uniqueByTitle
                return OpenWindowSnapshot(
                    id: entry.windowId,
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
        guard AXIsProcessTrusted() else { return [] }
        let ownPID = getpid()
        var snapshots: [OpenWindowSnapshot] = []
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app.processIdentifier != ownPID {
            guard let bundleID = app.bundleIdentifier, !bundleID.isEmpty else { continue }
            let appName = app.localizedName ?? bundleID
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.25)
            guard let axWindows = attribute(kAXWindowsAttribute, of: element) as? [AXUIElement] else { continue }
            for window in axWindows {
                if attribute(kAXMinimizedAttribute, of: window) as? Bool == true { continue }
                var windowID: CGWindowID = 0
                if axUIElementGetWindow(window, &windowID) != .success {
                    windowID = 0
                }
                let role = attribute(kAXRoleAttribute, of: window) as? String
                let subrole = attribute(kAXSubroleAttribute, of: window) as? String
                let title = (attribute(kAXTitleAttribute, of: window) as? String) ?? ""
                let rawIdentifier = attribute("AXIdentifier", of: window) as? String  // Not interface text
                let identifier = rawIdentifier?.isEmpty == false ? rawIdentifier : nil
                var sizeSettable = DarwinBoolean(true)
                let autoFloats =
                    AXUIElementIsAttributeSettable(window, kAXSizeAttribute as CFString, &sizeSettable) == .success
                    && !sizeSettable.boolValue
                snapshots.append(
                    OpenWindowSnapshot(
                        id: windowID,
                        pid: app.processIdentifier,
                        bundleID: bundleID,
                        appName: appName,
                        title: title,
                        role: role,
                        subrole: subrole,
                        identifier: identifier,
                        isFloating: false,
                        autoFloats: autoFloats,
                        hasLivePlacement: false))
            }
        }
        return snapshots
    }

    private static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
}
