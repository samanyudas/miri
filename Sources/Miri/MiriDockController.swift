import AppKit
import CoreGraphics
import MiriCore
import Observation
import QuartzCore
import SwiftUI

/// Manages the native Miri dock panel, live engine state subscription, contextual peek, stack picker, and edge drag.
@Observable final class MiriDockController {
    private static let tooltipWarmupDelay: Duration = .milliseconds(350)
    private static let tooltipCooldownDelay: Duration = .milliseconds(250)
    /// Minimum spacing between consecutive full state queries during continuous 60 Hz scroll streams; first events run at 0 ms.
    private static let refreshMinInterval: Duration = .milliseconds(50)
    /// Above third-party bottom-edge HUDs (e.g. Wispr Flow at layer 1000) so middle dock slots never lose clicks.
    private static let dockWindowLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 1)
    private static let dockAuxiliaryWindowLevel = NSWindow.Level(
        rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 2)

    @ObservationIgnored private weak var model: AppModel?
    private(set) var snapshot = MiriDockSnapshot.empty
    private(set) var isVisible = false
    private(set) var isDraggingDock = false
    private(set) var isPointerInsideDock = false
    private(set) var isPointerInsidePicker = false
    private(set) var highlightedPocket: MiriDockPlacement?
    private(set) var openPickerGroup: MiriDockAppGroup?
    private(set) var pressedGroupId: String?

    @ObservationIgnored private var openPickerWorkspaceId: UInt64?
    @ObservationIgnored private var dockPanel: InteractiveHUDPanel?
    @ObservationIgnored private var pickerPanel: InteractiveHUDPanel?
    @ObservationIgnored private var tooltipPanel: FloatingHUDPanel?
    @ObservationIgnored private var overlayPanel: FloatingHUDPanel?
    @ObservationIgnored private var subscribeTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var refreshGeneration: UInt64 = 0
    @ObservationIgnored private var isRefreshCoolingDown = false
    /// Pending follow-up refresh mode while `refreshTask` is in flight: `nil` = none, `true` = throttled scroll, `false` = immediate.
    @ObservationIgnored private var pendingRefreshThrottle: Bool?
    @ObservationIgnored private var lastScrollRefreshCompletedAt: ContinuousClock.Instant?
    @ObservationIgnored private var autoHideTask: Task<Void, Never>?
    @ObservationIgnored private var dockFrameAnimationGeneration: UInt64 = 0
    @ObservationIgnored private var activeDockFrameAnimation: UInt64?
    @ObservationIgnored private var pendingRepositionAfterSnap = false
    @ObservationIgnored private var tooltipWarmupTask: Task<Void, Never>?
    @ObservationIgnored private var pickerHoverTask: Task<Void, Never>?
    @ObservationIgnored private var pickerDismissTask: Task<Void, Never>?
    @ObservationIgnored private var tooltipWarm = false
    @ObservationIgnored private var globalMonitors: [Any] = []
    @ObservationIgnored private var iconCache: [String: NSImage] = [:]
    @ObservationIgnored private var dragStartScreenPoint: CGPoint?
    @ObservationIgnored private var dragLastScreenPoint: CGPoint?
    @ObservationIgnored private var dragActiveScreenFrame: CGRect?
    @ObservationIgnored private var hasLoadedSnapshot = false
    @ObservationIgnored private var initialRetryTask: Task<Void, Never>?
    @ObservationIgnored private var lastVisibilityMode: MiriDockVisibility?
    @ObservationIgnored private var scrollStepper = MiriDockScrollStepper()
    /// Exact window-space hit rects (SwiftUI `.global`, top-left origin) for reliable non-key panel clicking.
    @ObservationIgnored private var dockSlotHitFrames: [String: CGRect] = [:]
    @ObservationIgnored private var dockScrollClipFrame: CGRect?
    @ObservationIgnored private var pickerRowHitFrames: [Int32: CGRect] = [:]
    @ObservationIgnored private var pickerScrollClipFrame: CGRect?
    @ObservationIgnored private var pressedPickerWindowId: Int32?
    /// Cached `(displayId, screen)` matched by display ID so high-rate mouse-move events never bridge `NSScreen.screens`.
    @ObservationIgnored private var cachedActiveScreen: (displayId: UInt32, screen: NSScreen)?
    @ObservationIgnored private var screenParamsObserver: NSObjectProtocol?
    /// Full latest snapshot including `leadingFrameX` for peek detection without forcing SwiftUI redraws on pixel steps.
    @ObservationIgnored private var latestSnapshot = MiriDockSnapshot.empty
    /// Screen frame and placement last applied to `dockPanel` so repeated visible updates skip synchronous layout passes.
    @ObservationIgnored private var lastPanelLayoutContext: MiriDockPanelLayoutContext?

    var placement: MiriDockPlacement { model?.settings.miriDockPlacement ?? .bottom }
    /// Live orientation preview during magnetic edge-drags: pre-morphs horizontal <-> vertical inside an edge zone.
    var effectivePlacement: MiriDockPlacement {
        (isDraggingDock && shouldAnimate) ? (highlightedPocket ?? placement) : placement
    }

    var maxStripSpan: CGFloat {
        guard let screen = activeScreen() else { return 1100 }
        return MiriDockGeometry.maxStripSpan(for: screen.visibleFrame, placement: effectivePlacement)
    }

    var visibilityMode: MiriDockVisibility { model?.settings.miriDockVisibility ?? .contextualPeek }
    var peekAutoHideDelay: Duration { .milliseconds(model?.settings.miriDockHideDelayMs ?? 500) }
    var dimInactive: Bool { model?.settings.miriDockDimInactive ?? false }
    var isDockActive: Bool { isPointerInsideDock || isPointerInsidePicker || openPickerGroup != nil || isDraggingDock }
    var shouldAnimate: Bool { model.map { $0.settings.animations && !$0.reduceMotion } ?? false }

    init(model: AppModel) {
        self.model = model
    }

    func sync() {
        cachedActiveScreen = nil
        guard let model, model.settings.miriDock, model.engineState.isRunning else {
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
            updatePanelPresentation(show: isVisible && isDockActive && !snapshot.columns.isEmpty)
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
        refreshGeneration &+= 1
        isRefreshCoolingDown = false
        initialRetryTask?.cancel()
        initialRetryTask = nil
        hasLoadedSnapshot = false
        lastVisibilityMode = nil
        pendingRefreshThrottle = nil
        lastScrollRefreshCompletedAt = nil
        autoHideTask?.cancel()
        autoHideTask = nil
        dockFrameAnimationGeneration &+= 1
        activeDockFrameAnimation = nil
        pendingRepositionAfterSnap = false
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
        scrollStepper.reset()
        hideTooltip()
        closePicker(animated: false)
        dismissMagneticOverlay(animated: false)
        isVisible = false
        lastPanelLayoutContext = nil
        dockPanel?.cancelPendingDismiss()
        dockPanel?.orderOut(nil)
        dockPanel?.alphaValue = 1.0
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
        image.size = NSSize(width: 28, height: 28)
        if resolved != nil || bundleId.isEmpty {
            iconCache[bundleId] = image
        }
        return image
    }

    // MARK: - Slot interactions

    func activate(group: MiriDockAppGroup) {
        if group.count <= 1 {
            closePicker()
            if let window = group.windows.first {
                focusWindow(id: window.id)
            }
        } else if !group.isFocused {
            closePicker()
            if let window = group.windows.first(where: \.isFocused) ?? group.windows.first {
                focusWindow(id: window.id)
            }
        } else if openPickerGroup?.id == group.id {
            closePicker()
        } else {
            showPicker(for: group, anchorRect: dockAnchoredRectForPointer())
        }
    }

    func handleScrollWheel(deltaX: CGFloat, deltaY: CGFloat, hasPreciseDeltas: Bool) {
        guard !snapshot.columns.isEmpty,
            let step = scrollStepper.receive(
                deltaX: deltaX, deltaY: deltaY, hasPreciseDeltas: hasPreciseDeltas, now: .now),
            let targetId = snapshot.scrollTargetWindowId(for: step)
        else { return }
        applySnapshot(latestSnapshot.updatingFocus(windowId: targetId))
        focusWindow(id: targetId)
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

    @discardableResult
    func handleDockClick(windowPoint: CGPoint, contentHeight: CGFloat) -> Bool {
        guard let target = hitDockGroup(windowPoint: windowPoint, contentHeight: contentHeight) else { return false }
        activate(group: target)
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

    func setHoveredSlot(_ label: String?, group: MiriDockAppGroup? = nil) {
        tooltipWarmupTask?.cancel()
        tooltipWarmupTask = nil
        pickerHoverTask?.cancel()
        pickerHoverTask = nil
        guard let label, !isDraggingDock else {
            hideTooltip()
            tooltipWarmupTask = Task { [weak self] in
                // Timer: keep tooltip warm briefly while pointer moves between dock slots.
                try? await Task.sleep(for: Self.tooltipCooldownDelay)
                guard !Task.isCancelled else { return }
                self?.tooltipWarm = false
            }
            return
        }
        let anchor = dockAnchoredRectForPointer()
        // Same-app stacks open the Stack Picker on deliberate hover (350 ms) in addition to 2nd click.
        if let group, group.count > 1 {
            hideTooltip()
            if openPickerGroup?.id != group.id {
                pickerHoverTask = Task { [weak self] in
                    // Timer: require deliberate hover dwell before opening the Stack Picker.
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
                // Timer: require deliberate hover dwell before showing the slot tooltip.
                try? await Task.sleep(for: Self.tooltipWarmupDelay)
                guard !Task.isCancelled, let self, !self.isDraggingDock, self.openPickerGroup == nil else { return }
                self.tooltipWarm = true
                self.showTooltip(label, anchorRect: anchor, animateEntrance: true)
            }
        }
    }

    private func dockAnchoredRectForPointer() -> CGRect {
        MiriDockGeometry.dockAnchoredRect(
            forPointer: NSEvent.mouseLocation, dockFrame: dockPanel?.frame, placement: placement)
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
                // Timer: grace period so pointer can cross the gap between dock and Stack Picker.
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled, let self,
                    !self.isPointerInsideDock, !self.isPointerInsidePicker, !self.isDraggingDock
                else { return }
                self.closePicker()
            }
        } else if visibilityMode == .contextualPeek && !isDockActive {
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
                model?.update { $0.miriDockPlacement = target }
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
        if visibilityMode == .contextualPeek && !isDockActive {
            scheduleAutoHide()
        }
    }

    // MARK: - Engine subscription & snapshot loading

    private func startSubscriptionIfNeeded() {
        guard subscribeTask == nil, let client = model?.engineClient else { return }
        subscribeTask = Task { [weak self] in
            for await event in client.subscribeEvents() {
                guard !Task.isCancelled, let self else { break }
                self.handleEngineEvent(event)
            }
        }
    }

    private func stopSubscription() {
        subscribeTask?.cancel()
        subscribeTask = nil
    }

    private func applySnapshot(_ next: MiriDockSnapshot) {
        latestSnapshot = next
        if !next.hasSameVisualState(as: snapshot) {
            snapshot = next
        }
    }

    private func handleEngineEvent(_ event: MiriDockEngineEvent) {
        switch event {
        case .windowFocused(let windowId):
            // Update the focused highlight immediately in 0 ms; a single keyboard focus tap never flashes a hidden dock open.
            applySnapshot(latestSnapshot.updatingFocus(windowId: windowId))
            scheduleRefresh()
        case .onScreenChanged(_, let focusedWindowId):
            // Paneru's on_screen_changed payload includes off-screen parked sliver windows without display-bound
            // filtering; applying it directly would flip-flop column visibility against `MiriDockSnapshot.project`
            // on every animation frame. Apply only the immediate focus highlight here and let the Mach `queryState`
            // refresh compute authoritative visibility and peek state.
            if let focusedWindowId {
                applySnapshot(latestSnapshot.updatingFocus(windowId: focusedWindowId))
            }
            scheduleRefresh(throttle: true)
        case .layoutChanged:
            scheduleRefresh()
        }
    }

    /// Coalesces rapid refreshes without cancelling an in-flight query, so rapid window switches stay instantaneous.
    /// Continuous `on_screen_changed` scroll events pass `throttle: true` so consecutive scroll queries coalesce to
    /// <= 20 Hz while the first scroll update after idle and all non-scroll refreshes run immediately.
    private func scheduleRefresh(throttle: Bool = false) {
        if refreshTask != nil {
            if !throttle && isRefreshCoolingDown {
                // Cancel only a pending scroll cooldown sleep so immediate layout/focus refreshes run at 0 ms
                // while leaving any in-flight `queryState()` untouched.
                refreshTask?.cancel()
                refreshTask = nil
                isRefreshCoolingDown = false
            } else {
                if let existing = pendingRefreshThrottle {
                    pendingRefreshThrottle = existing && throttle
                } else {
                    pendingRefreshThrottle = throttle
                }
                return
            }
        }
        guard let client = model?.engineClient else { return }
        pendingRefreshThrottle = nil
        let bundleId = Bundle.main.bundleIdentifier
        var cooldownDelay: Duration?
        if throttle, let last = lastScrollRefreshCompletedAt {
            let elapsed = ContinuousClock.now - last
            if elapsed < Self.refreshMinInterval {
                cooldownDelay = Self.refreshMinInterval - elapsed
            }
        }
        refreshGeneration &+= 1
        let generation = refreshGeneration
        isRefreshCoolingDown = cooldownDelay != nil
        refreshTask = Task { [weak self] in
            defer {
                if let self, self.refreshGeneration == generation {
                    self.refreshTask = nil
                    self.isRefreshCoolingDown = false
                    if let nextThrottle = self.pendingRefreshThrottle, let model = self.model,
                        model.settings.miriDock, model.engineState.isRunning
                    {
                        self.scheduleRefresh(throttle: nextThrottle)
                    }
                }
            }
            if let cooldownDelay {
                // Timer: coalesce consecutive 60 Hz scroll events into <=20 Hz state queries while keeping first scroll and non-scroll refreshes at 0 ms.
                try? await Task.sleep(for: cooldownDelay)
                guard !Task.isCancelled else { return }
                if let self, self.refreshGeneration == generation {
                    self.isRefreshCoolingDown = false
                    self.pendingRefreshThrottle = nil
                }
            }
            let state: EngineQueryState
            do {
                state = try await client.queryState()
            } catch EngineClientError.decodingFailed {
                return
            } catch {
                // Retry initial snapshot queries if the engine socket is still starting up.
                if let self, !Task.isCancelled, !self.hasLoadedSnapshot, let model = self.model,
                    model.settings.miriDock, model.engineState.isRunning
                {
                    self.scheduleInitialRetry()
                }
                return
            }
            guard !Task.isCancelled, let self, self.refreshGeneration == generation else { return }
            if throttle {
                self.lastScrollRefreshCompletedAt = .now
            }
            let finalSnapshot = MiriDockSnapshot.project(
                state: state, excludingBundle: bundleId,
                displayBounds: self.cgDisplayBounds(for: state.active.displayId))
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
            if !revealedPeek {
                let shouldShow =
                    self.visibilityMode == .always
                    ? !finalSnapshot.columns.isEmpty : (self.isVisible && !finalSnapshot.columns.isEmpty)
                self.updatePanelPresentation(show: shouldShow)
            }
        }
    }

    private func scheduleInitialRetry() {
        guard initialRetryTask == nil else { return }
        initialRetryTask = Task { [weak self] in
            // Delay: retry initial dock snapshot once while the freshly started engine finishes booting.
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            self.initialRetryTask = nil
            guard !self.hasLoadedSnapshot, let model = self.model,
                model.settings.miriDock, model.engineState.isRunning
            else {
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
                MainActor.assumeIsolated { self?.cachedActiveScreen = nil }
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
        cachedActiveScreen = nil
    }

    private func handlePointerMoved(_ location: CGPoint) {
        guard visibilityMode == .contextualPeek, !snapshot.columns.isEmpty else { return }
        if let screen = activeScreen(),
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
        if !isDockActive {
            scheduleAutoHide()
        }
    }

    private func scheduleAutoHide() {
        autoHideTask?.cancel()
        let delay = peekAutoHideDelay
        autoHideTask = Task { [weak self] in
            // Timer: user-configured contextual peek auto-hide countdown.
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            guard self.visibilityMode == .contextualPeek, !self.isDockActive else { return }
            self.updatePanelPresentation(show: false)
        }
    }

    func handleContentSizeChange() {
        guard isVisible, !isDraggingDock, !snapshot.columns.isEmpty else { return }
        repositionDockPanel(animated: false)
    }

    // MARK: - Panels

    private func ensureDockPanel() -> InteractiveHUDPanel {
        if let dockPanel { return dockPanel }
        let panel = InteractiveHUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 56),
            level: Self.dockWindowLevel)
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

    private func targetDockFrame(for panel: InteractiveHUDPanel, on screen: NSScreen) -> CGRect? {
        panel.contentView?.layoutSubtreeIfNeeded()
        guard let fitting = panel.contentView?.fittingSize, fitting.width > 0, fitting.height > 0 else { return nil }
        let size = CGSize(
            width: min(max(56, ceil(fitting.width)), screen.visibleFrame.width),
            height: min(max(56, ceil(fitting.height)), screen.visibleFrame.height))
        return MiriDockGeometry.dockFrame(size: size, in: screen.visibleFrame, placement: placement)
    }

    private func hiddenDockOrigin(from target: CGRect) -> CGPoint {
        let offset = MiriDockGeometry.hiddenOffset(for: placement, distance: 44)
        return CGPoint(x: target.origin.x + offset.width, y: target.origin.y + offset.height)
    }

    private var currentTimingFunction: CAMediaTimingFunction {
        shouldAnimate ? DockMotion.caEaseOut : CAMediaTimingFunction(name: .easeOut)
    }

    private func updatePanelPresentation(show: Bool) {
        let panel = ensureDockPanel()
        let wasVisible = isVisible
        if isVisible != show {
            isVisible = show
        }
        let screen = show ? activeScreen() : nil
        let currentLayout = screen.map {
            MiriDockPanelLayoutContext(visibleFrame: $0.visibleFrame, placement: placement)
        }
        switch MiriDockPresentationAction.resolve(
            show: show, wasVisible: wasVisible, lastLayout: lastPanelLayoutContext, currentLayout: currentLayout)
        {
        case .present:
            guard let screen, let currentLayout, let target = targetDockFrame(for: panel, on: screen) else { return }
            lastPanelLayoutContext = currentLayout
            panel.cancelPendingDismiss()
            dockFrameAnimationGeneration &+= 1
            let token = dockFrameAnimationGeneration
            activeDockFrameAnimation = token
            let wasOrderedOut = !panel.isVisible || panel.alphaValue <= 0.02
            if wasOrderedOut {
                let startOrigin = shouldAnimate ? hiddenDockOrigin(from: target) : target.origin
                panel.setFrame(CGRect(origin: startOrigin, size: target.size), display: false)
                panel.alphaValue = 0
            }
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup(
                { context in
                    context.duration = shouldAnimate ? DockMotion.settleDuration : DockMotion.reducedFadeDuration
                    context.timingFunction = currentTimingFunction
                    panel.animator().setFrame(target, display: true)
                    panel.animator().alphaValue = 1.0
                },
                completionHandler: { [weak self] in
                    MainActor.assumeIsolated {
                        self?.finishDockFrameAnimation(token: token, flushPendingReposition: true)
                    }
                })
        case .reposition:
            repositionDockPanel(animated: false)
        case .keepCurrent:
            break
        case .dismiss:
            lastPanelLayoutContext = nil
            hideTooltip()
            closePicker()
            dockFrameAnimationGeneration &+= 1
            let token = dockFrameAnimationGeneration
            activeDockFrameAnimation = token
            let currentFrame = panel.frame
            let exitFrame =
                shouldAnimate
                ? CGRect(origin: hiddenDockOrigin(from: currentFrame), size: currentFrame.size) : nil
            panel.dismiss(
                animated: true,
                duration: shouldAnimate ? DockMotion.dockExitDuration : DockMotion.reducedFadeDuration,
                timingFunction: currentTimingFunction,
                targetFrame: exitFrame,
                shouldOrderOut: { [weak self] in self?.isVisible == false },
                onComplete: { [weak self] in
                    self?.finishDockFrameAnimation(token: token, flushPendingReposition: false)
                })
        case .none:
            if !show {
                lastPanelLayoutContext = nil
            }
        }
    }

    private func finishDockFrameAnimation(token: UInt64, flushPendingReposition: Bool) {
        guard activeDockFrameAnimation == token else { return }
        activeDockFrameAnimation = nil
        if flushPendingReposition && pendingRepositionAfterSnap {
            pendingRepositionAfterSnap = false
            repositionDockPanel(animated: false)
        }
    }

    private func repositionDockPanel(animated: Bool) {
        guard let panel = dockPanel, let screen = activeScreen(), !isDraggingDock else { return }
        if !animated && activeDockFrameAnimation != nil {
            pendingRepositionAfterSnap = true
            return
        }
        guard let target = targetDockFrame(for: panel, on: screen) else { return }
        lastPanelLayoutContext = MiriDockPanelLayoutContext(visibleFrame: screen.visibleFrame, placement: placement)
        if !animated && panel.frame == target {
            return
        }
        if animated {
            dockFrameAnimationGeneration &+= 1
            let token = dockFrameAnimationGeneration
            activeDockFrameAnimation = token
            pendingRepositionAfterSnap = false
            NSAnimationContext.runAnimationGroup(
                { context in
                    context.duration = DockMotion.settleDuration
                    context.timingFunction = DockMotion.caEaseOut
                    panel.animator().setFrame(target, display: true)
                },
                completionHandler: { [weak self] in
                    MainActor.assumeIsolated {
                        self?.finishDockFrameAnimation(token: token, flushPendingReposition: true)
                    }
                })
        } else {
            panel.setFrame(target, display: true)
        }
    }

    private func showTooltip(_ text: String, anchorRect: CGRect, animateEntrance: Bool = false) {
        let panel: FloatingHUDPanel
        if let existing = tooltipPanel {
            panel = existing
        } else {
            let created = FloatingHUDPanel(
                contentRect: NSRect(x: 0, y: 0, width: 180, height: 28),
                level: Self.dockAuxiliaryWindowLevel,
                ignoresMouseEvents: true)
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
        let origin = MiriDockGeometry.pickerOrigin(
            size: size, anchor: anchorRect, placement: placement, in: screenFrame)
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
    }

    private func hideTooltip() {
        tooltipPanel?.orderOut(nil)
    }

    private func showPicker(for group: MiriDockAppGroup, anchorRect: CGRect) {
        hideTooltip()
        pickerRowHitFrames.removeAll()
        pickerScrollClipFrame = nil
        openPickerGroup = group
        openPickerWorkspaceId = snapshot.nativeWorkspaceId
        let panel: InteractiveHUDPanel
        if let existing = pickerPanel {
            panel = existing
        } else {
            let created = InteractiveHUDPanel(
                contentRect: NSRect(x: 0, y: 0, width: 260, height: 140),
                level: Self.dockAuxiliaryWindowLevel)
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
        panel.prepareToShow()
        let hosting = FirstMouseHostingView(rootView: MiriDockStackPickerView(controller: self))
        hosting.sizingOptions = [.intrinsicContentSize]
        hosting.safeAreaRegions = []
        panel.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        let screenFrame = activeScreen()?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = MiriDockGeometry.pickerOrigin(
            size: size, anchor: anchorRect, placement: placement, in: screenFrame)
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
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
        pickerPanel?.dismiss(
            animated: wasOpen && animated,
            duration: shouldAnimate ? DockMotion.pickerExitDuration : DockMotion.reducedFadeDuration,
            timingFunction: currentTimingFunction,
            shouldOrderOut: { [weak self] in self?.openPickerGroup == nil })
        if wasOpen && visibilityMode == .contextualPeek && isVisible && !isDockActive {
            scheduleAutoHide()
        }
    }

    private func showMagneticOverlay() {
        guard let screen = activeScreen() else { return }
        let frame = screen.visibleFrame
        let panel: FloatingHUDPanel
        if let existing = overlayPanel {
            panel = existing
        } else {
            let created = FloatingHUDPanel(
                contentRect: frame,
                level: Self.dockWindowLevel,
                ignoresMouseEvents: true)
            overlayPanel = created
            panel = created
        }
        panel.prepareToShow()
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
        overlayPanel?.dismiss(
            animated: animated,
            duration: shouldAnimate ? DockMotion.quickDuration : DockMotion.reducedFadeDuration,
            timingFunction: currentTimingFunction)
    }

    // MARK: - Screen helpers

    private func activeScreen() -> NSScreen? {
        if let displayId = snapshot.displayId {
            if let cached = cachedActiveScreen, cached.displayId == displayId {
                return cached.screen
            }
            if let match = NSScreen.screens.first(where: { AccessibilityWindows.displayID(for: $0) == displayId }) {
                cachedActiveScreen = (displayId, match)
                return match
            }
            cachedActiveScreen = nil
        } else {
            cachedActiveScreen = nil
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private func cgDisplayBounds(for displayId: UInt32?) -> CGRect? {
        guard let displayId else { return nil }
        let bounds = CGDisplayBounds(displayId)
        return bounds.isEmpty ? nil : bounds
    }
}
