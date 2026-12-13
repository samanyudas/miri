import AppKit
import MiriCore

/// Moves stranded windows back into view through the Accessibility API, independently of the engine.
enum WindowRestorer {
    struct Summary: Codable, Equatable {
        var checked = 0
        var moved = 0
    }

    static var isTrusted: Bool { AccessibilityWindows.isTrusted }

    nonisolated static func openWindowTitles(for pids: [pid_t]) -> [String] {
        AccessibilityWindows.openWindowTitles(for: pids)
    }

    /// Recovers every stranded standard window of ordinary apps. `processes` limits recovery to those processes.
    @discardableResult
    static func recover(processes: Set<pid_t>? = nil, resetBrightness: Bool = true) -> Summary {
        if resetBrightness { self.resetBrightness() }
        guard AccessibilityWindows.isTrusted else { return Summary() }
        let displays = AccessibilityWindows.displayVisibleFrames()
        var summary = Summary()
        for app in AccessibilityWindows.regularApplications(matching: processes) {
            for window in AccessibilityWindows.standardWindows(of: app.processIdentifier) {
                guard let current = AccessibilityWindows.frame(of: window) else { continue }
                summary.checked += 1
                guard let target = WindowRecovery.target(for: current, displays: displays) else { continue }
                if AccessibilityWindows.setFrame(target, of: window) { summary.moved += 1 }
            }
        }
        return summary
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

/// Strands one window of a test fixture off-screen, recovers it, and reports the frames. It touches no other app.
enum RecoverySelftest {
    struct Report: Encodable {
        let schemaVersion = 1
        let trusted: Bool
        var original: CGRect?
        var stranded: CGRect?
        var strandedNeededRecovery: Bool?
        var recovered: CGRect?
        var recoveredIsReachable: Bool?
        var summary: WindowRestorer.Summary?
        var failure: String?
    }

    static func run(targetPid: pid_t) -> Report {
        var report = Report(trusted: AccessibilityWindows.isTrusted)
        guard report.trusted else { return report }
        let displays = AccessibilityWindows.displayVisibleFrames()
        guard let window = AccessibilityWindows.standardWindows(of: targetPid).first,
            let original = AccessibilityWindows.frame(of: window)
        else {
            report.failure = String(localized: "The fixture has no standard window.")
            return report
        }
        report.original = original
        let farRight = displays.map(\.maxX).max() ?? 0
        AccessibilityWindows.setFrame(original.offsetBy(dx: farRight + 2000 - original.minX, dy: 0), of: window)
        report.stranded = AccessibilityWindows.frame(of: window)
        report.strandedNeededRecovery = report.stranded.map {
            WindowRecovery.target(for: $0, displays: displays) != nil
        }
        report.summary = WindowRestorer.recover(processes: [targetPid], resetBrightness: false)
        report.recovered = AccessibilityWindows.frame(of: window)
        report.recoveredIsReachable = report.recovered.map { WindowRecovery.target(for: $0, displays: displays) == nil }
        return report
    }
}
