// Reads and presses Accessibility elements of one app, and lists its on-screen windows.
// Usage:
//   axdo <pid> dump                  every element of every window: role, then title | description | value | help | id
//   axdo <pid> status                the Settings status text in each window (General or Gestures)
//   axdo <pid> press <title>...      presses each button, tab, radio button, popup button, or switch with that
//                                    identifier, title, description, or help text, in order. Matches AXIdentifier
//                                    first (including SegmentedChoice `<prefix>:<id0>,<id1>,...` options), then labels.
//   axdo <pid> set-value <target> <text>
//                                    focuses a text or search field matching placeholder, description, title, help text,
//                                    or identifier (or "*" / "first" for the first field) and sets its AXValue.
//   axdo <pid> windows               the CoreGraphics window number, layer, bounds, and title of each window
//   axdo <pid> element-frame <panel-id> <element-id>
//                                    prints `x y w h` of the element with AXIdentifier `<element-id>` inside the
//                                    window whose AXIdentifier is `<panel-id>` (used for dock slots and picker rows)
//   axdo <pid> frame [x y w h]       prints the frame of the window that holds the Settings pages, or sets it first
//   axdo <pid> cutoff                each text in view that is cut off: a one-line text or button whose whole title is
//                                    wider than its frame, or a text or control that runs past its window's edge.
//                                    Exits 1 if any. A button whose VoiceOver label differs from its title can be
//                                    reported wrongly, so check each report in a screenshot. Run it with the app's
//                                    language, such as `-AppleLanguages (ja)`, so Chinese and Japanese text measures
//                                    with the same fallback fonts as in the app.
//   axdo frontmost                   the process ID of the frontmost app
//   axdo builtin-display             the display ID of the built-in display, or nothing when none is active
//   axdo hide <bundle id>            hides each running app with that bundle ID, as Command-H does, and prints one
//                                    "<pid> hidden-before|shown-before <name>" line for each
//   axdo unhide <pid>...             shows each app again
// Exit status: 0 on success, 1 when a title has no element or a press fails, 2 on a usage error.
import AppKit
import ApplicationServices

func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

func text(_ element: AXUIElement, _ name: String) -> String? { attribute(element, name) as? String }

func walk(_ element: AXUIElement, _ depth: Int = 0, _ visit: (AXUIElement, Int) -> Void) {
    visit(element, depth)
    for child in (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(child, depth + 1, visit) }
}

func frame(_ element: AXUIElement) -> CGRect? {
    guard let value = attribute(element, "AXFrame"), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    var rect = CGRect.zero
    return AXValueGetValue(value as! AXValue, .cgRect, &rect) ? rect : nil
}

/// Resolves per-option identifiers encoded on a segmented control's `AXIdentifier` as `<prefix>:<id0>,<id1>,...`.
func segmentedOptionIdentifiers(_ element: AXUIElement) -> [(AXUIElement, String)] {
    guard let raw = text(element, "AXIdentifier"), let colon = raw.firstIndex(of: ":") else { return [] }
    let prefix = String(raw[..<colon])
    let optionIDs = raw[raw.index(after: colon)...].split(separator: ",").map(String.init)
    guard !prefix.isEmpty, !optionIDs.isEmpty else { return [] }
    var buttons: [AXUIElement] = []
    walk(element) { child, _ in
        if text(child, kAXRoleAttribute) == kAXRadioButtonRole as String {
            buttons.append(child)
        }
    }
    guard buttons.count == optionIDs.count else { return [] }
    return zip(buttons, optionIDs).map { ($0, "\(prefix).\($1)") }
}

func syntheticIdentifier(for element: AXUIElement, in mappings: [(AXUIElement, String)]) -> String? {
    mappings.first(where: { CFEqual($0.0, element) })?.1
}

