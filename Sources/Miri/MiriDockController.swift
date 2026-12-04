import AppKit
import CoreGraphics
import MiriCore
import Observation
import QuartzCore
import SwiftUI

private enum DockMotion {
    static let tooltipEnterDuration: Double = 0.12
    static let pickerExitDuration: Double = 0.11
    static let pressDuration: Double = 0.15
    static let reducedFadeDuration: Double = 0.15
    static let quickDuration: Double = 0.16
    static let dockExitDuration: Double = 0.17
    static let visibilityDuration: Double = 0.18
    static let settleDuration: Double = 0.24
    static let lensDuration: Double = 0.28

    static var caEaseOut: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.23, 1.0, 0.32, 1.0)
    }

    static func easeOut(_ duration: Double = quickDuration) -> Animation {
        .timingCurve(0.23, 1, 0.32, 1, duration: duration)
    }

    static func spring(_ duration: Double = settleDuration) -> Animation {
        .spring(duration: duration, bounce: 0)
    }
}

/// Manages the native Miri dock panel, live engine state subscription, contextual peek, stack picker, and edge drag.
@Observable final class MiriDockController {
    private static let tooltipWarmupDelay: Duration = .milliseconds(350)
    private static let tooltipCooldownDelay: Duration = .milliseconds(250)
    /// Above third-party bottom-edge HUDs (e.g. Wispr Flow at layer 1000) so middle dock slots never lose clicks.
    private static let dockWindowLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 1)
    private static let dockAuxiliaryWindowLevel = NSWindow.Level(
        rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 2)

    private let model: AppModel
    private(set) var snapshot = MiriDockSnapshot.empty
    private(set) var isVisible = false
    private(set) var isDraggingDock = false
    private(set) var isPointerInsideDock = false
    private(set) var isPointerInsidePicker = false
    private(set) var highlightedPocket: MiriDockPlacement?
    private(set) var hoveredTooltip: String?
    private(set) var openPickerGroup: MiriDockAppGroup?
    private(set) var pressedGroupId: String?

    @ObservationIgnored private var openPickerWorkspaceId: UInt64?
    @ObservationIgnored private var dockPanel: DockPanel?
    @ObservationIgnored private var pickerPanel: DockPanel?
    @ObservationIgnored private var tooltipPanel: DockPanel?
    @ObservationIgnored private var overlayPanel: DockPanel?
    @ObservationIgnored private var subscribeTask: Task<Void, Never>?
    @ObservationIgnored private var subscribeProcess: Process?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var needsAnotherRefresh = false
    @ObservationIgnored private var autoHideTask: Task<Void, Never>?
    @ObservationIgnored private var presentationGeneration: UInt64 = 0
    @ObservationIgnored private var activePresentationGeneration: UInt64?
    @ObservationIgnored private var pickerPresentationGeneration: UInt64 = 0
    @ObservationIgnored private var overlayPresentationGeneration: UInt64 = 0
    @ObservationIgnored private var tooltipWarmupTask: Task<Void, Never>?
    @ObservationIgnored private var pickerHoverTask: Task<Void, Never>?
    @ObservationIgnored private var pickerDismissTask: Task<Void, Never>?
    @ObservationIgnored private var tooltipWarm = false
    @ObservationIgnored private var globalMonitors: [Any] = []
    @ObservationIgnored private var iconCache: [String: NSImage] = [:]
    @ObservationIgnored private var dragStartScreenPoint: CGPoint?
    @ObservationIgnored private var dragLastScreenPoint: CGPoint?
    @ObservationIgnored private var dragActiveScreenFrame: CGRect?
    @ObservationIgnored private var snapGeneration: UInt64 = 0
    @ObservationIgnored private var activeSnapGeneration: UInt64?
    @ObservationIgnored private var pendingRepositionAfterSnap = false
    @ObservationIgnored private var hasLoadedSnapshot = false
    @ObservationIgnored private var initialRetryTask: Task<Void, Never>?
    @ObservationIgnored private var lastVisibilityMode: MiriDockVisibility?
    @ObservationIgnored private var scrollAccumX: CGFloat = 0
    @ObservationIgnored private var scrollAccumY: CGFloat = 0
    @ObservationIgnored private var lastScrollStepTime: ContinuousClock.Instant?
    /// Exact window-space hit rects (SwiftUI `.global`, top-left origin) for reliable non-key panel clicking.
    @ObservationIgnored private var dockSlotHitFrames: [String: CGRect] = [:]
    @ObservationIgnored private var dockScrollClipFrame: CGRect?
    @ObservationIgnored private var pickerRowHitFrames: [Int32: CGRect] = [:]
    @ObservationIgnored private var pickerScrollClipFrame: CGRect?
    @ObservationIgnored private var pressedPickerWindowId: Int32?
    /// Cached `(displayId, screen)` matched by display ID so 120-1000 Hz global mouse-move events never bridge `NSScreen.screens`.
    @ObservationIgnored private var cachedHoverScreen: (displayId: UInt32, screen: NSScreen)?
    @ObservationIgnored private var screenParamsObserver: NSObjectProtocol?

    var placement: MiriDockPlacement { model.settings.miriDockPlacement }
    /// Live orientation preview during magnetic edge-drags: pre-morphs horizontal <-> vertical inside an edge zone.
    var effectivePlacement: MiriDockPlacement {
        (isDraggingDock && shouldAnimate) ? (highlightedPocket ?? placement) : placement
    }

    /// Maximum content span for the dock's slot strip (~82% of the active display) before switching to a scroll view.
    var maxStripSpan: CGFloat {
        guard let screen = activeScreen() else { return 1100 }
        let span = effectivePlacement.isVertical ? screen.visibleFrame.height : screen.visibleFrame.width
        return max(240, floor(span * 0.82))
    }
    var visibilityMode: MiriDockVisibility { model.settings.miriDockVisibility }
    var peekAutoHideDelay: Duration { .milliseconds(model.settings.miriDockHideDelayMs) }
    var dimInactive: Bool { model.settings.miriDockDimInactive }
    var isDockActive: Bool { isPointerInsideDock || isPointerInsidePicker || openPickerGroup != nil || isDraggingDock }
    var shouldAnimate: Bool { model.settings.animations && !model.reduceMotion }

    init(model: AppModel) {
        self.model = model
    }

    func sync() {
        guard model.settings.miriDock, model.engineState.isRunning else {
            teardown()
            return
        }
        startSubscriptionIfNeeded()
        installGlobalMonitorsIfNeeded()
        let enteredContextualPeek = lastVisibilityMode == .always && visibilityMode == .contextualPeek
        lastVisibilityMode = visibilityMode
        if visibilityMode == .always {
            autoHideTask?.cancel()
            autoHideTask = nil
            updatePanelPresentation(show: !snapshot.columns.isEmpty)
        } else if enteredContextualPeek {
            let active = isPointerInsideDock || isPointerInsidePicker || openPickerGroup != nil || isDraggingDock
            updatePanelPresentation(show: isVisible && active && !snapshot.columns.isEmpty)
        } else {
            updatePanelPresentation(show: isVisible && !snapshot.columns.isEmpty)
        }
        scheduleRefresh()
    }

    func teardown() {
        stopSubscription()
        removeGlobalMonitors()
        refreshTask?.cancel()
        refreshTask = nil
        initialRetryTask?.cancel()
        initialRetryTask = nil
        hasLoadedSnapshot = false
        lastVisibilityMode = nil
        needsAnotherRefresh = false
        autoHideTask?.cancel()
        autoHideTask = nil
        presentationGeneration &+= 1
        activePresentationGeneration = nil
        tooltipWarmupTask?.cancel()
        tooltipWarmupTask = nil
        pickerHoverTask?.cancel()
        pickerHoverTask = nil
        pickerDismissTask?.cancel()
        pickerDismissTask = nil
        isPointerInsidePicker = false
        tooltipWarm = false
        pressedGroupId = nil
        pressedPickerWindowId = nil
        hideTooltip()
        closePicker(animated: false)
        dismissMagneticOverlay(animated: false)
        snapGeneration &+= 1
        activeSnapGeneration = nil
        pendingRepositionAfterSnap = false
        isVisible = false
        dockPanel?.orderOut(nil)
    }

    func icon(for bundleId: String) -> NSImage {
        if let cached = iconCache[bundleId] { return cached }
        let image: NSImage
        if !bundleId.isEmpty,
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId)
        {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else if !bundleId.isEmpty,
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first,
            let appIcon = running.icon
        {
            image = appIcon
        } else {
            image = NSWorkspace.shared.icon(for: .applicationBundle)
        }
        image.size = NSSize(width: 28, height: 28)
        iconCache[bundleId] = image
        return image
    }

    // MARK: - Slot interactions

    func activate(group: MiriDockAppGroup, anchorRect: CGRect) {
        if group.count <= 1 {
            closePicker()
            if let window = group.windows.first {
                focusWindow(id: window.id)
            }
        } else if !group.isFocused {
            // 1st click on an unfocused stacked column immediately focuses it (1 click instead of 2).
            closePicker()
            if let window = group.windows.first(where: \.isFocused) ?? group.windows.first {
                focusWindow(id: window.id)
            }
        } else if openPickerGroup?.id == group.id {
            closePicker()
        } else {
            // 2nd click while already focused opens the stack picker to choose another window in the stack.
            showPicker(for: group, anchorRect: anchorRect)
        }
    }

    func handleScrollWheel(deltaX: CGFloat, deltaY: CGFloat, hasPreciseDeltas: Bool) {
        guard !snapshot.columns.isEmpty else { return }
        let now = ContinuousClock.now
        if let last = lastScrollStepTime, now - last < .milliseconds(120) {
            return
        }
        if hasPreciseDeltas {
            scrollAccumX += deltaX
            scrollAccumY += deltaY
            let threshold: CGFloat = 22
            if abs(scrollAccumX) >= threshold || abs(scrollAccumY) >= threshold {
                let horizontal = abs(scrollAccumX) >= abs(scrollAccumY)
                let delta = horizontal ? scrollAccumX : scrollAccumY
                scrollAccumX = 0
                scrollAccumY = 0
                lastScrollStepTime = now
                // Natural trackpad scroll: swiping left (delta < 0) advances forward (+1).
                let step = delta < 0 ? 1 : -1
                if horizontal {
                    stepFocusColumn(by: step)
                } else if !stepFocusStack(by: step) {
                    stepFocusColumn(by: step)
                }
            }
        } else {
            let horizontal = abs(deltaX) > abs(deltaY)
            let delta = horizontal ? deltaX : deltaY
            guard abs(delta) >= 0.1 else { return }
            lastScrollStepTime = now
            let step = delta < 0 ? 1 : -1
            if horizontal {
                stepFocusColumn(by: step)
            } else if !stepFocusStack(by: step) {
                stepFocusColumn(by: step)
            }
        }
    }

    private func stepFocusColumn(by step: Int) {
        guard let targetId = snapshot.adjacentColumnWindowId(step: step) else { return }
        snapshot = snapshot.updatingFocus(windowId: targetId)
        focusWindow(id: targetId)
    }

    @discardableResult
    private func stepFocusStack(by step: Int) -> Bool {
        guard let targetId = snapshot.adjacentStackWindowId(step: step) else { return false }
        snapshot = snapshot.updatingFocus(windowId: targetId)
        focusWindow(id: targetId)
        return true
    }

    func togglePicker(for group: MiriDockAppGroup, anchorRect: CGRect) {
        if openPickerGroup?.id == group.id {
            closePicker()
        } else {
            showPicker(for: group, anchorRect: anchorRect)
        }
    }

    func setSlotHitFrame(_ rect: CGRect, for groupId: String) {
        guard rect.width > 0, rect.height > 0 else { return }
        dockSlotHitFrames[groupId] = rect
    }

    func setDockScrollClipFrame(_ rect: CGRect?) {
        dockScrollClipFrame = rect
    }

    func clearStaleSlotHitFrames(validIds: Set<String>) {
        dockSlotHitFrames = dockSlotHitFrames.filter { validIds.contains($0.key) }
    }

    func setPickerRowHitFrame(_ rect: CGRect, for windowId: Int32) {
        guard rect.width > 0, rect.height > 0 else { return }
        pickerRowHitFrames[windowId] = rect
    }

    func setPickerScrollClipFrame(_ rect: CGRect?) {
        pickerScrollClipFrame = rect
    }

    private func hitDockGroup(windowPoint: CGPoint, contentHeight: CGFloat) -> MiriDockAppGroup? {
        let pt = CGPoint(x: windowPoint.x, y: contentHeight - windowPoint.y)
        if let clip = dockScrollClipFrame, !clip.contains(pt) {
            return nil
        }
        let liveGroups = Dictionary(
            uniqueKeysWithValues: snapshot.columns.flatMap(\.appGroups).map { ($0.id, $0) })
        let hits: [MiriDockAppGroup] = dockSlotHitFrames.compactMap { groupId, rect in
            guard rect.contains(pt), let group = liveGroups[groupId] else { return nil }
            return group
        }
        return hits.first(where: \.isFocused) ?? hits.first
    }

    func handleDockMouseDown(windowPoint: CGPoint, contentHeight: CGFloat) {
        pressedGroupId = hitDockGroup(windowPoint: windowPoint, contentHeight: contentHeight)?.id
    }

    func clearDockPress() {
        pressedGroupId = nil
    }

    /// Handles a non-drag click directly from AppKit so clicks work reliably even when the non-activating panel is not key.
    @discardableResult
    func handleDockClick(windowPoint: CGPoint, contentHeight: CGFloat) -> Bool {
        guard let target = hitDockGroup(windowPoint: windowPoint, contentHeight: contentHeight) else { return false }
        let mousePt = NSEvent.mouseLocation
        let anchor = CGRect(x: mousePt.x - 16, y: mousePt.y - 16, width: 32, height: 32)
        activate(group: target, anchorRect: anchor)
        return true
    }

    private func hitPickerWindowId(windowPoint: CGPoint, contentHeight: CGFloat) -> Int32? {
        let pt = CGPoint(x: windowPoint.x, y: contentHeight - windowPoint.y)
        if let clip = pickerScrollClipFrame, !clip.contains(pt) {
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
        // Require the mouse-up row to match the mouse-down row and still exist in the live picker group so a closing
        // window or a drag from the picker header never focuses a substitute row.
        guard let pressedId = pressedPickerWindowId, pressedId == hitId else {
            return false
        }
        guard openPickerGroup?.windows.contains(where: { $0.id == hitId }) == true else { return false }
        focusWindow(id: hitId)
        return true
    }

    func focusWindow(id: Int32) {
        closePicker()
        snapshot = snapshot.updatingFocus(windowId: id)
        guard model.engineState.isRunning else { return }
        let paths = model.paths
        Task {
            _ = await paths.request(["send-cmd", "window", "focus", "id", String(id)])
        }
    }

    func setHoveredSlot(_ label: String?, group: MiriDockAppGroup? = nil, anchorRect: CGRect? = nil) {
        tooltipWarmupTask?.cancel()
        tooltipWarmupTask = nil
        pickerHoverTask?.cancel()
        pickerHoverTask = nil
        guard let label, !isDraggingDock else {
            hideTooltip()
            tooltipWarmupTask = Task { [weak self] in
                try? await Task.sleep(for: Self.tooltipCooldownDelay)
                guard !Task.isCancelled else { return }
                self?.tooltipWarm = false
            }
            return
        }
        let anchor = anchorRect ?? dockAnchoredRectForPointer()
        // Same-app stacks open the Stack Picker on deliberate hover (350 ms) in addition to 2nd click.
        if let group, group.count > 1 {
            hideTooltip()
            if openPickerGroup?.id != group.id {
                pickerHoverTask = Task { [weak self] in
                    try? await Task.sleep(for: Self.tooltipWarmupDelay)
                    guard !Task.isCancelled, let self, !self.isDraggingDock, self.isPointerInsideDock else { return }
                    self.showPicker(for: group, anchorRect: anchor)
                }
            }
            return
        }
        guard openPickerGroup == nil else {
            hideTooltip()
            return
        }
        if tooltipWarm {
            showTooltip(label, anchorRect: anchor, animateEntrance: false)
        } else {
            tooltipWarmupTask = Task { [weak self] in
                try? await Task.sleep(for: Self.tooltipWarmupDelay)
                guard !Task.isCancelled, let self, !self.isDraggingDock, self.openPickerGroup == nil else { return }
                self.tooltipWarm = true
                self.showTooltip(label, anchorRect: anchor, animateEntrance: true)
            }
        }
    }

    private func dockAnchoredRectForPointer() -> CGRect {
        let pt = NSEvent.mouseLocation
        guard let dockFrame = dockPanel?.frame else {
            return CGRect(x: pt.x - 16, y: pt.y - 16, width: 32, height: 32)
        }
        // Anchor directly on the dock chrome edge aligned to the pointer so tooltips/pickers never cover icons.
        return switch placement {
        case .bottom, .topLeft:
            CGRect(x: pt.x - 16, y: dockFrame.minY + 4, width: 32, height: max(32, dockFrame.height - 20))
        case .left, .right:
            CGRect(x: dockFrame.minX + 4, y: pt.y - 16, width: max(32, dockFrame.width - 20), height: 32)
        }
    }

    func setPointerInsideDock(_ inside: Bool) {
        isPointerInsideDock = inside
        updatePointerHoverLifecycle()
    }

    func setPointerInsidePicker(_ inside: Bool) {
        isPointerInsidePicker = inside
        updatePointerHoverLifecycle()
    }

    private func updatePointerHoverLifecycle() {
        if isPointerInsideDock || isPointerInsidePicker {
            autoHideTask?.cancel()
            autoHideTask = nil
            pickerDismissTask?.cancel()
            pickerDismissTask = nil
            return
        }
        if openPickerGroup != nil && !isDraggingDock {
            pickerDismissTask?.cancel()
            pickerDismissTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled, let self,
                    !self.isPointerInsideDock, !self.isPointerInsidePicker, !self.isDraggingDock
                else { return }
                self.closePicker()
            }
        } else if visibilityMode == .contextualPeek && openPickerGroup == nil && !isDraggingDock {
            scheduleAutoHide()
        }
    }

    // MARK: - Magnetic edge-drag repositioning

    func handleChromeDragBegan(screenPoint: CGPoint) {
        // Only start reposition drag tracking when the press begins on the outer chrome or drag handle, never on an app slot.
        guard pressedGroupId == nil else {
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
        guard pressedGroupId == nil, let start = dragStartScreenPoint, let panel = dockPanel else { return }
        if !isDraggingDock {
            guard MiriDockGeometry.exceedsDragThreshold(from: start, to: screenPoint) else { return }
            isDraggingDock = true
            pressedGroupId = nil
            hideTooltip()
            closePicker(animated: false)
            autoHideTask?.cancel()
            showMagneticOverlay()
        }
        dragLastScreenPoint = screenPoint
        let wasVertical = effectivePlacement.isVertical
        if let screenFrame = dragActiveScreenFrame {
            highlightedPocket = MiriDockGeometry.magneticPocket(for: screenPoint, in: screenFrame)
        }
        let orientationFlipped = effectivePlacement.isVertical != wasVertical
        let center = dragCenter(for: screenPoint)
        let panelSize = panel.frame.size
        panel.setFrameOrigin(CGPoint(x: center.x - panelSize.width / 2, y: center.y - panelSize.height / 2))
        if orientationFlipped {
            // Resize panel around the pointer once SwiftUI commits the pre-morphed horizontal <-> vertical layout.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isDraggingDock, let panel = self.dockPanel,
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
        guard shouldAnimate, let pocket = highlightedPocket, let screenFrame = dragActiveScreenFrame else {
            return screenPoint
        }
        return MiriDockGeometry.magneticPullCenter(for: screenPoint, pocket: pocket, in: screenFrame)
    }

    func handleChromeDragEnded(screenPoint: CGPoint) {
        let wasDragging = isDraggingDock
        let screenFrame = dragActiveScreenFrame
        let morphedVertical = effectivePlacement.isVertical
        dragStartScreenPoint = nil
        dragLastScreenPoint = nil
        dragActiveScreenFrame = nil
        highlightedPocket = nil
        dismissMagneticOverlay()
        if wasDragging {
            let target = screenFrame.flatMap { MiriDockGeometry.magneticPocket(for: screenPoint, in: $0) }
            let finalPlacement = target ?? placement
            // Keep isDraggingDock true while writing the placement so the synchronous Settings didSet sync
            // does not jump the panel before the snap animation starts.
            if let target, target != placement {
                model.update { $0.miriDockPlacement = target }
            }
            let orientationNeedsCommit = finalPlacement.isVertical != morphedVertical
            isDraggingDock = false
            if orientationNeedsCommit {
                // Wait one runloop turn for SwiftUI to commit the layout flip before animating the snap.
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isVisible, !self.isDraggingDock else { return }
                    self.repositionDockPanel(animated: self.shouldAnimate)
                }
            } else {
                repositionDockPanel(animated: shouldAnimate)
            }
        } else {
            isDraggingDock = false
        }
        if visibilityMode == .contextualPeek && !isPointerInsideDock {
            scheduleAutoHide()
        }
    }

    // MARK: - Engine subscription & snapshot loading

    private func startSubscriptionIfNeeded() {
        guard subscribeTask == nil else { return }
        let paths = model.paths
        subscribeTask = Task.detached { [weak self] in
            while !Task.isCancelled {
                let process = Process()
                process.executableURL = paths.executable
                process.arguments = ["subscribe", "--json"]
                process.environment = paths.environment(from: ProcessInfo.processInfo.environment)
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                process.standardInput = FileHandle.nullDevice
                do {
                    try process.run()
                } catch {
                    try? await Task.sleep(for: .milliseconds(500))
                    continue
                }
                await MainActor.run { self?.subscribeProcess = process }
                do {
                    for try await line in pipe.fileHandleForReading.bytes.lines {
                        if Task.isCancelled { break }
                        let event = MiriDockEngineEvent.parse(line: Data(line.utf8))
                        await MainActor.run { self?.handleEngineEvent(event) }
                    }
                } catch {}
                if process.isRunning { process.terminate() }
                process.waitUntilExit()
                await MainActor.run {
                    if self?.subscribeProcess === process { self?.subscribeProcess = nil }
                }
                if !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(400))
                }
            }
        }
    }

    private func stopSubscription() {
        subscribeTask?.cancel()
        subscribeTask = nil
        if let process = subscribeProcess, process.isRunning {
            process.terminate()
        }
        subscribeProcess = nil
    }

    private func handleEngineEvent(_ event: MiriDockEngineEvent?) {
        guard let event else { return }
        switch event {
        case .windowFocused(let windowId):
            // Update the focused highlight immediately in 0 ms; a single keyboard focus tap never flashes a hidden dock open.
            snapshot = snapshot.updatingFocus(windowId: windowId)
            scheduleRefresh()
        case .onScreenChanged(let visibleWindowIds, let focusedWindowId):
            let previous = snapshot
            let updated = snapshot.applyingOnScreen(
                visibleWindowIds: visibleWindowIds, focusedWindowId: focusedWindowId)
            if updated != previous {
                snapshot = updated
                if visibilityMode == .contextualPeek && updated.shouldRevealPeek(from: previous) {
                    revealPeek()
                }
            }
            scheduleRefresh()
        case .layoutChanged:
            scheduleRefresh()
        }
    }

    /// Coalesces rapid refreshes without cancelling an in-flight query, so rapid window switches stay instantaneous.
    private func scheduleRefresh() {
        if refreshTask != nil {
            needsAnotherRefresh = true
            return
        }
        needsAnotherRefresh = false
        let paths = model.paths
        let bundleId = Bundle.main.bundleIdentifier
        refreshTask = Task { [weak self] in
            defer {
                if let self {
                    self.refreshTask = nil
                    if self.needsAnotherRefresh && self.model.settings.miriDock && self.model.engineState.isRunning {
                        self.scheduleRefresh()
                    }
                }
            }
            guard let data = await paths.request(["query", "state", "--json"]), !Task.isCancelled else {
                // Retry initial snapshot queries if the engine socket is still starting up.
                if let self, !self.hasLoadedSnapshot, self.model.settings.miriDock, self.model.engineState.isRunning {
                    self.scheduleInitialRetry()
                }
                return
            }
            guard let self else { return }
            guard
                let finalSnapshot = try? MiriDockSnapshot.project(
                    json: data, excludingBundle: bundleId,
                    displayBoundsFor: { self.cgDisplayBounds(for: $0) })
            else { return }
            self.hasLoadedSnapshot = true
            self.initialRetryTask?.cancel()
            self.initialRetryTask = nil
            let previousSnapshot = self.snapshot
            self.snapshot = finalSnapshot
            if self.visibilityMode == .contextualPeek && finalSnapshot.shouldRevealPeek(from: previousSnapshot) {
                self.revealPeek()
            }
            if let openGroup = self.openPickerGroup {
                let sameWorkspace = self.openPickerWorkspaceId == finalSnapshot.nativeWorkspaceId
                let updatedGroup =
                    sameWorkspace
                    ? finalSnapshot.columns.flatMap(\.appGroups).first(where: { $0.id == openGroup.id }) : nil
                if let updatedGroup, updatedGroup.count > 1 {
                    self.openPickerGroup = updatedGroup
                } else {
                    self.closePicker()
                }
            }
            let shouldShow =
                self.visibilityMode == .always
                ? !finalSnapshot.columns.isEmpty : (self.isVisible && !finalSnapshot.columns.isEmpty)
            self.updatePanelPresentation(show: shouldShow)
        }
    }

    private func scheduleInitialRetry() {
        guard initialRetryTask == nil else { return }
        initialRetryTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            self.initialRetryTask = nil
            guard !self.hasLoadedSnapshot, self.model.settings.miriDock, self.model.engineState.isRunning else {
                return
            }
            self.scheduleRefresh()
        }
    }

    // MARK: - Global monitors for contextual peek

    private func installGlobalMonitorsIfNeeded() {
        guard globalMonitors.isEmpty else { return }
        if screenParamsObserver == nil {
            screenParamsObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.cachedHoverScreen = nil }
            }
        }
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
            handler: { [weak self] event in
                MainActor.assumeIsolated { self?.handleActivityEvent(event) }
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
        if let observer = screenParamsObserver {
            NotificationCenter.default.removeObserver(observer)
            screenParamsObserver = nil
        }
        cachedHoverScreen = nil
    }

    private func handlePointerMoved(_ location: CGPoint) {
        guard visibilityMode == .contextualPeek, !snapshot.columns.isEmpty else { return }
        let screen: NSScreen?
        if let displayId = snapshot.displayId {
            if let current = cachedHoverScreen, current.displayId == displayId {
                screen = current.screen
            } else if let matched = NSScreen.screens.first(where: { screenDisplayId($0) == displayId }) {
                cachedHoverScreen = (displayId, matched)
                screen = matched
            } else {
                cachedHoverScreen = nil
                screen = NSScreen.main ?? NSScreen.screens.first
            }
        } else {
            cachedHoverScreen = nil
            screen = NSScreen.main ?? NSScreen.screens.first
        }
        if let screen,
            MiriDockGeometry.isPointerInHoverBand(
                location, in: screen.visibleFrame, screenFrame: screen.frame, placement: placement)
        {
            revealPeek()
        }
    }

    private func handleActivityEvent(_ event: NSEvent) {
        guard visibilityMode == .contextualPeek, !snapshot.columns.isEmpty else { return }
        if event.type == .leftMouseDragged {
            revealPeek()
        }
    }

    private func revealPeek() {
        guard !snapshot.columns.isEmpty else { return }
        updatePanelPresentation(show: true)
        if !isPointerInsideDock && openPickerGroup == nil && !isDraggingDock {
            scheduleAutoHide()
        }
    }

    private func scheduleAutoHide() {
        autoHideTask?.cancel()
        let delay = peekAutoHideDelay
        autoHideTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            guard self.visibilityMode == .contextualPeek, !self.isPointerInsideDock,
                self.openPickerGroup == nil, !self.isDraggingDock
            else { return }
            self.updatePanelPresentation(show: false)
        }
    }

    func handleContentSizeChange() {
        guard isVisible, !isDraggingDock, !snapshot.columns.isEmpty else { return }
        repositionDockPanel(animated: false)
    }

    // MARK: - Panels

    private func ensureDockPanel() -> DockPanel {
        if let dockPanel { return dockPanel }
        let panel = DockPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 56),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = Self.dockWindowLevel
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.onDragBegan = { [weak self] pt in self?.handleChromeDragBegan(screenPoint: pt) }
        panel.onDragChanged = { [weak self] pt in self?.handleChromeDragChanged(screenPoint: pt) }
        panel.onDragEnded = { [weak self] pt in self?.handleChromeDragEnded(screenPoint: pt) }
        panel.onMouseDown = { [weak self, weak panel] windowPt in
            guard let self, let height = panel?.contentView?.bounds.height else { return }
            self.handleDockMouseDown(windowPoint: windowPt, contentHeight: height)
        }
        panel.onMouseUp = { [weak self] in
            self?.clearDockPress()
        }
        panel.onClick = { [weak self, weak panel] windowPt in
            guard let self, let height = panel?.contentView?.bounds.height else { return false }
            return self.handleDockClick(windowPoint: windowPt, contentHeight: height)
        }
        panel.onScrollWheel = { [weak self] dx, dy, precise in
            self?.handleScrollWheel(deltaX: dx, deltaY: dy, hasPreciseDeltas: precise)
        }
        let hosting = FirstMouseHostingView(rootView: MiriDockView(controller: self))
        // `.intrinsicContentSize` keeps `fittingSize` live without adding min/max window constraints that fight drags.
        hosting.sizingOptions = [.intrinsicContentSize]
        hosting.safeAreaRegions = []
        panel.contentView = hosting
        dockPanel = panel
        return panel
    }

    private func targetDockFrame(for panel: DockPanel, on screen: NSScreen) -> CGRect? {
        panel.contentView?.layoutSubtreeIfNeeded()
        guard let fitting = panel.contentView?.fittingSize, fitting.width > 0, fitting.height > 0 else { return nil }
        let size = CGSize(
            width: min(max(56, ceil(fitting.width)), screen.visibleFrame.width),
            height: min(max(56, ceil(fitting.height)), screen.visibleFrame.height))
        return MiriDockGeometry.dockFrame(size: size, in: screen.visibleFrame, placement: placement)
    }

    private func hiddenDockOrigin(from target: CGRect) -> CGPoint {
        let slideDistance: CGFloat = 44
        let offset = MiriDockGeometry.hiddenOffset(for: placement, distance: slideDistance)
        return CGPoint(x: target.origin.x + offset.width, y: target.origin.y + offset.height)
    }

    private func updatePanelPresentation(show: Bool) {
        let panel = ensureDockPanel()
        let wasVisible = isVisible
        isVisible = show
        if show {
            guard let screen = activeScreen(), let target = targetDockFrame(for: panel, on: screen) else { return }
            if !wasVisible {
                presentationGeneration &+= 1
                let token = presentationGeneration
                activePresentationGeneration = token
                let wasOrderedOut = !panel.isVisible || panel.alphaValue <= 0.02
                if wasOrderedOut {
                    let startOrigin = shouldAnimate ? hiddenDockOrigin(from: target) : target.origin
                    panel.setFrame(CGRect(origin: startOrigin, size: target.size), display: false)
                    panel.alphaValue = 0
                    panel.orderFrontRegardless()
                } else {
                    panel.orderFrontRegardless()
                }
                NSAnimationContext.runAnimationGroup(
                    { context in
                        context.duration = shouldAnimate ? DockMotion.settleDuration : DockMotion.reducedFadeDuration
                        context.timingFunction =
                            shouldAnimate ? DockMotion.caEaseOut : CAMediaTimingFunction(name: .easeOut)
                        panel.animator().setFrame(target, display: true)
                        panel.animator().alphaValue = 1.0
                    },
                    completionHandler: { [weak self] in
                        MainActor.assumeIsolated {
                            guard let self, self.activePresentationGeneration == token else { return }
                            self.activePresentationGeneration = nil
                            if self.pendingRepositionAfterSnap {
                                self.pendingRepositionAfterSnap = false
                                self.repositionDockPanel(animated: false)
                            }
                        }
                    })
            } else {
                repositionDockPanel(animated: false)
            }
        } else if wasVisible {
            hideTooltip()
            closePicker()
            presentationGeneration &+= 1
            let token = presentationGeneration
            activePresentationGeneration = token
            let currentFrame = panel.frame
            let exitOrigin = shouldAnimate ? hiddenDockOrigin(from: currentFrame) : currentFrame.origin
            NSAnimationContext.runAnimationGroup(
                { context in
                    context.duration = shouldAnimate ? DockMotion.dockExitDuration : DockMotion.reducedFadeDuration
                    context.timingFunction =
                        shouldAnimate ? DockMotion.caEaseOut : CAMediaTimingFunction(name: .easeOut)
                    if shouldAnimate {
                        panel.animator().setFrame(CGRect(origin: exitOrigin, size: currentFrame.size), display: true)
                    }
                    panel.animator().alphaValue = 0.0
                },
                completionHandler: { [weak self, weak panel] in
                    MainActor.assumeIsolated {
                        guard let self, self.presentationGeneration == token else { return }
                        if self.activePresentationGeneration == token {
                            self.activePresentationGeneration = nil
                        }
                        if !self.isVisible {
                            panel?.orderOut(nil)
                        }
                    }
                })
        }
    }

    private func repositionDockPanel(animated: Bool) {
        guard let panel = dockPanel, let screen = activeScreen(), !isDraggingDock else { return }
        if !animated && (activeSnapGeneration != nil || activePresentationGeneration != nil) {
            pendingRepositionAfterSnap = true
            return
        }
        guard let target = targetDockFrame(for: panel, on: screen) else { return }
        if !animated && panel.frame == target {
            return
        }
        if animated {
            snapGeneration &+= 1
            let token = snapGeneration
            activeSnapGeneration = token
            pendingRepositionAfterSnap = false
            NSAnimationContext.runAnimationGroup(
                { context in
                    context.duration = DockMotion.settleDuration
                    context.timingFunction = DockMotion.caEaseOut
                    panel.animator().setFrame(target, display: true)
                },
                completionHandler: { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.activeSnapGeneration == token else { return }
                        self.activeSnapGeneration = nil
                        if self.pendingRepositionAfterSnap {
                            self.pendingRepositionAfterSnap = false
                            self.repositionDockPanel(animated: false)
                        }
                    }
                })
        } else {
            panel.setFrame(target, display: true)
        }
    }

    private func showTooltip(_ text: String, anchorRect: CGRect, animateEntrance: Bool = false) {
        hoveredTooltip = text
        let panel: DockPanel
        if let existing = tooltipPanel {
            panel = existing
        } else {
            let created = DockPanel(
                contentRect: NSRect(x: 0, y: 0, width: 180, height: 28),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false)
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = false
            created.ignoresMouseEvents = true
            created.level = Self.dockAuxiliaryWindowLevel
            created.becomesKeyOnlyIfNeeded = true
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            created.hidesOnDeactivate = false
            created.isReleasedWhenClosed = false
            tooltipPanel = created
            panel = created
        }
        let hosting = NSHostingView(
            rootView: MiriDockTooltipView(
                text: text, placement: placement, shouldAnimate: shouldAnimate, animateEntrance: animateEntrance))
        hosting.sizingOptions = [.intrinsicContentSize]
        hosting.safeAreaRegions = []
        panel.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let size = CGSize(width: min(ceil(fitting.width), 332), height: ceil(fitting.height))
        guard size.width > 0, size.height > 0 else { return }
        let screenFrame = activeScreen()?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = pickerOrigin(size: size, anchor: anchorRect, in: screenFrame)
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
    }

    private func hideTooltip() {
        hoveredTooltip = nil
        tooltipPanel?.orderOut(nil)
    }

    private func showPicker(for group: MiriDockAppGroup, anchorRect: CGRect) {
        hideTooltip()
        pickerPresentationGeneration &+= 1
        pickerRowHitFrames.removeAll()
        pickerScrollClipFrame = nil
        openPickerGroup = group
        openPickerWorkspaceId = snapshot.nativeWorkspaceId
        let panel: DockPanel
        if let existing = pickerPanel {
            panel = existing
        } else {
            let created = DockPanel(
                contentRect: NSRect(x: 0, y: 0, width: 260, height: 140),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false)
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = false
            created.level = Self.dockAuxiliaryWindowLevel
            created.becomesKeyOnlyIfNeeded = true
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            created.hidesOnDeactivate = false
            created.isReleasedWhenClosed = false
            created.onMouseDown = { [weak self, weak created] windowPt in
                guard let self, let height = created?.contentView?.bounds.height else { return }
                self.handlePickerMouseDown(windowPoint: windowPt, contentHeight: height)
            }
            created.onMouseUp = { [weak self] in
                self?.clearPickerPress()
            }
            created.onClick = { [weak self, weak created] windowPt in
                guard let self, let height = created?.contentView?.bounds.height else { return false }
                return self.handlePickerClick(windowPoint: windowPt, contentHeight: height)
            }
            pickerPanel = created
            panel = created
        }
        panel.alphaValue = 1.0
        let hosting = FirstMouseHostingView(
            rootView: MiriDockStackPickerView(
                controller: self,
                onSelect: { [weak self] windowId in self?.focusWindow(id: windowId) },
                onHoverChange: { [weak self] inside in self?.setPointerInsidePicker(inside) }))
        hosting.sizingOptions = [.intrinsicContentSize]
        hosting.safeAreaRegions = []
        panel.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        let screenFrame = activeScreen()?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = pickerOrigin(size: size, anchor: anchorRect, in: screenFrame)
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
    }

    private func pickerOrigin(size: CGSize, anchor: CGRect, in screenFrame: CGRect) -> CGPoint {
        let gap: CGFloat = 6
        var origin: CGPoint =
            switch placement {
            case .bottom:
                CGPoint(x: anchor.midX - size.width / 2, y: anchor.maxY + gap)
            case .topLeft:
                CGPoint(x: anchor.midX - size.width / 2, y: anchor.minY - size.height - gap)
            case .left:
                CGPoint(x: anchor.maxX + gap, y: anchor.midY - size.height / 2)
            case .right:
                CGPoint(x: anchor.minX - size.width - gap, y: anchor.midY - size.height / 2)
            }
        origin.x = min(max(origin.x, screenFrame.minX + 8), screenFrame.maxX - size.width - 8)
        origin.y = min(max(origin.y, screenFrame.minY + 8), screenFrame.maxY - size.height - 8)
        return origin
    }

    func closePicker(animated: Bool = true) {
        let wasOpen = openPickerGroup != nil
        pickerDismissTask?.cancel()
        pickerDismissTask = nil
        isPointerInsidePicker = false
        pickerRowHitFrames.removeAll()
        pickerScrollClipFrame = nil
        pressedPickerWindowId = nil
        openPickerGroup = nil
        openPickerWorkspaceId = nil
        pickerPresentationGeneration &+= 1
        let token = pickerPresentationGeneration
        if wasOpen, animated, let panel = pickerPanel, panel.isVisible {
            NSAnimationContext.runAnimationGroup(
                { context in
                    context.duration = shouldAnimate ? DockMotion.pickerExitDuration : DockMotion.reducedFadeDuration
                    context.timingFunction =
                        shouldAnimate ? DockMotion.caEaseOut : CAMediaTimingFunction(name: .easeOut)
                    panel.animator().alphaValue = 0.0
                },
                completionHandler: { [weak self, weak panel] in
                    MainActor.assumeIsolated {
                        guard let self, self.pickerPresentationGeneration == token, self.openPickerGroup == nil else {
                            return
                        }
                        panel?.orderOut(nil)
                        panel?.alphaValue = 1.0
                    }
                })
        } else {
            pickerPanel?.orderOut(nil)
            pickerPanel?.alphaValue = 1.0
        }
        if wasOpen && visibilityMode == .contextualPeek && isVisible && !isPointerInsideDock && !isDraggingDock {
            scheduleAutoHide()
        }
    }

    private func showMagneticOverlay() {
        guard let screen = activeScreen() else { return }
        overlayPresentationGeneration &+= 1
        let frame = screen.visibleFrame
        let panel: DockPanel
        if let existing = overlayPanel {
            panel = existing
        } else {
            let created = DockPanel(
                contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = false
            created.ignoresMouseEvents = true
            created.level = Self.dockWindowLevel
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            created.hidesOnDeactivate = false
            created.isReleasedWhenClosed = false
            overlayPanel = created
            panel = created
        }
        panel.alphaValue = 1.0
        panel.setFrame(frame, display: false)
        let hosting = NSHostingView(rootView: MagneticPocketsOverlay(controller: self, visibleFrame: frame))
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        panel.contentView = hosting
        panel.orderFrontRegardless()
        // Keep the dragged dock panel above the overlay.
        dockPanel?.orderFrontRegardless()
    }

    private func dismissMagneticOverlay(animated: Bool = true) {
        overlayPresentationGeneration &+= 1
        let token = overlayPresentationGeneration
        if animated, let panel = overlayPanel, panel.isVisible {
            NSAnimationContext.runAnimationGroup(
                { context in
                    context.duration = shouldAnimate ? DockMotion.quickDuration : DockMotion.reducedFadeDuration
                    context.timingFunction =
                        shouldAnimate ? DockMotion.caEaseOut : CAMediaTimingFunction(name: .easeOut)
                    panel.animator().alphaValue = 0.0
                },
                completionHandler: { [weak self, weak panel] in
                    MainActor.assumeIsolated {
                        guard let self, self.overlayPresentationGeneration == token else { return }
                        panel?.orderOut(nil)
                        panel?.alphaValue = 1.0
                    }
                })
        } else {
            overlayPanel?.orderOut(nil)
            overlayPanel?.alphaValue = 1.0
        }
    }

    // MARK: - Screen helpers

    private func activeScreen() -> NSScreen? {
        if let displayId = snapshot.displayId,
            let match = NSScreen.screens.first(where: { screenDisplayId($0) == displayId })
        {
            return match
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private func screenDisplayId(_ screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private func cgDisplayBounds(for displayId: UInt32?) -> CGRect? {
        guard let displayId else { return nil }
        let bounds = CGDisplayBounds(displayId)
        return bounds.isEmpty ? nil : bounds
    }

    private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
    }

    private final class DockPanel: NSPanel {
        var onDragBegan: ((CGPoint) -> Void)?
        var onDragChanged: ((CGPoint) -> Void)?
        var onDragEnded: ((CGPoint) -> Void)?
        var onMouseDown: ((CGPoint) -> Void)?
        var onMouseUp: (() -> Void)?
        var onClick: ((CGPoint) -> Bool)?
        var onScrollWheel: ((CGFloat, CGFloat, Bool) -> Void)?
        private var trackingMouseDownPoint: CGPoint?
        private var isForwardingDrag = false

        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }

        override func sendEvent(_ event: NSEvent) {
            if event.type == .scrollWheel, let onScrollWheel {
                onScrollWheel(event.scrollingDeltaX, event.scrollingDeltaY, event.hasPreciseScrollingDeltas)
                return
            }
            if onDragChanged != nil || onClick != nil {
                switch event.type {
                case .leftMouseDown:
                    let screenPt = NSEvent.mouseLocation
                    trackingMouseDownPoint = screenPt
                    isForwardingDrag = false
                    onMouseDown?(event.locationInWindow)
                    onDragBegan?(screenPt)
                    // Avoid forwarding mouseDown to SwiftUI Buttons when onClick owns clicks so press tracking never sticks.
                    if onClick == nil {
                        super.sendEvent(event)
                    }
                    return
                case .leftMouseDragged:
                    let screenPt = NSEvent.mouseLocation
                    if onDragChanged != nil,
                        let start = trackingMouseDownPoint,
                        isForwardingDrag || MiriDockGeometry.exceedsDragThreshold(from: start, to: screenPt)
                    {
                        isForwardingDrag = true
                        onDragChanged?(screenPt)
                        return
                    }
                case .leftMouseUp:
                    let screenPt = NSEvent.mouseLocation
                    let wasDragging = isForwardingDrag
                    trackingMouseDownPoint = nil
                    isForwardingDrag = false
                    defer { onMouseUp?() }
                    if wasDragging {
                        onDragEnded?(screenPt)
                        return
                    } else {
                        onDragEnded?(screenPt)
                        // Dispatch non-drag clicks directly so non-key panels never drop SwiftUI Button clicks.
                        if onClick?(event.locationInWindow) == true {
                            return
                        }
                    }
                default:
                    break
                }
            }
            super.sendEvent(event)
        }
    }
}

// MARK: - SwiftUI Views

private struct MiriDockView: View {
    let controller: MiriDockController
    @State private var slotFrames: [Int: CGRect] = [:]
    @State private var isHoveringHandle = false

    private var activePlacement: MiriDockPlacement { controller.effectivePlacement }
    private var isVertical: Bool { activePlacement.isVertical }

    var body: some View {
        dockChrome
            .padding(.top, activePlacement == .topLeft ? 4 : 16)
            .padding(.bottom, activePlacement == .bottom ? 4 : 16)
            .padding(.leading, activePlacement == .left ? 4 : 16)
            .padding(.trailing, activePlacement == .right ? 4 : 16)
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { _ in
                controller.handleContentSizeChange()
            }
            .onHover { controller.setPointerInsideDock($0) }
            .onChange(of: controller.isDraggingDock) { _, dragging in
                if dragging {
                    NSCursor.closedHand.set()
                } else if isHoveringHandle {
                    NSCursor.openHand.set()
                } else {
                    NSCursor.arrow.set()
                }
            }
    }

    private var dockChrome: some View {
        let layout = isVertical ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        let estimatedSlotSpan = CGFloat(controller.snapshot.columns.count) * 46
        let needsScroll = estimatedSlotSpan > controller.maxStripSpan
        return layout {
            dragHandle
            if needsScroll {
                ScrollViewReader { proxy in
                    ScrollView(isVertical ? .vertical : .horizontal, showsIndicators: false) {
                        slotsContainer
                    }
                    .frame(
                        maxWidth: isVertical ? nil : controller.maxStripSpan,
                        maxHeight: isVertical ? controller.maxStripSpan : nil
                    )
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .global)
                    } action: { rect in
                        controller.setDockScrollClipFrame(rect)
                    }
                    .onChange(of: controller.snapshot.focusedWindowId) { _, _ in
                        if let focusedCol = controller.snapshot.columns.first(where: \.isFocused) {
                            if controller.shouldAnimate {
                                withAnimation(DockMotion.easeOut(DockMotion.visibilityDuration)) {
                                    proxy.scrollTo(focusedCol.id, anchor: .center)
                                }
                            } else {
                                proxy.scrollTo(focusedCol.id, anchor: .center)
                            }
                        }
                    }
                }
            } else {
                slotsContainer
                    .onAppear { controller.setDockScrollClipFrame(nil) }
            }
        }
        .padding(.horizontal, isVertical ? 8 : 10)
        .padding(.vertical, isVertical ? 10 : 8)
        // Outer radius = inner slot radius (10) + chrome padding (8) = 18 for concentric geometry.
        .background(
            DockVisualEffect(material: .hudWindow)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    controller.isDraggingDock
                        ? Color.white.opacity(0.75)
                        : (controller.isPointerInsideDock ? Color.primary.opacity(0.24) : Color.primary.opacity(0.14)),
                    lineWidth: controller.isDraggingDock ? 1.5 : 0.75)
        )
        // Two-layer elevation: crisp contact shadow + soft ambient shadow.
        .shadow(color: Color.black.opacity(0.14), radius: 2, x: 0, y: 1)
        .shadow(
            color: Color.black.opacity(
                controller.isDraggingDock ? 0.34 : (controller.isPointerInsideDock ? 0.26 : 0.20)),
            radius: controller.isDraggingDock ? 18 : (controller.isPointerInsideDock ? 15 : 13),
            x: 0, y: controller.isDraggingDock ? 8 : 5
        )
        .scaleEffect(controller.isDraggingDock && controller.shouldAnimate ? 0.96 : 1.0)
        .opacity(controller.dimInactive && !controller.isDockActive ? 0.68 : 1.0)
        .animation(
            controller.shouldAnimate ? DockMotion.easeOut() : nil,
            value: controller.dimInactive && !controller.isDockActive
        )
        .animation(
            controller.shouldAnimate ? DockMotion.easeOut() : nil,
            value: controller.isPointerInsideDock
        )
        .animation(
            controller.shouldAnimate ? DockMotion.spring() : nil,
            value: controller.isDraggingDock
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Miri Dock"))
    }

    private var dragHandle: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(
                    controller.isDraggingDock
                        ? Color.accentColor.opacity(0.16)
                        : (isHoveringHandle ? Color.primary.opacity(0.08) : Color.clear)
                )
            Capsule(style: .continuous)
                .fill(
                    controller.isDraggingDock
                        ? Color.accentColor
                        : Color.primary.opacity(
                            isHoveringHandle ? 0.52 : (controller.isPointerInsideDock ? 0.38 : 0.24))
                )
                .frame(width: isVertical ? 18 : 3.5, height: isVertical ? 3.5 : 18)
        }
        .frame(width: isVertical ? 30 : 10, height: isVertical ? 10 : 30)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHoveringHandle = hovering
            if controller.isDraggingDock {
                NSCursor.closedHand.set()
            } else if hovering {
                NSCursor.openHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .accessibilityLabel(String(localized: "Drag to reposition Miri Dock"))
    }

    private var liquidViewportLensRect: CGRect? {
        guard let visibleRange = controller.snapshot.visibleColumnRange,
            let first = slotFrames[visibleRange.lowerBound],
            let last = slotFrames[visibleRange.upperBound]
        else { return nil }
        return first.union(last)
    }

    private var focusedSlotRect: CGRect? {
        guard let index = controller.snapshot.columns.firstIndex(where: \.isFocused),
            let rect = slotFrames[index],
            rect.width > 0, rect.height > 0
        else { return nil }
        return rect
    }

    private func focusRailOffset(for rect: CGRect) -> CGSize {
        switch activePlacement {
        case .bottom:
            CGSize(width: rect.midX - 9, height: rect.maxY + 2.5)
        case .topLeft:
            CGSize(width: rect.midX - 9, height: rect.minY - 5.5)
        case .left:
            CGSize(width: rect.minX - 5.5, height: rect.midY - 9)
        case .right:
            CGSize(width: rect.maxX + 2.5, height: rect.midY - 9)
        }
    }

    private var slotsContainer: some View {
        let columns = controller.snapshot.columns
        let visibleRange = controller.snapshot.visibleColumnRange
        let layout = isVertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))

        return ZStack(alignment: .topLeading) {
            // Liquid Viewport Lens: crisp 1pt screen frame that glides and morphs across visible columns.
            if let lensRect = liquidViewportLensRect, lensRect.width > 0, lensRect.height > 0 {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.095))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.22), lineWidth: 1.0)
                    )
                    .frame(width: lensRect.width, height: lensRect.height)
                    .offset(x: lensRect.minX, y: lensRect.minY)
                    .allowsHitTesting(false)
                    .animation(
                        controller.shouldAnimate ? DockMotion.spring(DockMotion.lensDuration) : nil,
                        value: lensRect)
            }
            layout {
                ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
                    let inLens = visibleRange?.contains(index) ?? false
                    DockColumnSlotView(
                        column: column, isVertical: isVertical, inViewportLens: inLens,
                        controller: controller
                    )
                    .id(column.id)
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .named("dockSlots"))
                    } action: { rect in
                        slotFrames[index] = rect
                    }
                }
            }
            // Gliding accent rail tucked in the outer chrome margin: critically damped, interruptible, no stretch.
            if let focusedRect = focusedSlotRect {
                let offset = focusRailOffset(for: focusedRect)
                Capsule(style: .continuous)
                    .fill(Color.accentColor)
                    .frame(width: isVertical ? 3 : 18, height: isVertical ? 18 : 3)
                    .offset(x: offset.width, y: offset.height)
                    .allowsHitTesting(false)
                    .animation(
                        controller.shouldAnimate ? DockMotion.spring() : nil,
                        value: focusedRect)
            }
        }
        .coordinateSpace(name: "dockSlots")
        .onChange(of: columns.count) { _, newCount in
            slotFrames = slotFrames.filter { $0.key < newCount }
            controller.clearStaleSlotHitFrames(validIds: Set(columns.flatMap(\.appGroups).map(\.id)))
        }
        .onChange(of: isVertical) {
            slotFrames.removeAll()
            controller.clearStaleSlotHitFrames(validIds: [])
        }
    }
}

