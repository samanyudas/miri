/// Miri's user settings, read from and written to the `[miri]` section and the engine keys Miri owns.
public struct MiriSettings: Equatable, Sendable {
    /// Provisional range in points. The engine clamps per-window padding to 50, so larger inner gaps would be lost.
    public static let gapRange = 0...32
    /// Inactive-window dimming strength range as a percentage (`10` to `80`).
    public static let dimInactivePercentRange = 10...80
    /// Contextual peek auto-hide delay range in milliseconds.
    public static let dockHideDelayMsRange = 200...3000
    static let presetRange = 0.05...1.0
    static let presetCountRange = 1...10
    /// The engine's exponential ease-out rate when animation is on. Unset in the engine means instant movement.
    static let animationSpeed = 14.0
    /// The share of the display width a window that opens while the engine runs starts at. Windows open when the
    /// engine starts keep their widths.
    static let newWindowWidth = 0.5
    static let gapRuleName = "miri-gaps"
    static let floatingRuleName = "miri-settings"

    public var innerGap = 8
    public var outerGap = 8
    public var widthPresets = [0.25, 0.33, 0.5, 0.66, 0.75]
    public var stackLimit = StackLimit.count(5)
    public var maximizedWindowSide = MaximizedWindowSide.right
    public var focusOnClose = FocusOnClose.left
    public var animations = true
    public var launchAtLogin = true
    /// Shows Miri's icon in the Dock and the Command-Tab switcher. Off leaves only the menu bar icon.
    public var showInDock = true
    public var stripGesture = StripGesture.off
    /// Reverses the strip swipe. Off means the strip follows the fingers.
    public var reverseSwipe = false
    public var stripScrolling = StripScrolling.continuous
    public var swipeTarget = SwipeTarget.pointer
    /// Lets the engine show the contents of a hidden window on an edge next to another display. It needs Screen
    /// Recording permission.
    public var sharedEdgeSlices = false
    /// Lets the engine slide pictures of the windows during a keyboard strip move, then move the real windows once. It
    /// needs Screen Recording permission.
    public var slideWindowPictures = false
    /// Moves keyboard focus to the window under the pointer as it moves, without scrolling the strip.
    public var focusFollowsMouse = false
    /// Moves the pointer to the centre of a window that a Miri command focuses. A click, Cmd-Tab, or an app that
    /// brings its own window forward leaves the pointer in place.
    public var mouseFollowsFocus = false
    /// Darkens unfocused windows across all displays so the focused window stands out.
    public var dimInactiveWindows = false
    /// How much to darken unfocused windows, as a percentage (`10` to `80`).
    public var dimInactivePercent = 25
    /// Whether floating and Picture-in-Picture windows also dim when unfocused.
    public var dimFloatingWindows = false
    /// Shows Miri's strip dock on the active monitor. Enabled by default.
    public var miriDock = true
    /// Which display edge holds the Miri dock. Horizontal edges render a strip pill; vertical edges pivot into a rail.
    public var miriDockPlacement = MiriDockPlacement.bottom
    /// When the Miri dock appears: contextual peek (swipe, drag, or edge hover) or always visible.
    public var miriDockVisibility = MiriDockVisibility.contextualPeek
    /// How long the Miri dock stays visible in contextual peek mode before auto-hiding, in milliseconds.
    public var miriDockHideDelayMs = 500
    /// Dims the Miri dock chrome when inactive-window dimming is enabled, distinct from off-screen slot dimming.
    public var miriDockDimInactive = false
    /// What the engine does with window layouts when a monitor connects or disconnects.
    public var displayLayoutPolicy = DisplayLayoutPolicy.restore
    /// Under the restore policy, carries a replaced monitor's columns and stacks to a different physical monitor that
    /// has no saved arrangement.
    public var portableDisplayTransfer = false

    public init() {}

