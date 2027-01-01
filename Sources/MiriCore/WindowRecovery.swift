import CoreGraphics

/// Decides where to move windows that ended up out of view, so no window stays stranded after the engine stops.
///
/// All rectangles use the Accessibility coordinate space: the origin is the top-left of the main display and y grows
/// downward.
public enum WindowRecovery {
    public struct Display: Equatable, Sendable {
        /// The whole display. A parked window can lie behind the Dock, outside `visibleFrame`.
        public var frame: CGRect
        /// The display without the menu bar and Dock.
        public var visibleFrame: CGRect

        public init(frame: CGRect, visibleFrame: CGRect) {
            self.frame = frame
            self.visibleFrame = visibleFrame
        }
    }

    public struct Summary: Codable, Equatable, Sendable {
        public var checked = 0
        public var moved = 0

        public init(checked: Int = 0, moved: Int = 0) {
            self.checked = checked
            self.moved = moved
        }
    }

    /// A window counts as reachable when at least this fraction of it is on a display.
    static let visibleFraction = 0.5
    /// Top strip of a window that must remain inside a display's visible frame so the user can drag it.
    static let titleBarHeight: CGFloat = 28
    /// Recovered windows are at most this fraction of the visible display area, like the engine's own exit cleanup.
    static let maximumFraction = 0.9

    /// The engine asks for 10 points of a hidden desktop's window to stay on its display, and macOS keeps up to 32.
    static let hiddenWindowSliver: CGFloat = 40

    /// Whether one of these windows may belong to a hidden desktop, judged by its place alone. A window of the shown
    /// desktop can lie at the same place, so `true` is a guess and `false` is certain.
    /// - Parameter windows: The frames of all windows, or `nil` when they could not be read.
    public static func mayHaveHiddenWindows(among windows: [CGRect]?, displays: [Display]) -> Bool {
        guard let windows, !displays.isEmpty else { return true }
        let frames = displays.map(\.frame)
        return frames.contains { display in
            // With a display below, the engine can park a window at a side edge, as it does with the columns out of view.
            let hasDisplayBelow = frames.contains {
                abs($0.minY - display.maxY) <= 1 && $0.minX < display.maxX && $0.maxX > display.minX
            }
            return windows.contains { window in
                let shown = window.intersection(display)
                guard !shown.isEmpty else { return false }
                return window.minY >= display.maxY - hiddenWindowSliver
                    || (hasDisplayBelow && shown.width <= hiddenWindowSliver)
            }
        }
    }

    /// Returns the frame a window should move to, or `nil` when it is already reachable.
    /// - Parameters:
    ///   - window: The window's current frame.
    ///   - displays: The connected displays. The first is the main display.
    public static func target(for window: CGRect, displays: [Display]) -> CGRect? {
        let validDisplays = displays.filter {
            !$0.visibleFrame.isNull && $0.visibleFrame.width > 0 && $0.visibleFrame.height > 0
        }
        guard !validDisplays.isEmpty, window.width > 0, window.height > 0 else { return nil }
        let visibleFrames = validDisplays.map(\.visibleFrame)
        let visible = unionArea(of: window, on: visibleFrames)
        let titleBar = CGRect(
            x: window.minX, y: window.minY,
            width: window.width, height: min(window.height, Self.titleBarHeight))
        let titleBarVisible = unionArea(of: titleBar, on: visibleFrames) > 0
        if visible >= area(window) * visibleFraction && titleBarVisible { return nil }
        // The engine parks a window where its own display holds more of it than any other display does.
        let own = validDisplays.max { area(window.intersection($0.frame)) < area(window.intersection($1.frame)) }
        let display =
            own.flatMap { area(window.intersection($0.frame)) > 0 ? $0.visibleFrame : nil } ?? visibleFrames[0]
        let size = CGSize(
            width: min(window.width, (display.width * maximumFraction).rounded(.down)),
            height: min(window.height, (display.height * maximumFraction).rounded(.down)))
        return CGRect(
            x: (display.midX - size.width / 2).rounded(), y: (display.midY - size.height / 2).rounded(),
            width: size.width, height: size.height)
    }

    /// Moves every window that is out of view back to its display, and looks again until all of them are there.
    ///
    /// One look is not enough. An app can refuse a move or apply it late, and a move that the engine asked for just
    /// before it died can still land.
    /// - Parameters:
    ///   - look: Returns the windows of each app with their frames, and `nil` for an app or a frame that gave no
    ///     answer.
    ///   - move: Asks a window to take a frame, and returns whether its app accepted.
    ///   - wait: Waits before the next look, or returns `false` when there is no time left.
    public static func rescue<Window: Hashable>(
        displays: [Display],
        look: () -> [[(window: Window, frame: CGRect?)]?],
        move: (Window, CGRect) -> Bool,
        wait: () -> Bool
    ) -> Summary {
        var checked: Set<Window> = []
        var moved: Set<Window> = []
        var isFirstLook = true
        while true {
            let apps = look()
            var allInPlace = !apps.contains { $0 == nil }
            for (window, frame) in apps.compactMap(\.self).joined() {
                guard let frame else {
                    allInPlace = false
                    continue
                }
                checked.insert(window)
                guard let target = target(for: frame, displays: displays) else { continue }
                allInPlace = false
                if move(window, target) { moved.insert(window) }
            }
            if allInPlace && !isFirstLook { break }
            isFirstLook = false
            guard wait() else { break }
        }
        return Summary(checked: checked.count, moved: moved.count)
    }

    /// Returns whether Miri should run window recovery at launch.
    /// Recovery always runs after stopping orphaned Miri engines, and also runs when the previous Miri session ended
    /// abruptly without recovering and no competing window manager is active.
    public static func shouldRecoverOnLaunch(
        stoppedOrphans: Bool, hadInterruptedSession: Bool, hasCompetingManager: Bool
    ) -> Bool {
        stoppedOrphans || (hadInterruptedSession && !hasCompetingManager)
    }

    /// Returns whether Miri should run window recovery again when a display shows another Space.
    ///
    /// Accessibility does not list the windows behind a full-screen window, so a recovery at that time misses them. An
    /// engine that runs brings them back itself.
    public static func shouldLookAgain(
        missedWindowsBehindFullScreen: Bool, engineIsRunning: Bool, isQuitting: Bool,
        hasCompetingManager: @autoclosure () -> Bool
    ) -> Bool {
        missedWindowsBehindFullScreen && !engineIsRunning && !isQuitting && !hasCompetingManager()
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
