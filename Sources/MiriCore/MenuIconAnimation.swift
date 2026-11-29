import Foundation

/// Visual state of Miri's two-pane menu bar icon.
public enum MenuIconState: Equatable, Sendable {
    case managing
    case stopped
}

/// One frame of the "Strip Uncouple & Lock" menu bar icon transition.
public struct MenuIconPose: Equatable, Sendable {
    public var leftOffset: Double
    public var leftFillOpacity: Double
    public var leftFillBlur: Double
    public var leftStrokeWidth: Double
    public var rightOffset: Double
    public var rightScale: Double
    public var rightOpacity: Double

    public init(
        leftOffset: Double,
        leftFillOpacity: Double,
        leftFillBlur: Double,
        leftStrokeWidth: Double,
        rightOffset: Double,
        rightScale: Double,
        rightOpacity: Double
    ) {
        self.leftOffset = leftOffset
        self.leftFillOpacity = leftFillOpacity
        self.leftFillBlur = leftFillBlur
        self.leftStrokeWidth = leftStrokeWidth
        self.rightOffset = rightOffset
        self.rightScale = rightScale
        self.rightOpacity = rightOpacity
    }

    /// Resting pose for a state. Under Reduce Motion, panes stay in place and only fill/opacity change.
    public static func resting(for state: MenuIconState, reduceMotion: Bool = false) -> MenuIconPose {
        switch state {
        case .managing:
            MenuIconPose(
                leftOffset: 0,
                leftFillOpacity: 1,
                leftFillBlur: 0,
                leftStrokeWidth: 1.6,
                rightOffset: 0,
                rightScale: 1,
                rightOpacity: 0.45
            )
        case .stopped:
            MenuIconPose(
                leftOffset: reduceMotion ? 0 : -0.55,
                leftFillOpacity: 0,
                leftFillBlur: reduceMotion ? 0 : 0.6,
                leftStrokeWidth: 1.4,
                rightOffset: reduceMotion ? 0 : 0.85,
                rightScale: reduceMotion ? 1 : 0.93,
                rightOpacity: 0.30
            )
        }
    }
}

/// Interruptible, state-driven "Strip Uncouple & Lock" transition between `MenuIconPose` values.
///
/// Uses asymmetric stop/start timing (190 ms stop, 240 ms start) with `cubic-bezier(0.23, 1, 0.32, 1)` ease-out
/// and a short right-pane stagger when starting from rest. Mid-flight reversals skip the stagger so both panes
/// keep moving immediately from their live positions.
public struct MenuIconTransition: Equatable, Sendable {
    public let from: MenuIconPose
    public let to: MenuIconPose
    public let target: MenuIconState
    public let reduceMotion: Bool
    public let staggerRightPane: Bool

    public init(
        from: MenuIconPose,
        to target: MenuIconState,
        reduceMotion: Bool,
        staggerRightPane: Bool = true
    ) {
        self.from = from
        self.to = MenuIconPose.resting(for: target, reduceMotion: reduceMotion)
        self.target = target
        self.reduceMotion = reduceMotion
        self.staggerRightPane = staggerRightPane && !reduceMotion
    }

    /// Total time in seconds until every animated channel settles.
    public var totalDuration: Double {
        if reduceMotion { return 0.16 }
        let rightDelay = staggerRightPane ? (target == .stopped ? 0.025 : 0.030) : 0
        let moveDuration = target == .stopped ? 0.190 : 0.240
        return moveDuration + rightDelay
    }

