import AppKit
import CoreGraphics
import MiriCore
import Observation
import QuartzCore
import SwiftUI

/// Manages the native Miri dock panel, live engine state subscription, contextual peek, stack picker, and edge drag.
@Observable final class MiriDockController {
    private static let peekAutoHideDelay: Duration = .milliseconds(1200)
    private static let tooltipWarmupDelay: Duration = .milliseconds(350)
    private static let tooltipCooldownDelay: Duration = .milliseconds(250)

    private let model: AppModel
    private(set) var snapshot = MiriDockSnapshot.empty
    private(set) var isVisible = false
    private(set) var isDraggingDock = false
    private(set) var isPointerInsideDock = false
    private(set) var highlightedPocket: MiriDockPlacement?
    private(set) var hoveredTooltip: String?
    private(set) var openPickerGroup: MiriDockAppGroup?

    @ObservationIgnored private var openPickerWorkspaceId: UInt64?
    @ObservationIgnored private var dockPanel: DockPanel?
    @ObservationIgnored private var pickerPanel: DockPanel?
    @ObservationIgnored private var overlayPanel: DockPanel?
    @ObservationIgnored private var subscribeTask: Task<Void, Never>?
    @ObservationIgnored private var subscribeProcess: Process?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var autoHideTask: Task<Void, Never>?
    @ObservationIgnored private var tooltipWarmupTask: Task<Void, Never>?
    @ObservationIgnored private var tooltipWarm = false
    @ObservationIgnored private var globalMonitors: [Any] = []
    @ObservationIgnored private var iconCache: [String: NSImage] = [:]
    @ObservationIgnored private var dragStartScreenPoint: CGPoint?
    @ObservationIgnored private var dragOriginPanelOrigin: CGPoint?
    @ObservationIgnored private var dragActiveScreenFrame: CGRect?
    @ObservationIgnored private var snapGeneration: UInt64 = 0
    @ObservationIgnored private var activeSnapGeneration: UInt64?
    @ObservationIgnored private var pendingRepositionAfterSnap = false