/// The font of a text's first character, as the app reports it to Accessibility.
func font(_ element: AXUIElement, _ text: String) -> NSFont? {
    var range = CFRange(location: 0, length: min(1, text.utf16.count))
    guard let parameter = AXValueCreate(.cfRange, &range) else { return nil }
    var value: CFTypeRef?
    guard AXUIElementCopyParameterizedAttributeValue(element, "AXAttributedStringForRange" as CFString, parameter, &value) == .success,
        let string = value as? NSAttributedString, string.length > 0,
        let info = string.attribute(NSAttributedString.Key("AXFont"), at: 0, effectiveRange: nil) as? [String: Any],
        let size = info["AXFontSize"] as? Double
    else { return nil }
    let name = info["AXFontName"] as? String ?? ""
    // The system font's private names, such as .SFNS-Semibold, do not load by name, so match the weight instead.
    let weights: [(String, NSFont.Weight)] = [("Bold", .bold), ("Semibold", .semibold), ("Medium", .medium)]
    let weight = weights.first { name.contains($0.0) }?.1 ?? .regular
    return name.contains("Mono") ? .monospacedSystemFont(ofSize: size, weight: weight) : .systemFont(ofSize: size, weight: weight)
}

/// The bounding box of a UTF-16 character range as Accessibility lays it out.
func rangeBounds(_ element: AXUIElement, location: Int, length: Int) -> CGRect? {
    var range = CFRange(location: location, length: length)
    guard let parameter = AXValueCreate(.cfRange, &range) else { return nil }
    var value: CFTypeRef?
    guard AXUIElementCopyParameterizedAttributeValue(element, "AXBoundsForRange" as CFString, parameter, &value) == .success,
        let value, CFGetTypeID(value) == AXValueGetTypeID()
    else { return nil }
    var rect = CGRect.zero
    return AXValueGetValue(value as! AXValue, .cgRect, &rect) ? rect : nil
}

/// Where the last character of a text is drawn. A text whose VoiceOver label replaces its drawn text, such as a key
/// cap, and a text that joins several texts, report their whole frame here instead of one character's box.
func lastCharacterBounds(_ element: AXUIElement, _ text: String) -> CGRect? {
    rangeBounds(element, location: text.utf16.count - 1, length: 1)
}

/// Negative SwiftUI `.tracking(...)` is omitted from AXFont, so estimate it from a non-truncated leading prefix.
func negativeTracking(_ element: AXUIElement, _ drawn: String, font: NSFont, boxWidth: CGFloat) -> CGFloat {
    let total = drawn.utf16.count
    guard total >= 4 else { return 0 }
    let prefixCount = min(4, total - 1)
    guard let prefixRect = rangeBounds(element, location: 0, length: prefixCount),
        prefixRect.width > 0, prefixRect.width < boxWidth - 1
    else { return 0 }
    let prefix = (drawn as NSString).substring(to: prefixCount)
    let untracked = (prefix as NSString).size(withAttributes: [.font: font]).width
    let perChar = (prefixRect.width - untracked) / CGFloat(prefixCount)
    return max(-1.0, min(0, perChar))
}

func usage() -> Never {
    FileHandle.standardError.write(Data(
        "usage: axdo <pid> dump|status|press <title>...|set-value <target> <text>|windows|element-frame <panel-id> <element-id>|cutoff, or axdo frontmost|builtin-display|hide <bundle id>|unhide <pid>...\n".utf8))
    exit(2)
}

