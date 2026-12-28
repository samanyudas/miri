import AppKit
import Carbon.HIToolbox
import MiriCore
import Observation
import ScreenCaptureKit
import SwiftUI
import UniformTypeIdentifiers

/// A non-activating floating HUD panel that searches managed windows, previews the highlighted window,
/// and jumps focus or floats windows without activating Miri.
final class WindowPicker: NSObject, NSWindowDelegate {
    private static let panelWidth: CGFloat = 668
    private static let panelHeight: CGFloat = 424
    private static let cornerRadius: CGFloat = 14

    private let model: AppModel
    private var panel: PickerPanel?
    private weak var searchField: NSTextField?

    init(model: AppModel) {
        self.model = model
    }

    var isVisible: Bool {
        panel?.isVisible == true
    }

    /// Shows the picker idempotently (brings an already-open picker to the front without closing it).
    func present() {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            focusSearchFieldIfReady(in: panel)
            return
        }
        show()
    }

    func show() {
        if panel != nil {
            close()
            return
        }
        guard case .running(let pid) = model.engineState else { return }

        let panel = PickerPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth, height: Self.panelHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = String(localized: "Find a Window")
        panel.setAccessibilityIdentifier("miri.picker.panel")
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient]
        panel.delegate = self

        let session = PickerSession(
            client: model.engineClient,
            log: model.log,
            reduceMotion: model.reduceMotion,
            onFocus: { [weak self] window in
                self?.focus(window, enginePid: pid)
            },
            onFloat: { [weak self] window in
                self?.floatWindow(window, enginePid: pid)
            }
        )

        panel.cancel = { [weak self] in self?.close() }
        panel.moveSelection = { session.moveSelection(by: $0) }
        panel.toggleGrouping = { session.toggleGrouping() }
        panel.submit = { session.submit() }
        panel.floatSelected = { session.floatSelected() }
        panel.quickJump = { session.quickJump(toIndex: $0) }

        let rootView = WindowPickerView(
            session: session,
            panelWidth: Self.panelWidth,
            panelHeight: Self.panelHeight,
            cornerRadius: Self.cornerRadius,
            onSearchFieldReady: { [weak self, weak panel] field in
                guard let self, let panel else { return }
                self.searchField = field
                self.focusSearchFieldIfReady(in: panel)
            }
        )
        let bounds = NSRect(x: 0, y: 0, width: Self.panelWidth, height: Self.panelHeight)
        let visualEffect = NSVisualEffectView(frame: bounds)
        visualEffect.material = .hudWindow
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.maskImage = Self.roundedMaskImage(cornerRadius: Self.cornerRadius)
        visualEffect.autoresizingMask = [.width, .height]
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = Self.cornerRadius
        visualEffect.layer?.cornerCurve = .continuous
        visualEffect.layer?.masksToBounds = true

        let hostingView = FirstMouseHostingView(rootView: rootView)
        hostingView.frame = bounds
        hostingView.autoresizingMask = [.width, .height]
        visualEffect.addSubview(hostingView)
        panel.contentView = visualEffect

        if let area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            panel.setFrameOrigin(
                NSPoint(
                    x: round(area.midX - panel.frame.width / 2),
                    y: round(area.midY - panel.frame.height / 2 + 24)))
        } else {
            panel.center()
        }

        self.panel = panel
        if !model.reduceMotion {
            panel.alphaValue = 0
        }
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
        if !model.reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = DockMotion.quickDuration
                context.timingFunction = DockMotion.caEaseOut
                panel.animator().alphaValue = 1
            }
        }
        focusSearchFieldIfReady(in: panel)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let panel = notification.object as? PickerPanel else { return }
        focusSearchFieldIfReady(in: panel)
    }

    func windowDidResignKey(_ notification: Notification) {
        if notification.object as? NSWindow === panel { close() }
    }

    private func focusSearchFieldIfReady(in panel: PickerPanel) {
        guard panel === self.panel, let field = searchField, field.window === panel else { return }
        panel.initialFirstResponder = field
        guard panel.isKeyWindow || panel.isVisible else { return }
        if let editor = field.currentEditor(), panel.firstResponder === editor {
            return
        }
        panel.makeFirstResponder(field)
    }

    func close() {
        let panel = self.panel
        self.panel = nil
        self.searchField = nil
        panel?.orderOut(nil)
    }

    private static func roundedMaskImage(cornerRadius: CGFloat) -> NSImage {
        let edge = cornerRadius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(
            top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
        image.resizingMode = .stretch
        return image
    }

    private func focus(_ window: WindowSearch.Window, enginePid: Int32) {
        close()
        guard model.engineState == .running(pid: enginePid) else { return }
        let client = model.engineClient
        let log = model.log
        Task {
            do {
                try await client.focusWindow(id: window.id)
            } catch {
                let detail = error.localizedDescription
                // Not interface text
                let line = "Miri: picker focusWindow(\(window.id)) failed: \(detail)\n"  // Not interface text
                log.append(Data(line.utf8))
            }
        }
    }

    private func floatWindow(_ window: WindowSearch.Window, enginePid: Int32) {
        guard !window.floating, !window.minimized, window.id > 0 else { return }
        close()
        guard model.engineState == .running(pid: enginePid) else { return }
        let client = model.engineClient
        let log = model.log
        let targetId = UInt32(window.id)
        Task {
            do {
                try await client.floatWindow(id: targetId)
                try await client.focusWindow(id: window.id)
            } catch {
                let detail = error.localizedDescription
                // Not interface text
                let line = "Miri: picker floatWindow(\(window.id)) failed: \(detail)\n"  // Not interface text
                log.append(Data(line.utf8))
            }
        }
    }

    private final class PickerPanel: NSPanel {
        var cancel: () -> Void = {}
        var moveSelection: (Int) -> Void = { _ in }
        var toggleGrouping: () -> Void = {}
        var submit: () -> Void = {}
        var floatSelected: () -> Void = {}
        var quickJump: (Int) -> Void = { _ in }

        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }

        override func cancelOperation(_ sender: Any?) { cancel() }

        override func sendEvent(_ event: NSEvent) {
            // The search field's editor consumes navigation keys. Let it keep them while an input method composes text.
            if event.type == .keyDown, (firstResponder as? NSTextView)?.hasMarkedText() != true {
                let modifiers = event.modifierFlags.intersection([.shift, .control, .option, .command])
                let keyCode = Int(event.keyCode)

                if modifiers.isEmpty {
                    switch keyCode {
                    case kVK_UpArrow:
                        moveSelection(-1)
                        return
                    case kVK_DownArrow:
                        moveSelection(1)
                        return
                    case kVK_Tab:
                        toggleGrouping()
                        return
                    case kVK_Return, kVK_ANSI_KeypadEnter:
                        submit()
                        return
                    case kVK_Escape:
                        cancel()
                        return
                    default:
                        break
                    }
                } else if modifiers == .shift, keyCode == kVK_Tab {
                    toggleGrouping()
                    return
                } else if modifiers == .control {
                    switch keyCode {
                    case kVK_ANSI_P:
                        moveSelection(-1)
                        return
                    case kVK_ANSI_N:
                        moveSelection(1)
                        return
                    default:
                        break
                    }
                } else if modifiers == .option, keyCode == kVK_Return || keyCode == kVK_ANSI_KeypadEnter {
                    floatSelected()
                    return
                } else if modifiers == .command, let index = Self.quickJumpIndex(for: keyCode) {
                    quickJump(index)
                    return
                }
            }
            super.sendEvent(event)
        }

        private static func quickJumpIndex(for keyCode: Int) -> Int? {
            switch keyCode {
            case kVK_ANSI_1: 0
            case kVK_ANSI_2: 1
            case kVK_ANSI_3: 2
            case kVK_ANSI_4: 3
            case kVK_ANSI_5: 4
            case kVK_ANSI_6: 5
            case kVK_ANSI_7: 6
            case kVK_ANSI_8: 7
            case kVK_ANSI_9: 8
            default: nil
            }
        }
    }
}

