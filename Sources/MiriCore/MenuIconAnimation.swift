import Foundation

/// Visual state of Miri's two-pane menu bar icon.
public enum MenuIconState: Equatable, Sendable {
    case managing
    case stopped
}

/// One frame of the "Strip Uncouple & Lock" menu bar icon.
///
/// Resting offsets sit on half-point (`0.5pt` = `1px` at `@2x`) boundaries with symmetric travel (`-0.5pt` / `+0.5pt`)
/// so the icon stays optically centered and pixel-crisp at 18x18pt while keeping a constant `1.5pt` stroke weight.
public struct MenuIconPose: Equatable, Sendable {
    public var leftOffset: Double
    public var leftScale: Double
    public var leftFillOpacity: Double
    public var leftFillScale: Double
    public var leftStrokeWidth: Double
    public var rightOffset: Double
    public var rightScale: Double
    public var rightOpacity: Double

    public init(
        leftOffset: Double,
        leftScale: Double,
        leftFillOpacity: Double,
        leftFillScale: Double,
        leftStrokeWidth: Double,
        rightOffset: Double,
        rightScale: Double,
        rightOpacity: Double
    ) {
        self.leftOffset = leftOffset
        self.leftScale = leftScale
        self.leftFillOpacity = leftFillOpacity
        self.leftFillScale = leftFillScale
        self.leftStrokeWidth = leftStrokeWidth
        self.rightOffset = rightOffset
        self.rightScale = rightScale
        self.rightOpacity = rightOpacity
    }

    public static func resting(for state: MenuIconState, reduceMotion: Bool = false) -> MenuIconPose {
        switch state {
        case .managing:
            MenuIconPose(
                leftOffset: 0,
                leftScale: 1,
                leftFillOpacity: 1,
                leftFillScale: 1,
                leftStrokeWidth: 1.5,
                rightOffset: 0,
                rightScale: 1,
                rightOpacity: 0.45
            )
        case .stopped:
            MenuIconPose(
                leftOffset: reduceMotion ? 0 : -0.5,
                leftScale: reduceMotion ? 1 : 0.94,
                leftFillOpacity: 0,
                leftFillScale: reduceMotion ? 1 : 0.78,
                leftStrokeWidth: 1.5,
                rightOffset: reduceMotion ? 0 : 0.5,
                rightScale: reduceMotion ? 1 : 0.88,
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
            // Underdamped: lively physical spring overshoot and settle.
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
/// Both Stop and Start use underdamped springs on pane position and scale so the uncouple and lock feel
/// physically springy at 18x18pt, while opacity remains critically damped.
public struct MenuIconSpringSimulation: Equatable, Sendable {
    public private(set) var target: MenuIconState
    public private(set) var reduceMotion: Bool
    public private(set) var isSettled: Bool

    private var leftOffset: SpringChannel
    private var leftScale: SpringChannel
    private var leftFillOpacity: SpringChannel
    private var leftFillScale: SpringChannel
    private var rightOffset: SpringChannel
    private var rightScale: SpringChannel
    private var rightOpacity: SpringChannel
    private var rightStaggerRemaining: Double = 0

    public init(initialState: MenuIconState, reduceMotion: Bool) {
        self.target = initialState
        self.reduceMotion = reduceMotion
        self.isSettled = true
        let pose = MenuIconPose.resting(for: initialState, reduceMotion: reduceMotion)
        self.leftOffset = SpringChannel(value: pose.leftOffset)
        self.leftScale = SpringChannel(value: pose.leftScale)
        self.leftFillOpacity = SpringChannel(value: pose.leftFillOpacity)
        self.leftFillScale = SpringChannel(value: pose.leftFillScale)
        self.rightOffset = SpringChannel(value: pose.rightOffset)
        self.rightScale = SpringChannel(value: pose.rightScale)
        self.rightOpacity = SpringChannel(value: pose.rightOpacity)
    }

    public var pose: MenuIconPose {
        MenuIconPose(
            leftOffset: leftOffset.value,
            leftScale: leftScale.value,
            leftFillOpacity: min(max(leftFillOpacity.value, 0), 1),
            leftFillScale: leftFillScale.value,
            leftStrokeWidth: 1.5,
            rightOffset: rightOffset.value,
            rightScale: rightScale.value,
            rightOpacity: min(max(rightOpacity.value, 0), 1)
        )
    }

    /// Retargets the simulation while keeping every channel's current position and velocity.
    public mutating func setTarget(_ state: MenuIconState, reduceMotion: Bool) {
        let wasSettledAtTarget = state == target && reduceMotion == self.reduceMotion && isSettled
        if wasSettledAtTarget { return }
        target = state
        self.reduceMotion = reduceMotion
        isSettled = false
        rightStaggerRemaining = reduceMotion ? 0 : (state == .stopped ? 0.025 : 0.030)
        if reduceMotion {
            leftOffset = SpringChannel(value: 0)
            leftScale = SpringChannel(value: 1)
            leftFillScale = SpringChannel(value: 1)
            rightOffset = SpringChannel(value: 0)
            rightScale = SpringChannel(value: 1)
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
        let fillScaleResponse = isStopping ? 0.30 : 0.34
        let fillScaleDamping = isStopping ? 0.60 : 0.55
        let fadeResponse = isStopping ? 0.20 : 0.24

        let s1 = leftOffset.step(to: goal.leftOffset, dt: dt, response: moveResponse, dampingRatio: moveDamping)
        let s2 = leftScale.step(to: goal.leftScale, dt: dt, response: moveResponse, dampingRatio: moveDamping)
        let s3 = leftFillOpacity.step(to: goal.leftFillOpacity, dt: dt, response: fadeResponse, dampingRatio: 1.0)
        let s4 = leftFillScale.step(
            to: goal.leftFillScale, dt: dt, response: fillScaleResponse, dampingRatio: fillScaleDamping)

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

        let s5: Bool
        let s6: Bool
        let s7: Bool
        if rightDt > 0 {
            s5 = rightOffset.step(to: goal.rightOffset, dt: rightDt, response: moveResponse, dampingRatio: moveDamping)
            s6 = rightScale.step(
                to: goal.rightScale, dt: rightDt, response: moveResponse + 0.02, dampingRatio: moveDamping - 0.02)
            s7 = rightOpacity.step(to: goal.rightOpacity, dt: rightDt, response: fadeResponse, dampingRatio: 1.0)
        } else {
            s5 = false
            s6 = false
            s7 = false
        }

        isSettled = s1 && s2 && s3 && s4 && s5 && s6 && s7
        return isSettled
    }
}
