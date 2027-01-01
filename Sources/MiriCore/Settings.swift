/// Miri's user settings, read from and written to the `[miri]` section and the engine keys Miri owns.
public struct MiriSettings: Equatable, Sendable {
    /// Provisional range in points. The engine clamps per-window padding to 50, so larger inner gaps would be lost.
    public static let gapRange = 0...32
    public static let dimInactivePercentRange = 10...80
    public static let dockHideDelayMsRange = 200...3000
    public static let focusBorderWidthRange = 1.0...6.0
    // Not interface text: hex color codes.
    public static let defaultFocusBorderColor = "#4F6BF5"
    // Not interface text: hex color code.
    static let engineDefaultFocusBorderColor = "#FFFFFF"
    static let engineDefaultFocusBorderWidth = 2.0
    static let presetRange = 0.05...1.0
    static let presetCountRange = 1...10
    /// The engine's exponential ease-out rate when animation is on. Unset in the engine means instant movement.
    static let animationSpeed = 14.0
    /// The share of the display width a window that opens while the engine runs starts at. Windows open when the
    /// engine starts keep their widths.
    static let defaultNewWindowWidth = 0.5
    static let gapRuleName = "miri-gaps"
    static let floatingRuleName = "miri-settings"

    public var innerGap = 8
    public var outerGap = 8
    public var widthPresets = [0.25, 0.33, 0.5, 0.66, 0.75]
    public var newWindowWidth = NewWindowWidth.ratio(defaultNewWindowWidth)
    public var stackLimit = StackLimit.count(5)
    public var stackLayout = StackLayout.split
    public var maximizedWindowSide = MaximizedWindowSide.right
    public var focusOnClose = FocusOnClose.left
    /// When focusing a column automatically centers it on its display.
    public var autoCenter = AutoCenterMode.off
    /// Draws a rounded border around the focused window.
    public var focusBorder = false
    /// Hex color (`#RRGGBB`) for the focused window border.
    public var focusBorderColor = defaultFocusBorderColor
    /// Width of the focused window border in points.
    public var focusBorderWidth = engineDefaultFocusBorderWidth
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
    /// Shows pictures of the windows in the window overview instead of app icons, where macOS already allows Screen
    /// Recording.
    public var overviewPreviews = true
    /// The fingers that swipe up to open the window overview and down to go to the window in the middle. `nil` leaves the swipe off.
    public var overviewFingers: GestureFingers?
    /// Moves keyboard focus to the window under the pointer as it moves, without scrolling the strip.
    public var focusFollowsMouse = false
    /// Moves the pointer to the centre of a window that a Miri command focuses. A click, Cmd-Tab, or an app that
    /// brings its own window forward leaves the pointer in place.
    public var mouseFollowsFocus = false
    /// Darkens unfocused windows across all displays so the focused window stands out.
    public var dimInactiveWindows = false
    public var dimInactivePercent = 25
    /// Whether floating and Picture-in-Picture windows also dim when unfocused.
    public var dimFloatingWindows = false
    public var miriDock = true
    /// Which display edge holds the Miri dock. Horizontal edges render a strip pill; vertical edges pivot into a rail.
    public var miriDockPlacement = MiriDockPlacement.bottom
    /// When the Miri dock appears: contextual peek (swipe, drag, or edge hover) or always visible.
    public var miriDockVisibility = MiriDockVisibility.contextualPeek
    /// How long the Miri dock stays visible in contextual peek mode before auto-hiding, in milliseconds.
    public var miriDockHideDelayMs = 500
    /// Dims the Miri dock chrome when inactive-window dimming is enabled, distinct from off-screen slot dimming.
    public var miriDockDimInactive = false
    /// Shows the on-demand shortcut cheat sheet when holding Control-Option.
    public var cheatSheetHold = true
    /// Shows the number of the desktop in view beside Miri's menu bar icon while there are two or more desktops.
    public var menuBarDesktopNumber = false
    /// Whether an empty desktop stays when the user goes to another one.
    public var keepEmptyDesktops = true
    /// Shows the number of the new desktop on the screen for a moment after a switch.
    public var desktopNumberOnSwitch = false
    /// What the engine does with window layouts when a monitor connects or disconnects.
    public var displayLayoutPolicy = DisplayLayoutPolicy.restore
    /// Under the restore policy, carries a replaced monitor's columns and stacks to a different physical monitor that
    /// has no saved arrangement.
    public var portableDisplayTransfer = false