    /// Evaluates the pose at `elapsed` seconds since the transition started.
    public func pose(at elapsed: Double) -> MenuIconPose {
        if elapsed <= 0 {
            if reduceMotion {
                return MenuIconPose(
                    leftOffset: 0,
                    leftFillOpacity: from.leftFillOpacity,
                    leftFillBlur: 0,
                    leftStrokeWidth: to.leftStrokeWidth,
                    rightOffset: 0,
                    rightScale: 1,
                    rightOpacity: from.rightOpacity
                )
            }
            return from
        }
        if elapsed >= totalDuration { return to }

        if reduceMotion {
            let t = Self.ease.value(at: elapsed / 0.16)
            return MenuIconPose(
                leftOffset: 0,
                leftFillOpacity: Self.lerp(from.leftFillOpacity, to.leftFillOpacity, t),
                leftFillBlur: 0,
                leftStrokeWidth: to.leftStrokeWidth,
                rightOffset: 0,
                rightScale: 1,
                rightOpacity: Self.lerp(from.rightOpacity, to.rightOpacity, t)
            )
        }

        let isStopping = target == .stopped
        let leftMoveDuration = isStopping ? 0.190 : 0.240
        let leftFillDuration = isStopping ? 0.170 : 0.200
        let rightDelay = staggerRightPane ? (isStopping ? 0.025 : 0.030) : 0
        let rightMoveDuration = isStopping ? 0.190 : 0.240
        let rightFadeDuration = isStopping ? 0.170 : 0.210

        let leftMoveT = Self.channelProgress(elapsed: elapsed, delay: 0, duration: leftMoveDuration)
        let leftFillT = Self.channelProgress(elapsed: elapsed, delay: 0, duration: leftFillDuration)
        let rightMoveT = Self.channelProgress(elapsed: elapsed, delay: rightDelay, duration: rightMoveDuration)
        let rightFadeT = Self.channelProgress(elapsed: elapsed, delay: rightDelay, duration: rightFadeDuration)

        return MenuIconPose(
            leftOffset: Self.lerp(from.leftOffset, to.leftOffset, leftMoveT),
            leftFillOpacity: Self.lerp(from.leftFillOpacity, to.leftFillOpacity, leftFillT),
            leftFillBlur: Self.lerp(from.leftFillBlur, to.leftFillBlur, leftFillT),
            leftStrokeWidth: Self.lerp(from.leftStrokeWidth, to.leftStrokeWidth, leftFillT),
            rightOffset: Self.lerp(from.rightOffset, to.rightOffset, rightMoveT),
            rightScale: Self.lerp(from.rightScale, to.rightScale, rightMoveT),
            rightOpacity: Self.lerp(from.rightOpacity, to.rightOpacity, rightFadeT)
        )
    }

    private static let easeOut = CubicBezier(x1: 0.23, y1: 1, x2: 0.32, y2: 1)
    private static let ease = CubicBezier(x1: 0.25, y1: 0.1, x2: 0.25, y2: 1)

    private static func channelProgress(elapsed: Double, delay: Double, duration: Double) -> Double {
        let raw = (elapsed - delay) / duration
        if raw <= 0 { return 0 }
        if raw >= 1 { return 1 }
        return easeOut.value(at: raw)
    }

    private static func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double {
        a + (b - a) * t
    }
}

/// Unit cubic Bezier timing curve matching CSS `cubic-bezier(x1, y1, x2, y2)`.
struct CubicBezier: Sendable {
    let x1: Double
    let y1: Double
    let x2: Double
    let y2: Double

    func value(at x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        var u = x
        for _ in 0..<6 {
            let err = sampleX(u) - x
            if abs(err) < 1e-6 { break }
            let dx = slopeX(u)
            if abs(dx) < 1e-6 { break }
            u = min(max(u - err / dx, 0), 1)
        }
        if abs(sampleX(u) - x) > 1e-4 {
            var lo = 0.0
            var hi = 1.0
            u = x
            for _ in 0..<16 {
                let cx = sampleX(u)
                if abs(cx - x) < 1e-6 { break }
                if cx < x { lo = u } else { hi = u }
                u = (lo + hi) * 0.5
            }
        }
        return sampleY(u)
    }

    private func sampleX(_ u: Double) -> Double {
        (((1 - 3 * x2 + 3 * x1) * u + (3 * x2 - 6 * x1)) * u + 3 * x1) * u
    }

    private func slopeX(_ u: Double) -> Double {
        (3 * (1 - 3 * x2 + 3 * x1) * u + 2 * (3 * x2 - 6 * x1)) * u + 3 * x1
    }

    private func sampleY(_ u: Double) -> Double {
        (((1 - 3 * y2 + 3 * y1) * u + (3 * y2 - 6 * y1)) * u + 3 * y1) * u
    }
}
