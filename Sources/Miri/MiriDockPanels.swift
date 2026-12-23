import AppKit
import CoreGraphics
import MiriCore
import QuartzCore
import SwiftUI

extension MiriDockController {
    private static let fallbackScreenFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)

    @discardableResult
    private func installContentView<Content: View>(
        _ rootView: Content,
        on panel: NSPanel,
        firstMouse: Bool = false,
        sizingOptions: NSHostingSizingOptions = [.intrinsicContentSize]
    ) -> NSHostingView<Content> {
        let hosting = firstMouse ? FirstMouseHostingView(rootView: rootView) : NSHostingView(rootView: rootView)
        // `.intrinsicContentSize` keeps `fittingSize` live without adding min/max window constraints that fight drags.
        hosting.sizingOptions = sizingOptions
        hosting.safeAreaRegions = []
        panel.contentView = hosting
        return hosting
    }

    private func wireNonKeyClickHandlers(
        on panel: InteractiveHUDPanel,
        onMouseDown: @escaping (CGPoint, CGFloat) -> Void,
        onMouseUp: @escaping () -> Void,
        onClick: @escaping (CGPoint, CGFloat) -> Bool
    ) {
        panel.onMouseDown = { [weak panel] windowPt in
            guard let height = panel?.contentView?.bounds.height else { return }
            onMouseDown(windowPt, height)
        }
        panel.onMouseUp = onMouseUp
        panel.onClick = { [weak panel] windowPt in
            guard let height = panel?.contentView?.bounds.height else { return false }
            return onClick(windowPt, height)
        }
    }

    private func ensureDockPanel() -> InteractiveHUDPanel {
        if let dockPanel { return dockPanel }
        let panel = InteractiveHUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 56),
            level: Self.dockWindowLevel)
        // Not interface text
        panel.title = "Miri Dock"
        panel.setAccessibilityIdentifier("miri.dock.panel")
        panel.dragThreshold = MiriDockGeometry.dragThreshold
        panel.onDragBegan = { [weak self] pt in self?.handleChromeDragBegan(screenPoint: pt) }
        panel.onDragChanged = { [weak self] pt in self?.handleChromeDragChanged(screenPoint: pt) }
        panel.onDragEnded = { [weak self] pt in self?.handleChromeDragEnded(screenPoint: pt) }
        wireNonKeyClickHandlers(
            on: panel,
            onMouseDown: { [weak self] pt, height in self?.handleDockMouseDown(windowPoint: pt, contentHeight: height)
            },
            onMouseUp: { [weak self] in self?.clearDockPress() },
            onClick: { [weak self] pt, height in
                self?.handleDockClick(windowPoint: pt, contentHeight: height) ?? false
            })
        panel.onScrollWheel = { [weak self] dx, dy, precise in
            self?.handleScrollWheel(deltaX: dx, deltaY: dy, hasPreciseDeltas: precise)
        }
        installContentView(MiriDockView(state: state, actions: makeActions()), on: panel, firstMouse: true)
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
        let offset = MiriDockGeometry.hiddenOffset(for: placement)
        return CGPoint(x: target.origin.x + offset.width, y: target.origin.y + offset.height)
    }

    private var currentTimingFunction: CAMediaTimingFunction {
        shouldAnimate ? DockMotion.caEaseOut : CAMediaTimingFunction(name: .easeOut)
    }

    func updatePanelPresentation(show: Bool) {
        let wasVisible = isVisible
        if isVisible != show {
            isVisible = show
        }
        if show {
            commitLatestSnapshotToView()
            if !wasVisible {
                syncViewState()
            }
            let panel = ensureDockPanel()
            guard let screen = activeScreen() else { return }
            if !wasVisible || lastPanelLayout == nil {
                guard let target = targetDockFrame(for: panel, on: screen) else { return }
                lastPanelLayout = (visibleFrame: screen.visibleFrame, placement: placement, targetFrame: target)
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
            } else if lastPanelLayout?.visibleFrame != screen.visibleFrame
                || lastPanelLayout?.placement != placement
                || (activeDockFrameAnimation == nil && !state.isDraggingDock
                    && panel.frame != lastPanelLayout?.targetFrame)
            {
                repositionDockPanel(animated: false)
            }
        } else {
            lastPanelLayout = nil
            if wasVisible, let panel = dockPanel {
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

    func repositionDockPanel(animated: Bool) {
        guard let panel = dockPanel, let screen = activeScreen(), !state.isDraggingDock else { return }
        if !animated && activeDockFrameAnimation != nil {
            pendingRepositionAfterSnap = true
            return
        }
        guard let target = targetDockFrame(for: panel, on: screen) else { return }
        lastPanelLayout = (visibleFrame: screen.visibleFrame, placement: placement, targetFrame: target)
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

    func showTooltip(_ text: String, windowIds: [Int32] = [], anchorRect: CGRect, animateEntrance: Bool = false) {
        if let captureGuard = activeCaptureGuard(),
            windowIds.isEmpty || windowIds.contains(where: { !captureGuard.allowedWindowIds.contains($0) })
        {
            hideTooltip()
            // Not interface text
            recordCaptureTaint("non-fixture window tooltip blocked during --dock capture")
            return
        }
        tooltipWindowIds = windowIds
        let panel =
            tooltipPanel
            ?? {
                let created = FloatingHUDPanel(
                    contentRect: NSRect(x: 0, y: 0, width: 180, height: 28),
                    level: Self.dockAuxiliaryWindowLevel,
                    ignoresMouseEvents: true)
                // Not interface text
                created.title = "Miri Dock Tooltip"
                created.setAccessibilityIdentifier("miri.dock.tooltip")
                tooltipPanel = created
                return created
            }()
        let hosting = installContentView(
            MiriDockTooltipView(
                text: text, placement: placement, shouldAnimate: shouldAnimate, animateEntrance: animateEntrance),
            on: panel)
        hosting.layoutSubtreeIfNeeded()
        let fitting = hosting.fittingSize
        let size = CGSize(width: min(ceil(fitting.width), 332), height: ceil(fitting.height))
        guard size.width > 0, size.height > 0 else { return }
        let origin = MiriDockGeometry.pickerOrigin(
            size: size, anchor: anchorRect, placement: placement, in: activeVisibleFrame())
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
    }

    func hideTooltip() {
        tooltipWindowIds = []
        tooltipPanel?.orderOut(nil)
    }

    func showPicker(for column: MiriDockColumn, anchorRect: CGRect) {
        let windows = column.allWindows
        if let captureGuard = activeCaptureGuard(),
            windows.isEmpty || windows.contains(where: { !captureGuard.allowedWindowIds.contains($0.id) })
        {
            closePicker(animated: false)
            // Not interface text
            recordCaptureTaint("non-fixture Stack Picker blocked during --dock capture")
            return
        }
        hideTooltip()
        pickerRowHitFrames.removeAll()
        pickerScrollClipFrame = nil
        beginOpenPicker(column: column, anchorRect: anchorRect)
        let panel =
            pickerPanel
            ?? {
                let created = InteractiveHUDPanel(
                    contentRect: NSRect(x: 0, y: 0, width: MiriDockStackPickerView.cardWidth, height: 140),
                    level: Self.dockAuxiliaryWindowLevel)
                // Not interface text
                created.title = "Miri Dock Stack Picker"
                created.setAccessibilityIdentifier("miri.dock.picker")
                wireNonKeyClickHandlers(
                    on: created,
                    onMouseDown: { [weak self] pt, height in
                        self?.handlePickerMouseDown(windowPoint: pt, contentHeight: height)
                    },
                    onMouseUp: { [weak self] in self?.clearPickerPress() },
                    onClick: { [weak self] pt, height in
                        self?.handlePickerClick(windowPoint: pt, contentHeight: height) ?? false
                    })
                pickerPanel = created
                return created
            }()
        panel.prepareToShow()
        let hosting = installContentView(
            MiriDockStackPickerView(state: state, actions: makeActions()), on: panel, firstMouse: true)
        hosting.layoutSubtreeIfNeeded()
        let size = hosting.fittingSize
        let origin = MiriDockGeometry.pickerOrigin(
            size: size, anchor: anchorRect, placement: placement, in: activeVisibleFrame())
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
    }

    func resizeOpenPickerPanel() {
        guard let panel = pickerPanel, panel.isVisible, let anchorRect = openPickerAnchorRect else { return }
        panel.contentView?.layoutSubtreeIfNeeded()
        guard let size = panel.contentView?.fittingSize, size.width > 0, size.height > 0 else { return }
        let origin = MiriDockGeometry.pickerOrigin(
            size: size, anchor: anchorRect, placement: placement, in: activeVisibleFrame())
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
    }

    func closePicker(animated: Bool = true) {
        let wasOpen = state.openPickerColumn != nil
        clearOpenPickerState()
        pickerPanel?.dismiss(
            animated: wasOpen && animated,
            duration: shouldAnimate ? DockMotion.pickerExitDuration : DockMotion.reducedFadeDuration,
            timingFunction: currentTimingFunction,
            shouldOrderOut: { [weak self] in self?.state.openPickerColumn == nil })
        if wasOpen && visibilityMode == .contextualPeek && isVisible && !isDockActive {
            scheduleAutoHide()
        }
    }

    func showMagneticOverlay() {
        guard let screen = activeScreen() else { return }
        let frame = screen.visibleFrame
        let panel =
            overlayPanel
            ?? {
                let created = FloatingHUDPanel(
                    contentRect: frame,
                    level: Self.dockWindowLevel,
                    ignoresMouseEvents: true)
                // Not interface text
                created.title = "Miri Dock Magnetic Overlay"
                created.setAccessibilityIdentifier("miri.dock.overlay")
                overlayPanel = created
                return created
            }()
        panel.prepareToShow()
        panel.setFrame(frame, display: false)
        installContentView(MagneticPocketsOverlay(state: state, visibleFrame: frame), on: panel, sizingOptions: [])
        panel.orderFrontRegardless()
        // Keep the dragged dock panel above the overlay.
        dockPanel?.orderFrontRegardless()
    }

    func dismissMagneticOverlay(animated: Bool = true) {
        overlayPanel?.dismiss(
            animated: animated,
            duration: shouldAnimate ? DockMotion.quickDuration : DockMotion.reducedFadeDuration,
            timingFunction: currentTimingFunction)
    }

    // MARK: - Screen helpers

    private func activeVisibleFrame() -> CGRect {
        activeScreen()?.visibleFrame ?? Self.fallbackScreenFrame
    }

    func activeScreen() -> NSScreen? {
        if let displayId = latestSnapshot.displayId {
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

    func cgDisplayBounds(for displayId: UInt32?) -> CGRect? {
        guard let displayId else { return nil }
        let bounds = CGDisplayBounds(displayId)
        return bounds.isEmpty ? nil : bounds
    }
}