    public init() {}

    /// Reads settings from a document. Missing keys keep their defaults.
    init(document: TOMLDocument) throws(ConfigurationIssue) {
        try Self.readInt(
            ["miri", "inner_gap"], in: Self.gapRange, from: document, into: &innerGap,
            issue: Self.gapIssue("inner_gap"))
        try Self.readInt(
            ["miri", "outer_gap"], in: Self.gapRange, from: document, into: &outerGap,
            issue: Self.gapIssue("outer_gap"))
        try Self.readBool(["miri", "animations"], from: document, into: &animations)
        try Self.readBool(["miri", "launch_at_login"], from: document, into: &launchAtLogin)
        try Self.readBool(["miri", "show_in_dock"], from: document, into: &showInDock)
        try Self.readBool(["miri", "miri_dock"], from: document, into: &miriDock)
        try Self.readEnum(
            ["miri", "miri_dock_placement"], from: document, into: &miriDockPlacement,
            message: String(
                localized: "miri.miri_dock_placement must be \"top_left\", \"left\", \"right\", or \"bottom\"."))
        try Self.readEnum(
            ["miri", "miri_dock_visibility"], from: document, into: &miriDockVisibility,
            message: String(localized: "miri.miri_dock_visibility must be \"contextual_peek\" or \"always\"."))
        try Self.readInt(
            ["miri", "miri_dock_hide_delay_ms"], in: Self.dockHideDelayMsRange, from: document,
            into: &miriDockHideDelayMs, issue: Self.dockHideDelayIssue)
        try Self.readBool(["miri", "miri_dock_dim_inactive"], from: document, into: &miriDockDimInactive)
        try Self.readBool(["miri", "cheat_sheet_hold"], from: document, into: &cheatSheetHold)
        try Self.readBool(["miri", "menu_bar_desktop_number"], from: document, into: &menuBarDesktopNumber)
        try Self.readBool(["miri", "dim_inactive_windows"], from: document, into: &dimInactiveWindows)
        try Self.readInt(
            ["miri", "dim_inactive_percent"], in: Self.dimInactivePercentRange, from: document,
            into: &dimInactivePercent, issue: Self.dimInactivePercentIssue)
        try Self.readBool(
            ["decorations", "inactive", "dim", "dim_floating"], from: document, into: &dimFloatingWindows)
        try Self.readEnum(
            ["miri", "strip_gesture"], from: document, into: &stripGesture,
            message: String(localized: "miri.strip_gesture must be \"off\", \"three\", or \"four\"."))
        try Self.readBool(["miri", "reverse_swipe"], from: document, into: &reverseSwipe)
        try Self.readEnum(
            ["miri", "strip_scrolling"], from: document, into: &stripScrolling,
            message: String(localized: "miri.strip_scrolling must be \"continuous\" or \"window\"."))
        try Self.readEnum(
            ["miri", "swipe_target"], from: document, into: &swipeTarget,
            message: String(localized: "miri.swipe_target must be \"pointer\" or \"focused\"."))
        if let value = document.value(at: ["options", "preset_column_widths"]) {
            guard case .array(let items) = value else { throw Self.presetIssue }
            let parsed = try items.map { item throws(ConfigurationIssue) in
                guard let ratio = Self.numericValue(item) else { throw Self.presetIssue }
                return ratio
            }
            try Self.validateWidthPresets(parsed)
            widthPresets = parsed
        }
        if let value = document.value(at: ["options", "new_window_width"]) {
            guard let ratio = Self.numericValue(value), ratio.isFinite, ratio > 0, ratio <= 1 else {
                throw Self.newWindowWidthIssue
            }
            newWindowWidth = .ratio(ratio)
        } else if let value = document.value(at: ["miri", "new_window_width"]) {
            guard case .string("app") = value else { throw Self.miriNewWindowWidthIssue }
            newWindowWidth = .appSize
        }
        if let value = document.value(at: ["options", "stack_limit"]) {
            switch value {
            case .integer(let count) where count >= 1: stackLimit = .count(Int(clamping: count))
            case .string("fit"): stackLimit = .fit
            default: throw Self.stackLimitIssue
            }
        }
        try Self.readEnum(
            ["options", "stack_layout"], from: document, into: &stackLayout,
            message: String(localized: "options.stack_layout must be \"split\" or \"full_height\"."))
        try Self.readEnum(
            ["options", "maximized_window_side"], from: document, into: &maximizedWindowSide,
            message: String(localized: "options.maximized_window_side must be \"left\" or \"right\"."))
        try Self.readEnum(
            ["options", "focus_on_close"], from: document, into: &focusOnClose,
            message: String(localized: "options.focus_on_close must be \"left\" or \"right\"."))
        if let value = document.value(at: ["options", "auto_center"]) {
            switch value {
            case .boolean(false): autoCenter = .off
            case .boolean(true): autoCenter = .always
            case .string("wide"): autoCenter = .wide
            default: throw Self.autoCenterIssue
            }
        }
        if document.value(at: ["decorations", "active", "border", "enabled"]) != nil {
            try Self.readBool(["decorations", "active", "border", "enabled"], from: document, into: &focusBorder)
        } else if document.value(at: ["options", "border_active_window"]) != nil {
            try Self.readBool(["options", "border_active_window"], from: document, into: &focusBorder)
        }
        if let value = document.value(at: ["decorations", "active", "border", "color"]) {
            guard case .string(let raw) = value, let normalized = Self.normalizedHexColor(raw) else {
                throw Self.focusBorderColorIssue
            }
            focusBorderColor = normalized
        } else if focusBorder {
            if case .string(let legacy) = document.value(at: ["options", "border_color"]),
                let normalized = Self.normalizedHexColor(legacy)
            {
                focusBorderColor = normalized
            } else {
                focusBorderColor = Self.engineDefaultFocusBorderColor
            }
        }
        if let value = document.value(at: ["decorations", "active", "border", "width"]) {
            guard let width = Self.numericValue(value), width.isFinite, width >= 0 else {
                throw Self.focusBorderWidthIssue
            }
            focusBorderWidth = width
        } else if focusBorder, let legacy = document.value(at: ["options", "border_width"]),
            let width = Self.numericValue(legacy), width.isFinite, width >= 0
        {
            focusBorderWidth = width
        }
        try Self.readBool(["options", "shared_edge_slices"], from: document, into: &sharedEdgeSlices)
        try Self.readBool(["options", "slide_window_pictures"], from: document, into: &slideWindowPictures)
        try Self.readBool(["overview", "previews"], from: document, into: &overviewPreviews)
        if let value = document.value(at: ["swipe", "gesture", "overview_fingers"]) {
            guard case .integer(let count) = value, let fingers = GestureFingers(rawValue: Int(clamping: count)) else {
                throw Self.overviewFingersIssue
            }
            overviewFingers = fingers
        }
        try Self.readBool(["options", "focus_follows_mouse"], from: document, into: &focusFollowsMouse)
        try Self.readBool(["options", "mouse_follows_focus"], from: document, into: &mouseFollowsFocus)
        try Self.readEnum(
            ["options", "display_layout_policy"], from: document, into: &displayLayoutPolicy,
            message: String(localized: "options.display_layout_policy must be \"restore\", \"keep\", or \"rules\"."))
        try Self.readBool(["options", "portable_display_transfer"], from: document, into: &portableDisplayTransfer)
        var removesEmptyDesktops = false
        try Self.readBool(["options", "reap_empty_workspaces"], from: document, into: &removesEmptyDesktops)
        keepEmptyDesktops = !removesEmptyDesktops
        try Self.readBool(["decorations", "workspace_popup_status"], from: document, into: &desktopNumberOnSwitch)
    }

