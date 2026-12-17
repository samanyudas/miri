import CoreGraphics

/// Decides where to move windows that ended up out of view, so no window stays stranded after the engine stops.
///
/// All rectangles use the Accessibility coordinate space: the origin is the top-left of the main display and y grows
/// downward.
public enum WindowRecovery {
    /// A window counts as reachable when at least this fraction of it is on a display.
    static let visibleFraction = 0.5
    /// Top strip of a window that must remain inside a display's visible frame so the user can drag it.
    static let titleBarHeight: CGFloat = 28
    /// Recovered windows are at most this fraction of the visible display area, like the engine's own exit cleanup.
    static let maximumFraction = 0.9

    /// Returns the frame a window should move to, or `nil` when it is already reachable.
    /// - Parameters:
    ///   - window: The window's current frame.
    ///   - displays: Each display's visible frame, without the menu bar and Dock. The first is the main display.
    public static func target(for window: CGRect, displays: [CGRect]) -> CGRect? {
        let validDisplays = displays.filter { !$0.isNull && $0.width > 0 && $0.height > 0 }
        guard !validDisplays.isEmpty, window.width > 0, window.height > 0 else { return nil }
        let visible = unionArea(of: window, on: validDisplays)
        let titleBar = CGRect(
            x: window.minX, y: window.minY,
            width: window.width, height: min(window.height, Self.titleBarHeight))
        let titleBarVisible = unionArea(of: titleBar, on: validDisplays) > 0
        if visible >= area(window) * visibleFraction && titleBarVisible { return nil }
        let center = CGPoint(x: window.midX, y: window.midY)
        let display =
            validDisplays.first { $0.contains(center) }
            ?? validDisplays.max { area(window.intersection($0)) < area(window.intersection($1)) }
            .flatMap { area(window.intersection($0)) > 0 ? $0 : nil }
            ?? validDisplays[0]
        let size = CGSize(
            width: min(window.width, (display.width * maximumFraction).rounded(.down)),
            height: min(window.height, (display.height * maximumFraction).rounded(.down)))
        return CGRect(
            x: (display.midX - size.width / 2).rounded(), y: (display.midY - size.height / 2).rounded(),
            width: size.width, height: size.height)
    }

    /// Returns whether Miri should run window recovery at launch.
    /// Recovery always runs after stopping orphaned Miri engines, and also runs when the previous Miri session ended
    /// abruptly without recovering and no competing window manager is active.
    public static func shouldRecoverOnLaunch(
        stoppedOrphans: Bool, hadInterruptedSession: Bool, hasCompetingManager: Bool
    ) -> Bool {
        stoppedOrphans || (hadInterruptedSession && !hasCompetingManager)
    }

    private static func unionArea(of rect: CGRect, on displays: [CGRect]) -> Double {
        let intersections = displays.compactMap { display -> CGRect? in
            let overlap = rect.intersection(display)
            guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { return nil }
            return overlap
        }
        guard !intersections.isEmpty else { return 0 }
        if intersections.count == 1 { return area(intersections[0]) }

        let xs = Array(Set(intersections.flatMap { [$0.minX, $0.maxX] })).sorted()
        var total = 0.0
        for index in 0..<(xs.count - 1) {
            let x0 = xs[index]
            let x1 = xs[index + 1]
            let dx = Double(x1 - x0)
            guard dx > 0 else { continue }
            let yIntervals =
                intersections
                .filter { $0.minX <= x0 && $0.maxX >= x1 }
                .map { (min: Double($0.minY), max: Double($0.maxY)) }
                .sorted { $0.min < $1.min }
            var coveredY = 0.0
            var currentMin = -Double.infinity
            var currentMax = -Double.infinity
            for interval in yIntervals {
                if interval.min > currentMax {
                    if currentMax > currentMin {
                        coveredY += currentMax - currentMin
                    }
                    currentMin = interval.min
                    currentMax = interval.max
                } else if interval.max > currentMax {
                    currentMax = interval.max
                }
            }
            if currentMax > currentMin {
                coveredY += currentMax - currentMin
            }
            total += dx * coveredY
        }
        return total
    }

    private static func area(_ rect: CGRect) -> Double {
        rect.isNull ? 0 : Double(rect.width * rect.height)
    }
}
