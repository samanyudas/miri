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
        SettingsPage(
            title: String(localized: "Layout"),
            subtitle: String(localized: "How columns sit on the strip. Changes apply right away.")
        ) {
            ConfigurationIssueNotice(model: model)
            SettingsSection(String(localized: "Gaps")) {
                gapRow(String(localized: "Between windows"), \.innerGap)
                gapRow(String(localized: "At screen edges"), \.outerGap)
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
                        .onSubmit(applyPresets)
                        // Leaving the field applies it too, so an edit is never lost by clicking elsewhere.
                        .onChange(of: editingPresets) { if !editingPresets { applyPresets() } }
                }
                if let presetsError {
                    NoticeRow(kind: .error, text: presetsError)
                }
                SettingsRow(
                    title: String(localized: "New window width"),
                    detail: String(
                        localized:
                            "Share of the display width for windows that open while Miri runs. Windows already open keep their widths."
                    )
                ) {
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
                }
                SettingsRow(title: String(localized: "Animate window movement"), detail: motionDetail) {
                    RowSwitch(label: String(localized: "Animate window movement"), isOn: model.setting(\.animations))
                }
                if model.settings.animations && !reduceMotion {
                    SettingsRow(
                        title: String(localized: "Slide pictures of windows"),
                        detail:
                            String(
                                localized:
                                    "A keyboard move or a swipe slides pictures of the windows, then moves the windows once, so a slow app cannot make the motion stutter. Needs Screen Recording permission."
                            )
                    ) {
                        RowSwitch(
                            label: String(localized: "Slide pictures of windows"),
                            isOn: screenRecordingBinding(.slideWindowPictures))
                    }
                    if model.needsScreenRecordingPermission(.slideWindowPictures) {
                        ScreenRecordingNoticeRow(model: model)
                    }
                }
            }
            SettingsSection(String(localized: "Focus")) {
                SettingsRow(
                    title: String(localized: "When focusing a column"),
                    detail: String(
                        localized:
                            "Reveal on screen scrolls only when needed. Always center moves every focused column to the middle."
                    )
                ) {
                    SegmentedChoice(
                        label: String(localized: "When focusing a column"),
                        selection: model.setting(\.autoCenter),
                        options: [
                            (String(localized: "Reveal on screen"), false),
                            (String(localized: "Always center"), true),
                        ])
                }
                SettingsRow(
                    title: String(localized: "When a window closes, focus"),
                    detail: String(localized: "Falls back to the other side at the end of a strip.")
                ) {
                    SegmentedChoice(
                        label: String(localized: "When a window closes, focus"),
                        selection: model.setting(\.focusOnClose),
                        options: [
                            (String(localized: "Left"), .left),
                            (String(localized: "Right"), .right),
                        ])
                }
                SettingsRow(
                    title: String(localized: "Focused window border"),
                    detail: String(
                        localized: "Draws a rounded border around the focused window, matching its corner radius.")
                ) {
                    RowSwitch(
                        label: String(localized: "Focused window border"),
                        isOn: model.setting(\.focusBorder))
                }
                if model.settings.focusBorder {
                    SettingsRow(title: String(localized: "Border color")) {
                        FocusBorderColorControl(hex: model.setting(\.focusBorderColor))
                    }
                    SettingsRow(
                        title: String(localized: "Border width"),
                        detail: String(localized: "Thickness of the border in points.")
                    ) {
                        Stepper(
                            value: model.setting(\.focusBorderWidth),
                            in: MiriSettings.focusBorderWidthRange,
                            step: 1
                        ) {
                            LiveText(String(localized: "\(formattedFocusBorderWidth) pt"))
                                .font(.rowTitle)
                                .monospacedDigit()
                                .foregroundStyle(Palette.primaryText)
                        }
                        .accessibilityLabel(String(localized: "Border width"))
                    }
                }
                SettingsRow(
                    title: String(localized: "Dim unfocused windows"),
                    detail: String(
                        localized: "Darkens unfocused windows across all displays so the focused window stands out.")
                ) {
                    RowSwitch(
                        label: String(localized: "Dim unfocused windows"),
                        isOn: model.setting(\.dimInactiveWindows))
                }
                if model.settings.dimInactiveWindows {
                    SettingsRow(
                        title: String(localized: "Dim amount"),
                        detail: String(localized: "How much to darken unfocused windows.")
                    ) {
                        Stepper(
                            value: model.setting(\.dimInactivePercent),
                            in: MiriSettings.dimInactivePercentRange,
                            step: 5
                        ) {
                            LiveText(String(localized: "\(model.settings.dimInactivePercent)%"))
                                .font(.rowTitle)
                                .monospacedDigit()
                                .foregroundStyle(Palette.primaryText)
                        }
                        .accessibilityLabel(String(localized: "Dim amount"))
                    }
                    SettingsRow(
                        title: String(localized: "Dim floating and Picture-in-Picture windows"),
                        detail: String(
                            localized:
                                "Off keeps floating windows, Miri Settings, and Picture-in-Picture at full brightness."
                        )
                    ) {
                        RowSwitch(
                            label: String(localized: "Dim floating and Picture-in-Picture windows"),
                            isOn: model.setting(\.dimFloatingWindows))
                    }
                }
            }
            SettingsSection(String(localized: "Stacks")) {
                SettingsRow(
                    title: String(localized: "Windows per stack"),
                    detail:
                        String(
                            localized:
                                "Up to \(mainDisplayFit) fit on the main display at the minimum height of \(StackLimit.minimumWindowHeight) points. A full stack sends the next window to a new column."
                        )
                ) {
                    Picker("Windows per stack", selection: model.setting(\.stackLimit)) {
                        Text("Fit the display").tag(StackLimit.fit)
                        ForEach(
                            StackLimit.offeredCounts(fit: mainDisplayFit, configured: model.settings.stackLimit),
                            id: \.self
                        ) { count in
                            Text("\(count)").tag(StackLimit.count(count))
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                SettingsRow(
                    title: String(localized: "Maximized stacked window opens"),
                    detail: String(localized: "Restoring it returns it to the stack if there is room.")
                ) {
                    SegmentedChoice(
                        label: String(localized: "Maximized stacked window opens"),
                        selection: model.setting(\.maximizedWindowSide),
                        options: [
                            (String(localized: "Left of its stack"), .left),
                            (String(localized: "Right of its stack"), .right),
                        ])
                }
            }
            SettingsSection(String(localized: "Miri dock")) {
                SettingsRow(
                    title: String(localized: "Show Miri dock"),
                    detail: String(
                        localized:
                            "Shows the active monitor's columns, stacks, and off-screen windows without Screen Recording."
                    )
                ) {
                    RowSwitch(label: String(localized: "Show Miri dock"), isOn: model.setting(\.miriDock))
                }
                if model.settings.miriDock {
                    SettingsRow(
                        title: String(localized: "Dock placement"),
                        detail: String(localized: "Drag the dock's handle to any screen edge to move it directly.")
                    ) {
                        SegmentedChoice(
                            label: String(localized: "Dock placement"),
                            selection: model.setting(\.miriDockPlacement),
                            options: [
                                (String(localized: "Top left"), .topLeft),
                                (String(localized: "Left"), .left),
                                (String(localized: "Right"), .right),
                                (String(localized: "Bottom"), .bottom),
                            ])
                    }
                    SettingsRow(
                        title: String(localized: "Dock visibility"),
                        detail: String(
                            localized:
                                "Contextual peek stays hidden while typing and appears during swipes, drags, or edge hover."
                        )
                    ) {
                        SegmentedChoice(
                            label: String(localized: "Dock visibility"),
                            selection: model.setting(\.miriDockVisibility),
                            options: [
                                (String(localized: "Contextual peek"), .contextualPeek),
                                (String(localized: "Always visible"), .always),
                            ])
                    }
                    if model.settings.miriDockVisibility == .contextualPeek {
                        SettingsRow(
                            title: String(localized: "Hide delay"),
                            detail: String(localized: "How long the dock stays visible after a peek.")
                        ) {
                            Stepper(
                                value: model.setting(\.miriDockHideDelayMs),
                                in: MiriSettings.dockHideDelayMsRange,
                                step: 100
                            ) {
                                LiveText(formattedDockHideDelay)
                                    .font(.rowTitle)
                                    .monospacedDigit()
                                    .foregroundStyle(Palette.primaryText)
                            }
                            .accessibilityLabel(String(localized: "Hide delay"))
                        }
                    }
                    SettingsRow(
                        title: String(localized: "Dim dock when inactive"),
                        detail: String(
                            localized: "Dims the Miri dock chrome separately from off-screen column slots.")
                    ) {
                        RowSwitch(
                            label: String(localized: "Dim dock when inactive"),
                            isOn: model.setting(\.miriDockDimInactive))
                    }
                }
            }
            SettingsSection(String(localized: "Display changes")) {
                SettingsRow(title: String(localized: "When displays change"), detail: displayLayoutPolicyDetail) {
                    Picker("When displays change", selection: model.setting(\.displayLayoutPolicy)) {
                        Text("Restore previous layout").tag(DisplayLayoutPolicy.restore)
                        Text("Follow macOS").tag(DisplayLayoutPolicy.keep)
                        Text("Apply Window Rules").tag(DisplayLayoutPolicy.rules)
                    }
                    .labelsHidden()
                    .fixedSize()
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
                            isOn: model.setting(\.portableDisplayTransfer))
                    }
                }
            }
            SettingsSection(String(localized: "Displays side by side")) {
                SettingsRow(
                    title: String(localized: "Show window contents on edges next to another display"),
                    detail:
                        String(
                            localized:
                                "A column waiting past an edge next to another display shows a photo of its window. Needs Screen Recording permission."
                        )
                ) {
                    RowSwitch(
                        label: String(localized: "Show window contents on edges next to another display"),
                        isOn: screenRecordingBinding(.sharedEdgeSlices))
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

    private var displayLayoutPolicyDetail: String {
        switch model.settings.displayLayoutPolicy {
        case .restore:
            String(localized: "Puts windows back in their columns and stacks when a display reconnects.")
        case .keep:
            String(localized: "Leaves windows where macOS places them without moving them back.")
        case .rules:
            String(localized: "Places open windows using your Window Rules when displays change.")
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
            ratio.formatted(.percent.precision(.fractionLength(0...2)))
        case .appSize:
            String(localized: "Keep app size")
        }
    }

    private var motionDetail: String {
        reduceMotion
            ? String(localized: "Reduce Motion is on in System Settings, so windows move instantly.")
            : String(localized: "Movement is always instant when macOS Reduce Motion is on.")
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

    private func screenRecordingBinding(_ feature: AppModel.ScreenRecordingFeature) -> Binding<Bool> {
        Binding(
            get: { model.settings[keyPath: feature.keyPath] },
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

    private func gapRow(_ title: String, _ key: WritableKeyPath<MiriSettings, Int>) -> some View {
        SettingsRow(title: title) {
            Stepper(value: model.setting(key), in: MiriSettings.gapRange) {
                LiveText(String(localized: "\(model.settings[keyPath: key]) pt"))
                    .font(.rowTitle)
                    .monospacedDigit()
                    .foregroundStyle(Palette.primaryText)
            }
            .accessibilityLabel(title)
        }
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
            presetsError = error.description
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
            self == .white ? Color(nsColor: NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1)) : .white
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
        return Color(
            nsColor: NSColor(
                srgbRed: Double((value >> 16) & 0xFF) / 255,
                green: Double((value >> 8) & 0xFF) / 255,
                blue: Double(value & 0xFF) / 255,
                alpha: 1))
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
                        "Off because Miri does not have Screen Recording permission. Turn on Miri there, then switch this on again."
                )
        ) {
            if SetupChecker.screenRecordingURL != nil {
                Button("Open Screen Recording Settings") { model.openScreenRecordingSettings() }
            }
        }
    }
}