private enum PickerListMode: Equatable {
    case flat
    case grouped
}

@Observable private final class PickerSession {
    let client: EngineClient
    let log: RotatingLog
    let reduceMotion: Bool
    let onFocus: (WindowSearch.Window) -> Void
    let onFloat: (WindowSearch.Window) -> Void

    var query = "" {
        didSet {
            guard query != oldValue else { return }
            recomputeResults(resetSelection: true)
        }
    }
    var listMode: PickerListMode = .flat {
        didSet {
            guard listMode != oldValue else { return }
            recomputeDisplayedOrder(preserving: selectedWindow?.id)
        }
    }

    private(set) var results: [WindowSearch.Window] = []
    private(set) var groups: [WindowSearch.AppGroup] = []
    private(set) var displayedWindows: [WindowSearch.Window] = []
    private(set) var selection = 0
    private(set) var loading = true
    private(set) var failed = false
    private(set) var totalWindowCount = 0
    private(set) var previewImage: NSImage?
    private(set) var previewWindowId: Int32?

    private var search: WindowSearch?
    private var displayBounds: [(name: String, frame: CGRect, isMain: Bool)] = []
    private var thumbnailCache: [Int32: NSImage] = [:]
    private var thumbnailTask: Task<Void, Never>?
    private var hoverBaselineLocation: NSPoint? = NSEvent.mouseLocation

