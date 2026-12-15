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
        .onAppear(perform: showPresets)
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