    /// Reads settings from a document. Missing keys keep their defaults.
    init(document: TOMLDocument) throws(ConfigurationIssue) {
        if let value = document.value(at: ["miri", "inner_gap"]) { innerGap = try Self.gap(value, key: "inner_gap") }
        if let value = document.value(at: ["miri", "outer_gap"]) { outerGap = try Self.gap(value, key: "outer_gap") }
        if let value = document.value(at: ["miri", "animations"]) {
            animations = try Self.boolean(value, key: "miri.animations")
        }
        if let value = document.value(at: ["miri", "launch_at_login"]) {
            launchAtLogin = try Self.boolean(value, key: "miri.launch_at_login")
        }
        if let value = document.value(at: ["miri", "show_in_dock"]) {
            showInDock = try Self.boolean(value, key: "miri.show_in_dock")
        }
        if let value = document.value(at: ["miri", "miri_dock"]) {
            miriDock = try Self.boolean(value, key: "miri.miri_dock")
        }
        if let value = document.value(at: ["miri", "miri_dock_placement"]) {
            guard case .string(let name) = value, let placement = MiriDockPlacement(rawValue: name) else {
                throw .invalidValue(
                    key: "miri.miri_dock_placement",
                    message: String(
                        localized: "miri.miri_dock_placement must be \"top_left\", \"left\", \"right\", or \"bottom\".")
                )
            }
            miriDockPlacement = placement
        }
        if let value = document.value(at: ["miri", "miri_dock_visibility"]) {
            guard case .string(let name) = value, let visibility = MiriDockVisibility(rawValue: name) else {
                throw .invalidValue(
                    key: "miri.miri_dock_visibility",
                    message: String(
                        localized: "miri.miri_dock_visibility must be \"contextual_peek\" or \"always\"."))
            }
            miriDockVisibility = visibility
        }
        if let value = document.value(at: ["miri", "miri_dock_hide_delay_ms"]) {
            guard case .integer(let ms) = value, Self.dockHideDelayMsRange.contains(Int(clamping: ms)) else {
                throw Self.dockHideDelayIssue
            }
            miriDockHideDelayMs = Int(ms)
        }
        if let value = document.value(at: ["miri", "miri_dock_dim_inactive"]) {
            miriDockDimInactive = try Self.boolean(value, key: "miri.miri_dock_dim_inactive")
        }
        if let value = document.value(at: ["miri", "dim_inactive_windows"]) {
            dimInactiveWindows = try Self.boolean(value, key: "miri.dim_inactive_windows")
        }
        if let value = document.value(at: ["miri", "dim_inactive_percent"]) {
            guard case .integer(let percent) = value, Self.dimInactivePercentRange.contains(Int(clamping: percent))
            else {
                throw Self.dimInactivePercentIssue
            }
            dimInactivePercent = Int(percent)
        }
        if let value = document.value(at: ["decorations", "inactive", "dim", "dim_floating"]) {
            dimFloatingWindows = try Self.boolean(value, key: "decorations.inactive.dim.dim_floating")
        }
        if let value = document.value(at: ["miri", "strip_gesture"]) {
            guard case .string(let name) = value, let gesture = StripGesture(rawValue: name) else {
                throw .invalidValue(
                    key: "miri.strip_gesture",
                    message: String(localized: "miri.strip_gesture must be \"off\", \"three\", or \"four\"."))
            }
            stripGesture = gesture
        }
        if let value = document.value(at: ["miri", "reverse_swipe"]) {
            reverseSwipe = try Self.boolean(value, key: "miri.reverse_swipe")
        }
        if let value = document.value(at: ["miri", "strip_scrolling"]) {
            guard case .string(let name) = value, let scrolling = StripScrolling(rawValue: name) else {
                throw .invalidValue(
                    key: "miri.strip_scrolling",
                    message: String(localized: "miri.strip_scrolling must be \"continuous\" or \"window\"."))
            }
            stripScrolling = scrolling
        }
        if let value = document.value(at: ["miri", "swipe_target"]) {
            guard case .string(let name) = value, let target = SwipeTarget(rawValue: name) else {
                throw .invalidValue(
                    key: "miri.swipe_target",
                    message: String(localized: "miri.swipe_target must be \"pointer\" or \"focused\"."))
            }
            swipeTarget = target
        }
        if let value = document.value(at: ["options", "preset_column_widths"]) {
            guard case .array(let items) = value else { throw Self.presetIssue }
            widthPresets = try items.map { item throws(ConfigurationIssue) in
                switch item {
                case .float(let ratio): ratio
                case .integer(let ratio): Double(ratio)
                default: throw Self.presetIssue
                }
            }
        }
        if let value = document.value(at: ["options", "stack_limit"]) {
            switch value {
            case .integer(let count) where count >= 1: stackLimit = .count(Int(clamping: count))
            case .string("fit"): stackLimit = .fit
            default: throw Self.stackLimitIssue
            }
        }
        if let value = document.value(at: ["options", "maximized_window_side"]) {
            guard case .string(let name) = value, let side = MaximizedWindowSide(rawValue: name) else {
                throw .invalidValue(
                    key: "options.maximized_window_side",
                    message: String(localized: "options.maximized_window_side must be \"left\" or \"right\"."))
            }
            maximizedWindowSide = side
        }
        if let value = document.value(at: ["options", "focus_on_close"]) {
            guard case .string(let name) = value, let side = FocusOnClose(rawValue: name) else {
                throw .invalidValue(
                    key: "options.focus_on_close",
                    message: String(localized: "options.focus_on_close must be \"left\" or \"right\"."))
            }
            focusOnClose = side
        }
        if let value = document.value(at: ["options", "shared_edge_slices"]) {
            sharedEdgeSlices = try Self.boolean(value, key: "options.shared_edge_slices")
        }
        if let value = document.value(at: ["options", "slide_window_pictures"]) {
            slideWindowPictures = try Self.boolean(value, key: "options.slide_window_pictures")
        }
        if let value = document.value(at: ["options", "focus_follows_mouse"]) {
            focusFollowsMouse = try Self.boolean(value, key: "options.focus_follows_mouse")
        }
        if let value = document.value(at: ["options", "mouse_follows_focus"]) {
            mouseFollowsFocus = try Self.boolean(value, key: "options.mouse_follows_focus")
        }
        if let value = document.value(at: ["options", "display_layout_policy"]) {
            guard case .string(let name) = value, let policy = DisplayLayoutPolicy(rawValue: name) else {
                throw .invalidValue(
                    key: "options.display_layout_policy",
                    message: String(
                        localized: "options.display_layout_policy must be \"restore\", \"keep\", or \"rules\"."))
            }
            displayLayoutPolicy = policy
        }
        if let value = document.value(at: ["options", "portable_display_transfer"]) {
            portableDisplayTransfer = try Self.boolean(value, key: "options.portable_display_transfer")
        }
        try validate()
    }