    var selectedWindow: WindowSearch.Window? {
        displayedWindows.indices.contains(selection) ? displayedWindows[selection] : nil
    }

    var isMultiDisplay: Bool { displayBounds.count > 1 }

    init(
        client: EngineClient,
        log: RotatingLog,
        reduceMotion: Bool,
        onFocus: @escaping (WindowSearch.Window) -> Void,
        onFloat: @escaping (WindowSearch.Window) -> Void
    ) {
        self.client = client
        self.log = log
        self.reduceMotion = reduceMotion
        self.onFocus = onFocus
        self.onFloat = onFloat
        self.displayBounds = Self.resolveDisplays()
    }

    func load() async {
        do {
            let state = try await client.queryState()
            guard !Task.isCancelled else { return }
            search = WindowSearch(state: state, excludingBundle: Bundle.main.bundleIdentifier)
            totalWindowCount = search?.totalCount ?? 0
            failed = false
        } catch {
            guard !Task.isCancelled else { return }
            let detail = error.localizedDescription
            let line = "Miri: picker queryState failed: \(detail)\n"  // Not interface text
            log.append(Data(line.utf8))
            search = nil
            totalWindowCount = 0
            failed = true
        }
        loading = false
        recomputeResults(resetSelection: true)
    }

    func toggleGrouping() {
        listMode = listMode == .flat ? .grouped : .flat
    }

    func moveSelection(by step: Int) {
        guard !displayedWindows.isEmpty else { return }
        hoverBaselineLocation = NSEvent.mouseLocation
        let count = displayedWindows.count
        selection = (selection + step % count + count) % count
        updatePreviewForSelection()
    }

    func selectWindowFromHover(id: Int32) {
        if let baseline = hoverBaselineLocation {
            let location = NSEvent.mouseLocation
            guard hypot(location.x - baseline.x, location.y - baseline.y) >= 2 else { return }
            hoverBaselineLocation = nil
        }
        guard let index = displayedWindows.firstIndex(where: { $0.id == id }), index != selection else { return }
        selection = index
        updatePreviewForSelection()
    }

    func submit() {
        if let selectedWindow { onFocus(selectedWindow) }
    }

    func focus(_ window: WindowSearch.Window) {
        onFocus(window)
    }

    func floatSelected() {
        guard let selectedWindow, !selectedWindow.floating, !selectedWindow.minimized else { return }
        onFloat(selectedWindow)
    }

