import Foundation

/// Visual state of Miri's two-pane menu bar icon.
public enum MenuIconState: Equatable, Sendable {
    case managing
    case stopped
}

/// One frame of the menu bar icon transition.
///
/// Preserves the original solid/hollow fill, stroke widths (`1.6pt` / `1.4pt`), and right-pane opacity
/// (`0.45` / `0.30`) from `menubar-icon.svg` and `menubar-icon-stopped.svg`, while springing only the
/// horizontal movement of the two panes (`-0.5pt` / `+0.5pt`).
public struct MenuIconPose: Equatable, Sendable {
    public var leftOffset: Double
    public var leftFillOpacity: Double
    public var leftStrokeWidth: Double
    public var rightOffset: Double
    public var rightOpacity: Double

    public init(
        leftOffset: Double,
        leftFillOpacity: Double,
        leftStrokeWidth: Double,
        rightOffset: Double,
        rightOpacity: Double
    ) {
        self.leftOffset = leftOffset
        self.leftFillOpacity = leftFillOpacity
        self.leftStrokeWidth = leftStrokeWidth
        self.rightOffset = rightOffset
        self.rightOpacity = rightOpacity
    }

    public static func resting(for state: MenuIconState, reduceMotion: Bool = false) -> MenuIconPose {
        switch state {
        case .managing:
            MenuIconPose(
                leftOffset: 0,
                leftFillOpacity: 1,
                leftStrokeWidth: 1.6,
                rightOffset: 0,
                rightOpacity: 0.45
            )
        case .stopped:
            MenuIconPose(
                leftOffset: reduceMotion ? 0 : -0.5,
                leftFillOpacity: 0,
                leftStrokeWidth: 1.4,
                rightOffset: reduceMotion ? 0 : 0.5,
                rightOpacity: 0.30
            )
        }
    }
}

/// Exact analytical damped harmonic oscillator (`dampingRatio` + `response` in Apple's spring parameterization).
///
/// Preserves velocity across target changes so rapid toggles reverse smoothly without a velocity jump.
struct SpringChannel: Equatable, Sendable {
    var value: Double
    var velocity: Double = 0

    mutating func step(to target: Double, dt: Double, response: Double, dampingRatio: Double) -> Bool {
        guard dt > 0 else { return isSettled(at: target) }
        let omega = (2 * Double.pi) / max(response, 0.01)
        let x0 = value - target
        let v0 = velocity

        let x: Double
        let v: Double
        if dampingRatio >= 1 {
            // Critically damped: smooth deceleration with zero overshoot.
            let decay = exp(-omega * dt)
            let c2 = v0 + omega * x0
            x = (x0 + c2 * dt) * decay
            v = (v0 - omega * c2 * dt) * decay
        } else {
            // Underdamped: physical spring overshoot and settle.
            let omegaD = omega * sqrt(1 - dampingRatio * dampingRatio)
            let decay = exp(-dampingRatio * omega * dt)
            let a = x0
            let b = (v0 + dampingRatio * omega * x0) / omegaD
            let cosT = cos(omegaD * dt)
            let sinT = sin(omegaD * dt)
            x = decay * (a * cosT + b * sinT)
            v =
                decay
                * ((b * omegaD - a * dampingRatio * omega) * cosT - (a * omegaD + b * dampingRatio * omega) * sinT)
        }

        value = target + x
        velocity = v
        if isSettled(at: target) {
            value = target
            velocity = 0
            return true
        }
        return false
    }

    func isSettled(at target: Double) -> Bool {
        abs(value - target) < 0.001 && abs(velocity) < 0.005
    }
}

/// Velocity-preserving spring simulation for Miri's menu bar icon.
///
/// The two panes move with underdamped springs on Stop and Start, while fill opacity and stroke weight
/// crossfade cleanly without scaling.
public struct MenuIconSpringSimulation: Equatable, Sendable {
    public private(set) var target: MenuIconState
    public private(set) var reduceMotion: Bool
    public private(set) var isSettled: Bool

    private var leftOffset: SpringChannel
    private var leftFillOpacity: SpringChannel
    private var leftStrokeWidth: SpringChannel
    private var rightOffset: SpringChannel
    private var rightOpacity: SpringChannel
    private var rightStaggerRemaining: Double = 0

