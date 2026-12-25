import AppKit
import MiriCore
import QuartzCore
import SwiftUI

struct CheatSheetHost {
    let isEngineRunning: () -> Bool
    let settings: () -> MiriSettings
    let shortcuts: () -> Shortcuts?
    let keyLayout: () -> KeyLayout
    let frontmostBundleID: () -> String?
    let reduceMotion: () -> Bool
    let isVoiceOverEnabled: () -> Bool
    let isRecordingShortcut: () -> Bool
    let setTransientEscape: ((() -> Void)?) -> Void
}

/// Manages the non-activating floating shortcut cheat sheet HUD for both hold-`⌃⌥` and toggle (`⌃⌥/`) triggers.
final class CheatSheetController {
    /// Stable window title matched by `verify-miri capture --cheat-sheet` across all languages.
    // Not interface text
    static let windowTitle = "Miri Shortcut Cheat Sheet"

    private let host: CheatSheetHost
    private let viewState = CheatSheetViewState()
    private var stateMachine = CheatSheetStateMachine()
    private var panel: FloatingHUDPanel?
    private var visualEffectView: NSVisualEffectView?
    private var hostingView: FirstMouseHostingView<CheatSheetView>?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?

    var isVisible: Bool { stateMachine.isVisible }
    private var shouldAnimate: Bool { host.settings().animations && !host.reduceMotion() }

    init(host: CheatSheetHost) {
        self.host = host
    }

    isolated deinit {
        teardown()
    }

    // MARK: - Triggers

    func toggle() {
        let running = host.isEngineRunning()
        let wasVisible = stateMachine.isVisible
        stateMachine.toggle(isEngineRunning: running)
        applyStateMachineTransition(wasVisible: wasVisible, animated: running)
    }

    func handleHoldEvent(visible: Bool, shift: Bool, command: Bool) {
        let wasVisible = stateMachine.isVisible
        let changed = stateMachine.handleHoldEvent(
            visible: visible,
            shift: shift,
            command: command,
            isEngineRunning: host.isEngineRunning(),
            holdEnabled: host.settings().cheatSheetHold,
            isVoiceOverEnabled: host.isVoiceOverEnabled(),
            isRecordingShortcut: host.isRecordingShortcut())
        guard changed else { return }
        applyStateMachineTransition(wasVisible: wasVisible, animated: true)
    }

    func handleEventStreamDisconnected() {
        handleHoldEvent(visible: false, shift: false, command: false)
    }

    func sync() {
        let wasVisible = stateMachine.isVisible
        let changed = stateMachine.sync(
            isEngineRunning: host.isEngineRunning(),
            holdEnabled: host.settings().cheatSheetHold,
            isVoiceOverEnabled: host.isVoiceOverEnabled(),
            isRecordingShortcut: host.isRecordingShortcut())
        if changed {
            applyStateMachineTransition(wasVisible: wasVisible, animated: false)
            return
        }
        refreshIfVisible()
    }

    func refreshIfVisible() {
        guard let currentMode = stateMachine.mode else { return }
        guard host.isEngineRunning() else {
            dismiss(animated: false)
            return
        }
        viewState.shouldAnimate = shouldAnimate
        viewState.mode = currentMode
        viewState.layout = currentLayout()
        if let panel, let visualEffectView, let hostingView {
            resizeAndCenter(panel: panel, visualEffect: visualEffectView, hostingView: hostingView)
        }
    }

    func teardown() {
        dismiss(animated: false)
        panel = nil
        visualEffectView = nil
        hostingView = nil
    }

    private func applyStateMachineTransition(wasVisible: Bool, animated: Bool) {
        guard let nextMode = stateMachine.mode else {
            dismissPanel(wasVisible: wasVisible, animated: animated)
            return
        }
        if wasVisible {
            let modeKindChanged = (viewState.mode == .toggle) != (nextMode == .toggle)
            viewState.shouldAnimate = shouldAnimate
            viewState.mode = nextMode
            panel?.ignoresMouseEvents = stateMachine.ignoresMouseEvents
            if stateMachine.needsToggleDismissHandlers {
                installToggleDismissHandlers()
            } else {
                removeToggleDismissHandlers()
            }
            if modeKindChanged, let panel, let visualEffectView, let hostingView {
                resizeAndCenter(panel: panel, visualEffect: visualEffectView, hostingView: hostingView)
            }
        } else {
            present(mode: nextMode)
        }
    }