    var placement: MiriDockPlacement { model.settings.miriDockPlacement }
    var visibilityMode: MiriDockVisibility { model.settings.miriDockVisibility }
    var dimInactive: Bool { model.settings.miriDockDimInactive }
    var isDockActive: Bool { isPointerInsideDock || openPickerGroup != nil || isDraggingDock }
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
        if visibilityMode == .always {
            autoHideTask?.cancel()
            autoHideTask = nil
            updatePanelPresentation(show: !snapshot.columns.isEmpty)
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
        autoHideTask?.cancel()
        autoHideTask = nil
        tooltipWarmupTask?.cancel()
        tooltipWarmupTask = nil
        tooltipWarm = false
        hoveredTooltip = nil
        closePicker()
        dismissMagneticOverlay()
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
        } else if openPickerGroup?.id == group.id {
            closePicker()
        } else {
            showPicker(for: group, anchorRect: anchorRect)
        }
    }

    func focusWindow(id: Int32) {
        closePicker()
        guard model.engineState.isRunning else { return }
        let paths = model.paths
        Task {
            _ = await paths.request(["send-cmd", "window", "focus", "id", String(id)])
        }
    }

    func setHoveredSlot(_ label: String?) {
        tooltipWarmupTask?.cancel()
        tooltipWarmupTask = nil
        guard let label else {
            hoveredTooltip = nil
            tooltipWarmupTask = Task { [weak self] in
                try? await Task.sleep(for: Self.tooltipCooldownDelay)
                guard !Task.isCancelled else { return }
                self?.tooltipWarm = false
            }
            return
        }
        if tooltipWarm {
            hoveredTooltip = label
        } else {
            tooltipWarmupTask = Task { [weak self] in
                try? await Task.sleep(for: Self.tooltipWarmupDelay)
                guard !Task.isCancelled else { return }
                self?.tooltipWarm = true
                self?.hoveredTooltip = label
            }
        }
    }

    func setPointerInsideDock(_ inside: Bool) {
        isPointerInsideDock = inside
        if inside {
            autoHideTask?.cancel()
            autoHideTask = nil
        } else if visibilityMode == .contextualPeek && openPickerGroup == nil && !isDraggingDock {
            scheduleAutoHide()
        }
    }

    // MARK: - Magnetic edge-drag repositioning

    func handleChromeDragBegan(screenPoint: CGPoint) {
        dragStartScreenPoint = screenPoint
        dragOriginPanelOrigin = dockPanel?.frame.origin
        dragActiveScreenFrame = activeScreen()?.visibleFrame
    }

    func handleChromeDragChanged(screenPoint: CGPoint) {
        if dragStartScreenPoint == nil {
            handleChromeDragBegan(screenPoint: screenPoint)
        }
        guard let start = dragStartScreenPoint, let panel = dockPanel else { return }
        if !isDraggingDock {
            guard MiriDockGeometry.exceedsDragThreshold(from: start, to: screenPoint) else { return }
            isDraggingDock = true
            closePicker()
            autoHideTask?.cancel()
            showMagneticOverlay()
        }
        // Center the dragged dock smoothly on the pointer so it tracks 1:1 like the reference recording.
        let panelSize = panel.frame.size
        let nextOrigin = CGPoint(
            x: screenPoint.x - panelSize.width / 2,
            y: screenPoint.y - panelSize.height / 2)
        panel.setFrameOrigin(nextOrigin)
        if let screenFrame = dragActiveScreenFrame {
            highlightedPocket = MiriDockGeometry.magneticPocket(for: screenPoint, in: screenFrame)
        }
    }

    func handleChromeDragEnded(screenPoint: CGPoint) {
        let wasDragging = isDraggingDock
        let screenFrame = dragActiveScreenFrame
        dragStartScreenPoint = nil
        dragOriginPanelOrigin = nil
        dragActiveScreenFrame = nil
        highlightedPocket = nil
        dismissMagneticOverlay()
        if wasDragging {
            let target = screenFrame.flatMap { MiriDockGeometry.magneticPocket(for: screenPoint, in: $0) }
            // Keep isDraggingDock true while writing the placement so the synchronous Settings didSet sync
            // does not jump the panel before the snap animation starts.
            if let target, target != placement {
                model.update { $0.miriDockPlacement = target }
            }
            isDraggingDock = false
            repositionDockPanel(animated: shouldAnimate)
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
            // 0 ms keyboard focus update; single keyboard focus taps never flash the contextual peek dock open.
            snapshot = snapshot.updatingFocus(windowId: windowId)
            scheduleRefresh()
        case .onScreenChanged, .layoutChanged:
            // Refresh the projection only; contextual peek is triggered by swipe, drag, or edge hover input.
            scheduleRefresh()
        }
    }

    private func scheduleRefresh() {
        refreshTask?.cancel()
        let paths = model.paths
        let bundleId = Bundle.main.bundleIdentifier
        refreshTask = Task { [weak self] in
            guard let data = await paths.request(["query", "state", "--json"]), !Task.isCancelled else { return }
            guard let self else { return }
            let bounds = self.cgDisplayBounds(for: self.snapshot.displayId)
            guard
                let projected = try? MiriDockSnapshot.project(
                    json: data, excludingBundle: bundleId, displayBounds: bounds)
            else { return }
            // Re-project with the exact display bounds if the active display changed.
            let finalSnapshot: MiriDockSnapshot
            if projected.displayId != self.snapshot.displayId,
                let updatedBounds = self.cgDisplayBounds(for: projected.displayId),
                let exact = try? MiriDockSnapshot.project(
                    json: data, excludingBundle: bundleId, displayBounds: updatedBounds)
            {
                finalSnapshot = exact
            } else {
                finalSnapshot = projected
            }
            self.snapshot = finalSnapshot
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
            matching: [.scrollWheel, .leftMouseDragged],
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
        if event.type == .scrollWheel {
            if abs(event.scrollingDeltaX) > 2 || event.phase == .began || event.phase == .changed {
                revealPeek()
            }
        } else if event.type == .leftMouseDragged {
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
        autoHideTask = Task { [weak self] in
            try? await Task.sleep(for: Self.peekAutoHideDelay)
            guard !Task.isCancelled, let self else { return }
            guard self.visibilityMode == .contextualPeek, !self.isPointerInsideDock,
                self.openPickerGroup == nil, !self.isDraggingDock
            else { return }
            self.updatePanelPresentation(show: false)
        }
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
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.onDragBegan = { [weak self] pt in self?.handleChromeDragBegan(screenPoint: pt) }
        panel.onDragChanged = { [weak self] pt in self?.handleChromeDragChanged(screenPoint: pt) }
        panel.onDragEnded = { [weak self] pt in self?.handleChromeDragEnded(screenPoint: pt) }
        let hosting = NSHostingView(rootView: MiriDockView(controller: self))
        panel.contentView = hosting
        dockPanel = panel
        return panel
    }

    private func updatePanelPresentation(show: Bool) {
        let panel = ensureDockPanel()
        let wasVisible = isVisible
        isVisible = show
        if show {
            repositionDockPanel(animated: false)
            if !wasVisible {
                if shouldAnimate {
                    let targetFrame = panel.frame
                    let offset = MiriDockGeometry.hiddenOffset(for: placement)
                    panel.alphaValue = 0
                    panel.setFrameOrigin(
                        CGPoint(x: targetFrame.origin.x + offset.width, y: targetFrame.origin.y + offset.height))
                    panel.orderFrontRegardless()
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.16
                        context.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
                        panel.animator().alphaValue = 1
                        panel.animator().setFrameOrigin(targetFrame.origin)
                    }
                } else {
                    panel.alphaValue = 1
                    panel.orderFrontRegardless()
                }
            } else {
                panel.alphaValue = 1
                panel.orderFrontRegardless()
            }
        } else if wasVisible {
            closePicker()
            if shouldAnimate {
                let offset = MiriDockGeometry.hiddenOffset(for: placement)
                let startOrigin = panel.frame.origin
                NSAnimationContext.runAnimationGroup(
                    { context in
                        context.duration = 0.14
                        context.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
                        panel.animator().alphaValue = 0
                        panel.animator().setFrameOrigin(
                            CGPoint(x: startOrigin.x + offset.width, y: startOrigin.y + offset.height))
                    },
                    completionHandler: { [weak self, weak panel] in
                        MainActor.assumeIsolated {
                            guard let self, !self.isVisible else { return }
                            panel?.orderOut(nil)
                        }
                    })
            } else {
                panel.alphaValue = 0
                panel.orderOut(nil)
            }
        }
    }

    private func repositionDockPanel(animated: Bool) {
        guard let panel = dockPanel, let screen = activeScreen(), !isDraggingDock else { return }
        if !animated && activeSnapGeneration != nil {
            pendingRepositionAfterSnap = true
            return
        }
        let fitting = panel.contentView?.fittingSize ?? CGSize(width: 220, height: 56)
        let size = CGSize(width: max(56, ceil(fitting.width)), height: max(56, ceil(fitting.height)))
        let target = MiriDockGeometry.dockFrame(size: size, in: screen.visibleFrame, placement: placement)
        if animated {
            snapGeneration &+= 1
            let token = snapGeneration
            activeSnapGeneration = token
            pendingRepositionAfterSnap = false
            NSAnimationContext.runAnimationGroup(
                { context in
                    context.duration = 0.26
                    context.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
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

    private func showPicker(for group: MiriDockAppGroup, anchorRect: CGRect) {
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
            created.hasShadow = true
            created.level = .popUpMenu
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            created.hidesOnDeactivate = false
            created.isReleasedWhenClosed = false
            pickerPanel = created
            panel = created
        }
        let hosting = NSHostingView(
            rootView: MiriDockStackPickerView(
                controller: self,
                onSelect: { [weak self] windowId in self?.focusWindow(id: windowId) },
                onHoverChange: { [weak self] inside in self?.setPointerInsideDock(inside) }))
        panel.contentView = hosting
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

    func closePicker() {
        let wasOpen = openPickerGroup != nil
        openPickerGroup = nil
        openPickerWorkspaceId = nil
        pickerPanel?.orderOut(nil)
        if wasOpen && visibilityMode == .contextualPeek && isVisible && !isPointerInsideDock && !isDraggingDock {
            scheduleAutoHide()
        }
    }

    private func showMagneticOverlay() {
        guard let screen = activeScreen() else { return }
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
            created.level = .floating
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
            created.hidesOnDeactivate = false
            created.isReleasedWhenClosed = false
            overlayPanel = created
            panel = created
        }
        panel.setFrame(frame, display: false)
        panel.contentView = NSHostingView(rootView: MagneticPocketsOverlay(controller: self, visibleFrame: frame))
        panel.orderFrontRegardless()
        // Keep the dragged dock panel above the overlay.
        dockPanel?.orderFrontRegardless()
    }

    private func dismissMagneticOverlay() {
        overlayPanel?.orderOut(nil)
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

    private final class DockPanel: NSPanel {
        var onDragBegan: ((CGPoint) -> Void)?
        var onDragChanged: ((CGPoint) -> Void)?
        var onDragEnded: ((CGPoint) -> Void)?
        private var trackingMouseDownPoint: CGPoint?
        private var isForwardingDrag = false

        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }

        override func sendEvent(_ event: NSEvent) {
            if onDragChanged != nil {
                switch event.type {
                case .leftMouseDown:
                    let screenPt = NSEvent.mouseLocation
                    trackingMouseDownPoint = screenPt
                    isForwardingDrag = false
                    onDragBegan?(screenPt)
                    super.sendEvent(event)
                    return
                case .leftMouseDragged:
                    let screenPt = NSEvent.mouseLocation
                    if let start = trackingMouseDownPoint,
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
                    if wasDragging {
                        onDragEnded?(screenPt)
                        return
                    } else {
                        onDragEnded?(screenPt)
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
    @Namespace private var viewportLensSpace

    private var isVertical: Bool { controller.placement.isVertical }

    var body: some View {
        VStack(spacing: 6) {
            if let tooltip = controller.hoveredTooltip, !isVertical && controller.placement == .bottom {
                tooltipPill(tooltip)
            }
            dockChrome
            if let tooltip = controller.hoveredTooltip, !isVertical && controller.placement == .topLeft {
                tooltipPill(tooltip)
            }
        }
        .padding(4)
        .onHover { controller.setPointerInsideDock($0) }
    }

    private var dockChrome: some View {
        let layout = isVertical ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            dragHandle
            slotsContainer
        }
        .padding(.horizontal, isVertical ? 8 : 10)
        .padding(.vertical, isVertical ? 10 : 8)
        .background(
            DockVisualEffect(material: .hudWindow)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    controller.isDraggingDock ? Color.white.opacity(0.75) : Color.primary.opacity(0.14),
                    lineWidth: controller.isDraggingDock ? 1.5 : 1)
        )
        .shadow(
            color: Color.black.opacity(controller.isDraggingDock ? 0.36 : 0.22),
            radius: controller.isDraggingDock ? 18 : 12, x: 0, y: controller.isDraggingDock ? 8 : 4
        )
        .scaleEffect(controller.isDraggingDock && controller.shouldAnimate ? 0.96 : 1.0)
        .opacity(controller.dimInactive && !controller.isDockActive ? 0.68 : 1.0)
        .animation(
            controller.shouldAnimate ? .timingCurve(0.23, 1, 0.32, 1, duration: 0.16) : nil,
            value: controller.dimInactive && !controller.isDockActive
        )
        .animation(
            controller.shouldAnimate ? .spring(response: 0.26, dampingFraction: 0.78) : nil,
            value: controller.isDraggingDock
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Miri Dock"))
    }

    private var dragHandle: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(Color.primary.opacity(0.24))
            .frame(width: isVertical ? 18 : 3, height: isVertical ? 3 : 18)
            .padding(isVertical ? .bottom : .trailing, 2)
            .accessibilityLabel(String(localized: "Drag to reposition Miri Dock"))
    }

    private var slotsContainer: some View {
        let columns = controller.snapshot.columns
        let visibleRange = controller.snapshot.visibleColumnRange
        let layout = isVertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))

        return layout {
            ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
                let inLens = visibleRange?.contains(index) ?? false
                DockColumnSlotView(
                    column: column, isVertical: isVertical, inViewportLens: inLens,
                    controller: controller
                )
                .background {
                    if inLens {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75)
                            )
                    }
                }
            }
        }
        .animation(
            controller.shouldAnimate ? .timingCurve(0.23, 1, 0.32, 1, duration: 0.18) : nil,
            value: controller.snapshot.visibleColumnRange)
    }

    private func tooltipPill(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(Palette.primaryText)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                DockVisualEffect(material: .popover)
                    .clipShape(Capsule())
            )
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
    }
}