    func quickJump(toIndex index: Int) {
        guard displayedWindows.indices.contains(index) else { return }
        onFocus(displayedWindows[index])
    }

    func displayName(for window: WindowSearch.Window) -> String? {
        resolvedDisplay(for: window)?.name
    }

    func isSecondaryDisplay(for window: WindowSearch.Window) -> Bool {
        guard isMultiDisplay, let display = resolvedDisplay(for: window) else { return false }
        return !display.isMain
    }

    private func resolvedDisplay(for window: WindowSearch.Window) -> (name: String, frame: CGRect, isMain: Bool)? {
        guard let frame = window.frame, !displayBounds.isEmpty else {
            return displayBounds.first
        }
        let center = CGPoint(
            x: Double(frame.x) + Double(frame.width) / 2, y: Double(frame.y) + Double(frame.height) / 2)
        if let hit = displayBounds.first(where: { $0.frame.contains(center) }) {
            return hit
        }
        return displayBounds.min { lhs, rhs in
            hypot(lhs.frame.midX - center.x, lhs.frame.midY - center.y)
                < hypot(rhs.frame.midX - center.x, rhs.frame.midY - center.y)
        }
    }

    func peerColumns(for window: WindowSearch.Window) -> [[WindowSearch.Window]] {
        let all = search?.matching("") ?? []
        let targetDisplay = displayName(for: window)
        let tiledPeers = all.filter { !$0.floating && !$0.minimized && displayName(for: $0) == targetDisplay }
        let grouped = Dictionary(grouping: tiledPeers) { $0.column ?? 0 }
        return grouped.keys.sorted().compactMap { col in
            grouped[col]?.sorted { ($0.stackRow ?? 0) < ($1.stackRow ?? 0) }
        }
    }

    private func recomputeResults(resetSelection: Bool) {
        if resetSelection {
            hoverBaselineLocation = NSEvent.mouseLocation
        }
        let previousId = resetSelection ? nil : selectedWindow?.id
        results = search?.matching(query) ?? []
        groups = WindowSearch.groupedByApp(results)
        recomputeDisplayedOrder(preserving: previousId)
    }

    private func recomputeDisplayedOrder(preserving preferredId: Int32?) {
        displayedWindows =
            switch listMode {
            case .flat: results
            case .grouped: groups.flatMap(\.windows)
            }
        if let preferredId, let matchIndex = displayedWindows.firstIndex(where: { $0.id == preferredId }) {
            selection = matchIndex
        } else {
            selection = 0
        }
        updatePreviewForSelection()
    }

    private func updatePreviewForSelection() {
        thumbnailTask?.cancel()
        thumbnailTask = nil

        guard let target = selectedWindow else {
            previewImage = nil
            previewWindowId = nil
            return
        }

        if let cached = thumbnailCache[target.id] {
            previewImage = cached
            previewWindowId = target.id
            return
        }

        // Only capture live window thumbnails when Screen Recording is already granted; never trigger a prompt.
        guard SetupProbe.screenRecordingGranted, target.id > 0 else {
            previewImage = nil
            previewWindowId = target.id
            return
        }

        previewImage = nil
        previewWindowId = target.id
        let targetId = target.id
        thumbnailTask = Task {
            let cgImage = await WindowThumbnailCapturer.capture(windowID: CGWindowID(targetId))
            guard !Task.isCancelled else { return }
            if let cgImage {
                let image = NSImage(
                    cgImage: cgImage,
                    size: NSSize(width: cgImage.width, height: cgImage.height))
                thumbnailCache[targetId] = image
                if selectedWindow?.id == targetId {
                    previewImage = image
                    previewWindowId = targetId
                }
            }
        }
    }

