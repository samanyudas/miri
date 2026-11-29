import AppKit
import MiriCore
import Observation
import QuartzCore

/// Drives the "Strip Uncouple & Lock" menu bar icon transition as display-synced Retina template frames.
@Observable final class MenuIconAnimator {
    private(set) var image: NSImage

    @ObservationIgnored private var targetState: MenuIconState
    @ObservationIgnored private var currentPose: MenuIconPose
    @ObservationIgnored private var activeTransition: MenuIconTransition?
    @ObservationIgnored private var transitionStart: TimeInterval = 0
    @ObservationIgnored private var displayLink: CADisplayLink?
    @ObservationIgnored private var fallbackTimer: Timer?
    @ObservationIgnored private lazy var displayLinkTarget = DisplayLinkTarget { [weak self] timestamp in
        self?.step(at: timestamp)
    }

    init(initialState: MenuIconState, reduceMotion: Bool) {
        self.targetState = initialState
        let pose = MenuIconPose.resting(for: initialState, reduceMotion: reduceMotion)
        self.currentPose = pose
        self.image = Self.render(pose: pose)
    }

    isolated deinit {
        stopDriver()
    }

    /// Transitions smoothly from the current live pose to `state`, reversing immediately if interrupted mid-flight.
    func transition(to state: MenuIconState, reduceMotion: Bool) {
        let wasSettled = activeTransition == nil
        if state == targetState, wasSettled { return }
        stopDriver()
        targetState = state

        let transition = MenuIconTransition(
            from: currentPose, to: state, reduceMotion: reduceMotion, staggerRightPane: wasSettled)
        activeTransition = transition
        transitionStart = CACurrentMediaTime()

        // Render frame 0 immediately so there is zero perceived delay on state change.
        currentPose = transition.pose(at: 0)
        image = Self.render(pose: currentPose)
        startDriver()
    }

    /// Updates the resting pose when macOS Reduce Motion changes while idle.
    func syncReduceMotion(_ reduceMotion: Bool) {
        guard activeTransition == nil else { return }
        let pose = MenuIconPose.resting(for: targetState, reduceMotion: reduceMotion)
        guard pose != currentPose else { return }
        currentPose = pose
        image = Self.render(pose: pose)
    }

    private func startDriver() {
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let link = screen.displayLink(target: displayLinkTarget, selector: #selector(DisplayLinkTarget.tick(_:)))
            link.add(to: .main, forMode: .common)
            displayLink = link
        } else {
            let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] activeTimer in
                guard let self else {
                    activeTimer.invalidate()
                    return
                }
                MainActor.assumeIsolated { self.step(at: CACurrentMediaTime()) }
            }
            timer.tolerance = 0
            RunLoop.main.add(timer, forMode: .common)
            fallbackTimer = timer
        }
    }

    private func step(at now: TimeInterval) {
        guard let transition = activeTransition else {
            stopDriver()
            return
        }
        let elapsed = now - transitionStart
        let pose = transition.pose(at: elapsed)
        currentPose = pose
        image = Self.render(pose: pose)
        if elapsed >= transition.totalDuration {
            stopDriver()
        }
    }

    private func stopDriver() {
        displayLink?.invalidate()
        displayLink = nil
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        activeTransition = nil
    }

    /// Draws the 18x18 template icon matching `assets/menubar-icon.svg` and `assets/menubar-icon-stopped.svg`.
    static func render(pose: MenuIconPose) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setAllowsAntialiasing(true)
            context.setShouldAntialias(true)
            context.interpolationQuality = .high

            // Left perspective window trapezoid: M3 5.4 L9.6 3.2 L9.6 14.8 L3 12.6 Z
            let trapezoid = CGMutablePath()
            trapezoid.move(to: CGPoint(x: 3.0, y: 5.4))
            trapezoid.addLine(to: CGPoint(x: 9.6, y: 3.2))
            trapezoid.addLine(to: CGPoint(x: 9.6, y: 14.8))
            trapezoid.addLine(to: CGPoint(x: 3.0, y: 12.6))
            trapezoid.closeSubpath()

            context.saveGState()
            context.translateBy(x: pose.leftOffset, y: 0)

            if pose.leftFillOpacity > 0.001 {
                context.saveGState()
                if pose.leftFillBlur > 0.01, pose.leftFillOpacity < 0.999 {
                    context.setShadow(
                        offset: .zero,
                        blur: pose.leftFillBlur * 1.5,
                        color: NSColor.black.withAlphaComponent(pose.leftFillOpacity * 0.65).cgColor
                    )
                }
                context.setFillColor(NSColor.black.withAlphaComponent(pose.leftFillOpacity).cgColor)
                context.addPath(trapezoid)
                context.fillPath()
                context.restoreGState()
            }

            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(pose.leftStrokeWidth)
            context.setLineJoin(.round)
            context.addPath(trapezoid)
            context.strokePath()
            context.restoreGState()

            // Right neighboring window pane: rect x=11.6 y=4.6 w=4.4 h=8.8 rx=1.3
            let rightRect = CGRect(x: 11.6, y: 4.6, width: 4.4, height: 8.8)
            let rightCenter = CGPoint(x: rightRect.midX, y: rightRect.midY)
            let rightPath = CGPath(roundedRect: rightRect, cornerWidth: 1.3, cornerHeight: 1.3, transform: nil)

            context.saveGState()
            context.translateBy(x: pose.rightOffset, y: 0)
            context.translateBy(x: rightCenter.x, y: rightCenter.y)
            context.scaleBy(x: pose.rightScale, y: pose.rightScale)
            context.translateBy(x: -rightCenter.x, y: -rightCenter.y)
            context.setFillColor(NSColor.black.withAlphaComponent(pose.rightOpacity).cgColor)
            context.addPath(rightPath)
            context.fillPath()
            context.restoreGState()

            return true
        }
        image.isTemplate = true
        return image
    }
}

private final class DisplayLinkTarget: NSObject {
    private let onTick: (TimeInterval) -> Void

    init(onTick: @escaping (TimeInterval) -> Void) {
        self.onTick = onTick
    }

    @objc func tick(_ link: CADisplayLink) {
        onTick(link.timestamp)
    }
}