private struct DockColumnSlotView: View {
    let column: MiriDockColumn
    let isVertical: Bool
    let inViewportLens: Bool
    let controller: MiriDockController
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredGroupId: String?

    private var focusedSurfaceFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.18) : Color.white.opacity(0.86)
    }

    private var focusedSurfaceStroke: Color {
        colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.08)
    }

    private var focusedSurfaceShadow: Color {
        colorScheme == .dark ? Color.black.opacity(0.28) : Color.black.opacity(0.12)
    }

    private var slotOpacity: Double {
        if hoveredGroupId != nil { return 1.0 }
        switch column.visibility {
        case .visible: return 1.0
        case .partial: return 0.78
        case .offScreenLeft, .offScreenRight: return 0.22
        }
    }

    private func hoverLiftOffset(isHovered: Bool) -> CGSize {
        guard isHovered && controller.shouldAnimate else { return .zero }
        switch controller.placement {
        case .bottom: return CGSize(width: 0, height: -2.5)
        case .topLeft: return CGSize(width: 0, height: 2.5)
        case .left: return CGSize(width: 2.5, height: 0)
        case .right: return CGSize(width: -2.5, height: 0)
        }
    }

    /// Caps overlapping multi-app icons per column to 3 (always keeping the focused app visible) so vertical docks stay compact.
    private var visibleAppGroups: [MiriDockAppGroup] {
        guard column.appGroups.count > 3 else { return column.appGroups }
        if let focused = column.appGroups.first(where: \.isFocused) {
            let others = column.appGroups.filter { $0.id != focused.id }.prefix(2)
            return Array(others) + [focused]
        }
        return Array(column.appGroups.prefix(3))
    }

    var body: some View {
        let groups = visibleAppGroups
        let isMultiAppStack = groups.count > 1
        HStack(spacing: isMultiAppStack ? -10 : 0) {
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                appGroupButton(group, isMultiAppStack: isMultiAppStack, stackIndex: index)
                    .zIndex(group.isFocused ? 2 : (hoveredGroupId == group.id ? 1.5 : Double(index) * 0.1))
            }
        }
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    column.isFocused
                        ? focusedSurfaceFill
                        : (hoveredGroupId != nil ? Color.primary.opacity(0.08) : Color.clear)
                )
                .shadow(
                    color: column.isFocused ? focusedSurfaceShadow : .clear,
                    radius: column.isFocused ? 2 : 0,
                    x: 0,
                    y: column.isFocused ? 1 : 0
                )
                // Focused elevated surface updates in 0 ms on window change.
                .transaction { $0.animation = nil }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    column.isFocused && !inViewportLens ? focusedSurfaceStroke : Color.clear,
                    lineWidth: 0.75
                )
                .transaction { $0.animation = nil }
        )
        .opacity(slotOpacity)
        .saturation(column.visibility.isOffScreen && hoveredGroupId == nil ? 0.25 : 1.0)
        .animation(
            controller.shouldAnimate ? DockMotion.easeOut() : nil,
            value: hoveredGroupId != nil
        )
        .animation(
            controller.shouldAnimate ? DockMotion.easeOut(DockMotion.visibilityDuration) : nil,
            value: column.visibility)
    }

    private func iconTile(for bundleId: String, recessed: Bool, castShadow: Bool) -> some View {
        Image(nsImage: controller.icon(for: bundleId))
            .resizable()
            .interpolation(.high)
            .frame(width: 28, height: 28)
            .scaleEffect(recessed ? 0.94 : 1.0)
            .opacity(recessed ? 0.82 : 1.0)
            .shadow(
                color: castShadow ? Color.black.opacity(0.28) : .clear,
                radius: castShadow ? 3 : 0,
                x: castShadow ? -1.5 : 0,
                y: castShadow ? 1 : 0
            )
    }

    /// Selects up to `limit` windows from a same-app stack, keeping the focused window last (front-most).
    private func displayedStackWindows(for group: MiriDockAppGroup, limit: Int) -> [MiriDockWindow] {
        guard group.windows.count > 1 else { return group.windows }
        if let focused = group.windows.first(where: \.isFocused) {
            let others = group.windows.filter { $0.id != focused.id }.prefix(max(0, limit - 1))
            return Array(others) + [focused]
        }
        return Array(group.windows.prefix(limit))
    }

    @ViewBuilder
    private func appGroupButton(_ group: MiriDockAppGroup, isMultiAppStack: Bool, stackIndex: Int) -> some View {
        let cardLimit = isMultiAppStack ? 2 : 3
        let stackWindows = displayedStackWindows(for: group, limit: cardLimit)
        let isHovered = hoveredGroupId == group.id
        let isPressed = controller.pressedGroupId == group.id
        let isRecessedInMultiApp = isMultiAppStack && column.isFocused && !group.isFocused && !isHovered
        let castsOverlapShadow = isMultiAppStack && (group.isFocused || stackIndex > 0)
        let hoverScale: CGFloat = isHovered && controller.shouldAnimate ? 1.09 : 1.0
        let tileScale: CGFloat = isPressed && controller.shouldAnimate ? 0.96 : hoverScale
        Button {
            let anchor = anchorRectForCurrentPointer()
            controller.activate(group: group, anchorRect: anchor)
        } label: {
            Group {
                if stackWindows.count > 1 {
                    // Single unified button over overlapping icon cards so clicks never drop in negative-spacing stacks.
                    HStack(spacing: -14) {
                        ForEach(Array(stackWindows.enumerated()), id: \.element.id) { idx, _ in
                            let isFront = idx == stackWindows.count - 1
                            iconTile(
                                for: group.bundleId,
                                recessed: !isFront || isRecessedInMultiApp,
                                castShadow: isFront || idx > 0
                            )
                            .zIndex(Double(idx))
                        }
                    }
                } else {
                    iconTile(
                        for: group.bundleId,
                        recessed: isRecessedInMultiApp,
                        castShadow: castsOverlapShadow
                    )
                }
            }
            .scaleEffect(tileScale)
            .offset(hoverLiftOffset(isHovered: isHovered && !isPressed))
            .animation(
                controller.shouldAnimate ? DockMotion.easeOut(DockMotion.pressDuration) : nil,
                value: isPressed
            )
            .animation(
                controller.shouldAnimate ? DockMotion.easeOut() : nil,
                value: isHovered
            )
            // Full-height Fitts's Law hit target while preserving tight horizontal icon overlap.
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { rect in
            controller.setSlotHitFrame(rect, for: group.id)
        }
        .onHover { hovering in
            hoveredGroupId = hovering ? group.id : (hoveredGroupId == group.id ? nil : hoveredGroupId)
            if hovering {
                controller.setHoveredSlot(tooltipSummary(for: group), group: group)
            } else {
                controller.setHoveredSlot(nil)
            }
        }
        .help(tooltipSummary(for: group))
        .accessibilityLabel(
            group.count > 1
                ? String(localized: "\(group.appName), \(group.count) windows")
                : group.appName)
    }

    private func tooltipSummary(for group: MiriDockAppGroup) -> String {
        if group.count > 1 {
            return String(localized: "\(group.appName) (\(group.count) windows)")
        }
        let cleaned = group.windows.first.map { MiriDockPickerItem.normalizedTitle($0.title) } ?? ""
        return cleaned.isEmpty ? group.appName : "\(group.appName) - \(cleaned)"
    }

    private func anchorRectForCurrentPointer() -> CGRect {
        let pt = NSEvent.mouseLocation
        return CGRect(x: pt.x - 16, y: pt.y - 16, width: 32, height: 32)
    }
}