    private static func resolveDisplays() -> [(name: String, frame: CGRect, isMain: Bool)] {
        guard let primary = NSScreen.screens.first else { return [] }
        let mainMaxY = primary.frame.maxY
        return NSScreen.screens.enumerated().map { index, screen in
            (
                name: screen.localizedName,
                frame: AccessibilityWindows.axFrame(for: screen.frame, mainMaxY: mainMaxY),
                isMain: index == 0
            )
        }
    }
}

/// Captures a single window thumbnail in memory via ScreenCaptureKit.
/// Callers must verify `SetupProbe.screenRecordingGranted` before calling so Miri never triggers a permission prompt.
private enum WindowThumbnailCapturer {
    @concurrent
    static func capture(windowID: CGWindowID) async -> CGImage? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard !Task.isCancelled,
                let scWindow = content.windows.first(where: { $0.windowID == windowID })
            else { return nil }
            let filter = SCContentFilter(desktopIndependentWindow: scWindow)
            let config = SCStreamConfiguration()
            let aspect = scWindow.frame.height > 0 ? scWindow.frame.width / scWindow.frame.height : 16.0 / 10.0
            let targetWidth = 440
            let targetHeight = max(160, min(360, Int((Double(targetWidth) / max(0.5, aspect)).rounded())))
            config.width = targetWidth
            config.height = targetHeight
            config.showsCursor = false
            config.scalesToFit = true
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {
            return nil
        }
    }
}