    public func validate() throws(ConfigurationIssue) {
        for (key, gap) in [("inner_gap", innerGap), ("outer_gap", outerGap)] where !Self.gapRange.contains(gap) {
            throw Self.gapIssue(key)
        }
        try Self.validateWidthPresets(widthPresets)
        if case .ratio(let ratio) = newWindowWidth, !(ratio.isFinite && ratio > 0 && ratio <= 1) {
            throw Self.newWindowWidthIssue
        }
        if case .count(let count) = stackLimit, count < 1 { throw Self.stackLimitIssue }
        if !Self.dockHideDelayMsRange.contains(miriDockHideDelayMs) { throw Self.dockHideDelayIssue }
        if !Self.dimInactivePercentRange.contains(dimInactivePercent) { throw Self.dimInactivePercentIssue }
        if Self.normalizedHexColor(focusBorderColor) == nil { throw Self.focusBorderColorIssue }
        if !(focusBorderWidth.isFinite && focusBorderWidth >= 0) {
            throw Self.focusBorderWidthIssue
        }
    }

    private static func validateWidthPresets(_ presets: [Double]) throws(ConfigurationIssue) {
        guard Self.presetCountRange.contains(presets.count),
            presets.allSatisfy(Self.presetRange.contains),
            zip(presets, presets.dropFirst()).allSatisfy({ $0 < $1 })
        else { throw Self.presetIssue }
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
        let presets = parsed.compactMap(\.self)
        try validateWidthPresets(presets)
        return presets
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
        try set(.boolean(cheatSheetHold), ["miri"], "cheat_sheet_hold")
        try set(.boolean(menuBarDesktopNumber), ["miri"], "menu_bar_desktop_number")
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
        try set(.string(stackLayout.rawValue), ["options"], "stack_layout")
        try set(.string(maximizedWindowSide.rawValue), ["options"], "maximized_window_side")
        try set(.string(focusOnClose.rawValue), ["options"], "focus_on_close")
        try set(autoCenter.tomlValue, ["options"], "auto_center")
        let normalizedBorderColor = Self.normalizedHexColor(focusBorderColor) ?? Self.defaultFocusBorderColor
        let wasBorderEnabled = result.value(at: ["decorations", "active", "border", "enabled"]) == .boolean(true)
        let hasLegacyBorderEnabled = result.value(at: ["options", "border_active_window"]) == .boolean(true)
        if focusBorder {
            let effectiveBefore: Bool = wasBorderEnabled || hasLegacyBorderEnabled
            try set(.boolean(true), ["decorations", "active", "border"], "enabled")
            let existingColor = result.value(at: ["decorations", "active", "border", "color"])
            let existingColorMatches: Bool =
                if case .string(let raw) = existingColor {
                    Self.normalizedHexColor(raw) == normalizedBorderColor
                } else if existingColor == nil && effectiveBefore {
                    if case .string(let legacy) = result.value(at: ["options", "border_color"]),
                        let legacyHex = Self.normalizedHexColor(legacy)
                    {
                        legacyHex == normalizedBorderColor
                    } else {
                        Self.engineDefaultFocusBorderColor == normalizedBorderColor
                    }
                } else {
                    false
                }
            if !existingColorMatches {
                try set(.string(normalizedBorderColor), ["decorations", "active", "border"], "color")
                try edit(nil) { try result.removing(table: ["decorations", "active", "border"], key: "color_night") }
            }
            let existingWidth = result.value(at: ["decorations", "active", "border", "width"])
            let existingWidthMatches: Bool =
                if let current = existingWidth.flatMap(Self.numericValue) {
                    current == focusBorderWidth
                } else if existingWidth == nil && effectiveBefore {
                    if let legacy = result.value(at: ["options", "border_width"]).flatMap(Self.numericValue) {
                        legacy == focusBorderWidth
                    } else {
                        Self.engineDefaultFocusBorderWidth == focusBorderWidth
                    }
                } else {
                    false
                }
            if !existingWidthMatches {
                try set(.float(focusBorderWidth), ["decorations", "active", "border"], "width")
            }
        } else if wasBorderEnabled || hasLegacyBorderEnabled {
            try set(.boolean(false), ["decorations", "active", "border"], "enabled")
        }
        try set(.boolean(sharedEdgeSlices), ["options"], "shared_edge_slices")
        try set(.boolean(slideWindowPictures), ["options"], "slide_window_pictures")
        if !overviewPreviews || result.value(at: ["overview", "previews"]) != nil {
            try set(.boolean(overviewPreviews), ["overview"], "previews")
        }
        try set(.boolean(focusFollowsMouse), ["options"], "focus_follows_mouse")
        try set(.boolean(mouseFollowsFocus), ["options"], "mouse_follows_focus")
        try set(.string(displayLayoutPolicy.rawValue), ["options"], "display_layout_policy")
        try set(.boolean(portableDisplayTransfer), ["options"], "portable_display_transfer")
        if !keepEmptyDesktops || result.value(at: ["options", "reap_empty_workspaces"]) != nil {
            try set(.boolean(!keepEmptyDesktops), ["options"], "reap_empty_workspaces")
        }
        if desktopNumberOnSwitch || result.value(at: ["decorations", "workspace_popup_status"]) != nil {
            try set(.boolean(desktopNumberOnSwitch), ["decorations"], "workspace_popup_status")
        }
        if animations && !reduceMotion {
            if result.value(at: ["options", "animation_speed"]) == nil {
                try set(.float(Self.animationSpeed), ["options"], "animation_speed")
            }
        } else {
            try edit(nil) { try result.removing(table: ["options"], key: "animation_speed") }
        }
        switch newWindowWidth {
        case .ratio(let ratio):
            let existing = result.value(at: ["options", "new_window_width"])
            if existing.flatMap(Self.numericValue) != ratio {
                try set(.float(ratio), ["options"], "new_window_width")
            }
            try edit(nil) { try result.removing(table: ["miri"], key: "new_window_width") }
        case .appSize:
            try edit(nil) { try result.removing(table: ["options"], key: "new_window_width") }
            try set(.string("app"), ["miri"], "new_window_width")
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
        if let overviewFingers {
            try set(.integer(Int64(overviewFingers.rawValue)), gesture, "overview_fingers")
        } else {
            try edit(nil) { try result.removing(table: gesture, key: "overview_fingers") }
        }
        // Not interface text: engine values.
        try set(.string(reverseSwipe ? "Reversed" : "Natural"), gesture, "direction")
        // Strip swipes are horizontal. Keep vertical explicitly disabled so standalone Lua builds and older
        // engine binaries do not take vertical swipes that macOS uses for Mission Control and App Exposé.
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

    /// Validates a 6-digit hex color string (with or without leading `#`) and returns `#RRGGBB` in uppercase.
    public static func normalizedHexColor(_ raw: String) -> String? {
        let stripped = raw.hasPrefix("#") ? String(raw.dropFirst()) : raw
        guard stripped.count == 6,
            stripped.utf8.allSatisfy({ byte in
                (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x46) || (byte >= 0x61 && byte <= 0x66)
            })
        else { return nil }
        return "#\(stripped.uppercased())"
    }

    private static func numericValue(_ value: TOMLValue) -> Double? {
        switch value {
        case .float(let number): number
        case .integer(let number): Double(number)
        default: nil
        }
    }

    private static func readBool(
        _ path: [String], from document: TOMLDocument, into target: inout Bool
    ) throws(ConfigurationIssue) {
        guard let value = document.value(at: path) else { return }
        let key = path.joined(separator: ".")
        guard case .boolean(let flag) = value else {
            throw .invalidValue(key: key, message: String(localized: "\(key) must be true or false."))
        }
        target = flag
    }

    private static func readEnum<T: RawRepresentable>(
        _ path: [String], from document: TOMLDocument, into target: inout T,
        message: @autoclosure () -> String
    ) throws(ConfigurationIssue) where T.RawValue == String {
        guard let value = document.value(at: path) else { return }
        guard case .string(let name) = value, let parsed = T(rawValue: name) else {
            throw .invalidValue(key: path.joined(separator: "."), message: message())
        }
        target = parsed
    }

    private static func readInt(
        _ path: [String], in range: ClosedRange<Int>, from document: TOMLDocument, into target: inout Int,
        issue: @autoclosure () -> ConfigurationIssue
    ) throws(ConfigurationIssue) {
        guard let value = document.value(at: path) else { return }
        guard case .integer(let number) = value, range.contains(Int(clamping: number)) else {
            throw issue()
        }
        target = Int(number)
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

    private static let autoCenterIssue = ConfigurationIssue.invalidValue(
        key: "options.auto_center",
        message: String(localized: "options.auto_center must be false, true, or \"wide\".")
    )

    private static let stackLimitIssue = ConfigurationIssue.invalidValue(
        key: "options.stack_limit",
        message: String(localized: "options.stack_limit must be a whole number from 1 or \"fit\".")
    )

    private static let overviewFingersIssue = ConfigurationIssue.invalidValue(
        key: "swipe.gesture.overview_fingers",
        message: String(localized: "swipe.gesture.overview_fingers must be 3 or 4.")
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

    private static let newWindowWidthIssue = ConfigurationIssue.invalidValue(
        key: "options.new_window_width",
        message: String(localized: "options.new_window_width must be a number greater than 0 and up to 1.")
    )

    private static let miriNewWindowWidthIssue = ConfigurationIssue.invalidValue(
        key: "miri.new_window_width",
        message: String(localized: "miri.new_window_width must be \"app\".")
    )

    private static let focusBorderColorIssue = ConfigurationIssue.invalidValue(
        key: "decorations.active.border.color",
        message: String(
            localized: "decorations.active.border.color must be a 6-digit hex color such as \"#4F6BF5\".")
    )

    private static let focusBorderWidthIssue = ConfigurationIssue.invalidValue(
        key: "decorations.active.border.width",
        message: String(localized: "decorations.active.border.width must be 0 or greater.")
    )
}

/// The width a window opening while Miri runs starts at, stored in `[options].new_window_width`
/// (or `[miri].new_window_width = "app"` when keeping the app's own width).
public enum NewWindowWidth: Hashable, Sendable {
    /// A fraction of the display's tiling width (`0 < ratio <= 1`).
    case ratio(Double)
    /// Keeps the width the application opens with (`options.new_window_width` omitted).
    case appSize

    /// The choices Settings offers in order: `presets`, plus `preserving` and `selected` when either is a
    /// custom ratio not already listed, followed by `.appSize`.
    public static func offeredOptions(
        presets: [Double], preserving saved: Self? = nil, selected: Self? = nil
    ) -> [Self] {
        var options = presets.map(Self.ratio)
        for extra in [saved, selected] {
            if case .ratio(let ratio) = extra, !options.contains(.ratio(ratio)) {
                options.append(.ratio(ratio))
            }
        }
        options.append(.appSize)
        return options
    }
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

/// When focusing a column automatically centers it on its display, stored in `[options].auto_center`.
public enum AutoCenterMode: Hashable, Sendable {
    /// Scrolls only far enough to reveal the focused column (`false`).
    case off
    /// Centers automatically on wide displays (aspect ratio 2:1 or wider) and reveals on narrower displays (`"wide"`).
    case wide
    /// Centers automatically on every display (`true`).
    case always

    var tomlValue: TOMLValue {
        switch self {
        case .off: .boolean(false)
        case .wide: .string("wide")
        case .always: .boolean(true)
        }
    }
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

/// How windows in a multi-window stack share their column's vertical space, stored in `[options].stack_layout`.
public enum StackLayout: String, CaseIterable, Hashable, Sendable {
    /// Stacked windows divide the column's height vertically (`"split"`).
    case split
    /// Every stacked window fills the column's full height, with one window in front (`"full_height"`).
    case fullHeight = "full_height"
}

/// How many windows one stack holds. In split-height mode, the engine caps a count at what fits on the display
/// the stack is on; in full-height mode, `.fit` means no limit and numeric caps apply without display-height capping.
public enum StackLimit: Hashable, Sendable {
    /// As many windows as fit in a column at the engine's minimum window height (or no limit in full-height mode).
    case fit
    case count(Int)

    /// The engine's `MIN_WINDOW_HEIGHT` in points.
    public static let minimumWindowHeight = 200
    /// Highest default numeric cap shown in Settings when full-height stacks remove the display-height cap.
    public static let fullHeightMaxOffered = 8

    /// How many windows fit in a column `columnHeight` points tall, counted as the engine counts them.
    public static func fitCount(columnHeight: Double) -> Int {
        max(1, Int(columnHeight) / minimumWindowHeight)
    }

    /// Label shown for `.fit` in Settings > Layout > Stacks.
    public static func unlimitedOptionTitle(for layout: StackLayout) -> String {
        switch layout {
        case .split: String(localized: "Fit the display")
        case .fullHeight: String(localized: "No limit")
        }
    }

    /// The counts Settings offers: in split-height mode `1...max(1, fit)`, in full-height mode
    /// `1...max(fullHeightMaxOffered, fit)`, plus `configured` when larger so a hand-set number stays selectable.
    public static func offeredCounts(
        fit: Int, configured: StackLimit, layout: StackLayout = .split
    ) -> [Int] {
        let upper =
            switch layout {
            case .split: max(1, fit)
            case .fullHeight: max(fullHeightMaxOffered, fit)
            }
        var counts = Array(1...upper)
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
