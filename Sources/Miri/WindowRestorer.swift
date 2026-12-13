import AppKit
import ApplicationServices
import MiriCore

/// Moves stranded windows back into view through the Accessibility API, independently of the engine.
enum WindowRestorer {
    struct Summary: Codable, Equatable {
        var checked = 0
        var moved = 0
    }

    /// Each display's visible frame in Accessibility coordinates, with the main display first.
    static func displayFrames() -> [CGRect] {
        guard let main = NSScreen.screens.first else { return [] }
        return NSScreen.screens.map { SetupProbe.axFrame(for: $0.visibleFrame, mainMaxY: main.frame.maxY) }
    }

    /// Whether Accessibility permission lets Miri inspect and move other apps' windows.
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Recovers every stranded standard window of ordinary apps. `processes` limits recovery to those processes.
    @discardableResult
    static func recover(processes: Set<pid_t>? = nil) -> Summary {
        if processes == nil { resetBrightness() }
        guard isTrusted else { return Summary() }
        let displays = displayFrames()
        var summary = Summary()
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app.processIdentifier != getpid()
            && processes?.contains(app.processIdentifier) ?? true
        {
            for window in windows(of: app.processIdentifier) {
                guard let current = frame(of: window) else { continue }
                summary.checked += 1
                guard let target = WindowRecovery.target(for: current, displays: displays) else { continue }
                if setFrame(target, of: window) { summary.moved += 1 }
            }
        }
        return summary
    }

    /// The titles of every open window belonging to `pids`. Safe to call off the main actor.
    nonisolated static func openWindowTitles(for pids: [pid_t]) -> [String] {
        guard AXIsProcessTrusted() else { return [] }
        return pids.flatMap { pid in
            let application = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(application, 0.25)
            let windows = attribute(kAXWindowsAttribute, of: application) as? [AXUIElement] ?? []
            return windows.compactMap { window in
                AXUIElementSetMessagingTimeout(window, 0.25)
                return attribute(kAXTitleAttribute, of: window) as? String
            }
        }
    }

    /// Standard windows that are neither minimized nor in native fullscreen.
    static func windows(of pid: pid_t) -> [AXUIElement] {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.25)
        guard let windows = attribute(kAXWindowsAttribute, of: application) as? [AXUIElement] else { return [] }
        return windows.filter { window in
            AXUIElementSetMessagingTimeout(window, 0.25)
            return attribute(kAXSubroleAttribute, of: window) as? String == kAXStandardWindowSubrole
                && attribute(kAXMinimizedAttribute, of: window) as? Bool != true
                && attribute("AXFullScreen", of: window) as? Bool != true
        }
    }

    static func frame(of window: AXUIElement) -> CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let position = attribute(kAXPositionAttribute, of: window), CFGetTypeID(position) == AXValueGetTypeID(),
            let extent = attribute(kAXSizeAttribute, of: window), CFGetTypeID(extent) == AXValueGetTypeID(),
            AXValueGetValue(position as! AXValue, .cgPoint, &origin),
            AXValueGetValue(extent as! AXValue, .cgSize, &size)
        else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// Sets size, then position, then size again, because an app may limit the size at the old position.
    @discardableResult
    static func setFrame(_ frame: CGRect, of window: AXUIElement) -> Bool {
        var origin = frame.origin
        var size = frame.size
        guard let position = AXValueCreate(.cgPoint, &origin), let extent = AXValueCreate(.cgSize, &size) else {
            return false
        }
        let firstSize = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, extent)
        let move = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        let secondSize = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, extent)
        return move == .success || firstSize == .success || secondSize == .success
    }

    nonisolated private static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    /// Resets WindowServer brightness on all onscreen windows to normal (`0.0`) so an abrupt engine exit or crash
    /// never leaves windows stuck dimmed. Fails silently if SkyLight is unavailable.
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
        var report = Report(trusted: AXIsProcessTrusted())
        guard report.trusted else { return report }
        let displays = WindowRestorer.displayFrames()
        guard let window = WindowRestorer.windows(of: targetPid).first,
            let original = WindowRestorer.frame(of: window)
        else {
            report.failure = String(localized: "The fixture has no standard window.")
            return report
        }
        report.original = original
        let farRight = displays.map(\.maxX).max() ?? 0
        WindowRestorer.setFrame(original.offsetBy(dx: farRight + 2000 - original.minX, dy: 0), of: window)
        report.stranded = WindowRestorer.frame(of: window)
        report.strandedNeededRecovery = report.stranded.map {
            WindowRecovery.target(for: $0, displays: displays) != nil
        }
        report.summary = WindowRestorer.recover(processes: [targetPid])
        report.recovered = WindowRestorer.frame(of: window)
        report.recoveredIsReachable = report.recovered.map { WindowRecovery.target(for: $0, displays: displays) == nil }
        return report
    }
}