    public init(initialState: MenuIconState, reduceMotion: Bool) {
        self.target = initialState
        self.reduceMotion = reduceMotion
        self.isSettled = true
        let pose = MenuIconPose.resting(for: initialState, reduceMotion: reduceMotion)
        self.leftOffset = SpringChannel(value: pose.leftOffset)
        self.leftFillOpacity = SpringChannel(value: pose.leftFillOpacity)
        self.leftStrokeWidth = SpringChannel(value: pose.leftStrokeWidth)
        self.rightOffset = SpringChannel(value: pose.rightOffset)
        self.rightOpacity = SpringChannel(value: pose.rightOpacity)
    }

    public var pose: MenuIconPose {
        MenuIconPose(
            leftOffset: leftOffset.value,
            leftFillOpacity: min(max(leftFillOpacity.value, 0), 1),
            leftStrokeWidth: leftStrokeWidth.value,
            rightOffset: rightOffset.value,
            rightOpacity: min(max(rightOpacity.value, 0), 1)
        )
    }

    /// Retargets the simulation while keeping every channel's current position and velocity.
    public mutating func setTarget(_ state: MenuIconState, reduceMotion: Bool) {
        let wasSettled = isSettled
        if state == target, reduceMotion == self.reduceMotion, wasSettled { return }
        target = state
        self.reduceMotion = reduceMotion
        isSettled = false
        // Stagger only when starting from rest so mid-flight reversals keep the right pane moving immediately.
        rightStaggerRemaining = (reduceMotion || !wasSettled) ? 0 : (state == .stopped ? 0.025 : 0.030)
        if reduceMotion {
            leftOffset = SpringChannel(value: 0)
            leftStrokeWidth = SpringChannel(value: MenuIconPose.resting(for: state, reduceMotion: true).leftStrokeWidth)
            rightOffset = SpringChannel(value: 0)
        }
    }

    /// Snaps resting geometry when Reduce Motion changes while idle.
    public mutating func syncReduceMotion(_ reduceMotion: Bool) {
        guard isSettled, reduceMotion != self.reduceMotion else { return }
        self = MenuIconSpringSimulation(initialState: target, reduceMotion: reduceMotion)
    }

    /// Advances the spring physics by `dt` seconds. Returns `true` when all channels have settled.
    @discardableResult
    public mutating func advance(by dt: Double) -> Bool {
        guard !isSettled, dt > 0 else { return isSettled }
        let goal = MenuIconPose.resting(for: target, reduceMotion: reduceMotion)

        if reduceMotion {
            let s1 = leftFillOpacity.step(to: goal.leftFillOpacity, dt: dt, response: 0.18, dampingRatio: 1.0)
            let s2 = rightOpacity.step(to: goal.rightOpacity, dt: dt, response: 0.18, dampingRatio: 1.0)
            isSettled = s1 && s2
            return isSettled
        }

        let isStopping = target == .stopped
        let moveResponse = isStopping ? 0.34 : 0.36
        let moveDamping = isStopping ? 0.58 : 0.52
        let fadeResponse = isStopping ? 0.20 : 0.24

        let s1 = leftOffset.step(to: goal.leftOffset, dt: dt, response: moveResponse, dampingRatio: moveDamping)
        let s2 = leftFillOpacity.step(to: goal.leftFillOpacity, dt: dt, response: fadeResponse, dampingRatio: 1.0)
        let s3 = leftStrokeWidth.step(to: goal.leftStrokeWidth, dt: dt, response: fadeResponse, dampingRatio: 1.0)

        let rightDt: Double
        if rightStaggerRemaining > 0 {
            if dt <= rightStaggerRemaining {
                rightStaggerRemaining -= dt
                rightDt = 0
            } else {
                rightDt = dt - rightStaggerRemaining
                rightStaggerRemaining = 0
            }
        } else {
            rightDt = dt
        }

        let s4: Bool
        let s5: Bool
        if rightDt > 0 {
            s4 = rightOffset.step(to: goal.rightOffset, dt: rightDt, response: moveResponse, dampingRatio: moveDamping)
            s5 = rightOpacity.step(to: goal.rightOpacity, dt: rightDt, response: fadeResponse, dampingRatio: 1.0)
        } else {
            s4 = false
            s5 = false
        }

        isSettled = s1 && s2 && s3 && s4 && s5
        return isSettled
    }
}
