import AppKit
import MiriCore

/// Moves stranded windows back into view through the Accessibility API, independently of the engine.
enum WindowRestorer {
    private static let lookInterval: TimeInterval = 0.1
    /// An app that hangs must not hold up Stop or Quit for longer.
    private static let patience: Duration = .seconds(1)

    /// Whether the last recovery ran while a display showed a full-screen window. Accessibility does not list the
    /// windows behind it, so some can still be in the corner of their display.
    static var missedWindowsBehindFullScreen = false

    @discardableResult
    static func recover(processes: Set<pid_t>? = nil, resetBrightness: Bool = true) -> WindowRecovery.Summary {
        if resetBrightness { self.resetBrightness() }
        guard AccessibilityWindows.isTrusted else { return .init() }
        missedWindowsBehindFullScreen = false
        let apps = AccessibilityWindows.regularApplications(matching: processes).map(\.processIdentifier)
        let deadline = ContinuousClock.now + patience
        return WindowRecovery.rescue(
            displays: AccessibilityWindows.displays(),
            look: {
                apps.map { app in
                    guard let windows = AccessibilityWindows.windowsIfAnswered(of: app) else { return nil }
                    if windows.contains(where: AccessibilityWindows.isFullScreen) {
                        missedWindowsBehindFullScreen = true
                    }
                    return windows.filter(AccessibilityWindows.isStandard)
                        .map { ($0, AccessibilityWindows.frame(of: $0)) }
                }
            },
            move: { AccessibilityWindows.setFrame($1, of: $0) },
            wait: {
                guard ContinuousClock.now < deadline else { return false }
                Thread.sleep(forTimeInterval: lookInterval)
                return true
            })
    }

    /// Resets WindowServer brightness on all onscreen windows to normal (`0.0`) so an abrupt engine exit or crash
    /// never leaves windows stuck dimmed. Fails silently if SkyLight is unavailable (ADR 0002).
    static func resetBrightness() {
        typealias MainConnectionFn = @convention(c) () -> Int32
        typealias SetBrightnessFn = @convention(c) (Int32, UnsafePointer<UInt32>, UnsafePointer<Float>, Int) -> Int32
        let path = "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"  // Not interface text
        guard let handle = dlopen(path, RTLD_LAZY) else {
            return
        }
        defer { dlclose(handle) }
        guard let mainConnSym = dlsym(handle, "SLSMainConnectionID"),  // Not interface text
            let setBrightnessSym = dlsym(handle, "SLSSetWindowListBrightness")  // Not interface text
        else { return }
        let mainConnection = unsafeBitCast(mainConnSym, to: MainConnectionFn.self)
        let setBrightness = unsafeBitCast(setBrightnessSym, to: SetBrightnessFn.self)
        guard
            let list = CGWindowListCopyWindowInfo(
                [.optionAll, .excludeDesktopElements], kCGNullWindowID
            ) as? [[String: Any]]
        else { return }
        let windowIDs: [UInt32] = list.compactMap { entry in
            entry[kCGWindowNumber as String] as? UInt32
        }
        guard !windowIDs.isEmpty else { return }
        let levels = [Float](repeating: 0.0, count: windowIDs.count)
        let cid = mainConnection()
        windowIDs.withUnsafeBufferPointer { idsPtr in
            levels.withUnsafeBufferPointer { levelsPtr in
                guard let idsBase = idsPtr.baseAddress, let levelsBase = levelsPtr.baseAddress else { return }
                _ = setBrightness(cid, idsBase, levelsBase, windowIDs.count)
            }
        }
    }
}