    public func validate() throws(ConfigurationIssue) {
        for (key, gap) in [("inner_gap", innerGap), ("outer_gap", outerGap)] where !Self.gapRange.contains(gap) {
            throw Self.gapIssue(key)
        }
        guard Self.presetCountRange.contains(widthPresets.count),
            widthPresets.allSatisfy(Self.presetRange.contains),
            zip(widthPresets, widthPresets.dropFirst()).allSatisfy({ $0 < $1 })
        else { throw Self.presetIssue }
        if case .count(let count) = stackLimit, count < 1 { throw Self.stackLimitIssue }
        if !Self.dockHideDelayMsRange.contains(miriDockHideDelayMs) { throw Self.dockHideDelayIssue }
        if !Self.dimInactivePercentRange.contains(dimInactivePercent) { throw Self.dimInactivePercentIssue }
    }

    /// Per-window padding. Adjacent windows each contribute it, so two of them make the inner gap.
    var windowPadding: Int { innerGap / 2 }

    /// Display-edge padding. The edge window's own padding adds to it, so together they make the outer gap.
    public var edgePadding: Int { max(0, outerGap - windowPadding) }

    public static func parseWidthPresets(_ text: String) throws(ConfigurationIssue) -> [Double] {
        let parsed = text.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard !parsed.contains(nil) else {
            throw .invalidValue(key: "", message: String(localized: "Enter numbers separated by commas."))
        }
        var candidate = MiriSettings()
        candidate.widthPresets = parsed.compactMap(\.self)
        try candidate.validate()
        return candidate.widthPresets
    }