    // MARK: - Panel creation & testing seam

    /// Builds a properly sized non-activating cheat sheet panel without ordering it on screen.
    static func makePanel(
        state: CheatSheetViewState,
        visibleFrame: CGRect? = nil,
        onDismiss: @escaping () -> Void
    ) -> (panel: FloatingHUDPanel, visualEffect: NSVisualEffectView, hostingView: FirstMouseHostingView<CheatSheetView>)
    {
        let rootView = CheatSheetView(state: state, onDismiss: onDismiss)
        let hostingView = FirstMouseHostingView(rootView: rootView)
        hostingView.safeAreaRegions = []

        let size = measuredSize(for: state, hostingView: hostingView, visibleFrame: visibleFrame)
        let bounds = NSRect(origin: .zero, size: size)

        let visualEffect = NSVisualEffectView(frame: bounds)
        visualEffect.material = .hudWindow
        visualEffect.blendingMode = .behindWindow
        visualEffect.state = .active
        visualEffect.maskImage = roundedMaskImage(cornerRadius: CheatSheetChrome.cornerRadius)
        visualEffect.autoresizingMask = [.width, .height]
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = CheatSheetChrome.cornerRadius
        visualEffect.layer?.cornerCurve = .continuous
        visualEffect.layer?.masksToBounds = true

        hostingView.frame = bounds
        hostingView.autoresizingMask = [.width, .height]
        visualEffect.addSubview(hostingView)

        let panel = FloatingHUDPanel(
            contentRect: bounds,
            level: .floating,
            isFloatingPanel: true,
            allowsKeyWindow: false,
            hasShadow: true,
            ignoresMouseEvents: false,
            collectionBehavior: [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle])
        panel.title = windowTitle
        panel.setAccessibilityIdentifier("miri.cheatsheet.panel")
        panel.contentView = visualEffect
        return (panel, visualEffect, hostingView)
    }

    // MARK: - Presentation internals