private struct MiriDockTooltipView: View {
    let text: String
    let placement: MiriDockPlacement
    let shouldAnimate: Bool
    let animateEntrance: Bool
    @State private var appeared: Bool

    init(text: String, placement: MiriDockPlacement, shouldAnimate: Bool, animateEntrance: Bool) {
        self.text = text
        self.placement = placement
        self.shouldAnimate = shouldAnimate
        self.animateEntrance = animateEntrance
        _appeared = State(initialValue: !animateEntrance)
    }

    private var anchor: UnitPoint {
        switch placement {
        case .bottom: .bottom
        case .topLeft: .top
        case .left: .leading
        case .right: .trailing
        }
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(Palette.primaryText)
            .lineLimit(1)
            .truncationMode(.tail)
            .fixedSize(horizontal: true, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                DockVisualEffect(material: .hudWindow)
                    .clipShape(Capsule(style: .continuous))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(0.14), radius: 5, x: 0, y: 2)
            .padding(6)
            .scaleEffect(appeared || !shouldAnimate ? 1.0 : 0.97, anchor: anchor)
            .opacity(appeared ? 1.0 : 0.0)
            .onAppear {
                guard animateEntrance, !appeared else { return }
                let duration = shouldAnimate ? DockMotion.tooltipEnterDuration : DockMotion.reducedFadeDuration
                withAnimation(DockMotion.easeOut(duration)) {
                    appeared = true
                }
            }
    }
}

