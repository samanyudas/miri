// Scoped synthetic pointer driver for verify-miri.
//
// Usage:
//   pointer move <x> <y> --window <wid> --owner-pid <pid>
//   pointer hover <x> <y> --window <wid> --owner-pid <pid> [--dwell-ms <ms>]
//   pointer click <x> <y> --window <wid> --owner-pid <pid> [--dwell-ms <ms>] [--clicks <n>]
//
// Safety invariants:
//   1. Refuses to post any pointer event unless `(x, y)` lies inside the live on-screen bounds of
//      `--window <wid>` owned by `--owner-pid <pid>`, no visible window above it in CoreGraphics
//      Z-order occludes `(x, y)`, and live macOS Accessibility hit-testing (`AXUIElementCopyElementAtPosition`)
//      resolves to `--owner-pid` inside that same window (automatically refusing occluded targets and
//      click-through panels such as Miri's tooltip and magnetic overlay).
//   2. Uses a private event source and explicitly clears `event.flags = []` on every synthetic CGEvent so
//      leftover Command/Option modifiers can never hide other apps.
import ApplicationServices
import CoreGraphics
import Foundation

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data("pointer: \(message)\n".utf8))
    exit(code)
}

func usage() -> Never {
    fail(
        "usage: pointer move|hover|click <x> <y> --window <wid> --owner-pid <pid> [--dwell-ms <ms>] [--clicks <n>]",
        code: 2
    )
}

struct LiveWindow {
    let id: UInt32
    let ownerPID: pid_t
    let ownerName: String
    let layer: Int
    let alpha: Double
    let bounds: CGRect
}

func liveOnScreenWindows() -> [LiveWindow] {
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    var result: [LiveWindow] = []
    for info in list {
        guard let number = info[kCGWindowNumber as String] as? UInt32,
            let pid = info[kCGWindowOwnerPID as String] as? Int32,
            let boundsDict = info[kCGWindowBounds as String] as? [String: Double],
            let x = boundsDict["X"], let y = boundsDict["Y"],
            let w = boundsDict["Width"], let h = boundsDict["Height"],
            w > 0, h > 0
        else { continue }
        let layer = info[kCGWindowLayer as String] as? Int ?? 0
        let alpha = info[kCGWindowAlpha as String] as? Double ?? 1.0
        let ownerName = info[kCGWindowOwnerName as String] as? String ?? "pid \(pid)"
        result.append(
            LiveWindow(
                id: number,
                ownerPID: pid,
                ownerName: ownerName,
                layer: layer,
                alpha: alpha,
                bounds: CGRect(x: x, y: y, width: w, height: h)
            ))
    }
    return result
}

func axAttribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func axFrame(_ element: AXUIElement) -> CGRect? {
    guard let posRef = axAttribute(element, kAXPositionAttribute),
        let sizeRef = axAttribute(element, kAXSizeAttribute),
        CFGetTypeID(posRef) == AXValueGetTypeID(),
        CFGetTypeID(sizeRef) == AXValueGetTypeID()
    else { return nil }
    var origin = CGPoint.zero
    var size = CGSize.zero
    guard AXValueGetValue(posRef as! AXValue, .cgPoint, &origin),
        AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
    else { return nil }
    return CGRect(origin: origin, size: size)
}

func enclosingAXWindow(of element: AXUIElement) -> AXUIElement? {
    if let role = axAttribute(element, kAXRoleAttribute) as? String, role == kAXWindowRole as String {
        return element
    }
    if let winRef = axAttribute(element, kAXWindowAttribute), CFGetTypeID(winRef) == AXUIElementGetTypeID() {
        return (winRef as! AXUIElement)
    }
    var current = element
    for _ in 0..<16 {
        guard let parentRef = axAttribute(current, kAXParentAttribute),
            CFGetTypeID(parentRef) == AXUIElementGetTypeID()
        else { return nil }
        let parent = parentRef as! AXUIElement
        if let role = axAttribute(parent, kAXRoleAttribute) as? String, role == kAXWindowRole as String {
            return parent
        }
        current = parent
    }
    return nil
}

