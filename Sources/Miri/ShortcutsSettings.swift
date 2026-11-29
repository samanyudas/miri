import AppKit
import MiriCore
import SwiftUI
import UniformTypeIdentifiers

struct ShortcutsSettings: View {
    private struct Notice: Equatable {
        let action: ShortcutAction
        let text: String
    }

    private struct PendingConflict {
        let chord: Chord
        let ownerToClear: ShortcutAction?
        let action: ShortcutAction
        let shortcut: SystemShortcut
    }

    let model: AppModel
    @State private var filter = ""
    @State private var recorder = ShortcutRecorder()
    @State private var recording: ShortcutAction?
    @State private var heldModifiers: Set<ChordModifier> = []
    @State private var notice: Notice?
    @State private var pendingConflict: PendingConflict?
    @State private var confirmingReset = false
    @State private var editingExceptions: Chord?
    @State private var hovered: ShortcutAction?
    /// The action the preview panel shows: the last row the pointer entered or the keyboard moved to.
    @State private var previewed: ShortcutAction?
    @FocusState private var focusedAction: ShortcutAction?
    /// The action whose title the VoiceOver cursor is on, which the preview panel follows too.
    @AccessibilityFocusState private var voiceOverAction: ShortcutAction?

    var body: some View {
        SettingsPage(
            title: String(localized: "Shortcuts"),
            subtitle:
                String(
                    localized:
                        "Press + to add a shortcut. Miri blocks keys another action uses, and warns about macOS clashes."
                )
        ) {
            ConfigurationIssueNotice(model: model)
            if let shortcuts = model.shortcuts {
                HStack(spacing: 10) {
                    SearchField(text: $filter, prompt: String(localized: "Search actions or shortcuts"))
                    Button("Reset to Defaults…") { confirmingReset = true }
                        .controlSize(.large)
                        .buttonBorderShape(.roundedRectangle)
                }
                if !model.keptDefaults.isEmpty {
                    SettingsSection(String(localized: "Updated default shortcuts")) {
                        ForEach(model.keptDefaults, id: \.self) { kept in keptDefaultRow(kept) }
                    }
                }
                let actions = ShortcutSearch.shared.filter(
                    ShortcutAction.editable, query: filter, shortcuts: shortcuts)
                let others = ShortcutSearch.shared.filterOthers(query: filter, shortcuts: shortcuts)
                if actions.isEmpty, others.isEmpty {
                    VStack(spacing: 10) {
                        Text(String(localized: "No shortcuts match \u{201C}\(filter)\u{201D}."))
                            .font(.rowTitle)
                            .foregroundStyle(Palette.secondaryText)
                        Button("Clear Search") { filter = "" }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                }
                if !actions.isEmpty {
                    // The preview stays pinned at the top while the rows scroll under it, so it is on screen
                    // beside any row the pointer or keyboard is on.
                    LazyVStack(alignment: .leading, spacing: 8, pinnedViews: [.sectionHeaders]) {
                        Section {
                            SettingsGroup {
                                ForEach(actions, id: \.self) { action in
                                    row(action, chords: shortcuts.chords(for: action), shortcuts: shortcuts)
                                }
                            }
                        } header: {
                            VStack(alignment: .leading, spacing: 8) {
                                SectionLabel(String(localized: "Actions"))
                                ShortcutPreview(
                                    action: previewed.flatMap { actions.contains($0) ? $0 : nil } ?? actions[0])
                            }
                            .padding(.bottom, 8)
                            .background(Palette.content)
                        }
                        Text(
                            "Click a shortcut to exclude apps. Point at a shortcut to remove it. Press Escape to cancel recording. Stop window manager works even while the engine is stopped."
                        )
                        .font(.detail)
                        .foregroundStyle(Palette.secondaryText)
                        .padding(.horizontal, 2)
                    }
                }
                if !others.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        SettingsSection(String(localized: "Other engine bindings")) {
                            ForEach(others, id: \.self) { other in
                                HStack(spacing: 6) {
                                    Text(other.key)
                                        .font(.mono)
                                        .foregroundStyle(Palette.primaryText)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    ForEach(other.chords, id: \.self) { chord in
                                        KeyCap(label: model.keyLayout.label(for: chord))
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .frame(minHeight: 44)
                            }
                        }
                        Text("Edit these bindings in the configuration file.")
                            .font(.detail)
                            .foregroundStyle(Palette.secondaryText)
                            .padding(.horizontal, 2)
                    }
                }
            }
        }
        .onDisappear(perform: stopRecording)
        .onChange(of: focusedAction) { if let focusedAction { previewed = focusedAction } }
        .onChange(of: voiceOverAction) { if let voiceOverAction { previewed = voiceOverAction } }
        .onChange(of: notice) { if let notice { AccessibilityNotification.Announcement(notice.text).post() } }
        .alert(
            conflictTitle,
            isPresented: Binding(get: { pendingConflict != nil }, set: { if !$0 { pendingConflict = nil } }),
            presenting: pendingConflict
        ) { conflict in
            Button("Use Anyway") {
                if let owner = conflict.ownerToClear {
                    move(conflict.chord, from: owner, to: conflict.action, allowingSystemConflict: true)
                } else {
                    add(conflict.chord, to: conflict.action, allowingSystemConflict: true)
                }
            }
            Button("Cancel", role: .cancel) {}
                .keyboardShortcut(.defaultAction)
        } message: { _ in
            Text("If you use it anyway, one of the two shortcuts may stop working.")
        }
        .alert("Replace all shortcuts with Miri's defaults?", isPresented: $confirmingReset) {
            Button("Replace", role: .destructive) {
                notice = nil
                model.resetShortcuts()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Miri backs up your configuration file first.")
        }
    }

    /// A default an upgrade could not move, with one button that moves it when another listed action holds it.
    private func keptDefaultRow(_ kept: KeptDefault) -> some View {
        let wanted = model.keyLayout.label(for: kept.wanted)
        let wantedInSentence = model.keyLayout.sentenceLabel(for: kept.wanted)
        let ownerAction = kept.owner.action
        let ownerTitle = kept.owner.title
        return HStack(alignment: .center, spacing: 10) {
            NoticeGlyph(kind: .info)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(kept.action.title) has a new default, \(wantedInSentence), but \(ownerTitle) uses it.")
                    .font(.rowTitle)
                    .foregroundStyle(Palette.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Text(keptText(kept, movable: ownerAction != nil))
                    .font(.detail)
                    .foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let ownerAction {
                Button("Use \(wantedInSentence)") {
                    notice = nil
                    move(kept.wanted, from: ownerAction, to: kept.action, allowingSystemConflict: false)
                }
                .prominentButton()
                .help("Move \(wantedInSentence) from \(ownerTitle) to \(kept.action.title)")
                .accessibilityLabel("Use \(KeyCap.spoken(wanted)) for \(kept.action.title)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func row(_ action: ShortcutAction, chords: [Chord], shortcuts: Shortcuts) -> some View {
        let chordsWithExclusions = chords.compactMap { chord -> (chord: Chord, apps: [String])? in
            let apps = shortcuts.excludedApps(for: chord)
            return apps.isEmpty ? nil : (chord, apps)
        }
        return VStack(alignment: .leading, spacing: 6) {
            // One line while the chips fit beside the title, and the chips wrap below it when they do not.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    actionTitle(action).fixedSize()
                    Spacer(minLength: 12)
                    chips(action, chords, shortcuts: shortcuts)
                    addButton(action)
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        actionTitle(action).frame(maxWidth: .infinity, alignment: .leading)
                        addButton(action)
                    }
                    FlowLayout(spacing: 6) { chips(action, chords, shortcuts: shortcuts) }
                }
            }
            ForEach(chordsWithExclusions, id: \.chord) { entry in
                let label = model.keyLayout.label(for: entry.chord)
                FlowLayout(spacing: 6) {
                    HStack(spacing: 4) {
                        Text(label)
                            .font(.monoSmall)
                            .foregroundStyle(Palette.primaryText)
                        Text("except in")
                            .font(.detail)
                            .foregroundStyle(Palette.secondaryText)
                    }
                    ForEach(entry.apps, id: \.self) { bundleID in
                        ExcludedAppPill(
                            bundleID: bundleID, chordLabel: label,
                            remove: { model.removeShortcutExclusion(bundleID, for: entry.chord) })
                    }
                }
            }
            if let notice, notice.action == action {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    NoticeGlyph(kind: .error, size: 14)
                    Text(notice.text)
                        .font(.detail)
                        .foregroundStyle(Palette.errorText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .background(notice?.action == action ? Palette.errorTint : .clear)
        .contentShape(.rect)
        .onHover { inside in
            if inside {
                hovered = action
                previewed = action
            } else if hovered == action {
                hovered = nil
            }
        }
    }

    private func actionTitle(_ action: ShortcutAction) -> some View {
        Text(action.title)
            .font(.rowTitle.weight(recording == action ? .semibold : .regular))
            .foregroundStyle(Palette.primaryText)
            // VoiceOver reads the preview's caption with the action, so people who do not see the panel hear it too.
            .accessibilityHint(action.scene?.caption ?? "")
            .accessibilityFocused($voiceOverAction, equals: action)
    }

    @ViewBuilder private func chips(_ action: ShortcutAction, _ chords: [Chord], shortcuts: Shortcuts) -> some View {
        ForEach(chords, id: \.self) { chord in
            let label = model.keyLayout.label(for: chord)
            let excluded = shortcuts.excludedApps(for: chord)
            ShortcutChip(
                label: label, action: action.title, showsRemove: hovered == action,
                hasExclusions: !excluded.isEmpty,
                isEditingExceptions: Binding(
                    get: { editingExceptions == chord },
                    set: { isPresented in
                        if isPresented {
                            editingExceptions = chord
                        } else if editingExceptions == chord {
                            editingExceptions = nil
                        }
                    }),
                excludedBundleIDs: excluded,
                addExclusion: { model.addShortcutExclusion($0, for: chord) },
                removeExclusion: { model.removeShortcutExclusion($0, for: chord) },
                remove: {
                    notice = nil
                    if editingExceptions == chord { editingExceptions = nil }
                    model.removeShortcut(chord, from: action)
                }, focused: { previewed = action })
        }
        if recording == action {
            RecordingChip(modifiers: heldModifiers, cancel: stopRecording)
        }
    }

    @ViewBuilder private func addButton(_ action: ShortcutAction) -> some View {
        Button {
            startRecording(action)
        } label: {
            Image(systemName: "plus")
                .foregroundStyle(Palette.secondaryText)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 24)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .focused($focusedAction, equals: action)
        .help("Add a shortcut for \(action.title)")
        .accessibilityLabel("Add Shortcut for \(action.title)")
        .disabled(recording == action)
    }

    private var conflictTitle: String {
        guard let pendingConflict else { return "" }
        return String(localized: "\(model.keyLayout.sentenceLabel(for: pendingConflict.chord)) is used by macOS for ")
            + "\(pendingConflict.shortcut.name)."
    }

    /// Says what Miri kept and, when the button can move the new default, that moving it takes it from its owner.
    private func keptText(_ kept: KeptDefault, movable: Bool) -> String {
        let wanted = model.keyLayout.sentenceLabel(for: kept.wanted)
        let labels = kept.kept.map(model.keyLayout.sentenceLabel(for:)).formatted(.list(type: .and))
        let keptSentence =
            kept.kept.isEmpty
            ? String(localized: "\(kept.action.title) has no shortcut now.") : String(localized: "Miri kept \(labels).")
        return movable
            ? String(localized: "\(keptSentence) Using \(wanted) removes it from \(kept.owner.title).") : keptSentence
    }

    private func startRecording(_ action: ShortcutAction) {
        notice = nil
        heldModifiers = []
        recording = action
        AccessibilityNotification.Announcement(
            String(localized: "Recording a shortcut for \(action.title). Press the keys, or Escape to cancel.")
        ).post()
        recorder.start { event in
            handle(event, for: action)
        } onCancel: {
            recording = nil
            heldModifiers = []
        }
    }

    private func stopRecording() {
        recorder.stop()
        recording = nil
        heldModifiers = []
    }

    private func handle(_ event: ShortcutRecorder.Event, for action: ShortcutAction) {
        guard recording == action else { return }
        switch event {
        case .modifiersChanged(let modifiers):
            heldModifiers = modifiers
        case .keyDown(let press):
            switch press.resolve(in: model.keyLayout) {
            case .cancelled:
                notice = nil
                stopRecording()
            case .invalid(let message):
                notice = Notice(action: action, text: message)
            case .chord(let chord):
                stopRecording()
                add(chord, to: action, allowingSystemConflict: false)
            }
        }
    }

    private func add(_ chord: Chord, to action: ShortcutAction, allowingSystemConflict: Bool) {
        handleOutcome(
            model.addShortcut(chord, to: action, allowingSystemConflict: allowingSystemConflict),
            chord: chord, ownerToClear: nil, action: action)
    }

    private func move(
        _ chord: Chord, from owner: ShortcutAction, to action: ShortcutAction, allowingSystemConflict: Bool
    ) {
        handleOutcome(
            model.moveShortcut(chord, from: owner, to: action, allowingSystemConflict: allowingSystemConflict),
            chord: chord, ownerToClear: owner, action: action)
    }

    private func handleOutcome(
        _ outcome: AppModel.ShortcutAddOutcome, chord: Chord, ownerToClear: ShortcutAction?, action: ShortcutAction
    ) {
        let label = model.keyLayout.label(for: chord)
        switch outcome {
        case .added:
            notice = nil
            AccessibilityNotification.Announcement(
                String(localized: "\(KeyCap.spoken(label)) added for \(action.title).")
            ).post()
        case .failed:
            notice = nil
        case .rejected(.usedBy(let owner)):
            notice = Notice(
                action: action,
                text: String(
                    localized: "\(model.keyLayout.sentenceLabel(for: chord)) is already used by \(owner.title)."))
        case .rejected(.alreadyAssigned):
            notice = Notice(
                action: action,
                text: String(
                    localized: "\(model.keyLayout.sentenceLabel(for: chord)) is already a shortcut for this action."))
        case .systemConflict(let shortcut):
            pendingConflict = PendingConflict(
                chord: chord, ownerToClear: ownerToClear, action: action, shortcut: shortcut)
        }
    }
}

/// One assigned shortcut. Clicking it opens per-shortcut app exceptions; its remove button shows while the pointer is
/// on its row or the button has keyboard focus, and VoiceOver always finds it.
struct ShortcutChip: View {
    let label: String
    let action: String
    let showsRemove: Bool
    let hasExclusions: Bool
    @Binding var isEditingExceptions: Bool
    let excludedBundleIDs: [String]
    let addExclusion: (String) -> Void
    let removeExclusion: (String) -> Void
    let remove: () -> Void
    /// Runs when the remove button gets keyboard focus, so the preview panel can follow the keyboard.
    let focused: () -> Void
    @FocusState private var removeFocused: Bool

    var body: some View {
        Button {
            isEditingExceptions.toggle()
        } label: {
            KeyCap(label: label, spokenLabel: false)
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(hasExclusions ? Palette.accent : .clear, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .help("Except in… for \(label)")
        .accessibilityHint("Except in apps")
        .contextMenu {
            Button("Except in…") { isEditingExceptions = true }
            Button("Remove", role: .destructive, action: remove)
        }
        .popover(isPresented: $isEditingExceptions, arrowEdge: .bottom) {
            ShortcutExceptionsPopover(
                label: label, excludedBundleIDs: excludedBundleIDs,
                add: addExclusion, remove: removeExclusion)
        }
        .overlay(alignment: .topTrailing) {
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Palette.group, Palette.secondaryText)
                    .font(.system(size: 13))
                    .frame(width: 20, height: 20)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .focused($removeFocused)
            // Not 0: SwiftUI drops a fully transparent view from accessibility and keyboard focus,
            // and VoiceOver, Full Keyboard Access, and the test tools must still reach this button.
            .opacity(showsRemove || removeFocused ? 1 : 0.01)
            .offset(x: 6, y: -7)
            .help("Remove \(label)")
            .accessibilityLabel("Remove \(KeyCap.spoken(label)) from \(action)")
            .onChange(of: removeFocused) { if removeFocused { focused() } }
        }
        .fixedSize()
    }
}

/// One excluded app shown inline under a shortcut row, with a button to remove it.
private struct ExcludedAppPill: View {
    let bundleID: String
    let chordLabel: String
    let remove: () -> Void

    var body: some View {
        let app = InstalledApp.resolve(bundleID: bundleID)
        HStack(spacing: 4) {
            if let icon = app.icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 14, height: 14)
                    .accessibilityHidden(true)
            }
            Text(app.name)
                .font(.small)
                .foregroundStyle(Palette.primaryText)
                .lineLimit(1)
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(Palette.secondaryText)
                    .font(.system(size: 11))
                    .frame(width: 16, height: 16)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .help("Remove \(app.name) from \(chordLabel) exceptions")
            .accessibilityLabel("Remove \(app.name) from \(KeyCap.spoken(chordLabel))")
        }
        .padding(.leading, 6)
        .padding(.trailing, 3)
        .padding(.vertical, 2)
        .background(Palette.chip, in: .rect(cornerRadius: 5))
    }
}

/// Popover for choosing which apps are excluded from one shortcut.
private struct ShortcutExceptionsPopover: View {
    let label: String
    let excludedBundleIDs: [String]
    let add: (String) -> Void
    let remove: (String) -> Void
    @State private var filter = ""
    @State private var installedApps: [InstalledApp] = []

    var body: some View {
        let excludedSet = Set(excludedBundleIDs)
        let query = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        let available = installedApps.filter { app in
            !excludedSet.contains(app.bundleID)
                && (query.isEmpty
                    || app.name.localizedCaseInsensitiveContains(query)
                    || app.bundleID.localizedCaseInsensitiveContains(query))
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                KeyCap(label: label)
                Text("Except in apps")
                    .font(.rowTitle.weight(.semibold))
                    .foregroundStyle(Palette.primaryText)
            }
            Text("Miri leaves this shortcut to these apps when they are in front.")
                .font(.detail)
                .foregroundStyle(Palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if !excludedBundleIDs.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(excludedBundleIDs, id: \.self) { bundleID in
                        let app = InstalledApp.resolve(bundleID: bundleID)
                        HStack(spacing: 8) {
                            if let icon = app.icon {
                                Image(nsImage: icon)
                                    .resizable()
                                    .frame(width: 16, height: 16)
                                    .accessibilityHidden(true)
                            }
                            Text(app.name)
                                .font(.rowTitle)
                                .foregroundStyle(Palette.primaryText)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button {
                                remove(bundleID)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(Palette.secondaryText)
                                    .frame(width: 20, height: 20)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.borderless)
                            .help("Remove \(app.name) from \(label) exceptions")
                            .accessibilityLabel("Remove \(app.name) from \(KeyCap.spoken(label))")
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Palette.chip, in: .rect(cornerRadius: 6))
                    }
                }
            }
            SearchField(text: $filter, prompt: String(localized: "Search apps"))
            if available.isEmpty {
                Text(
                    query.isEmpty
                        ? String(localized: "No more apps found.")
                        : String(localized: "No apps match \u{201C}\(query)\u{201D}.")
                )
                .font(.detail)
                .foregroundStyle(Palette.secondaryText)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 12)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(available) { app in
                            Button {
                                add(app.bundleID)
                            } label: {
                                HStack(spacing: 8) {
                                    if let icon = app.icon {
                                        Image(nsImage: icon)
                                            .resizable()
                                            .frame(width: 18, height: 18)
                                            .accessibilityHidden(true)
                                    }
                                    Text(app.name)
                                        .font(.rowTitle)
                                        .foregroundStyle(Palette.primaryText)
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Image(systemName: "plus")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Palette.secondaryText)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Exclude \(app.name) from \(KeyCap.spoken(label))")
                        }
                    }
                }
                .frame(height: 200)
            }
            Divider()
            Button("Choose App…", action: chooseAppFromPanel)
                .controlSize(.small)
        }
        .padding(14)
        .frame(width: 290)
        .onAppear {
            if installedApps.isEmpty { installedApps = InstalledApp.allInstalled() }
        }
    }

    private func chooseAppFromPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")  // Not interface text
        guard panel.runModal() == .OK, let url = panel.url,
            let bundleID = Bundle(url: url)?.bundleIdentifier, !bundleID.isEmpty
        else { return }
        add(bundleID)
    }
}