private struct MiriDockStackPickerView: View {
    let controller: MiriDockController
    let onSelect: (Int32) -> Void
    let onHoverChange: (Bool) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var appeared = false
    @State private var hoveredWindowId: Int32?

    private var surfaceBorderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08)
    }

    private var anchor: UnitPoint {
        switch controller.placement {
        case .bottom: .bottom
        case .topLeft: .top
        case .left: .leading
        case .right: .trailing
        }
    }

    var body: some View {
        let group = controller.openPickerGroup
        let items = group.map { MiriDockPickerItem.items(for: $0.windows) } ?? []
        let headerTitle = (group?.appName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 2) {
            if !headerTitle.isEmpty {
                Text(headerTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                    .padding(.bottom, 5)
                Rectangle()
                    .fill(surfaceBorderColor)
                    .frame(height: 0.5)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 2)
            }
            if items.count > 9 {
                ScrollView(.vertical, showsIndicators: true) {
                    pickerRows(items)
                }
                .frame(height: 340)
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { rect in
                    controller.setPickerScrollClipFrame(rect)
                }
            } else {
                pickerRows(items)
                    .onAppear { controller.setPickerScrollClipFrame(nil) }
            }
        }
        .padding(.top, headerTitle.isEmpty ? 6 : 0)
        .padding(.bottom, 6)
        .frame(width: 260)
        // Concentric outer radius = inner row radius (6) + horizontal inset (6) + border (0.75) -> 13.
        .background(
            DockVisualEffect(material: .hudWindow)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(surfaceBorderColor, lineWidth: 0.75)
        )
        // Two-layer HUD elevation matching MiriDockView.
        .shadow(color: Color.black.opacity(0.14), radius: 2, x: 0, y: 1)
        .shadow(color: Color.black.opacity(0.24), radius: 10, x: 0, y: 4)
        // Invisible pointer bridge + shadow clearance so diagonal travel does not dismiss or clip.
        .padding(12)
        .scaleEffect(appeared || !controller.shouldAnimate ? 1.0 : 0.95, anchor: anchor)
        .opacity(appeared ? 1.0 : 0.0)
        .onAppear {
            let duration = controller.shouldAnimate ? DockMotion.quickDuration : DockMotion.reducedFadeDuration
            withAnimation(DockMotion.easeOut(duration)) {
                appeared = true
            }
        }
        .onHover(perform: onHoverChange)
    }

    private func pickerRows(_ items: [MiriDockPickerItem]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(items) { item in
                let isHovered = hoveredWindowId == item.id
                Button {
                    onSelect(item.id)
                } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(item.isFocused ? Color.accentColor : Color.clear)
                            .frame(width: 6, height: 6)
                            .padding(.top, 5)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.displayTitle)
                                .font(.callout)
                                .foregroundStyle(Palette.primaryText)
                                .lineLimit(1)
                            if let secondary = item.secondaryLabel {
                                Text(secondary)
                                    .font(.caption)
                                    .foregroundStyle(Palette.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    // Concentric inner radius (6) inside picker card (13) with 6 pt horizontal inset.
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isHovered ? Color.primary.opacity(0.09) : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .padding(.horizontal, 6)
                .buttonStyle(.plain)
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { rect in
                    controller.setPickerRowHitFrame(rect, for: item.id)
                }
                .onHover { hovering in
                    hoveredWindowId = hovering ? item.id : (hoveredWindowId == item.id ? nil : hoveredWindowId)
                }
                .help(item.fullTitle)
                .accessibilityLabel(
                    item.secondaryLabel.map { "\(item.fullTitle), \($0)" } ?? item.fullTitle)
            }
        }
    }
}