let arguments = CommandLine.arguments
if arguments.count == 2, arguments[1] == "frontmost" {
    print(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1)
    exit(0)
}
if arguments.count == 2, arguments[1] == "builtin-display" {
    var ids = [CGDirectDisplayID](repeating: 0, count: 16)
    var count: UInt32 = 0
    CGGetActiveDisplayList(16, &ids, &count)
    if let id = ids.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }) { print(id) }
    exit(0)
}
if arguments.count == 3, arguments[1] == "hide" {
    for app in NSRunningApplication.runningApplications(withBundleIdentifier: arguments[2]) {
        // After Miri relaunched, the engine once still tiled the window of an app that was already hidden.
        // Showing such an app first makes the next hide send a fresh hide event.
        let wasHidden = app.isHidden
        if wasHidden {
            _ = app.unhide()
            let deadline = Date().addingTimeInterval(2)
            while app.isHidden, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        }
        // hide() returns false on macOS 27 even when the app hides, so its result says nothing.
        _ = app.hide()
        print("\(app.processIdentifier) \(wasHidden ? "hidden-before" : "shown-before") \(app.localizedName ?? arguments[2])")
    }
    exit(0)
}
if arguments.count >= 3, arguments[1] == "unhide" {
    for pid in arguments.dropFirst(2) {
        guard let pid = Int32(pid), let app = NSRunningApplication(processIdentifier: pid) else { continue }
        _ = app.unhide()
    }
    exit(0)
}
guard arguments.count >= 3, let pid = Int32(arguments[1]) else { usage() }
let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, 2)
let windows = (attribute(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
let pressableRoles: Set<String> = [
    kAXButtonRole as String, kAXRadioButtonRole as String, kAXCheckBoxRole as String, "AXTab",
    kAXPopUpButtonRole as String,
]
let editableTextRoles: Set<String> = [
    kAXTextFieldRole as String, "AXSearchField", kAXTextAreaRole as String, kAXComboBoxRole as String,
]

switch arguments[2] {
case "dump":
    var syntheticIDs: [(AXUIElement, String)] = []
    for window in windows {
        walk(window) { element, _ in
            syntheticIDs.append(contentsOf: segmentedOptionIdentifiers(element))
        }
    }
    for window in windows {
        walk(window) { element, depth in
            let role = text(element, kAXRoleAttribute) ?? "?"
            let rawID = text(element, "AXIdentifier")
            let resolvedID = (rawID?.isEmpty == false ? rawID : nil) ?? syntheticIdentifier(for: element, in: syntheticIDs)
            let parts = [text(element, kAXTitleAttribute), text(element, kAXDescriptionAttribute),
                         attribute(element, kAXValueAttribute).map { "\($0)" },
                         text(element, kAXPlaceholderValueAttribute).map { "placeholder: \($0)" },
                         text(element, kAXHelpAttribute).map { "help: \($0)" },
                         resolvedID.map { "id: \($0)" }]
            let label = parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " | ")
            print(String(repeating: "  ", count: depth) + role + " " + label)
        }
    }
case "status":
    for window in windows {
        // Settings marks its status text with this identifier. Older builds put it after a "Status" label.
        var marked: String?
        var texts: [String] = []
        walk(window) { element, _ in
            if marked == nil, text(element, "AXIdentifier") == "miri.status" {
                marked = attribute(element, kAXValueAttribute) as? String
            }
            if text(element, kAXRoleAttribute) == kAXStaticTextRole as String,
                let value = attribute(element, kAXValueAttribute) as? String
            {
                texts.append(value)
            }
        }
        if let marked {
            print(marked)
        } else if let index = texts.firstIndex(of: "Status"), index + 1 < texts.count {
            print(texts[index + 1])
        }
    }
case "press":
    guard arguments.count >= 4 else { usage() }
    for title in arguments.dropFirst(3) {
        // Walk again before each press: the previous press can show another tab, sheet, or alert.
        var byIdentifier: [String: AXUIElement] = [:]
        var byLabel: [String: AXUIElement] = [:]
        var byPlainLabel: [String: AXUIElement] = [:]
        for window in (attribute(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
            walk(window) { element, _ in
                for (button, optionID) in segmentedOptionIdentifiers(element) {
                    if byIdentifier[optionID] == nil { byIdentifier[optionID] = button }
                }
                guard pressableRoles.contains(text(element, kAXRoleAttribute) ?? "") else { return }
                // A Settings page or Layout control has a language-independent AXIdentifier such as miri.page.layout
                // or miri.layout.dock.placement.left. Match identifiers before localized labels.
                if let key = text(element, "AXIdentifier"), !key.isEmpty, byIdentifier[key] == nil {
                    byIdentifier[key] = element
                }
                // A row's buttons can share a title. Their help text, such as "Add a shortcut for Focus column right", tells them apart.
                for name in [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute] {
                    if let key = text(element, name), !key.isEmpty {
                        if byLabel[key] == nil { byLabel[key] = element }
                        let plain = String(key.unicodeScalars.filter { !["\u{200E}", "\u{2068}", "\u{2069}"].contains($0) })
                        if plain != key, byPlainLabel[plain] == nil { byPlainLabel[plain] = element }
                    }
                }
            }
        }
        guard let element = byIdentifier[title] ?? byLabel[title] ?? byPlainLabel[title] else {
            let keys = Set(byIdentifier.keys).union(byLabel.keys).sorted()
            print("no element titled \(title); have \(keys)")
            exit(1)
        }
        let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
        print("pressed \(title) at \(Date().timeIntervalSince1970) -> AXError \(result.rawValue)")
        if result != .success { exit(1) }
    }
case "set-value":
    guard arguments.count == 5 else { usage() }
    let target = arguments[3]
    let newValue = arguments[4]
    var found: [String: AXUIElement] = [:]
    var firstField: AXUIElement?
    for window in (attribute(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
        walk(window) { element, _ in
            guard editableTextRoles.contains(text(element, kAXRoleAttribute) ?? "") else { return }
            if firstField == nil { firstField = element }
            for name in [kAXPlaceholderValueAttribute, kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute, "AXIdentifier"] {
                if let key = text(element, name), !key.isEmpty, found[key] == nil { found[key] = element }
            }
        }
    }
    let element = (target == "*" || target == "first") ? firstField : found[target]
    guard let element else {
        print("no text field matching \(target); have \(found.keys.sorted())")
        exit(1)
    }
    _ = AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    let result = AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, newValue as CFString)
    let actual = text(element, kAXValueAttribute) ?? ""
    print("set-value \(target) -> AXError \(result.rawValue) value=\(actual)")
    if result != .success { exit(1) }
case "menu-bar":
    guard let barRef = attribute(app, kAXExtrasMenuBarAttribute),
        CFGetTypeID(barRef) == AXUIElementGetTypeID()
    else {
        print("no menu bar item for pid \(pid)")
        exit(1)
    }
    let bar = barRef as! AXUIElement
    guard let children = attribute(bar, kAXChildrenAttribute) as? [AXUIElement],
        let item = children.first,
        let box = frame(item), box.width > 0, box.height > 0
    else {
        print("no menu bar item for pid \(pid)")
        exit(1)
    }
    print("\(Int(box.minX)) \(Int(box.minY)) \(Int(box.width)) \(Int(box.height))")
case "windows":
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    for info in list where (info[kCGWindowOwnerPID as String] as? Int32) == pid {
        let number = info[kCGWindowNumber as String] as? Int ?? 0
        let layer = info[kCGWindowLayer as String] as? Int ?? 0
        let bounds = info[kCGWindowBounds as String] as? [String: Double] ?? [:]
        let frame = ["X", "Y", "Width", "Height"].map { Int(bounds[$0] ?? 0) }
        let title = info[kCGWindowName as String] as? String ?? ""
        print("\(number) layer=\(layer) frame=\(frame) title=\(title)")
    }
case "element-frame":
    guard arguments.count == 5 else { usage() }
    let panelID = arguments[3]
    let elementID = arguments[4]
    var candidates: [AXUIElement] = windows
    for child in (attribute(app, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
        if text(child, kAXRoleAttribute) == kAXWindowRole as String,
            !candidates.contains(where: { CFEqual($0, child) })
        {
            candidates.append(child)
        }
    }
    guard let panel = candidates.first(where: { text($0, "AXIdentifier") == panelID }) else {
        FileHandle.standardError.write(Data("axdo: no window with AXIdentifier \(panelID)\n".utf8))
        exit(1)
    }
    var matchedBox: CGRect?
    walk(panel) { element, _ in
        guard matchedBox == nil else { return }
        if text(element, "AXIdentifier") == elementID,
            let box = frame(element), box.width > 0, box.height > 0
        {
            matchedBox = box
        }
    }
    guard let box = matchedBox else {
        FileHandle.standardError.write(
            Data("axdo: no element with AXIdentifier \(elementID) inside \(panelID)\n".utf8))
        exit(1)
    }
    print("\(Int(box.minX.rounded())) \(Int(box.minY.rounded())) \(Int(box.width.rounded())) \(Int(box.height.rounded()))")
case "frame":
    // The Settings window is the one with the sidebar page miri.page.general. Its title changes with the language.
    func isSettings(_ window: AXUIElement) -> Bool {
        var found = false
        walk(window) { element, _ in found = found || text(element, "AXIdentifier") == "miri.page.general" }
        return found
    }
    guard let window = windows.first(where: isSettings) else {
        print("no Settings window")
        exit(1)
    }
    if arguments.count == 7, let numbers = Optional(arguments[3...6].compactMap(Double.init)), numbers.count == 4 {
        var size = CGSize(width: numbers[2], height: numbers[3])
        var origin = CGPoint(x: numbers[0], y: numbers[1])
        // Move first: macOS keeps a window on its screen, so a taller size set low on the screen is cut to fit.
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &origin)!)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &size)!)
    } else if arguments.count != 3 {
        usage()
    }
    let box = frame(window) ?? .zero
    print("\(Int(box.minX)) \(Int(box.minY)) \(Int(box.width)) \(Int(box.height))")