    private func present(mode nextMode: CheatSheetPresentationMode) {
        viewState.layout = currentLayout()
        viewState.mode = nextMode
        viewState.shouldAnimate = shouldAnimate

        let screen = Self.targetScreen()
        let components = ensurePanel(visibleFrame: screen?.visibleFrame)
        let panel = components.panel
        panel.ignoresMouseEvents = stateMachine.ignoresMouseEvents

        resizeAndCenter(
            panel: panel, visualEffect: components.visualEffect, hostingView: components.hostingView, screen: screen)

        if stateMachine.needsToggleDismissHandlers {
            installToggleDismissHandlers()
        } else {
            removeToggleDismissHandlers()
        }

        let animate = shouldAnimate
        panel.cancelPendingDismiss()
        if animate {
            panel.alphaValue = 0.0
            panel.orderFrontRegardless()
            panel.invalidateShadow()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = CheatSheetChrome.fadeDuration
                context.timingFunction = DockMotion.caEaseOut
                panel.animator().alphaValue = 1.0
            }
        } else {
            panel.prepareToShow()
            panel.orderFrontRegardless()
            panel.invalidateShadow()
        }
    }

    func dismiss(animated: Bool = true) {
        let wasVisible = stateMachine.dismiss()
        dismissPanel(wasVisible: wasVisible, animated: animated)
    }

    private func dismissPanel(wasVisible: Bool, animated: Bool) {
        removeToggleDismissHandlers()
        guard let panel else { return }
        panel.dismiss(
            animated: wasVisible && animated && shouldAnimate,
            duration: CheatSheetChrome.fadeDuration,
            timingFunction: DockMotion.caEaseOut,
            shouldOrderOut: { [weak self] in self?.stateMachine.isVisible == false })
    }

    private func ensurePanel(visibleFrame: CGRect?)
        -> (
            panel: FloatingHUDPanel, visualEffect: NSVisualEffectView,
            hostingView: FirstMouseHostingView<CheatSheetView>
        )
    {
        if let panel, let visualEffectView, let hostingView {
            return (panel, visualEffectView, hostingView)
        }
        let created = Self.makePanel(state: viewState, visibleFrame: visibleFrame) { [weak self] in
            self?.dismiss()
        }
        panel = created.panel
        visualEffectView = created.visualEffect
        hostingView = created.hostingView
        return created
    }

    private func currentLayout() -> CheatSheetLayout {
        guard let shortcuts = host.shortcuts() else { return .empty }
        return CheatSheetLayout.build(
            shortcuts: shortcuts,
            layout: host.keyLayout(),
            frontmostBundleID: host.frontmostBundleID())
    }

    private func resizeAndCenter(
        panel: FloatingHUDPanel,
        visualEffect: NSVisualEffectView,
        hostingView: FirstMouseHostingView<CheatSheetView>,
        screen: NSScreen? = nil
    ) {
        let activeScreen = screen ?? panel.screen ?? Self.targetScreen()
        let visibleFrame = activeScreen?.visibleFrame
        let size = Self.measuredSize(for: viewState, hostingView: hostingView, visibleFrame: visibleFrame)
        let bounds = NSRect(origin: .zero, size: size)
        visualEffect.frame = bounds
        hostingView.frame = bounds
        if let visibleFrame {
            let origin = NSPoint(
                x: round(visibleFrame.midX - size.width / 2),
                y: round(visibleFrame.midY - size.height / 2))
            panel.setFrame(NSRect(origin: origin, size: size), display: panel.isVisible)
        } else {
            panel.setContentSize(size)
            panel.center()
        }
        panel.invalidateShadow()
    }

    private static func measuredSize(
        for state: CheatSheetViewState,
        hostingView: FirstMouseHostingView<CheatSheetView>,
        visibleFrame: CGRect?
    ) -> NSSize {
        state.maxWidth = nil
        state.maxHeight = nil
        hostingView.layoutSubtreeIfNeeded()
        var size = hostingView.sizeToContent()

        if let visibleFrame {
            let maxWidth = max(320, floor(visibleFrame.width - CheatSheetChrome.screenMargin * 2))
            let maxHeight = max(240, floor(visibleFrame.height - CheatSheetChrome.screenMargin * 2))
            let needsWidthClamp = ceil(size.width) > maxWidth
            let needsHeightClamp = ceil(size.height) > maxHeight
            if needsWidthClamp || needsHeightClamp {
                state.maxWidth = needsWidthClamp ? maxWidth : nil
                state.maxHeight = needsHeightClamp ? maxHeight : nil
                hostingView.layoutSubtreeIfNeeded()
                let clamped = hostingView.sizeToContent()
                size = NSSize(
                    width: min(ceil(clamped.width), maxWidth),
                    height: min(ceil(clamped.height), maxHeight))
            } else {
                size = NSSize(width: ceil(size.width), height: ceil(size.height))
            }
        } else {
            size = NSSize(width: ceil(size.width), height: ceil(size.height))
        }
        return NSSize(width: max(1, size.width), height: max(1, size.height))
    }

    private func installToggleDismissHandlers() {
        host.setTransientEscape { [weak self] in
            self?.dismiss()
        }
        if globalMouseMonitor == nil {
            globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.dismissIfClickOutsidePanel()
                }
            }
        }
        if localMouseMonitor == nil {
            localMouseMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .rightMouseDown]
            ) { [weak self] event in
                MainActor.assumeIsolated {
                    self?.dismissIfClickOutsidePanel()
                }
                return event
            }
        }
    }

    private func removeToggleDismissHandlers() {
        host.setTransientEscape(nil)
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
            self.globalMouseMonitor = nil
        }
        if let localMouseMonitor {
            NSEvent.removeMonitor(localMouseMonitor)
            self.localMouseMonitor = nil
        }
    }

    private func dismissIfClickOutsidePanel() {
        guard stateMachine.needsToggleDismissHandlers, let panel, panel.isVisible else { return }
        if !panel.frame.contains(NSEvent.mouseLocation) {
            dismiss()
        }
    }

    private static func targetScreen() -> NSScreen? {
        NSScreen.main ?? NSScreen.screens.first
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
}