func framesClose(_ lhs: CGRect, _ rhs: CGRect, tolerance: CGFloat = 4.0) -> Bool {
    abs(lhs.minX - rhs.minX) <= tolerance
        && abs(lhs.minY - rhs.minY) <= tolerance
        && abs(lhs.width - rhs.width) <= tolerance
        && abs(lhs.height - rhs.height) <= tolerance
}

func requireLiveRecipient(at point: CGPoint, windowID: UInt32, ownerPID: pid_t) -> CGRect {
    let windows = liveOnScreenWindows()
    guard let targetIndex = windows.firstIndex(where: { $0.id == windowID }) else {
        fail("window \(windowID) is not on screen; refusing pointer event at (\(Int(point.x)), \(Int(point.y)))")
    }
    let target = windows[targetIndex]
    guard target.ownerPID == ownerPID else {
        fail("window \(windowID) is owned by pid \(target.ownerPID), not expected pid \(ownerPID)")
    }
    guard target.alpha > 0.01 else {
        fail("window \(windowID) is transparent (alpha=\(target.alpha)); refusing pointer event")
    }
    guard target.bounds.contains(point) else {
        fail(
            "point (\(Int(point.x)), \(Int(point.y))) is outside window \(windowID) bounds "
                + "[\(Int(target.bounds.minX)), \(Int(target.bounds.minY)), \(Int(target.bounds.width)), \(Int(target.bounds.height))]"
        )
    }

    let cursorLayer = Int(CGWindowLevelForKey(.cursorWindow))
    // CoreGraphics lists on-screen windows front-to-back. Refuse if a visible window above `windowID` covers `point`.
    for above in windows[..<targetIndex] {
        guard above.alpha > 0.01, above.bounds.contains(point) else { continue }
        // Skip macOS Window Server's own non-interactive cursor sprite when the pointer is already over `point`.
        if above.ownerName == "Window Server" && above.layer >= cursorLayer {
            continue
        }
        if above.ownerPID != ownerPID {
            fail(
                "window \(above.id) (\(above.ownerName), pid \(above.ownerPID), layer \(above.layer)) covers "
                    + "target window \(windowID) at (\(Int(point.x)), \(Int(point.y)))"
            )
        }
    }

    // Confirm live macOS Accessibility hit-testing reaches `ownerPID` inside this window (rejects click-through
    // panels and same-PID overlapping windows).
    let systemWide = AXUIElementCreateSystemWide()
    var hitElement: AXUIElement?
    let hitErr = AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &hitElement)
    guard hitErr == .success, let hit = hitElement else {
        fail(
            "AX hit-test at (\(Int(point.x)), \(Int(point.y))) could not confirm live recipient "
                + "(AXError \(hitErr.rawValue)) for window \(windowID)"
        )
    }
    var hitPID: pid_t = 0
    guard AXUIElementGetPid(hit, &hitPID) == .success, hitPID == ownerPID else {
        fail(
            "AX hit-test at (\(Int(point.x)), \(Int(point.y))) hit pid \(hitPID) instead of expected pid \(ownerPID) "
                + "(target window \(windowID) is occluded or click-through)"
        )
    }
    guard let hitWindow = enclosingAXWindow(of: hit), let hitBounds = axFrame(hitWindow) else {
        fail(
            "AX hit-test at (\(Int(point.x)), \(Int(point.y))) could not confirm the enclosing window frame "
                + "for window \(windowID) (pid \(ownerPID)); refusing ambiguous hit"
        )
    }
    if !framesClose(hitBounds, target.bounds) {
        fail(
            "AX hit-test at (\(Int(point.x)), \(Int(point.y))) hit a different window of pid \(ownerPID) "
                + "[\(Int(hitBounds.minX)), \(Int(hitBounds.minY)), \(Int(hitBounds.width)), \(Int(hitBounds.height))] "
                + "instead of window \(windowID) "
                + "[\(Int(target.bounds.minX)), \(Int(target.bounds.minY)), \(Int(target.bounds.width)), \(Int(target.bounds.height))]"
        )
    }
    return target.bounds
}