/// An app shown in the shortcut exceptions and window rules pickers.
struct InstalledApp: Identifiable, Hashable {
    let bundleID: String
    let name: String
    let path: String?

    var id: String { bundleID }

    var icon: NSImage? {
        path.map { NSWorkspace.shared.icon(forFile: $0) }
    }

    static func resolve(bundleID: String) -> InstalledApp {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let name = displayName(for: url) ?? bundleID
            return InstalledApp(bundleID: bundleID, name: name, path: url.path)
        }
        if let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID }) {
            let path = running.bundleURL?.path
            let name = running.localizedName ?? bundleID
            return InstalledApp(bundleID: bundleID, name: name, path: path)
        }
        return InstalledApp(bundleID: bundleID, name: bundleID, path: nil)
    }

    static func allInstalled() -> [InstalledApp] {
        let ownBundleID = Bundle.main.bundleIdentifier
        var byID: [String: InstalledApp] = [:]

        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bundleID = app.bundleIdentifier, bundleID != ownBundleID else { continue }
            let path = app.bundleURL?.path
            let name = app.localizedName ?? app.bundleURL.flatMap(displayName(for:)) ?? bundleID
            byID[bundleID] = InstalledApp(bundleID: bundleID, name: name, path: path)
        }

        let roots = [
            URL(fileURLWithPath: "/Applications"),  // Not interface text
            URL(fileURLWithPath: "/System/Applications"),  // Not interface text
            URL(fileURLWithPath: "/System/Applications/Utilities"),  // Not interface text
            FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications"),  // Not interface text
        ]
        for root in roots {
            guard
                let items = try? FileManager.default.contentsOfDirectory(
                    at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            else { continue }
            for url in items where url.pathExtension == "app" {
                guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier,
                    bundleID != ownBundleID, byID[bundleID] == nil
                else { continue }
                let name = displayName(for: url) ?? bundleID
                byID[bundleID] = InstalledApp(bundleID: bundleID, name: name, path: url.path)
            }
        }
        return byID.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func displayName(for url: URL) -> String? {
        if let bundle = Bundle(url: url) {
            if let display = bundle.localizedInfoDictionary?["CFBundleDisplayName"] as? String, !display.isEmpty {
                return display
            }
            if let name = bundle.localizedInfoDictionary?["CFBundleName"] as? String, !name.isEmpty {
                return name
            }
            if let display = bundle.infoDictionary?["CFBundleDisplayName"] as? String, !display.isEmpty {
                return display
            }
            if let name = bundle.infoDictionary?["CFBundleName"] as? String, !name.isEmpty {
                return name
            }
        }
        let stem = url.deletingPathExtension().lastPathComponent
        return stem.isEmpty ? nil : stem
    }
}

/// The chip that stands in for the shortcut being recorded, showing the modifiers held so far.
struct RecordingChip: View {
    let modifiers: Set<ChordModifier>
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            Text(
                modifiers.isEmpty
                    ? String(localized: "Type Shortcut") : KeyLayout.isolated(KeyLayout.label(for: modifiers))
            )
            .font(.detail.weight(.medium))
            .foregroundStyle(modifiers.isEmpty ? Palette.secondaryText : Palette.primaryText)
            .lineLimit(1)
            Button(action: cancel) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(Palette.secondaryText)
                    .frame(width: 20, height: 20)
                    .contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .help("Cancel recording")
            .accessibilityLabel("Cancel Recording")
        }
        .padding(.leading, 7)
        .padding(.trailing, 2)
        .frame(minWidth: 52, minHeight: 22)
        .background(Palette.chip, in: .rect(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Palette.accent, lineWidth: 1.5))
        .fixedSize()
    }
}