private struct DockColumnSlotView: View {
    let column: MiriDockColumn
    let isVertical: Bool
    let inViewportLens: Bool
    let controller: MiriDockController
    @State private var pressedGroupId: String?

    private var slotOpacity: Double {
        switch column.visibility {
        case .visible: 1.0
        case .partial: 0.82
        case .offScreenLeft, .offScreenRight: 0.42
        }
    }

    var body: some View {
        HStack(spacing: -8) {
            ForEach(column.appGroups) { group in
                appGroupButton(group)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(column.isFocused ? Color.orange.opacity(0.18) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    column.isFocused ? Color(red: 0.96, green: 0.62, blue: 0.04) : Color.clear,
                    lineWidth: 1.75)
        )
        .opacity(slotOpacity)
        .saturation(column.visibility.isOffScreen ? 0.55 : 1.0)
        // Focused slot highlight updates in 0 ms on keyboard focus.
        .transaction { transaction in
            if !controller.shouldAnimate { transaction.animation = nil }
        }
    }

    private func appGroupButton(_ group: MiriDockAppGroup) -> some View {
        let isPressed = pressedGroupId == group.id
        return Button {
            let anchor = anchorRectForCurrentPointer()
            controller.activate(group: group, anchorRect: anchor)
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(nsImage: controller.icon(for: group.bundleId))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                if group.count > 1 {
                    Text("\(group.count)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Palette.badge, in: Capsule())
                        .offset(x: 4, y: -4)
                }
            }
            .scaleEffect(isPressed && controller.shouldAnimate ? 0.97 : 1.0)
            .animation(
                controller.shouldAnimate ? .timingCurve(0.23, 1, 0.32, 1, duration: 0.15) : nil,
                value: isPressed)
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if hypot(value.translation.width, value.translation.height) < MiriDockGeometry.dragThreshold {
                        pressedGroupId = group.id
                    } else {
                        pressedGroupId = nil
                    }
                }
                .onEnded { _ in pressedGroupId = nil }
        )
        .onHover { hovering in
            if hovering {
                let summary =
                    group.count > 1
                    ? String(localized: "\(group.appName) (\(group.count) windows)")
                    : (group.windows.first?.title.isEmpty == false
                        ? "\(group.appName) - \(group.windows[0].title)" : group.appName)
                controller.setHoveredSlot(summary)
            } else {
                controller.setHoveredSlot(nil)
            }
        }
        .accessibilityLabel(
            group.count > 1
                ? String(localized: "\(group.appName), \(group.count) windows")
                : group.appName)
    }