case "cutoff":
    // Settings pages scroll, so the check walks each scroll area from top to bottom by setting its scroll bar,
    // which also makes lazy lists create their lower rows. A text reports once, wherever it showed.
    var reports: [String] = []
    func check(_ window: AXUIElement, _ bounds: CGRect) {
        walk(window) { element, _ in
            let role = text(element, kAXRoleAttribute) ?? ""
            // Miri's segmented controls report frames up to 69 points away from where they draw, so skip them.
            guard role != kAXWindowRole as String, role != kAXRadioButtonRole as String,
                let box = frame(element), box.width > 0, box.height > 0
            else { return }
            let label = [text(element, kAXValueAttribute), text(element, kAXTitleAttribute), text(element, kAXDescriptionAttribute)]
                .compactMap { $0 }.first { !$0.isEmpty } ?? ""
            guard !label.isEmpty else { return }
            var problem: String?
            if box.maxX > bounds.maxX + 1 || box.minX < bounds.minX - 1 {
                problem = "runs past the window edge by \(Int(max(box.maxX - bounds.maxX, bounds.minX - box.minX))) pt"
            } else if role == kAXButtonRole as String, attribute(element, kAXSubroleAttribute) == nil,
                box.width >= 40, box.height <= 30  // a text button on one line, not an icon or a window button
            {
                // Buttons report no font. A push button uses the 13-point system font, a small one (20 points high)
                // the 11-point font, with at least 6 points on each side.
                let size: CGFloat = box.height <= 21 ? 11 : 13
                let needed = (label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size)]).width + 12
                if needed > box.width + 1 { problem = "title needs \(Int(needed)) pt, has \(Int(box.width)) pt" }
            } else if role == kAXStaticTextRole as String, let drawn = text(element, kAXValueAttribute), drawn == label,
                (text(element, kAXDescriptionAttribute) ?? "").isEmpty,  // else the value is VoiceOver's, not drawn
                let last = lastCharacterBounds(element, drawn), last != box,  // the value is the drawn text
                let font = font(element, drawn),
                box.height < (font.ascender - font.descender + font.leading) * 1.5  // one line: a wrapped text is fine
            {
                // A text cut off on one line keeps its whole string for Accessibility, so measure that string.
                let tracking = negativeTracking(element, drawn, font: font, boxWidth: box.width)
                let needed = (drawn as NSString).size(withAttributes: [.font: font]).width
                    + tracking * CGFloat(drawn.utf16.count)
                if needed > box.width + 2 { problem = "needs \(Int(needed)) pt on one line, has \(Int(box.width)) pt" }
            }
            if let problem {
                let report = "CUT \(role) \(Int(box.width))x\(Int(box.height)): \(problem): \(label.prefix(80))"
                if !reports.contains(report) { reports.append(report) }
            }
        }
    }
    for window in windows {
        guard let bounds = frame(window) else { continue }
        var bars: [AXUIElement] = []
        walk(window) { element, _ in
            if text(element, kAXRoleAttribute) == kAXScrollAreaRole as String,
                let bar = attribute(element, kAXVerticalScrollBarAttribute)
            {
                bars.append(bar as! AXUIElement)
            }
        }
        check(window, bounds)
        for bar in bars {
            for step in 1...10 {
                AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, NSNumber(value: Double(step) / 10))
                Thread.sleep(forTimeInterval: 0.15)
                check(window, bounds)
            }
            AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, NSNumber(value: 0))
        }
    }
    reports.forEach { print($0) }
    print("\(reports.count) cut off")
    exit(reports.isEmpty ? 0 : 1)
default:
    usage()
}