private struct WindowPickerView: View {
    let session: PickerSession
    let panelWidth: CGFloat
    let panelHeight: CGFloat
    let cornerRadius: CGFloat
    let onSearchFieldReady: (NSTextField) -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var surfaceBorderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.14)
    }

    private var queryBinding: Binding<String> {
        Binding(get: { session.query }, set: { session.query = $0 })
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            Rectangle()
                .fill(Palette.divider)
                .frame(height: 1)
            bodyContent
        }
        .frame(width: panelWidth, height: panelHeight)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(surfaceBorderColor, lineWidth: 0.75)
        )
        .task { await session.load() }
    }

    private var searchBar: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Palette.secondaryText)
                .accessibilityHidden(true)

            PickerSearchField(
                text: queryBinding,
                placeholder: String(localized: "Search windows…"),
                onFieldReady: onSearchFieldReady
            )
            .frame(maxWidth: .infinity)
            .frame(height: 22)

            if !session.query.isEmpty {
                Button {
                    session.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.tertiaryText)
                }
                .buttonStyle(.plain)
                .help(String(localized: "Clear the search"))
                .accessibilityLabel(String(localized: "Clear Search"))

                Text(String(localized: "\(session.displayedWindows.count) of \(session.totalWindowCount)"))
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(Palette.tertiaryText)
                    .fixedSize()
            }

            listModeToggle
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
    }

    private var listModeToggle: some View {
        HStack(spacing: 2) {
            modeSegment(title: String(localized: "List"), mode: .flat, id: "miri.picker.mode.list")
            modeSegment(title: String(localized: "By App"), mode: .grouped, id: "miri.picker.mode.grouped")
        }
        .padding(2)
        .background(Palette.track, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .fixedSize()
    }

    private func modeSegment(title: String, mode: PickerListMode, id: String) -> some View {
        let selected = session.listMode == mode
        return Button {
            session.listMode = mode
        } label: {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(selected ? Palette.primaryText : Palette.secondaryText)
                .padding(.horizontal, 8)
                .frame(height: 21)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Palette.segment)
                            .shadow(color: .black.opacity(0.12), radius: 0.75, y: 0.5)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var bodyContent: some View {
        if session.displayedWindows.isEmpty {
            statusView
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(spacing: 0) {
                windowList
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Rectangle()
                    .fill(Palette.divider)
                    .frame(width: 1)
                if let selected = session.selectedWindow {
                    previewPane(for: selected)
                        .frame(width: 232)
                        .frame(maxHeight: .infinity)
                }
            }
        }
    }

    @ViewBuilder private var statusView: some View {
        if session.failed {
            Text("Couldn’t load windows. Open Find a Window to try again.")
                .font(.detail)
                .foregroundStyle(Palette.secondaryText)
        } else if session.loading {
            ProgressView()
                .controlSize(.small)
        } else if session.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text("No open windows")
                .font(.detail)
                .foregroundStyle(Palette.secondaryText)
        } else {
            Text("No matching windows")
                .font(.detail)
                .foregroundStyle(Palette.secondaryText)
        }
    }

    private var windowList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if session.listMode == .flat {
                        ForEach(Array(session.displayedWindows.enumerated()), id: \.element.id) { index, window in
                            rowButton(window, index: index, showIcon: true, showAppSubtitle: !window.repeatsAppName)
                        }
                    } else {
                        ForEach(session.groups) { group in
                            groupHeader(group)
                            ForEach(group.windows) { window in
                                rowButton(window, index: nil, showIcon: false, showAppSubtitle: false)
                            }
                        }
                    }
                }
                .id(session.listMode)
                .padding(6)
            }
            .onChange(of: session.selectedWindow?.id) {
                if let id = session.selectedWindow?.id {
                    proxy.scrollTo(id)
                }
            }
        }
    }

    private func groupHeader(_ group: WindowSearch.AppGroup) -> some View {
        HStack(spacing: 6) {
            appIconView(bundleId: group.bundleId, size: 15)
            Text(highlighted(group.appName, query: session.query))
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.55)
                .textCase(.uppercase)
                .foregroundStyle(Palette.secondaryText)
                .lineLimit(1)
            Text("\(group.windows.count)")
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Palette.tertiaryText)
        }
        .padding(.horizontal, 8)
        .padding(.top, 7)
        .padding(.bottom, 3)
        .accessibilityAddTraits(.isHeader)
    }

    private func rowButton(
        _ window: WindowSearch.Window, index: Int?, showIcon: Bool, showAppSubtitle: Bool
    ) -> some View {
        let selected = window.id == session.selectedWindow?.id
        let displayTitle = window.title.isEmpty ? String(localized: "Untitled window") : window.title
        return Button {
            session.focus(window)
        } label: {
            HStack(spacing: 8) {
                if showIcon {
                    appIconView(bundleId: window.bundleId, size: 22)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(highlighted(displayTitle, query: session.query))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Palette.primaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if showAppSubtitle {
                        Text(highlighted(window.appName, query: session.query))
                            .font(.system(size: 11.5))
                            .foregroundStyle(Palette.secondaryText)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 5) {
                    if window.focused {
                        Circle()
                            .fill(Palette.green)
                            .frame(width: 6, height: 6)
                            .accessibilityLabel(String(localized: "Active"))
                    }
                    locationPill(for: window)
                    if let index, index < 9 {
                        PickerKeyCap(label: "⌘\(index + 1)")
                    }
                }
                .fixedSize()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                selected ? Palette.accentTint : .clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(window.id)
        .onHover { hovering in
            if hovering {
                session.selectWindowFromHover(id: window.id)
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("miri.picker.row.\(window.id)")
    }

    @ViewBuilder private func locationPill(for window: WindowSearch.Window) -> some View {
        if window.minimized {
            Text("Minimized")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Palette.secondaryText)
                .padding(.horizontal, 6)
                .frame(height: 19)
                .background(Palette.chip, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Palette.groupRing, lineWidth: 0.5)
                )
        } else if window.floating {
            Text("Float")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Palette.orange)
                .padding(.horizontal, 6)
                .frame(height: 19)
                .background(Palette.warningTint, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Palette.warningBorder, lineWidth: 0.5)
                )
        } else if let col = window.column {
            let isSecondary = session.isSecondaryDisplay(for: window)
            let label = columnBadgeLabel(window: window, column: col, includeDisplay: isSecondary)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(isSecondary ? Palette.accentText : Palette.secondaryText)
                .padding(.horizontal, 6)
                .frame(height: 19)
                .background(
                    isSecondary ? Palette.accentTint : Palette.chip,
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(isSecondary ? .clear : Palette.groupRing, lineWidth: 0.5)
                )
        }
    }

    private func previewPane(for window: WindowSearch.Window) -> some View {
        let displayTitle = window.title.isEmpty ? String(localized: "Untitled window") : window.title
        return VStack(alignment: .leading, spacing: 12) {
            previewCard(for: window)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 7) {
                    appIconView(bundleId: window.bundleId, size: 17)
                        .padding(.top, 1)
                    Text(displayTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.primaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(locationCaption(for: window))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Button {
                    session.focus(window)
                } label: {
                    HStack(spacing: 5) {
                        Text("Focus")
                            .font(.system(size: 11.5, weight: .medium))
                        PickerKeyCap(label: "↵", onAccent: true)
                    }
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
                    .background(Palette.accentFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("miri.picker.focus")

                if !window.floating && !window.minimized {
                    Button {
                        session.floatSelected()
                    } label: {
                        HStack(spacing: 5) {
                            Text("Float")
                                .font(.system(size: 11.5, weight: .medium))
                            PickerKeyCap(label: "⌥↵")
                        }
                        .foregroundStyle(Palette.primaryText)
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background(Palette.group, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Palette.groupRing, lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("miri.picker.float")
                }
            }
        }
        .padding(14)
        .background(Palette.sidebar.opacity(colorScheme == .dark ? 0.36 : 0.45))
    }

    private func previewCard(for window: WindowSearch.Window) -> some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .aspectRatio(16.0 / 10.6, contentMode: .fit)
            .background(Palette.content)
            .overlay {
                GeometryReader { proxy in
                    if let image = session.previewImage, session.previewWindowId == window.id {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fill)
                            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                            .clipped()
                            .transition(.opacity)
                    } else {
                        spatialPreviewGraphic(for: window)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(surfaceBorderColor, lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.12), radius: 8, x: 0, y: 4)
            .animation(session.reduceMotion ? nil : .easeOut(duration: 0.14), value: session.previewImage != nil)
    }

    private func spatialPreviewGraphic(for window: WindowSearch.Window) -> some View {
        let columns = session.peerColumns(for: window)
        return ZStack {
            Palette.sidebar
            if window.minimized {
                VStack(spacing: 10) {
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Palette.groupRing.opacity(0.42))
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Palette.groupRing.opacity(0.42))
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Palette.groupRing.opacity(0.42))
                    }
                    .padding(.horizontal, 10)
                    .padding(.top, 10)

                    HStack(spacing: 6) {
                        appIconView(bundleId: window.bundleId, size: 22)
                        Image(systemName: "arrow.down.to.line.compact")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Palette.secondaryText)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Palette.group, in: Capsule())
                    .overlay(Capsule().strokeBorder(Palette.groupRing, lineWidth: 0.75))
                    .shadow(color: Color.black.opacity(0.1), radius: 4, y: 2)
                    .padding(.bottom, 10)
                }
            } else if window.floating {
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Palette.groupRing.opacity(0.55))
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Palette.groupRing.opacity(0.55))
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Palette.groupRing.opacity(0.55))
                    }
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Palette.groupRing.opacity(0.55))
                }
                .padding(10)

                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Palette.warningTint)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Palette.orange, lineWidth: 1.5)
                    )
                    .overlay {
                        appIconView(bundleId: window.bundleId, size: 28)
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 18)
                    .shadow(color: Color.black.opacity(0.14), radius: 6, y: 3)
            } else {
                HStack(spacing: 4) {
                    ForEach(Array(columns.prefix(6).enumerated()), id: \.offset) { _, stack in
                        VStack(spacing: 4) {
                            ForEach(stack) { item in
                                let isTarget = item.id == window.id
                                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                    .fill(isTarget ? Palette.accentTint : Palette.groupRing.opacity(0.55))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                            .strokeBorder(
                                                isTarget ? Palette.accent : .clear,
                                                lineWidth: isTarget ? 1.5 : 0)
                                    )
                                    .overlay {
                                        if isTarget {
                                            appIconView(bundleId: window.bundleId, size: stack.count > 1 ? 18 : 26)
                                        }
                                    }
                            }
                        }
                    }
                }
                .padding(10)
            }
        }
    }

    private func appIconView(bundleId: String, size: CGFloat) -> some View {
        let image = InstalledApp.resolve(bundleID: bundleId).icon ?? NSWorkspace.shared.icon(for: .applicationBundle)
        return Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private func columnBadgeLabel(window: WindowSearch.Window, column: Int, includeDisplay: Bool) -> String {
        let base: String =
            if let stackRow = window.stackRow, window.stackCount > 1 {
                String(localized: "Col \(column) · \(stackRow)/\(window.stackCount)")
            } else {
                String(localized: "Col \(column)")
            }
        if includeDisplay, let display = session.displayName(for: window) {
            return "\(display) · \(base)"
        }
        return base
    }

    private func locationCaption(for window: WindowSearch.Window) -> String {
        var parts: [String] = []
        if let display = session.displayName(for: window) {
            parts.append(display)
        }
        if window.minimized {
            parts.append(String(localized: "Minimized"))
        } else if window.floating {
            parts.append(String(localized: "Floating"))
        } else if let column = window.column {
            if let stackRow = window.stackRow, window.stackCount > 1 {
                parts.append(String(localized: "Col \(column) (\(stackRow)/\(window.stackCount))"))
            } else {
                parts.append(String(localized: "Col \(column)"))
            }
            if !window.visible {
                parts.append(String(localized: "Off-screen"))
            }
        }
        return parts.joined(separator: " · ")
    }

    private func highlighted(_ text: String, query: String) -> AttributedString {
        var attributed = AttributedString(text)
        let ranges = WindowSearch.highlightRanges(in: text, for: query)
        for range in ranges {
            guard let lower = AttributedString.Index(range.lowerBound, within: attributed),
                let upper = AttributedString.Index(range.upperBound, within: attributed)
            else { continue }
            attributed[lower..<upper].foregroundColor = Palette.accentText
            attributed[lower..<upper].underlineStyle = .single
        }
        return attributed
    }
}