private struct MagneticPocketsOverlay: View {
    let controller: MiriDockController
    let visibleFrame: CGRect
    @State private var appeared = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(appeared ? 0.42 : 0)
                .animation(
                    controller.shouldAnimate ? DockMotion.easeOut(DockMotion.visibilityDuration) : nil,
                    value: appeared)
            ForEach(MiriDockPlacement.allCases, id: \.self) { edge in
                let pocket = MiriDockGeometry.pocketFrame(for: edge, in: visibleFrame)
                let isActive = controller.highlightedPocket == edge
                // Convert AppKit bottom-left coordinates into SwiftUI top-left coordinates inside visibleFrame.
                let localX = pocket.minX - visibleFrame.minX
                let localY = visibleFrame.maxY - pocket.maxY
                Capsule(style: .continuous)
                    .fill(isActive ? Color.white.opacity(0.92) : Color.white.opacity(0.24))
                    .background(
                        DockVisualEffect(material: .hudWindow)
                            .clipShape(Capsule(style: .continuous))
                            .opacity(isActive ? 0.35 : 0.75)
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                isActive ? Color.white : Color.white.opacity(0.32),
                                lineWidth: isActive ? 1.5 : 1)
                    )
                    .shadow(
                        color: isActive ? Color.white.opacity(0.38) : Color.black.opacity(0.22),
                        radius: isActive ? 16 : 8, x: 0, y: 2
                    )
                    .frame(width: pocket.width, height: pocket.height)
                    .scaleEffect(
                        !appeared && controller.shouldAnimate
                            ? 0.94 : (isActive && controller.shouldAnimate ? 1.10 : 1.0)
                    )
                    .opacity(appeared || !controller.shouldAnimate ? 1.0 : 0.0)
                    .offset(x: localX, y: localY)
                    .animation(
                        controller.shouldAnimate ? DockMotion.easeOut(DockMotion.visibilityDuration) : nil,
                        value: appeared
                    )
                    .animation(
                        controller.shouldAnimate ? DockMotion.spring() : nil,
                        value: isActive)
            }
        }
        .frame(width: visibleFrame.width, height: visibleFrame.height, alignment: .topLeading)
        .onAppear { appeared = true }
    }
}

private struct DockVisualEffect: NSViewRepresentable {
    let material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
    }
}