func postMouse(_ type: CGEventType, at point: CGPoint, clickState: Int64 = 1) {
    let source = CGEventSource(stateID: .privateState)
    guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
    else {
        fail("could not create CGEvent \(type.rawValue)")
    }
    event.flags = []
    if type == .leftMouseDown || type == .leftMouseUp {
        event.setIntegerValueField(.mouseEventClickState, value: clickState)
    }
    event.post(tap: .cghidEventTap)
}

func sleepMilliseconds(_ ms: Int) {
    guard ms > 0 else { return }
    usleep(useconds_t(ms) * 1_000)
}

let arguments = CommandLine.arguments
guard arguments.count >= 8 else { usage() }
let action = arguments[1]
guard ["move", "hover", "click"].contains(action),
    let x = Double(arguments[2]),
    let y = Double(arguments[3])
else { usage() }

var windowID: UInt32?
var ownerPID: pid_t?
var dwellMs = 0
var clicks = 1

var index = 4
while index < arguments.count {
    let flag = arguments[index]
    guard index + 1 < arguments.count else { usage() }
    let value = arguments[index + 1]
    switch flag {
    case "--window":
        guard let parsed = UInt32(value) else { usage() }
        windowID = parsed
    case "--owner-pid":
        guard let parsed = pid_t(value), parsed > 0 else { usage() }
        ownerPID = parsed
    case "--dwell-ms":
        guard let parsed = Int(value), parsed >= 0 else { usage() }
        dwellMs = parsed
    case "--clicks":
        guard let parsed = Int(value), parsed >= 1, parsed <= 3 else { usage() }
        clicks = parsed
    default:
        usage()
    }
    index += 2
}

guard let wid = windowID, let expectedOwnerPID = ownerPID else { usage() }
let target = CGPoint(x: x, y: y)
let bounds = requireLiveRecipient(at: target, windowID: wid, ownerPID: expectedOwnerPID)

switch action {
case "move":
    postMouse(.mouseMoved, at: target)
    sleepMilliseconds(20)
    print("pointer move (\(Int(x)), \(Int(y))) window=\(wid) pid=\(expectedOwnerPID) at \(Date().timeIntervalSince1970)")
case "hover":
    // Post a 1-pt in-bounds micro-nudge before landing on `target` so AppKit tracking areas fire mouseEntered
    // reliably even when the cursor started near `target`.
    var nudgeX = target.x + 1
    if nudgeX >= bounds.maxX { nudgeX = max(bounds.minX, target.x - 1) }
    let nudge = CGPoint(x: nudgeX, y: target.y)
    _ = requireLiveRecipient(at: nudge, windowID: wid, ownerPID: expectedOwnerPID)
    postMouse(.mouseMoved, at: nudge)
    sleepMilliseconds(25)
    _ = requireLiveRecipient(at: target, windowID: wid, ownerPID: expectedOwnerPID)
    postMouse(.mouseMoved, at: target)
    if dwellMs >= 200 {
        let half = dwellMs / 2
        sleepMilliseconds(half)
        _ = requireLiveRecipient(at: target, windowID: wid, ownerPID: expectedOwnerPID)
        postMouse(.mouseMoved, at: target)
        sleepMilliseconds(dwellMs - half)
    } else {
        sleepMilliseconds(dwellMs)
    }
    print(
        "pointer hover (\(Int(x)), \(Int(y))) window=\(wid) pid=\(expectedOwnerPID) dwell_ms=\(dwellMs) at \(Date().timeIntervalSince1970)"
    )
case "click":
    postMouse(.mouseMoved, at: target)
    sleepMilliseconds(30)
    if dwellMs > 0 { sleepMilliseconds(dwellMs) }
    for clickIndex in 1...clicks {
        _ = requireLiveRecipient(at: target, windowID: wid, ownerPID: expectedOwnerPID)
        postMouse(.leftMouseDown, at: target, clickState: Int64(clickIndex))
        sleepMilliseconds(40)
        postMouse(.leftMouseUp, at: target, clickState: Int64(clickIndex))
        if clickIndex < clicks { sleepMilliseconds(80) }
    }
    print(
        "pointer click (\(Int(x)), \(Int(y))) window=\(wid) pid=\(expectedOwnerPID) clicks=\(clicks) at \(Date().timeIntervalSince1970)"
    )
default:
    usage()
}