    private func anchorRectForCurrentPointer() -> CGRect {
        let pt = NSEvent.mouseLocation
        return CGRect(x: pt.x - 16, y: pt.y - 16, width: 32, height: 32)
    }
}

private struct MiriDockStackPickerView: View {
    let controller: MiriDockController
    let onSelect: (Int32) -> Void
    let onHoverChange: (Bool) -> Void
    @State private var appeared = false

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
        VStack(alignment: .leading, spacing: 2) {
            Text(group?.appName ?? "")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Palette.secondaryText)
                .padding(.horizontal, 10)
                .padding(.top, 6)
                .padding(.bottom, 2)
            ForEach(items) { item in
                Button {
                    onSelect(item.id)
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(item.isFocused ? Color(red: 0.96, green: 0.62, blue: 0.04) : Color.clear)
                            .frame(width: 6, height: 6)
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
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(item.fullTitle)
                .accessibilityLabel(
                    item.secondaryLabel.map { "\(item.fullTitle), \($0)" } ?? item.fullTitle)
            }
        }
        .padding(.bottom, 6)
        .frame(width: 260)
        .background(
            DockVisualEffect(material: .popover)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 1)
        )
        // Invisible pointer bridge so diagonal pointer travel from the slot does not dismiss the picker.
        .padding(8)
        .scaleEffect(appeared || !controller.shouldAnimate ? 1.0 : 0.95, anchor: anchor)
        .opacity(appeared || !controller.shouldAnimate ? 1.0 : 0.0)
        .onAppear {
            if controller.shouldAnimate {
                withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.16)) {
                    appeared = true
                }
            } else {
                appeared = true
            }
        }
        .onHover(perform: onHoverChange)
    }
}

private struct MagneticPocketsOverlay: View {
    let controller: MiriDockController
    let visibleFrame: CGRect
    @State private var appeared = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(appeared ? 0.42 : 0)
                .animation(controller.shouldAnimate ? .easeOut(duration: 0.18) : nil, value: appeared)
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
                            ? 0.92 : (isActive && controller.shouldAnimate ? 1.12 : 1.0)
                    )
                    .opacity(appeared || !controller.shouldAnimate ? 1.0 : 0.0)
                    .offset(x: localX, y: localY)
                    .animation(controller.shouldAnimate ? .easeOut(duration: 0.16) : nil, value: appeared)
                    .animation(
                        controller.shouldAnimate ? .spring(response: 0.26, dampingFraction: 0.72) : nil,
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