    /// Writes these settings and the engine keys derived from them, changing only values that differ.
    /// `appBundleIdentifier` names Miri's own app, whose windows always float. `gestureFingers` is the strip swipe
    /// the engine intercepts, which is on only while it is tested or being tested. `nil` leaves macOS gestures alone.
    /// Leaves each key the file defines in a form Miri does not rewrite, such as an inline table, and returns each of
    /// those keys in `skipped` with the value Miri wanted there, or `nil` to remove it.
    func applying(
        to document: TOMLDocument, reduceMotion: Bool, appBundleIdentifier: String,
        gestureFingers: GestureFingers? = nil
    ) throws
        -> (document: TOMLDocument, skipped: [String: TOMLValue?])
    {
        try validate()
        var result = document
        var skipped: [String: TOMLValue?] = [:]
        func edit(_ wanted: TOMLValue?, _ change: () throws -> TOMLDocument) throws {
            do { result = try change() } catch TOMLEditError.notEditable(let path) { skipped[path] = wanted }
        }
        func set(_ value: TOMLValue, _ table: [String], _ key: String) throws {
            if result.value(at: table + [key]) != value {
                try edit(value) { try result.setting(value, table: table, key: key) }
            }
        }
        try set(.integer(Int64(innerGap)), ["miri"], "inner_gap")
        try set(.integer(Int64(outerGap)), ["miri"], "outer_gap")
        try set(.boolean(animations), ["miri"], "animations")
        try set(.boolean(launchAtLogin), ["miri"], "launch_at_login")
        try set(.boolean(showInDock), ["miri"], "show_in_dock")
        try set(.boolean(miriDock), ["miri"], "miri_dock")
        try set(.string(miriDockPlacement.rawValue), ["miri"], "miri_dock_placement")
        try set(.string(miriDockVisibility.rawValue), ["miri"], "miri_dock_visibility")
        try set(.integer(Int64(miriDockHideDelayMs)), ["miri"], "miri_dock_hide_delay_ms")
        try set(.boolean(miriDockDimInactive), ["miri"], "miri_dock_dim_inactive")
        let wasMiriDimEnabled = result.value(at: ["miri", "dim_inactive_windows"]) == .boolean(true)
        try set(.boolean(dimInactiveWindows), ["miri"], "dim_inactive_windows")
        try set(.integer(Int64(dimInactivePercent)), ["miri"], "dim_inactive_percent")
        try set(.boolean(dimFloatingWindows), ["decorations", "inactive", "dim"], "dim_floating")
        if dimInactiveWindows {
            try set(.float(-Double(dimInactivePercent) / 100.0), ["decorations", "inactive", "dim"], "opacity")
            try edit(nil) { try result.removing(table: ["decorations", "inactive", "dim"], key: "opacity_night") }
            try edit(nil) { try result.removing(table: ["decorations", "inactive", "dim"], key: "color") }
            try edit(nil) { try result.removing(table: ["options"], key: "dim_inactive_color") }
        } else if wasMiriDimEnabled {
            try edit(nil) { try result.removing(table: ["decorations", "inactive", "dim"], key: "opacity") }
            try edit(nil) { try result.removing(table: ["decorations", "inactive", "dim"], key: "opacity_night") }
            try edit(nil) { try result.removing(table: ["options"], key: "dim_inactive_windows") }
        }
        try set(.string(stripGesture.rawValue), ["miri"], "strip_gesture")
        try set(.boolean(reverseSwipe), ["miri"], "reverse_swipe")
        try set(.string(stripScrolling.rawValue), ["miri"], "strip_scrolling")
        try set(.string(swipeTarget.rawValue), ["miri"], "swipe_target")
        try set(.array(widthPresets.map(TOMLValue.float)), ["options"], "preset_column_widths")
        try set(stackLimit.tomlValue, ["options"], "stack_limit")
        try set(.string(maximizedWindowSide.rawValue), ["options"], "maximized_window_side")
        try set(.string(focusOnClose.rawValue), ["options"], "focus_on_close")
        try set(.boolean(sharedEdgeSlices), ["options"], "shared_edge_slices")
        try set(.boolean(slideWindowPictures), ["options"], "slide_window_pictures")
        try set(.boolean(focusFollowsMouse), ["options"], "focus_follows_mouse")
        try set(.boolean(mouseFollowsFocus), ["options"], "mouse_follows_focus")
        try set(.string(displayLayoutPolicy.rawValue), ["options"], "display_layout_policy")
        try set(.boolean(portableDisplayTransfer), ["options"], "portable_display_transfer")
        if animations && !reduceMotion {
            if result.value(at: ["options", "animation_speed"]) == nil {
                try set(.float(Self.animationSpeed), ["options"], "animation_speed")
            }
        } else {
            try edit(nil) { try result.removing(table: ["options"], key: "animation_speed") }
        }
        if result.value(at: ["options", "new_window_width"]) == nil {
            try set(.float(Self.newWindowWidth), ["options"], "new_window_width")
        }
        for side in ["top", "right", "bottom", "left"] {
            try set(.integer(Int64(edgePadding)), ["padding"], side)
        }
        let rule = ["windows", Self.gapRuleName]
        try set(.string(".*"), rule, "title")
        try set(.integer(Int64(windowPadding)), rule, "horizontal_padding")
        try set(.integer(Int64(windowPadding)), rule, "vertical_padding")
        // Miri's own menu bar item replaces the engine's.
        try set(.boolean(false), ["decorations", "menu"], "visible")
        let floating = ["windows", Self.floatingRuleName]
        try set(.string(".*"), floating, "title")
        try set(.string(appBundleIdentifier), floating, "bundle_id")
        try set(.boolean(true), floating, "floating")
        let gesture = ["swipe", "gesture"]
        if let gestureFingers {
            try set(.integer(Int64(gestureFingers.rawValue)), gesture, "fingers_count")
        } else {
            try edit(nil) { try result.removing(table: gesture, key: "fingers_count") }
        }
        // Not interface text: engine values.
        try set(.string(reverseSwipe ? "Reversed" : "Natural"), gesture, "direction")
        // V1 strip swipes are horizontal. The engine otherwise takes vertical swipes with the same finger count,
        // which macOS uses for Mission Control and App Exposé.
        try set(.boolean(false), gesture, "vertical")
        try set(.boolean(stripScrolling == .window), gesture, "window_landing")
        try set(.boolean(stripScrolling == .window), ["swipe", "scroll"], "window_step")
        try set(.string(swipeTarget.rawValue), gesture, "target")
        // Paging steps focus while the strip stays still under the fingers, and it overrides window_landing.
        try edit(nil) { try result.removing(table: gesture, key: "paging") }
        // The engine falls back to these deprecated keys, which would keep a swipe on that Miri turned off.
        for legacy in ["swipe_gesture_fingers", "swipe_gesture_direction"] {
            try edit(nil) { try result.removing(table: ["options"], key: legacy) }
        }
        return (result, skipped)
    }

