import AppKit
import CoreGraphics
import MiriCore

/// Manages the native Miri dock panel, live engine state subscription, contextual peek, stack picker, and edge drag.
final class MiriDockController {
    private static let tooltipWarmupDelay: Duration = .milliseconds(350)
    private static let tooltipCooldownDelay: Duration = .milliseconds(250)
    private static let pickerDismissGraceDelay: Duration = .milliseconds(220)
    /// Minimum spacing between consecutive full state queries during continuous scroll streams; first events run at 0 ms.
    private static let refreshMinInterval: Duration = .milliseconds(80)
    /// Above third-party bottom-edge HUDs (e.g. Wispr Flow at layer 1000) so middle dock slots never lose clicks.
    static let dockWindowLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 1)
    static let dockAuxiliaryWindowLevel = NSWindow.Level(
        rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 2)

    private weak var model: AppModel?
    let state = MiriDockState()
    var isVisible = false

    private var openPickerWorkspaceId: UInt64?
    var dockPanel: InteractiveHUDPanel?
    var pickerPanel: InteractiveHUDPanel?
    var tooltipPanel: FloatingHUDPanel?
    var overlayPanel: FloatingHUDPanel?
    private var refreshTask: Task<Void, Never>?
    private var refreshGeneration: UInt64 = 0
    private var isRefreshCoolingDown = false
    /// Pending follow-up refresh mode while `refreshTask` is in flight: `nil` = none, `true` = throttled scroll, `false` = immediate.
    private var pendingRefreshThrottle: Bool?
    private var lastThrottledRefreshCompletedAt: ContinuousClock.Instant?
    private var autoHideTask: Task<Void, Never>?
    private var autoHideDeadline: ContinuousClock.Instant?
    var dockFrameAnimationGeneration: UInt64 = 0
    var activeDockFrameAnimation: UInt64?
    var pendingRepositionAfterSnap = false
    private var tooltipWarmupTask: Task<Void, Never>?
    private var pickerHoverTask: Task<Void, Never>?
    private var pickerDismissTask: Task<Void, Never>?
    private var tooltipWarm = false
    var tooltipWindowIds: [Int32] = []
    private var captureGuardObserver: NSObjectProtocol?
    private var globalMonitors: [Any] = []
    private var iconCache: [String: NSImage] = [:]
    private var dragStartScreenPoint: CGPoint?
    private var dragLastScreenPoint: CGPoint?
    private var dragActiveScreenFrame: CGRect?
    private var hasLoadedSnapshot = false
    private var initialRetryTask: Task<Void, Never>?
    private var lastVisibilityMode: MiriDockVisibility?
    private var scrollStepper = MiriDockScrollStepper()
    private var hoveredColumnIndex: UInt32?
    /// Exact window-space hit rects (SwiftUI `.global`, top-left origin) for reliable non-key panel clicking.
    private var dockSlotHitFrames: [UInt32: CGRect] = [:]
    private var dockDesktopHitFrames: [UInt32: CGRect] = [:]
    private var dockScrollClipFrame: CGRect?
    var pickerRowHitFrames: [Int32: CGRect] = [:]
    var pickerScrollClipFrame: CGRect?
    var pressedPickerWindowId: Int32?
    var openPickerAnchorRect: CGRect?
    /// Cached `(displayId, screen)` matched by display ID so high-rate mouse-move events never bridge `NSScreen.screens`.
    var cachedActiveScreen: (displayId: UInt32, screen: NSScreen)?
    /// Full latest snapshot including `leadingFrameX` for peek detection without forcing SwiftUI redraws on pixel steps or while hidden.
    var latestSnapshot = MiriDockSnapshot.empty
    /// Screen frame, placement, and target frame last applied to `dockPanel` so repeated visible updates skip synchronous layout passes while still correcting displaced panels.
    var lastPanelLayout: (visibleFrame: CGRect, placement: MiriDockPlacement, targetFrame: CGRect)?

    private var settings: MiriSettings { model?.settings ?? MiriSettings() }
    var placement: MiriDockPlacement { settings.miriDockPlacement }
    var visibilityMode: MiriDockVisibility { settings.miriDockVisibility }
    private var peekAutoHideDelay: Duration { .milliseconds(settings.miriDockHideDelayMs) }
    var isDockActive: Bool { state.isDockActive }
    var shouldAnimate: Bool { settings.animations && !(model?.reduceMotion ?? false) }
    private var isEnabledAndRunning: Bool {
        settings.miriDock && (model?.engineState.isRunning ?? false)
    }

    init(model: AppModel) {
        self.model = model
        if Bundle.main.bundleIdentifier == AppIdentity.developerBundleID {
            captureGuardObserver = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(MiriDockCaptureGuard.syncNotificationName),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.handleCaptureGuardSync()
                }
            }
        }
    }

    isolated deinit {
        if let captureGuardObserver {
            DistributedNotificationCenter.default().removeObserver(captureGuardObserver)
        }
        teardown()
    }

    func activeCaptureGuard() -> MiriDockCaptureGuard? {
        guard let supportDirectory = model?.paths.support else { return nil }
        return MiriDockCaptureGuard.load(
            supportDirectory: supportDirectory,
            bundleIdentifier: Bundle.main.bundleIdentifier)
    }

    func recordCaptureTaint(_ reason: String) {
        guard let supportDirectory = model?.paths.support else { return }
        MiriDockCaptureGuard.recordTaint(
            reason,
            supportDirectory: supportDirectory,
            bundleIdentifier: Bundle.main.bundleIdentifier)
    }

    private func handleCaptureGuardSync() {
        let bundleId = Bundle.main.bundleIdentifier
        guard let guardConfig = activeCaptureGuard() else {
            if isEnabledAndRunning {
                scheduleRefresh()
            }
            return
        }
        let (filtered, excluded) = latestSnapshot.filtering(allowedWindowIds: guardConfig.allowedWindowIds)
        if !excluded.isEmpty {
            hideTooltip()
            closePicker(animated: false)
            latestSnapshot = filtered
            if !filtered.hasContent {
                updatePanelPresentation(show: false)
            }
            // Not interface text
            recordCaptureTaint(
                "non-fixture window(s) were in Dock state: \(excluded.prefix(3).joined(separator: ", "))")
        }
        commitLatestSnapshotToView()
        if let openColumn = state.openPickerColumn,
            openColumn.allWindows.contains(where: { !guardConfig.allowedWindowIds.contains($0.id) })
        {
            closePicker(animated: false)
            // Not interface text
            recordCaptureTaint("non-fixture window(s) were open in Stack Picker")
        }
        if tooltipPanel?.isVisible == true,
            tooltipWindowIds.isEmpty || tooltipWindowIds.contains(where: { !guardConfig.allowedWindowIds.contains($0) })
        {
            hideTooltip()
            // Not interface text
            recordCaptureTaint("non-fixture tooltip was visible during --dock capture")
        }
        if let supportDirectory = model?.paths.support {
            MiriDockCaptureGuard.writeAck(
                token: guardConfig.token,
                supportDirectory: supportDirectory,
                bundleIdentifier: bundleId)
        }
        if isEnabledAndRunning {
            scheduleRefresh()
        }
    }

    func makeActions() -> MiriDockActions {
        MiriDockActions(
            iconForBundle: { [weak self] bundleId in
                self?.icon(for: bundleId) ?? NSWorkspace.shared.icon(for: .applicationBundle)
            },
            activateColumn: { [weak self] column in self?.activate(column: column) },
            focusWindow: { [weak self] id in self?.focusWindow(id: id) },
            goToDesktop: { [weak self] desktop in self?.goToDesktop(desktop) },
            onContentSizeChange: { [weak self] in self?.handleContentSizeChange() },
            setPointerInsideDock: { [weak self] inside in self?.setPointerInsideDock(inside) },
            setPointerInsidePicker: { [weak self] inside in self?.setPointerInsidePicker(inside) },
            setDockScrollClipFrame: { [weak self] rect in self?.dockScrollClipFrame = rect },
            setSlotHitFrame: { [weak self] rect, columnIndex in
                guard rect.width > 0, rect.height > 0 else { return }
                self?.dockSlotHitFrames[columnIndex] = rect
            },
            clearStaleSlotHitFrames: { [weak self] validIndices in
                self?.dockSlotHitFrames = self?.dockSlotHitFrames.filter { validIndices.contains($0.key) } ?? [:]
            },
            setDesktopHitFrame: { [weak self] rect, number in self?.dockDesktopHitFrames[number] = rect },
            setHoveredColumn: { [weak self] column in self?.setHoveredColumn(column) },
            clearHoveredColumn: { [weak self] columnIndex in self?.clearHoveredColumn(columnIndex) },
            setPickerScrollClipFrame: { [weak self] rect in self?.pickerScrollClipFrame = rect },
            setPickerRowHitFrame: { [weak self] rect, windowId in
                guard rect.width > 0, rect.height > 0 else { return }
                self?.pickerRowHitFrames[windowId] = rect
            })
    }

    func syncViewState() {
        let nextPlacement = placement
        if state.placement != nextPlacement { state.placement = nextPlacement }
        let nextAnimate = shouldAnimate
        if state.shouldAnimate != nextAnimate { state.shouldAnimate = nextAnimate }
        let nextDimInactive = settings.miriDockDimInactive
        if state.dimInactive != nextDimInactive { state.dimInactive = nextDimInactive }
        let nextSpan = computeMaxStripSpan()
        if state.maxStripSpan != nextSpan { state.maxStripSpan = nextSpan }
    }

    private func computeMaxStripSpan() -> CGFloat {
        guard let screen = activeScreen() else { return 1100 }
        return MiriDockGeometry.maxStripSpan(for: screen.visibleFrame, placement: state.effectivePlacement)
    }

    func sync() {
        cachedActiveScreen = nil
        guard isEnabledAndRunning else {
            teardown()
            return
        }
        syncViewState()
        installGlobalMonitorsIfNeeded()
        let enteredContextualPeek = lastVisibilityMode == .always && visibilityMode == .contextualPeek
        lastVisibilityMode = visibilityMode
        if visibilityMode == .always {
            autoHideTask?.cancel()
            autoHideTask = nil
            autoHideDeadline = nil
            updatePanelPresentation(show: latestSnapshot.hasContent)
        } else if enteredContextualPeek {
            updatePanelPresentation(show: isVisible && isDockActive && latestSnapshot.hasContent)
        } else {
            updatePanelPresentation(show: isVisible && latestSnapshot.hasContent)
        }
        scheduleRefresh()
    }

    func teardown() {
        removeGlobalMonitors()
        refreshTask?.cancel()
        refreshTask = nil
        refreshGeneration &+= 1
        isRefreshCoolingDown = false
        initialRetryTask?.cancel()
        initialRetryTask = nil
        hasLoadedSnapshot = false
        lastVisibilityMode = nil
        pendingRefreshThrottle = nil
        lastThrottledRefreshCompletedAt = nil
        autoHideTask?.cancel()
        autoHideTask = nil
        autoHideDeadline = nil
        dockFrameAnimationGeneration &+= 1
        activeDockFrameAnimation = nil
        pendingRepositionAfterSnap = false
        tooltipWarmupTask?.cancel()
        tooltipWarmupTask = nil
        pickerHoverTask?.cancel()
        pickerHoverTask = nil
        pickerDismissTask?.cancel()
        pickerDismissTask = nil
        state.isPointerInsidePicker = false
        tooltipWarm = false
        clearDockPress()
        hoveredColumnIndex = nil
        pressedPickerWindowId = nil
        scrollStepper.reset()
        hideTooltip()
        closePicker(animated: false)
        dismissMagneticOverlay(animated: false)
        isVisible = false
        lastPanelLayout = nil
        dockPanel?.cancelPendingDismiss()
        dockPanel?.orderOut(nil)
        dockPanel?.alphaValue = 1.0
        // The next engine has its own windows and desktops, so the dock waits for its first answer.
        latestSnapshot = .empty
        state.snapshot = .empty
    }

    func icon(for bundleId: String) -> NSImage {
        if let cached = iconCache[bundleId] { return cached }
        let resolved: NSImage?
        if !bundleId.isEmpty,
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)
        {
            resolved = NSWorkspace.shared.icon(forFile: url.path)
        } else if !bundleId.isEmpty,
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first,
            let appIcon = running.icon
        {
            resolved = appIcon
        } else {
            resolved = nil
        }
        let image = resolved ?? NSWorkspace.shared.icon(for: .applicationBundle)
        image.size = NSSize(width: MiriDockGeometry.iconSize, height: MiriDockGeometry.iconSize)
        if resolved != nil || bundleId.isEmpty {
            iconCache[bundleId] = image
        }
        return image
    }

    // MARK: - Slot interactions

    func activate(column: MiriDockColumn) {
        // The click decides what shows, so a hover that still waits must not open the picker after it.
        pickerHoverTask?.cancel()
        pickerHoverTask = nil
        switch MiriDockSlotClickAction.resolve(
            for: column,
            openPickerColumnIndex: state.openPickerColumn?.columnIndex)
        {
        case .focusWindow(let windowId):
            closePicker()
            focusWindow(id: windowId)
        case .openPicker:
            showPicker(for: column, anchorRect: dockAnchoredRect(forColumnIndex: column.columnIndex))
        case .closePicker:
            closePicker()
        case .none:
            closePicker()
        }
    }

    func handleScrollWheel(deltaX: CGFloat, deltaY: CGFloat, hasPreciseDeltas: Bool) {
        guard !latestSnapshot.columns.isEmpty,
            let step = scrollStepper.receive(
                deltaX: deltaX, deltaY: deltaY, hasPreciseDeltas: hasPreciseDeltas, now: .now),
            let targetId = latestSnapshot.scrollTargetWindowId(for: step)
        else { return }
        applySnapshot(latestSnapshot.updatingFocus(windowId: targetId))
        focusWindow(id: targetId)
    }

    private func swiftUIPoint(from windowPoint: CGPoint, contentHeight: CGFloat, clip: CGRect?) -> CGPoint? {
        let pt = CGPoint(x: windowPoint.x, y: contentHeight - windowPoint.y)
        if let clip, !clip.contains(pt) {
            return nil
        }
        return pt
    }

    private func hitDockColumn(windowPoint: CGPoint, contentHeight: CGFloat) -> MiriDockColumn? {
        guard let pt = swiftUIPoint(from: windowPoint, contentHeight: contentHeight, clip: dockScrollClipFrame) else {
            return nil
        }
        let liveColumns = Dictionary(
            uniqueKeysWithValues: state.snapshot.columns.map { ($0.columnIndex, $0) })
        let hits: [MiriDockColumn] = dockSlotHitFrames.compactMap { columnIndex, rect in
            guard rect.contains(pt), let column = liveColumns[columnIndex] else { return nil }
            return column
        }
        return hits.first(where: \.isFocused) ?? hits.first
    }

    private func hitDockDesktop(windowPoint: CGPoint, contentHeight: CGFloat) -> VirtualDesktop? {
        guard let pt = swiftUIPoint(from: windowPoint, contentHeight: contentHeight, clip: nil) else { return nil }
        return state.snapshot.desktops.first { dockDesktopHitFrames[$0.number]?.contains(pt) == true }
    }

    private func goToDesktop(_ desktop: VirtualDesktop) {
        closePicker()
        model?.goToDesktop(desktop)
    }

    func handleDockMouseDown(windowPoint: CGPoint, contentHeight: CGFloat) {
        state.pressedDesktop = hitDockDesktop(windowPoint: windowPoint, contentHeight: contentHeight)?.number
        state.pressedColumnIndex = hitDockColumn(windowPoint: windowPoint, contentHeight: contentHeight)?.columnIndex
    }

    func clearDockPress() {
        state.pressedDesktop = nil
        state.pressedColumnIndex = nil
    }

    @discardableResult
    func handleDockClick(windowPoint: CGPoint, contentHeight: CGFloat) -> Bool {
        if let desktop = hitDockDesktop(windowPoint: windowPoint, contentHeight: contentHeight) {
            goToDesktop(desktop)
            return true
        }
        guard let target = hitDockColumn(windowPoint: windowPoint, contentHeight: contentHeight) else { return false }
        activate(column: target)
        return true
    }

    private func hitPickerWindowId(windowPoint: CGPoint, contentHeight: CGFloat) -> Int32? {
        guard let pt = swiftUIPoint(from: windowPoint, contentHeight: contentHeight, clip: pickerScrollClipFrame) else {
            return nil
        }
        return pickerRowHitFrames.first(where: { $0.value.contains(pt) })?.key
    }

    func handlePickerMouseDown(windowPoint: CGPoint, contentHeight: CGFloat) {
        pressedPickerWindowId = hitPickerWindowId(windowPoint: windowPoint, contentHeight: contentHeight)
    }

    func clearPickerPress() {
        pressedPickerWindowId = nil
    }

    @discardableResult
    func handlePickerClick(windowPoint: CGPoint, contentHeight: CGFloat) -> Bool {
        guard let hitId = hitPickerWindowId(windowPoint: windowPoint, contentHeight: contentHeight) else {
            return false
        }
        // Require the mouse-up row to match the mouse-down row and still exist in the live picker column so a closing
        // window or a drag from the picker header never focuses a substitute row.
        guard let pressedId = pressedPickerWindowId, pressedId == hitId else {
            return false
        }
        guard state.openPickerColumn?.allWindows.contains(where: { $0.id == hitId }) == true else { return false }
        focusWindow(id: hitId)
        return true
    }

    func focusWindow(id: Int32) {
        closePicker()
        applySnapshot(latestSnapshot.updatingFocus(windowId: id))
        guard let model, model.engineState.isRunning else { return }
        let client = model.engineClient
        let log = model.log
        Task {
            do {
                try await client.focusWindow(id: id)
            } catch {
                log.append(Data("Miri: dock focusWindow(\(id)) failed: \(error.localizedDescription)\n".utf8))
            }
        }
    }

    func setHoveredColumn(_ column: MiriDockColumn) {
        hoveredColumnIndex = column.columnIndex
        tooltipWarmupTask?.cancel()
        tooltipWarmupTask = nil
        pickerHoverTask?.cancel()
        pickerHoverTask = nil
        guard !state.isDraggingDock else {
            hideTooltip()
            return
        }
        let anchor = dockAnchoredRect(forColumnIndex: column.columnIndex)
        // Every multi-window column (same app or mixed apps) opens the unified Column Stack Picker on hover.
        if column.isStack {
            hideTooltip()
            if state.openPickerColumn?.columnIndex != column.columnIndex {
                pickerHoverTask = Task { [weak self] in
                    // Timer: require deliberate hover dwell before opening the Column Stack Picker.
                    try? await Task.sleep(for: Self.tooltipWarmupDelay)
                    guard !Task.isCancelled, let self,
                        !self.state.isDraggingDock,
                        self.state.isPointerInsideDock,
                        self.hoveredColumnIndex == column.columnIndex,
                        let liveColumn = self.state.snapshot.columns.first(where: {
                            $0.columnIndex == column.columnIndex
                        }),
                        liveColumn.isStack
                    else { return }
                    let liveAnchor = self.dockAnchoredRect(forColumnIndex: liveColumn.columnIndex)
                    self.showPicker(for: liveColumn, anchorRect: liveAnchor)
                }
            }
            return
        }
        guard let tooltip = Self.singleWindowTooltip(for: column) else {
            hideTooltip()
            return
        }
        if tooltipWarm && state.openPickerColumn == nil {
            showTooltip(tooltip.label, windowIds: tooltip.windowIds, anchorRect: anchor, animateEntrance: false)
        } else {
            hideTooltip()
            tooltipWarmupTask = Task { [weak self] in
                // Timer: require deliberate hover dwell before showing the slot tooltip and dismissing any other column's open picker.
                try? await Task.sleep(for: Self.tooltipWarmupDelay)
                guard !Task.isCancelled, let self,
                    !self.state.isDraggingDock,
                    self.state.isPointerInsideDock,
                    !self.state.isPointerInsidePicker,
                    self.hoveredColumnIndex == column.columnIndex,
                    let liveColumn = self.state.snapshot.columns.first(where: {
                        $0.columnIndex == column.columnIndex
                    }),
                    let liveTooltip = Self.singleWindowTooltip(for: liveColumn)
                else { return }
                if self.state.openPickerColumn != nil {
                    self.closePicker()
                }
                self.tooltipWarm = true
                let liveAnchor = self.dockAnchoredRect(forColumnIndex: liveColumn.columnIndex)
                self.showTooltip(
                    liveTooltip.label, windowIds: liveTooltip.windowIds, anchorRect: liveAnchor, animateEntrance: true)
            }
        }
    }

    private static func singleWindowTooltip(for column: MiriDockColumn) -> (label: String, windowIds: [Int32])? {
        let windows = column.orderedWindows
        guard windows.count == 1, let singleWindow = windows.first else { return nil }
        let cleaned = EngineQueryState.normalizedTitle(singleWindow.title)
        let label = cleaned.isEmpty ? singleWindow.appName : "\(singleWindow.appName) - \(cleaned)"
        return (label, [singleWindow.id])
    }

    func clearHoveredColumn(_ columnIndex: UInt32) {
        guard hoveredColumnIndex == columnIndex else { return }
        hoveredColumnIndex = nil
        tooltipWarmupTask?.cancel()
        tooltipWarmupTask = nil
        pickerHoverTask?.cancel()
        pickerHoverTask = nil
        hideTooltip()
        tooltipWarmupTask = Task { [weak self] in
            // Timer: keep tooltip warm briefly while pointer moves between dock slots.
            try? await Task.sleep(for: Self.tooltipCooldownDelay)
            guard !Task.isCancelled else { return }
            self?.tooltipWarm = false
        }
    }

    private func dockAnchoredRect(forColumnIndex columnIndex: UInt32) -> CGRect {
        let point: CGPoint =
            if let panel = dockPanel, let slotRect = dockSlotHitFrames[columnIndex] {
                CGPoint(x: panel.frame.minX + slotRect.midX, y: panel.frame.maxY - slotRect.midY)
            } else {
                NSEvent.mouseLocation
            }
        return MiriDockGeometry.dockAnchoredRect(forPointer: point, dockFrame: dockPanel?.frame, placement: placement)
    }

    func setPointerInsideDock(_ inside: Bool) {
        state.isPointerInsideDock = inside
        updatePointerHoverLifecycle()
    }

    func setPointerInsidePicker(_ inside: Bool) {
        state.isPointerInsidePicker = inside
        updatePointerHoverLifecycle()
    }

    private func updatePointerHoverLifecycle() {
        if state.isPointerInsideDock || state.isPointerInsidePicker {
            autoHideTask?.cancel()
            autoHideTask = nil
            autoHideDeadline = nil
            pickerDismissTask?.cancel()
            pickerDismissTask = nil
            return
        }
        if state.openPickerColumn != nil && !state.isDraggingDock {
            pickerDismissTask?.cancel()
            pickerDismissTask = Task { [weak self] in
                // Timer: grace period so pointer can cross the gap between dock and Stack Picker.
                try? await Task.sleep(for: Self.pickerDismissGraceDelay)
                guard !Task.isCancelled, let self,
                    !self.state.isPointerInsideDock, !self.state.isPointerInsidePicker, !self.state.isDraggingDock
                else { return }
                self.closePicker()
            }
        } else if visibilityMode == .contextualPeek && !isDockActive {
            scheduleAutoHide()
        }
    }

    // MARK: - Magnetic edge-drag repositioning

    func handleChromeDragBegan(screenPoint: CGPoint) {
        // Only start reposition drag tracking when the press begins on the outer chrome or drag handle, never on an app slot
        // or a desktop pill.
        guard state.pressedColumnIndex == nil, state.pressedDesktop == nil else {
            dragStartScreenPoint = nil
            dragLastScreenPoint = nil
            dragActiveScreenFrame = nil
            return
        }
        dragStartScreenPoint = screenPoint
        dragLastScreenPoint = screenPoint
        dragActiveScreenFrame = activeScreen()?.visibleFrame
    }

    func handleChromeDragChanged(screenPoint: CGPoint) {
        guard state.pressedColumnIndex == nil, let start = dragStartScreenPoint, let panel = dockPanel else { return }
        if !state.isDraggingDock {
            guard MiriDockGeometry.exceedsDragThreshold(from: start, to: screenPoint) else { return }
            state.isDraggingDock = true
            hideTooltip()
            closePicker(animated: false)
            autoHideTask?.cancel()
            autoHideTask = nil
            autoHideDeadline = nil
            showMagneticOverlay()
        }
        dragLastScreenPoint = screenPoint
        let wasVertical = state.effectivePlacement.isVertical
        if let screenFrame = dragActiveScreenFrame {
            state.highlightedPocket = MiriDockGeometry.magneticPocket(for: screenPoint, in: screenFrame)
        }
        syncViewState()
        let orientationFlipped = state.effectivePlacement.isVertical != wasVertical
        let center = dragCenter(for: screenPoint)
        let panelSize = panel.frame.size
        panel.setFrameOrigin(CGPoint(x: center.x - panelSize.width / 2, y: center.y - panelSize.height / 2))
        if orientationFlipped {
            // Resize panel around the pointer once SwiftUI commits the pre-morphed horizontal <-> vertical layout.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.state.isDraggingDock, let panel = self.dockPanel,
                    let latestPoint = self.dragLastScreenPoint
                else { return }
                panel.contentView?.layoutSubtreeIfNeeded()
                guard let fitting = panel.contentView?.fittingSize, fitting.width > 0, fitting.height > 0 else {
                    return
                }
                let size = CGSize(width: max(56, ceil(fitting.width)), height: max(56, ceil(fitting.height)))
                let latestCenter = self.dragCenter(for: latestPoint)
                panel.setFrame(
                    CGRect(
                        x: latestCenter.x - size.width / 2, y: latestCenter.y - size.height / 2, width: size.width,
                        height: size.height),
                    display: true)
            }
        }
    }

    private func dragCenter(for screenPoint: CGPoint) -> CGPoint {
        guard shouldAnimate, let pocket = state.highlightedPocket, let screenFrame = dragActiveScreenFrame else {
            return screenPoint
        }
        return MiriDockGeometry.magneticPullCenter(for: screenPoint, pocket: pocket, in: screenFrame)
    }

    func handleChromeDragEnded(screenPoint: CGPoint) {
        let wasDragging = state.isDraggingDock
        let screenFrame = dragActiveScreenFrame
        let morphedVertical = state.effectivePlacement.isVertical
        dragStartScreenPoint = nil
        dragLastScreenPoint = nil
        dragActiveScreenFrame = nil
        state.highlightedPocket = nil
        dismissMagneticOverlay()
        if wasDragging {
            let target = screenFrame.flatMap { MiriDockGeometry.magneticPocket(for: screenPoint, in: $0) }
            let finalPlacement = target ?? placement
            // Keep isDraggingDock true while writing the placement so the synchronous Settings didSet sync
            // does not jump the panel before the snap animation starts.
            if let target, target != placement {
                model?.update { $0.miriDockPlacement = target }
            }
            let orientationNeedsCommit = finalPlacement.isVertical != morphedVertical
            state.isDraggingDock = false
            syncViewState()
            if orientationNeedsCommit {
                // Wait one runloop turn for SwiftUI to commit the layout flip before animating the snap.
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isVisible, !self.state.isDraggingDock else { return }
                    self.repositionDockPanel(animated: self.shouldAnimate)
                }
            } else {
                repositionDockPanel(animated: shouldAnimate)
            }
        } else {
            state.isDraggingDock = false
        }
        if visibilityMode == .contextualPeek && !isDockActive {
            scheduleAutoHide()
        }
    }

    // MARK: - Engine events & snapshot loading

    private func applySnapshot(_ next: MiriDockSnapshot) {
        latestSnapshot = next
        guard isVisible else { return }
        commitLatestSnapshotToView()
    }

    func commitLatestSnapshotToView() {
        if !latestSnapshot.hasSameVisualState(as: state.snapshot) {
            let displayChanged = state.snapshot.displayId != latestSnapshot.displayId
            state.snapshot = latestSnapshot
            if displayChanged {
                syncViewState()
            }
        }
    }

    func handleEngineEvent(_ event: MiriDockEngineEvent) {
        guard isEnabledAndRunning else { return }
        switch event {
        case .windowFocused(let windowId):
            // Update the focused highlight immediately in 0 ms; a single keyboard focus tap never flashes a hidden dock open.
            let isKnownOnStrip =
                windowId.map { id in
                    latestSnapshot.columns.contains { $0.allWindows.contains { $0.id == id } }
                } ?? false
            applySnapshot(latestSnapshot.updatingFocus(windowId: windowId))
            scheduleRefresh(throttle: isKnownOnStrip)
        case .onScreenChanged(let focusedWindowId):
            // Paneru's on_screen_changed payload includes off-screen parked sliver windows without display-bound
            // filtering; applying it directly would flip-flop column visibility against `MiriDockSnapshot.project`
            // on every animation frame. Apply only the immediate focus highlight here and let the Mach `queryState`
            // refresh compute authoritative visibility and peek state.
            if let focusedWindowId {
                applySnapshot(latestSnapshot.updatingFocus(windowId: focusedWindowId))
            }
            scheduleRefresh(throttle: true)
        case .cheatSheetHold:
            break
        case .desktopsChanged, .layoutChanged:
            scheduleRefresh(throttle: true)
        }
    }

    /// Coalesces rapid refreshes without cancelling an in-flight query, so rapid window switches stay instantaneous.
    /// High-frequency `on_screen_changed` and `layoutChanged` streams pass `throttle: true` so consecutive updates
    /// coalesce to <= 20 Hz while the first event after idle and immediate focus/sync refreshes run at 0 ms.
    private func scheduleRefresh(throttle: Bool = false) {
        if refreshTask != nil {
            if !throttle && isRefreshCoolingDown {
                // Cancel only a pending cooldown sleep so immediate focus/sync refreshes run at 0 ms
                // while leaving any in-flight `queryState()` untouched.
                refreshTask?.cancel()
                refreshTask = nil
                isRefreshCoolingDown = false
            } else {
                pendingRefreshThrottle = (pendingRefreshThrottle ?? true) && throttle
                return
            }
        }
        guard let client = model?.engineClient else { return }
        pendingRefreshThrottle = nil
        let bundleId = Bundle.main.bundleIdentifier
        let remaining =
            throttle
            ? lastThrottledRefreshCompletedAt.map { Self.refreshMinInterval - (ContinuousClock.now - $0) } : nil
        let cooldownDelay = remaining.flatMap { $0 > .zero ? $0 : nil }
        refreshGeneration &+= 1
        let generation = refreshGeneration
        isRefreshCoolingDown = cooldownDelay != nil
        refreshTask = Task { [weak self] in
            defer {
                if let self, self.refreshGeneration == generation {
                    self.refreshTask = nil
                    self.isRefreshCoolingDown = false
                    if let nextThrottle = self.pendingRefreshThrottle, self.isEnabledAndRunning {
                        self.scheduleRefresh(throttle: nextThrottle)
                    }
                }
            }
            if let cooldownDelay {
                // Timer: coalesce consecutive 60 Hz scroll/drag events into <=20 Hz state queries while keeping first events and focus/sync refreshes at 0 ms.
                try? await Task.sleep(for: cooldownDelay)
                guard !Task.isCancelled, let self, self.refreshGeneration == generation else { return }
                self.isRefreshCoolingDown = false
                self.pendingRefreshThrottle = nil
            }
            let queryState: EngineQueryState
            do {
                queryState = try await client.queryState()
            } catch EngineClientError.decodingFailed {
                return
            } catch {
                // Retry initial snapshot queries while the freshly started engine registers its Mach service.
                if let self, !Task.isCancelled, !self.hasLoadedSnapshot, self.isEnabledAndRunning {
                    self.scheduleInitialRetry()
                }
                return
            }
            guard !Task.isCancelled, let self, self.refreshGeneration == generation else { return }
            if throttle {
                self.lastThrottledRefreshCompletedAt = .now
            }
            let captureGuard = self.activeCaptureGuard()
            if let captureGuard {
                let foreign = MiriDockSnapshot.foreignWindowDescriptions(
                    in: queryState, excludingBundle: bundleId, allowedWindowIds: captureGuard.allowedWindowIds)
                if !foreign.isEmpty {
                    self.hideTooltip()
                    self.closePicker(animated: false)
                    // Not interface text
                    self.recordCaptureTaint(
                        "non-fixture window(s) reached Dock refresh: \(foreign.prefix(3).joined(separator: ", "))")
                }
            }
            let finalSnapshot = MiriDockSnapshot.project(
                state: queryState, excludingBundle: bundleId,
                displayBounds: self.cgDisplayBounds(for: queryState.active.displayId),
                allowedWindowIds: captureGuard?.allowedWindowIds)
            self.hasLoadedSnapshot = true
            self.initialRetryTask?.cancel()
            self.initialRetryTask = nil
            let previousSnapshot = self.latestSnapshot
            self.applySnapshot(finalSnapshot)
            let revealedPeek =
                self.visibilityMode == .contextualPeek && finalSnapshot.shouldRevealPeek(from: previousSnapshot)
            if revealedPeek {
                self.revealPeek()
            }
            if let openColumn = self.state.openPickerColumn {
                let sameWorkspace = self.openPickerWorkspaceId == finalSnapshot.nativeWorkspaceId
                let openWindowIds = Set(openColumn.allWindows.map(\.id))
                // A stack that moves to another slot closes the picker, which stays over the slot it opened from.
                let updatedColumn =
                    sameWorkspace
                    ? finalSnapshot.columns.first(where: {
                        $0.columnIndex == openColumn.columnIndex
                            && $0.allWindows.contains(where: { openWindowIds.contains($0.id) })
                    }) : nil
                if let updatedColumn, updatedColumn.isStack {
                    let livePickerIds = Set(updatedColumn.allWindows.map(\.id))
                    self.pickerRowHitFrames = self.pickerRowHitFrames.filter { livePickerIds.contains($0.key) }
                    let rowsChanged = updatedColumn.allWindows != openColumn.allWindows
                    self.state.openPickerColumn = updatedColumn
                    if rowsChanged {
                        self.resizeOpenPickerPanel()
                    }
                } else {
                    self.closePicker()
                }
            }
            if !revealedPeek {
                let shouldShow =
                    self.visibilityMode == .always
                    ? finalSnapshot.hasContent : (self.isVisible && finalSnapshot.hasContent)
                self.updatePanelPresentation(show: shouldShow)
            }
        }
    }

    private func scheduleInitialRetry() {
        guard initialRetryTask == nil else { return }
        initialRetryTask = Task { [weak self] in
            // Poll: retry initial dock snapshot until the freshly started engine registers its Mach service.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            self.initialRetryTask = nil
            guard !self.hasLoadedSnapshot, self.isEnabledAndRunning else { return }
            self.scheduleRefresh()
        }
    }

    // MARK: - Global monitors for contextual peek

    private func installGlobalMonitorsIfNeeded() {
        guard globalMonitors.isEmpty else { return }
        if let moveMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.mouseMoved],
            handler: { [weak self] _ in
                MainActor.assumeIsolated { self?.handlePointerMoved(NSEvent.mouseLocation) }
            })
        {
            globalMonitors.append(moveMonitor)
        }
        if let gestureMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDragged],
            handler: { [weak self] _ in
                MainActor.assumeIsolated { self?.handleDragActivity() }
            })
        {
            globalMonitors.append(gestureMonitor)
        }
    }

    private func removeGlobalMonitors() {
        for monitor in globalMonitors {
            NSEvent.removeMonitor(monitor)
        }
        globalMonitors.removeAll()
        cachedActiveScreen = nil
    }

    private func handlePointerMoved(_ location: CGPoint) {
        guard visibilityMode == .contextualPeek, latestSnapshot.hasContent else { return }
        if let screen = activeScreen(),
            MiriDockGeometry.isPointerInHoverBand(
                location, in: screen.visibleFrame, screenFrame: screen.frame, placement: placement)
        {
            revealPeek()
        }
    }

    private func handleDragActivity() {
        guard visibilityMode == .contextualPeek, latestSnapshot.hasContent else { return }
        revealPeek()
    }

    private func revealPeek() {
        guard latestSnapshot.hasContent else { return }
        updatePanelPresentation(show: true)
        if !isDockActive {
            scheduleAutoHide()
        }
    }

    func scheduleAutoHide() {
        autoHideDeadline = .now + peekAutoHideDelay
        guard autoHideTask == nil else { return }
        autoHideTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let deadline = self.autoHideDeadline else { return }
                let remaining = deadline - .now
                if remaining <= .zero {
                    break
                }
                // Timer: user-configured contextual peek auto-hide countdown, extended in-place without Task churn.
                try? await Task.sleep(for: remaining)
            }
            guard !Task.isCancelled, let self else { return }
            self.autoHideTask = nil
            self.autoHideDeadline = nil
            guard self.visibilityMode == .contextualPeek, !self.isDockActive else { return }
            self.updatePanelPresentation(show: false)
        }
    }

    private func handleContentSizeChange() {
        guard isVisible, !state.isDraggingDock, state.snapshot.hasContent else { return }
        repositionDockPanel(animated: false)
    }

    func beginOpenPicker(column: MiriDockColumn, anchorRect: CGRect) {
        state.openPickerColumn = column
        openPickerWorkspaceId = state.snapshot.nativeWorkspaceId
        openPickerAnchorRect = anchorRect
    }

    func clearOpenPickerState() {
        pickerDismissTask?.cancel()
        pickerDismissTask = nil
        state.isPointerInsidePicker = false
        pickerRowHitFrames.removeAll()
        pickerScrollClipFrame = nil
        pressedPickerWindowId = nil
        state.openPickerColumn = nil
        openPickerWorkspaceId = nil
        openPickerAnchorRect = nil
    }
}
