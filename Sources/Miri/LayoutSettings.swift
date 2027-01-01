import AppKit
import MiriCore
import SwiftUI

struct LayoutSettings: View {
    let model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var presetsText = ""
    @State private var presetsError: String?
    @FocusState private var editingPresets: Bool
    @State private var mainDisplayHeight = LayoutSettings.currentMainDisplayHeight()
    @State private var initialNewWindowWidth: NewWindowWidth?

    var body: some View {
        SettingsPage(title: String(localized: "Layout")) {
            ConfigurationIssueNotice(model: model)
            SettingsSection(String(localized: "Gaps")) {
                gapRow(String(localized: "Between windows"), \.innerGap, accessibilityID: "miri.layout.inner_gap")
                gapRow(String(localized: "At screen edges"), \.outerGap, accessibilityID: "miri.layout.outer_gap")
            }
            SettingsSection(String(localized: "Column widths and motion")) {
                SettingsRow(
                    title: String(localized: "Width presets"),
                    detail: presetsDetail
                ) {
                    TextField("Width presets", text: $presetsText, prompt: Text("0.25, 0.5, 0.75"))
                        .labelsHidden()
                        .textFieldStyle(.plain)
                        .font(.rowTitle)
                        .fieldBox(focused: editingPresets)
                        .frame(width: 200)
                        .focused($editingPresets)
                        .accessibilityIdentifier("miri.layout.width_presets")
                        .onSubmit(applyPresets)
                        // Leaving the field applies it too, so an edit is never lost by clicking elsewhere.
                        .onChange(of: editingPresets) { if !editingPresets { applyPresets() } }
                }
                if let presetsError {
                    NoticeRow(kind: .error, text: presetsError)
                }
                SettingsRow(title: String(localized: "New window width")) {
                    Picker("New window width", selection: model.setting(\.newWindowWidth)) {
                        ForEach(
                            NewWindowWidth.offeredOptions(
                                presets: model.settings.widthPresets,
                                preserving: initialNewWindowWidth,
                                selected: model.settings.newWindowWidth
                            ),
                            id: \.self
                        ) { option in
                            Text(Self.newWindowWidthLabel(for: option)).tag(option)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("miri.layout.new_window_width")
                }
                SettingsRow(title: String(localized: "Animate window movement"), detail: motionDetail) {
                    RowSwitch(label: String(localized: "Animate window movement"), isOn: model.setting(\.animations))
                        .accessibilityIdentifier("miri.layout.animations")
                }
                if model.settings.animations && !reduceMotion {
                    SettingsRow(
                        title: String(localized: "Slide pictures of windows"),
                        detail: String(
                            localized: "Keeps motion smooth with slow apps. Needs Screen Recording permission."
                        )
                    ) {
                        RowSwitch(
                            label: String(localized: "Slide pictures of windows"),
                            isOn: screenRecordingBinding(.slideWindowPictures)
                        )
                        .accessibilityIdentifier("miri.layout.slide_window_pictures")
                    }
                    if model.needsScreenRecordingPermission(.slideWindowPictures) {
                        ScreenRecordingNoticeRow(model: model)
                    }
                }
            }
            SettingsSection(String(localized: "Focus")) {
                SettingsRow(
                    title: String(localized: "When focusing a column"),
                    detail: autoCenterDetail
                ) {
                    Picker("When focusing a column", selection: model.setting(\.autoCenter)) {
                        Text("Reveal on screen").tag(AutoCenterMode.off)
                        Text("Center on wide displays").tag(AutoCenterMode.wide)
                        Text("Always center").tag(AutoCenterMode.always)
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("miri.layout.auto_center")
                }
                SettingsRow(title: String(localized: "When a window closes, focus")) {
                    SegmentedChoice(
                        label: String(localized: "When a window closes, focus"),
                        selection: model.setting(\.focusOnClose),
                        accessibilityID: "miri.layout.focus_on_close",
                        options: [
                            (String(localized: "Prefer left"), .left, FocusOnClose.left.rawValue),
                            (String(localized: "Prefer right"), .right, FocusOnClose.right.rawValue),
                        ])
                }
                SettingsRow(title: String(localized: "Focused window border")) {
                    RowSwitch(
                        label: String(localized: "Focused window border"),
                        isOn: model.setting(\.focusBorder)
                    )
                    .accessibilityIdentifier("miri.layout.focus_border")
                }
                if model.settings.focusBorder {
                    SettingsRow(title: String(localized: "Border color")) {
                        FocusBorderColorControl(hex: model.setting(\.focusBorderColor))
                    }
                    NumericStepperRow(
                        title: String(localized: "Border width"),
                        value: model.setting(\.focusBorderWidth),
                        in: MiriSettings.focusBorderWidthRange,
                        formattedValue: String(localized: "\(formattedFocusBorderWidth) pt"),
                        accessibilityID: "miri.layout.focus_border.width")
                }
                SettingsRow(title: String(localized: "Dim unfocused windows")) {
                    RowSwitch(
                        label: String(localized: "Dim unfocused windows"),
                        isOn: model.setting(\.dimInactiveWindows)
                    )
                    .accessibilityIdentifier("miri.layout.dim_inactive")
                }
                if model.settings.dimInactiveWindows {
                    NumericStepperRow(
                        title: String(localized: "Dim amount"),
                        value: model.setting(\.dimInactivePercent),
                        in: MiriSettings.dimInactivePercentRange,
                        step: 5,
                        formattedValue: String(localized: "\(model.settings.dimInactivePercent)%"),
                        accessibilityID: "miri.layout.dim_inactive.amount")
                    SettingsRow(title: String(localized: "Dim floating and Picture-in-Picture windows")) {
                        RowSwitch(
                            label: String(localized: "Dim floating and Picture-in-Picture windows"),
                            isOn: model.setting(\.dimFloatingWindows)
                        )
                        .accessibilityIdentifier("miri.layout.dim_floating")
                    }
                }
            }
            SettingsSection(String(localized: "Stacks")) {
                StackLayoutPreview(
                    layout: model.settings.stackLayout,
                    animationsEnabled: model.settings.animations,
                    reduceMotion: reduceMotion
                )
                SettingsRow(
                    title: String(localized: "Stack layout"),
                    detail: stackLayoutDetail
                ) {
                    SegmentedChoice(
                        label: String(localized: "Stack layout"),
                        selection: model.setting(\.stackLayout),
                        accessibilityID: "miri.layout.stack_layout",
                        options: [
                            (String(localized: "Split height"), .split, StackLayout.split.rawValue),
                            (String(localized: "Full height"), .fullHeight, StackLayout.fullHeight.rawValue),
                        ])
                }
                SettingsRow(
                    title: String(localized: "Windows per stack"),
                    detail: stackLimitDetail
                ) {
                    Picker("Windows per stack", selection: model.setting(\.stackLimit)) {
                        Text(StackLimit.unlimitedOptionTitle(for: model.settings.stackLayout))
                            .tag(StackLimit.fit)
                        ForEach(
                            StackLimit.offeredCounts(
                                fit: mainDisplayFit,
                                configured: model.settings.stackLimit,
                                layout: model.settings.stackLayout
                            ),
                            id: \.self
                        ) { count in
                            Text("\(count)").tag(StackLimit.count(count))
                        }
                    }
                    .id(model.settings.stackLayout)
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("miri.layout.stack_limit")
                }
                SettingsRow(title: String(localized: "Maximized stacked window opens")) {
                    SegmentedChoice(
                        label: String(localized: "Maximized stacked window opens"),
                        selection: model.setting(\.maximizedWindowSide),
                        accessibilityID: "miri.layout.maximized_window_side",
                        options: [
                            (String(localized: "Left of its stack"), .left, MaximizedWindowSide.left.rawValue),
                            (String(localized: "Right of its stack"), .right, MaximizedWindowSide.right.rawValue),
                        ])
                }
            }
            .animation(stackLayoutTransitionAnimation, value: model.settings.stackLayout)
            SettingsSection(String(localized: "Miri Dock")) {
                SettingsRow(
                    title: String(localized: "Show Miri Dock"),
                    detail: String(
                        localized: "Shows the active display's columns, stacks, and off-screen windows."
                    )
                ) {
                    RowSwitch(label: String(localized: "Show Miri Dock"), isOn: model.setting(\.miriDock))
                        .accessibilityIdentifier("miri.layout.dock.show")
                }
                if model.settings.miriDock {
                    SettingsRow(
                        title: String(localized: "Dock placement"),
                        detail: String(localized: "Drag the dock's handle to move it between edges.")
                    ) {
                        SegmentedChoice(
                            label: String(localized: "Dock placement"),
                            selection: model.setting(\.miriDockPlacement),
                            accessibilityID: "miri.layout.dock.placement",
                            options: [
                                (String(localized: "Top left"), .topLeft, MiriDockPlacement.topLeft.rawValue),
                                (String(localized: "Left"), .left, MiriDockPlacement.left.rawValue),
                                (String(localized: "Right"), .right, MiriDockPlacement.right.rawValue),
                                (String(localized: "Bottom"), .bottom, MiriDockPlacement.bottom.rawValue),
                            ])
                    }
                    SettingsRow(
                        title: String(localized: "Dock visibility"),
                        detail: String(
                            localized:
                                "Auto-hide stays hidden while typing and appears during swipes, drags, or edge hover."
                        )
                    ) {
                        SegmentedChoice(
                            label: String(localized: "Dock visibility"),
                            selection: model.setting(\.miriDockVisibility),
                            accessibilityID: "miri.layout.dock.visibility",
                            options: [
                                (
                                    String(localized: "Auto-hide"), .contextualPeek,
                                    MiriDockVisibility.contextualPeek.rawValue
                                ),
                                (String(localized: "Always visible"), .always, MiriDockVisibility.always.rawValue),
                            ])
                    }
                    if model.settings.miriDockVisibility == .contextualPeek {
                        NumericStepperRow(
                            title: String(localized: "Hide delay"),
                            value: model.setting(\.miriDockHideDelayMs),
                            in: MiriSettings.dockHideDelayMsRange,
                            step: 100,
                            formattedValue: formattedDockHideDelay,
                            accessibilityID: "miri.layout.dock.hide_delay")
                    }
                    SettingsRow(title: String(localized: "Dim dock when not hovered")) {
                        RowSwitch(
                            label: String(localized: "Dim dock when not hovered"),
                            isOn: model.setting(\.miriDockDimInactive)
                        )
                        .accessibilityIdentifier("miri.layout.dock.dim_inactive")
                    }
                }
            }
            SettingsSection(String(localized: "Desktops")) {
                SettingsRow(
                    title: String(localized: "Keep empty desktops"),
                    detail: String(
                        localized: "When off, Miri removes an empty desktop as soon as you go to another one.")
                ) {
                    RowSwitch(
                        label: String(localized: "Keep empty desktops"),
                        isOn: model.setting(\.keepEmptyDesktops)
                    )
                    .accessibilityIdentifier("miri.layout.desktops.keep_empty")
                }
                SettingsRow(
                    title: String(localized: "Show desktop number after a switch"),
                    detail: String(localized: "Shows the number on the screen for a moment.")
                ) {
                    RowSwitch(
                        label: String(localized: "Show desktop number after a switch"),
                        isOn: model.setting(\.desktopNumberOnSwitch)
                    )
                    .accessibilityIdentifier("miri.layout.desktops.number_on_switch")
                }
                SettingsRow(
                    title: String(localized: "Show desktop number in menu bar"),
                    detail: String(
                        localized: "Shows the number beside Miri's icon when there are two or more desktops.")
                ) {
                    RowSwitch(
                        label: String(localized: "Show desktop number in menu bar"),
                        isOn: model.setting(\.menuBarDesktopNumber)
                    )
                    .accessibilityIdentifier("miri.layout.desktops.menu_bar_number")
                }
            }
            SettingsSection(String(localized: "Display changes")) {
                SettingsRow(
                    title: String(localized: "When displays change"),
                    detail: displayLayoutPolicyDetail
                ) {
                    Picker("When displays change", selection: model.setting(\.displayLayoutPolicy)) {
                        Text("Restore previous layout").tag(DisplayLayoutPolicy.restore)
                        Text("Follow macOS").tag(DisplayLayoutPolicy.keep)
                        Text("Apply Window Rules").tag(DisplayLayoutPolicy.rules)
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("miri.layout.display_layout_policy")
                }
                if model.settings.displayLayoutPolicy == .restore {
                    SettingsRow(
                        title: String(localized: "Reuse layout on a new display"),
                        detail: String(
                            localized:
                                "Moves a disconnected display's layout onto a new display plugged in its place."
                        )
                    ) {
                        RowSwitch(
                            label: String(localized: "Reuse layout on a new display"),
                            isOn: model.setting(\.portableDisplayTransfer)
                        )
                        .accessibilityIdentifier("miri.layout.portable_display_transfer")
                    }
                }
            }
            SettingsSection(String(localized: "Window overview")) {
                SettingsRow(
                    title: String(localized: "Show pictures of windows"),
                    detail: String(
                        localized:
                            "Shows each window's contents instead of its app icon. Needs Screen Recording permission.")
                ) {
                    RowSwitch(
                        label: String(localized: "Show pictures of windows"),
                        isOn: screenRecordingBinding(.overviewPreviews)
                    )
                    .accessibilityIdentifier("miri.layout.overview_previews")
                }
                if model.needsScreenRecordingPermission(.overviewPreviews) {
                    ScreenRecordingNoticeRow(model: model)
                }
            }
            SettingsSection(String(localized: "Displays side by side")) {
                SettingsRow(
                    title: String(localized: "Show peeking windows on shared display edges"),
                    detail: String(
                        localized:
                            "Draws the visible sliver of off-screen windows next to an adjacent display. Needs Screen Recording permission."
                    )
                ) {
                    RowSwitch(
                        label: String(localized: "Show peeking windows on shared display edges"),
                        isOn: screenRecordingBinding(.sharedEdgeSlices)
                    )
                    .accessibilityIdentifier("miri.layout.shared_edge_slices")
                }
                if model.needsScreenRecordingPermission(.sharedEdgeSlices) {
                    ScreenRecordingNoticeRow(model: model)
                }
            }
        }
        .onAppear {
            showPresets()
            if initialNewWindowWidth == nil { initialNewWindowWidth = model.settings.newWindowWidth }
        }
        .onChange(of: model.settings.widthPresets) { showPresets() }
        .onChange(of: presetsError) {
            if let presetsError { AccessibilityNotification.Announcement(presetsError).post() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) {
            _ in
            mainDisplayHeight = Self.currentMainDisplayHeight()
        }
    }

    private var presetsDetail: String {
        editingPresets && presetsText != formattedPresets
            ? String(localized: "Press Return to apply. Fractions of the display width, narrowest first.")
            : String(localized: "Fractions of the display width, narrowest first. \(cycleShortcutText)")
    }

    private var formattedPresets: String {
        model.settings.widthPresets.map { $0.formatted(.number.precision(.fractionLength(0...4))) }
            .joined(separator: ", ")
    }

    private var formattedDockHideDelay: String {
        let seconds = (Double(model.settings.miriDockHideDelayMs) / 1000.0)
            .formatted(.number.precision(.fractionLength(1...3)))
        return String(localized: "\(seconds) s")
    }

    private var formattedFocusBorderWidth: String {
        model.settings.focusBorderWidth.formatted(.number.precision(.fractionLength(0...1)))
    }

    private static func newWindowWidthLabel(for option: NewWindowWidth) -> String {
        switch option {
        case .ratio(let ratio):
            widthPercentText(ratio)
        case .appSize:
            String(localized: "Keep app size")
        }
    }

    private var autoCenterDetail: String? {
        model.settings.autoCenter == .wide ? String(localized: "Centers on displays 2:1 or wider.") : nil
    }

    private var displayLayoutPolicyDetail: String? {
        switch model.settings.displayLayoutPolicy {
        case .restore: nil
        case .keep: String(localized: "Leaves windows on whichever display macOS places them on.")
        case .rules: String(localized: "Re-applies your Window Rules, including display assignments.")
        }
    }

    private var stackLayoutDetail: String? {
        model.settings.stackLayout == .fullHeight
            ? String(localized: "One window fills the column; other stacked windows sit behind it.")
            : nil
    }

    private var stackLimitDetail: String? {
        model.settings.stackLayout == .split
            ? String(localized: "Up to \(mainDisplayFit) fit on the main display.")
            : nil
    }

    private var stackLayoutTransitionAnimation: Animation? {
        guard model.settings.animations else { return nil }
        return reduceMotion ? .easeOut(duration: 0.15) : .timingCurve(0.23, 1, 0.32, 1, duration: 0.20)
    }

    private var motionDetail: String? {
        reduceMotion ? String(localized: "Reduce Motion is on in System Settings, so windows move instantly.") : nil
    }

    /// Names the shortcuts bound to cycling the presets, which the user can change in Shortcuts.
    private var cycleShortcutText: String {
        let action = ShortcutAction.cyclePresetWidths
        guard let shortcuts = model.shortcuts else { return "" }
        let labels = shortcuts.chords(for: action).map(model.keyLayout.sentenceLabel(for:))
        return labels.isEmpty
            ? String(localized: "\(action.title) has no shortcut. Add one in Shortcuts.")
            // A no-break space keeps the shortcut on the same line as its verb.
            : String(localized: "\(labels.formatted(.list(type: .or)))\u{00A0}cycles through them.")
    }

    private func screenRecordingBinding(_ feature: ScreenRecordingFeature) -> Binding<Bool> {
        Binding(
            get: { model.isScreenRecordingFeatureOn(feature) },
            set: { model.setScreenRecordingFeature(feature, wanted: $0) })
    }

    /// How many windows fit in a column on the display with the menu bar, as the engine counts them.
    private var mainDisplayFit: Int {
        StackLimit.fitCount(columnHeight: mainDisplayHeight - Double(2 * model.settings.edgePadding))
    }

    /// The visible height of the display with the menu bar, which macOS lists first.
    private static func currentMainDisplayHeight() -> Double {
        Double(NSScreen.screens.first?.visibleFrame.height ?? 0)
    }

    private func gapRow(
        _ title: String, _ key: WritableKeyPath<MiriSettings, Int>, accessibilityID: String
    ) -> some View {
        NumericStepperRow(
            title: title,
            value: model.setting(key),
            in: MiriSettings.gapRange,
            formattedValue: String(localized: "\(model.settings[keyPath: key]) pt"),
            accessibilityID: accessibilityID)
    }

    private func showPresets() {
        presetsText = formattedPresets
    }

    private func applyPresets() {
        // Unedited text shows the presets rounded to four places, so applying it would rewrite them.
        guard presetsText != formattedPresets else {
            presetsError = nil
            return
        }
        do throws(ConfigurationIssue) {
            let parsed = try MiriSettings.parseWidthPresets(presetsText)
            presetsError = nil
            if parsed != model.settings.widthPresets {
                model.update { $0.widthPresets = parsed }
            }
        } catch {
            if case .invalidValue(key: "options.preset_column_widths", _) = error {
                presetsError = String(
                    localized: "Enter 1 to 10 numbers from 0.05 to 1, narrowest first (for example, 0.33, 0.5, 0.66)."
                )
            } else {
                presetsError = error.description
            }
        }
    }
}

private struct FocusBorderColorControl: View {
    @Binding var hex: String
    @State private var pickerColor: Color
    @State private var pendingHex: String?
    @State private var saveTask: Task<Void, Never>?

    init(hex: Binding<String>) {
        self._hex = hex
        self._pickerColor = State(initialValue: Self.color(fromHex: hex.wrappedValue))
    }

    private enum Swatch: String, CaseIterable {
        // Not interface text: hex color codes.
        case blue = "#4F6BF5"
        // Not interface text: hex color code.
        case green = "#1F9D55"
        // Not interface text: hex color code.
        case orange = "#C2410C"
        // Not interface text: hex color code.
        case red = "#D92D20"
        // Not interface text: hex color code.
        case gray = "#8E8E93"
        // Not interface text: hex color code.
        case white = "#FFFFFF"

        var identifier: String {
            switch self {
            case .blue: "blue"
            case .green: "green"
            case .orange: "orange"
            case .red: "red"
            case .gray: "gray"
            case .white: "white"
            }
        }

        var title: String {
            switch self {
            case .blue: String(localized: "Blue")
            case .green: String(localized: "Green")
            case .orange: String(localized: "Orange")
            case .red: String(localized: "Red")
            case .gray: String(localized: "Gray")
            case .white: String(localized: "White")
            }
        }

        var checkmarkColor: Color {
            self == .white ? Color(nsColor: NSColor(rgb: 0x1D1D1F)) : .white
        }
    }

    var body: some View {
        let normalized = MiriSettings.normalizedHexColor(pendingHex ?? hex)
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(Swatch.allCases, id: \.self) { swatch in
                    let isSelected = normalized == swatch.rawValue
                    Button {
                        saveTask?.cancel()
                        saveTask = nil
                        pendingHex = nil
                        pickerColor = Self.color(fromHex: swatch.rawValue)
                        hex = swatch.rawValue
                    } label: {
                        ZStack {
                            Circle()
                                .fill(Self.color(fromHex: swatch.rawValue))
                                .frame(width: 20, height: 20)
                                .overlay {
                                    Circle().strokeBorder(
                                        isSelected ? Palette.primaryText.opacity(0.6) : Palette.fieldRing,
                                        lineWidth: isSelected ? 1.5 : 1)
                                }
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(swatch.checkmarkColor)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(width: 22, height: 22)
                        .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .help(swatch.title)
                    .accessibilityLabel(swatch.title)
                    .accessibilityIdentifier("miri.layout.focus_border.color.\(swatch.identifier)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            Rectangle()
                .fill(Palette.divider)
                .frame(width: 1, height: 18)
                .accessibilityHidden(true)
            ColorPicker(
                String(localized: "Custom border color"),
                selection: $pickerColor,
                supportsOpacity: false
            )
            .labelsHidden()
            .accessibilityIdentifier("miri.layout.focus_border.color.custom")
        }
        .fixedSize()
        .onChange(of: pickerColor) { _, newColor in
            guard let updated = Self.hexString(from: newColor) else { return }
            guard MiriSettings.normalizedHexColor(updated) != MiriSettings.normalizedHexColor(pendingHex ?? hex) else {
                return
            }
            pendingHex = updated
            saveTask?.cancel()
            saveTask = Task {
                // Delay: ColorPicker emits continuous updates while dragging the color panel without an end-of-drag event.
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                commitPendingColor()
            }
        }
        .onChange(of: hex) { _, newHex in
            guard pendingHex == nil else { return }
            pickerColor = Self.color(fromHex: newHex)
        }
        .onDisappear {
            saveTask?.cancel()
            saveTask = nil
            commitPendingColor()
        }
    }

    private func commitPendingColor() {
        guard let updated = pendingHex else { return }
        pendingHex = nil
        saveTask = nil
        if MiriSettings.normalizedHexColor(updated) != MiriSettings.normalizedHexColor(hex) {
            hex = updated
        }
    }

    private static func hexString(from color: Color) -> String? {
        guard let converted = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        let red = Int(round(min(max(converted.redComponent, 0), 1) * 255))
        let green = Int(round(min(max(converted.greenComponent, 0), 1) * 255))
        let blue = Int(round(min(max(converted.blueComponent, 0), 1) * 255))
        // Not interface text: hex color format.
        return String(format: "#%02X%02X%02X", red, green, blue)
    }

    private static func color(fromHex raw: String) -> Color {
        let fallback = MiriSettings.defaultFocusBorderColor
        let normalized = MiriSettings.normalizedHexColor(raw) ?? fallback
        let value = UInt32(normalized.dropFirst(), radix: 16) ?? 0x4F6BF5
        return Color(nsColor: NSColor(rgb: value))
    }
}

private struct StackLayoutPreview: View {
    let layout: StackLayout
    let animationsEnabled: Bool
    let reduceMotion: Bool

    var body: some View {
        HStack {
            Spacer(minLength: 0)
            Group {
                if reduceMotion {
                    ZStack {
                        StackLayoutSketch(isFullHeight: false)
                            .opacity(layout == .split ? 1 : 0)
                        StackLayoutSketch(isFullHeight: true)
                            .opacity(layout == .fullHeight ? 1 : 0)
                    }
                    .animation(animationsEnabled ? .easeOut(duration: 0.15) : nil, value: layout)
                } else {
                    StackLayoutSketch(isFullHeight: layout == .fullHeight)
                        .animation(animationsEnabled ? .spring(duration: 0.28, bounce: 0) : nil, value: layout)
                }
            }
            .frame(width: 224, height: 64)
            // The sketch shows real horizontal columns and vertical stack panes, also in RTL locales.
            .environment(\.layoutDirection, .leftToRight)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Palette.heroTint)
        .accessibilityHidden(true)
    }
}

private struct StackLayoutSketch: View {
    let isFullHeight: Bool

    var body: some View {
        GeometryReader { proxy in
            let inset: CGFloat = 6
            let colGap: CGFloat = 5
            let rowGap: CGFloat = 3
            let innerWidth = max(proxy.size.width - inset * 2, 0)
            let innerHeight = max(proxy.size.height - inset * 2, 0)
            let sideWidth = (innerWidth - colGap * 2) * 0.24
            let centerWidth = innerWidth - sideWidth * 2 - colGap * 2
            let centerX = inset + sideWidth + colGap
            let splitPaneHeight = max((innerHeight - rowGap) / 2, 1)
            let depthPeek: CGFloat = 4
            let backHorizontalInset: CGFloat = isFullHeight ? 4 : 0
            let frontY: CGFloat = inset + (isFullHeight ? depthPeek : 0)
            let frontHeight: CGFloat = isFullHeight ? max(innerHeight - depthPeek, 1) : splitPaneHeight
            let backY: CGFloat = inset + (isFullHeight ? 0 : splitPaneHeight + rowGap)
            let backHeight: CGFloat = isFullHeight ? max(innerHeight - depthPeek, 1) : splitPaneHeight
            let backWidth: CGFloat = max(centerWidth - backHorizontalInset * 2, 1)

            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Palette.group)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.heroTileBorder, lineWidth: 1))

                // Left neighbor column
                RoundedRectangle(cornerRadius: 3)
                    .fill(Palette.heroTile)
                    .frame(width: sideWidth, height: innerHeight)
                    .position(x: inset + sideWidth / 2, y: inset + innerHeight / 2)

                // Right neighbor column
                RoundedRectangle(cornerRadius: 3)
                    .fill(Palette.heroTile)
                    .frame(width: sideWidth, height: innerHeight)
                    .position(x: proxy.size.width - inset - sideWidth / 2, y: inset + innerHeight / 2)

                // Secondary stacked window: sits below in Split height, glides behind as depth peek in Full height.
                RoundedRectangle(cornerRadius: 3)
                    .fill(Palette.heroTile)
                    .overlay(
                        RoundedRectangle(cornerRadius: 3)
                            .strokeBorder(Palette.heroTileBorder, lineWidth: 0.75)
                    )
                    .opacity(isFullHeight ? 0.72 : 1.0)
                    .frame(width: backWidth, height: backHeight)
                    .position(x: centerX + centerWidth / 2, y: backY + backHeight / 2)
                    .zIndex(0)

                // Active stacked window: expands cleanly to full column height with subtle elevation.
                RoundedRectangle(cornerRadius: 3)
                    .fill(Palette.accent)
                    .overlay(alignment: .trailing) {
                        VStack(spacing: 2.5) {
                            Capsule()
                                .fill(Color.white)
                                .frame(width: 2.5, height: 8)
                            Circle()
                                .fill(Color.white.opacity(0.42))
                                .frame(width: 2.5, height: 2.5)
                            Circle()
                                .fill(Color.white.opacity(0.42))
                                .frame(width: 2.5, height: 2.5)
                        }
                        .padding(.trailing, 5)
                        .opacity(isFullHeight ? 1 : 0)
                    }
                    .shadow(
                        color: .black.opacity(isFullHeight ? 0.22 : 0.06),
                        radius: isFullHeight ? 3.5 : 1,
                        y: isFullHeight ? 1.5 : 0.5
                    )
                    .frame(width: centerWidth, height: frontHeight)
                    .position(x: centerX + centerWidth / 2, y: frontY + frontHeight / 2)
                    .zIndex(1)
            }
        }
    }
}

private struct ScreenRecordingNoticeRow: View {
    let model: AppModel

    var body: some View {
        NoticeRow(
            kind: .warning,
            text:
                String(
                    localized:
                        "Off because Miri does not have Screen Recording permission. Allow Miri in System Settings, then turn this back on."
                )
        ) {
            Button("Open Screen Recording Settings") { model.openScreenRecordingSettings() }
        }
    }
}