    private static func gap(_ value: TOMLValue, key: String) throws(ConfigurationIssue) -> Int {
        guard case .integer(let gap) = value, gapRange.contains(Int(clamping: gap)) else { throw gapIssue(key) }
        return Int(gap)
    }

    private static func boolean(_ value: TOMLValue, key: String) throws(ConfigurationIssue) -> Bool {
        guard case .boolean(let flag) = value else {
            throw .invalidValue(key: key, message: String(localized: "\(key) must be true or false."))
        }
        return flag
    }

    private static func gapIssue(_ key: String) -> ConfigurationIssue {
        .invalidValue(
            key: "miri.\(key)",
            message:
                String(
                    localized:
                        "miri.\(key) must be a whole number of points from \(gapRange.lowerBound) to \(gapRange.upperBound)."
                ))
    }

    private static let presetIssue = ConfigurationIssue.invalidValue(
        key: "options.preset_column_widths",
        message:
            String(
                localized:
                    "options.preset_column_widths must list 1 to 10 increasing ratios from 0.05 to 1, such as [0.33, 0.5, 0.66]."
            )
    )

    private static let stackLimitIssue = ConfigurationIssue.invalidValue(
        key: "options.stack_limit",
        message: String(localized: "options.stack_limit must be a whole number from 1 or \"fit\".")
    )

    private static let dockHideDelayIssue = ConfigurationIssue.invalidValue(
        key: "miri.miri_dock_hide_delay_ms",
        message: String(
            localized:
                "miri.miri_dock_hide_delay_ms must be a whole number of milliseconds from \(dockHideDelayMsRange.lowerBound) to \(dockHideDelayMsRange.upperBound)."
        )
    )

    private static let dimInactivePercentIssue = ConfigurationIssue.invalidValue(
        key: "miri.dim_inactive_percent",
        message: String(
            localized:
                "miri.dim_inactive_percent must be a whole number from \(dimInactivePercentRange.lowerBound) to \(dimInactivePercentRange.upperBound)."
        )
    )
}

/// How a strip swipe and a modifier-scroll wheel input move the strip, stored in `[miri].strip_scrolling`.
public enum StripScrolling: String, Sendable {
    /// The strip follows the fingers or the wheel, then settles on a column.
    case continuous
    /// A strip swipe follows the fingers, then lands on one window, and each wheel input focuses the adjacent window:
    /// the engine's `[swipe.gesture].window_landing` and `[swipe.scroll].window_step`.
    case window
}