private struct PickerKeyCap: View {
    let label: String
    var onAccent = false

    var body: some View {
        Text(KeyLayout.isolated(label))
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(onAccent ? Color.white : Palette.secondaryText)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .frame(minWidth: 20, minHeight: 19)
            .background(
                onAccent ? Color.white.opacity(0.18) : Palette.chip,
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(onAccent ? Color.white.opacity(0.26) : Palette.groupRing, lineWidth: 0.5)
            )
            .accessibilityHidden(true)
    }
}

/// AppKit search text field embedded in SwiftUI so a non-activating panel can take immediate keyboard focus
/// without waiting for app activation.
private struct PickerSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onFieldReady: (NSTextField) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> SearchTextField {
        let field = SearchTextField(string: text)
        field.placeholderString = placeholder
        field.setAccessibilityLabel(placeholder)
        field.setAccessibilityIdentifier("miri.picker.search")
        field.font = .systemFont(ofSize: 15, weight: .regular)
        field.textColor = .labelColor
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.cell?.usesSingleLineMode = true
        field.cell?.sendsActionOnEndEditing = false
        field.delegate = context.coordinator
        field.onWindowAttached = onFieldReady
        return field
    }

    func updateNSView(_ field: SearchTextField, context: Context) {
        context.coordinator.text = $text
        field.onWindowAttached = onFieldReady
        if field.stringValue != text {
            field.stringValue = text
        }
        if field.placeholderString != placeholder {
            field.placeholderString = placeholder
            field.setAccessibilityLabel(placeholder)
        }
    }

    final class SearchTextField: NSTextField {
        var onWindowAttached: ((NSTextField) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            onWindowAttached?(self)
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField {
                text.wrappedValue = field.stringValue
            }
        }
    }
}
