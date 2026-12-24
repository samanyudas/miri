import AppKit
import QuartzCore
import SwiftUI

/// Borderless, transparent, non-activating `NSPanel` for floating HUD overlays, guides, and dock surfaces.
class FloatingHUDPanel: NSPanel {
    private let allowsKeyWindow: Bool
    private var fadeGeneration: UInt64 = 0

    init(
        contentRect: NSRect,
        level: NSWindow.Level,
        isFloatingPanel: Bool = false,
        allowsKeyWindow: Bool = false,
        hasShadow: Bool = false,
        ignoresMouseEvents: Bool = false,
        isMovableByWindowBackground: Bool = false,
        collectionBehavior: NSWindow.CollectionBehavior = [
            .canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle,
        ]
    ) {
        self.allowsKeyWindow = allowsKeyWindow
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        self.isFloatingPanel = isFloatingPanel
        isOpaque = false
        backgroundColor = .clear
        self.hasShadow = hasShadow
        self.ignoresMouseEvents = ignoresMouseEvents
        self.level = level
        self.isMovableByWindowBackground = isMovableByWindowBackground
        becomesKeyOnlyIfNeeded = allowsKeyWindow
        self.collectionBehavior = collectionBehavior
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { allowsKeyWindow }
    override var canBecomeMain: Bool { false }

    /// Invalidates any in-flight fade-out completion without modifying `alphaValue`.
    func cancelPendingDismiss() {
        fadeGeneration &+= 1
    }

    func prepareToShow() {
        cancelPendingDismiss()
        alphaValue = 1.0
    }

    /// Fades out with generation guarding so an in-flight exit never hides a newer presentation,
    /// or orders out immediately when `animated` is false or the panel is already hidden.
    func dismiss(
        animated: Bool,
        duration: TimeInterval,
        timingFunction: CAMediaTimingFunction,
        targetFrame: CGRect? = nil,
        shouldOrderOut: (@MainActor () -> Bool)? = nil,
        onComplete: (@MainActor () -> Void)? = nil
    ) {
        fadeGeneration &+= 1
        let token = fadeGeneration
        guard animated, isVisible else {
            orderOut(nil)
            alphaValue = 1.0
            onComplete?()
            return
        }
        NSAnimationContext.runAnimationGroup(
            { context in
                context.duration = duration
                context.timingFunction = timingFunction
                if let targetFrame {
                    animator().setFrame(targetFrame, display: true)
                }
                animator().alphaValue = 0.0
            },
            completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.fadeGeneration == token else { return }
                    if shouldOrderOut?() ?? true {
                        self.orderOut(nil)
                        self.alphaValue = 1.0
                    }
                    onComplete?()
                }
            })
    }
}

extension NSHostingView {
    /// Sizes the view to its content and returns that size, so a panel made with it never cuts the content off.
    func sizeToContent() -> NSSize {
        // `fittingSize` is zero while `sizingOptions` is empty.
        sizingOptions = [.intrinsicContentSize]
        let size = fittingSize
        frame = NSRect(origin: .zero, size: size)
        return size
    }
}

/// Hosting view that accepts first-click events on a non-activating panel without initiating window moves.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}

/// Non-activating HUD panel that intercepts scroll, click, and chrome-drag events directly from AppKit so
/// interactions never drop when the panel is not key.
final class InteractiveHUDPanel: FloatingHUDPanel {
    var dragThreshold: CGFloat = 7
    var onDragBegan: ((CGPoint) -> Void)?
    var onDragChanged: ((CGPoint) -> Void)?
    var onDragEnded: ((CGPoint) -> Void)?
    var onMouseDown: ((CGPoint) -> Void)?
    var onMouseUp: (() -> Void)?
    var onClick: ((CGPoint) -> Bool)?
    var onScrollWheel: ((CGFloat, CGFloat, Bool) -> Void)?
    private var trackingMouseDownPoint: CGPoint?
    private var isForwardingDrag = false

    init(contentRect: NSRect, level: NSWindow.Level) {
        super.init(contentRect: contentRect, level: level, allowsKeyWindow: true)
    }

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
                    isForwardingDrag || hypot(screenPt.x - start.x, screenPt.y - start.y) >= dragThreshold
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
                }
                onDragEnded?(screenPt)
                // Dispatch non-drag clicks directly so non-key panels never drop SwiftUI Button clicks.
                if onClick?(event.locationInWindow) == true {
                    return
                }
            default:
                break
            }
        }
        super.sendEvent(event)
    }
}
