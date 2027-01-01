import AppKit
import ApplicationServices
import MiriCore

// Not interface text
@_silgen_name("_AXUIElementGetWindow")
nonisolated private func axUIElementGetWindow(
    _ element: AXUIElement, _ out: UnsafeMutablePointer<CGWindowID>
) -> AXError

// Not interface text
@_silgen_name("CGDisplayCreateUUIDFromDisplayID")
nonisolated private func cgDisplayCreateUUIDFromDisplayID(_ display: CGDirectDisplayID) -> Unmanaged<CFUUID>?

/// Shared Accessibility window inspection, frame conversion, and display-ID lookup.
enum AccessibilityWindows {
    private nonisolated static let messagingTimeout: Float = 0.25

    nonisolated static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Converts an AppKit (bottom-left origin) rectangle to Accessibility (top-left of main display) coordinates.
    nonisolated static func axFrame(for frame: CGRect, mainMaxY: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: mainMaxY - frame.maxY, width: frame.width, height: frame.height)
    }

    /// The displays in Accessibility coordinates, with the main display first.
    static func displays() -> [WindowRecovery.Display] {
        guard let main = NSScreen.screens.first else { return [] }
        return NSScreen.screens.map {
            WindowRecovery.Display(
                frame: axFrame(for: $0.frame, mainMaxY: main.frame.maxY),
                visibleFrame: axFrame(for: $0.visibleFrame, mainMaxY: main.frame.maxY))
        }
    }

    static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        // Not interface text
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) }
    }

    private static func displayUUID(for id: CGDirectDisplayID) -> String? {
        guard id != 0, let cfUUID = cgDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, cfUUID) as String
    }

    static func connectedDisplays() -> [ConnectedDisplay] {
        let mainMaxY = NSScreen.screens.first?.frame.maxY ?? 0
        return NSScreen.screens.map { screen in
            let id = displayID(for: screen) ?? 0
            let frame = axFrame(for: screen.frame, mainMaxY: mainMaxY)
            return ConnectedDisplay(
                name: screen.localizedName,
                uuid: displayUUID(for: id),
                minX: frame.minX,
                minY: frame.minY,
                id: id)
        }
    }

    static func regularApplications(matching processes: Set<pid_t>? = nil) -> [NSRunningApplication] {
        let ownPID = getpid()
        return NSWorkspace.shared.runningApplications.filter { app in
            app.activationPolicy == .regular
                && app.processIdentifier != ownPID
                && (processes?.contains(app.processIdentifier) ?? true)
        }
    }

    /// All AX windows of `pid`, with `messagingTimeout` applied to both the application and every window element
    /// so a hung app cannot stall window enumeration or attribute reads.
    nonisolated static func windows(of pid: pid_t) -> [AXUIElement] {
        windowsIfAnswered(of: pid) ?? []
    }

    /// Like `windows(of:)`, or `nil` when the app did not answer in time.
    nonisolated static func windowsIfAnswered(of pid: pid_t) -> [AXUIElement]? {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, messagingTimeout)
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(application, kAXWindowsAttribute as CFString, &value)
        if result == .cannotComplete { return nil }
        guard result == .success, let windows = value as? [AXUIElement] else { return [] }
        for window in windows {
            AXUIElementSetMessagingTimeout(window, messagingTimeout)
        }
        return windows
    }

    /// Standard windows of `pid` that are neither minimized nor in native fullscreen, or `nil` when the app did not
    /// answer in time.
    nonisolated static func standardWindows(of pid: pid_t) -> [AXUIElement]? {
        windowsIfAnswered(of: pid)?.filter(isStandard)
    }

    nonisolated static func isStandard(_ window: AXUIElement) -> Bool {
        attribute(kAXSubroleAttribute, of: window) as? String == kAXStandardWindowSubrole
            && attribute(kAXMinimizedAttribute, of: window) as? Bool != true
            && !isFullScreen(window)
    }

    nonisolated static func isFullScreen(_ window: AXUIElement) -> Bool {
        attribute("AXFullScreen", of: window) as? Bool == true
    }

    nonisolated static func openWindowTitles(for pids: [pid_t]) -> [String] {
        guard isTrusted else { return [] }
        return pids.flatMap { pid in
            windows(of: pid).compactMap { attribute(kAXTitleAttribute, of: $0) as? String }
        }
    }

    /// Lightweight `Sendable` snapshot of a regular application for off-MainActor AX window inspection.
    nonisolated struct RegularAppSnapshot: Sendable {
        let pid: pid_t
        let bundleID: String
        let appName: String
    }

    static func regularApplicationSnapshots() -> [RegularAppSnapshot] {
        guard isTrusted else { return [] }
        return regularApplications().compactMap { app in
            guard let bundleID = app.bundleIdentifier, !bundleID.isEmpty else { return nil }
            return RegularAppSnapshot(
                pid: app.processIdentifier,
                bundleID: bundleID,
                appName: app.localizedName ?? bundleID)
        }
    }

    nonisolated static func attribute(_ name: String, of element: AXUIElement) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    nonisolated static func isAttributeSettable(_ name: String, of element: AXUIElement) -> Bool? {
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success else { return nil }
        return settable.boolValue
    }

    nonisolated static func windowID(of window: AXUIElement) -> CGWindowID {
        var id: CGWindowID = 0
        return axUIElementGetWindow(window, &id) == .success ? id : 0
    }

    nonisolated private static func axValue(_ ref: CFTypeRef) -> AXValue? {
        guard CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        return unsafeDowncast(ref, to: AXValue.self)
    }

    nonisolated static func frame(of window: AXUIElement) -> CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let positionRef = attribute(kAXPositionAttribute, of: window), let position = axValue(positionRef),
            let extentRef = attribute(kAXSizeAttribute, of: window), let extent = axValue(extentRef),
            AXValueGetValue(position, .cgPoint, &origin),
            AXValueGetValue(extent, .cgSize, &size)
        else { return nil }
        return CGRect(origin: origin, size: size)
    }

    /// Sets size, then position, then size again, because an app may limit the size at the old position.
    @discardableResult
    nonisolated static func setFrame(_ frame: CGRect, of window: AXUIElement) -> Bool {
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
}