/// Which strip a strip swipe or a modifier-scroll wheel input moves, stored in `[miri].swipe_target`. The raw value is
/// the engine's `[swipe.gesture].target`. Keyboard commands always act on the focused strip.
public enum SwipeTarget: String, Sendable {
    /// The strip on the display under the pointer.
    case pointer
    /// The strip of the focused window, wherever the pointer is.
    case focused
}

/// The side of its stack where a maximized stacked window opens as a column of its own. The raw value is the engine's
/// `[options].maximized_window_side`.
public enum MaximizedWindowSide: String, Sendable {
    case left, right
}

/// The adjacent column that receives focus when the focused window closes or its app quits. The raw value is the
/// engine's `[options].focus_on_close`.
public enum FocusOnClose: String, Sendable {
    case left, right
}

/// What the engine does with window layouts when a monitor connects or disconnects. The raw value is the engine's
/// `[options].display_layout_policy`.
public enum DisplayLayoutPolicy: String, CaseIterable, Hashable, Sendable {
    /// Puts windows back in the columns and stacks they had on a reconnected monitor.
    case restore
    /// Leaves windows where macOS places them.
    case keep
    /// Applies the `[windows]` rules again, including each rule's display.
    case rules
}

/// Which display edge holds the Miri dock, stored in `[miri].miri_dock_placement`.
public enum MiriDockPlacement: String, CaseIterable, Hashable, Sendable {
    case topLeft = "top_left"
    case left
    case right
    case bottom

    /// Vertical edges pivot the strip pill into a vertical side rail.
    public var isVertical: Bool { self == .left || self == .right }
}

/// When the Miri dock reveals itself, stored in `[miri].miri_dock_visibility`.
public enum MiriDockVisibility: String, CaseIterable, Hashable, Sendable {
    /// Hidden at rest and on single keyboard taps; reveals during trackpad swipes, window drags, and edge hover.
    case contextualPeek = "contextual_peek"
    /// Always visible while window management is running.
    case always
}

/// How many windows one stack holds. The engine caps a count at what fits on the display the stack is on.
public enum StackLimit: Hashable, Sendable {
    /// As many windows as fit in a column at the engine's minimum window height.
    case fit
    case count(Int)

    /// The engine's `MIN_WINDOW_HEIGHT` in points.
    public static let minimumWindowHeight = 200

    /// How many windows fit in a column `columnHeight` points tall, counted as the engine counts them.
    public static func fitCount(columnHeight: Double) -> Int {
        max(1, Int(columnHeight) / minimumWindowHeight)
    }

    /// The counts Settings offers: 1 up to `fit`, plus `configured` when it is larger, so a number set by hand stays selectable.
    public static func offeredCounts(fit: Int, configured: StackLimit) -> [Int] {
        var counts = Array(1...max(1, fit))
        if case .count(let count) = configured, count > counts.count { counts.append(count) }
        return counts
    }

    var tomlValue: TOMLValue {
        switch self {
        case .fit: .string("fit")
        case .count(let count): .integer(Int64(count))
        }
    }
}

/// A problem that stops Miri from using or changing its configuration file. Miri keeps the last valid settings.
public enum ConfigurationIssue: Error, Equatable, Sendable, CustomStringConvertible {
    case invalidTOML(TOMLError)
    case invalidValue(key: String, message: String)
    case unreadable(String)
    case unwritable(String)
    case notEditable(String)

    public var description: String {
        switch self {
        case .invalidTOML(let error):
            String(localized: "The configuration file is not valid TOML. \(error.description)")
        case .invalidValue(_, let message): message
        case .unreadable(let reason): String(localized: "Miri cannot read the configuration file. \(reason)")
        case .unwritable(let reason): String(localized: "Miri cannot save the configuration file. \(reason)")
        case .notEditable(let reason): reason
        }
    }

    private static let menuSummaryLimit = 80

    /// One line for the menu bar menu, cut to fit with the line number before the message so the cut keeps it.
    public var menuSummary: String {
        let summary =
            switch self {
            case .invalidTOML(let error):
                String(localized: "Configuration error on line \(error.line): \(error.message)")
            default: String(localized: "Configuration error: \(description)")
            }
        guard summary.count > Self.menuSummaryLimit else { return summary }
        return summary.prefix(Self.menuSummaryLimit - 1) + "…"
    }
}
