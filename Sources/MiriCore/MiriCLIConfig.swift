import Foundation

/// Typed JSON value used for deterministic sorted-key CLI payloads across `settings`, `rules`, `shortcuts`, and `status`.
public enum MiriCLIJSON: Encodable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case uint(UInt64)
    case double(Double)
    case string(String)
    case array([MiriCLIJSON])
    case object([String: MiriCLIJSON])

    public func encode(to encoder: any Encoder) throws {
        switch self {
        case .null:
            var container = encoder.singleValueContainer()
            try container.encodeNil()
        case .bool(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .int(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .uint(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .double(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .string(let value):
            var container = encoder.singleValueContainer()
            try container.encode(value)
        case .array(let items):
            var container = encoder.unkeyedContainer()
            for item in items {
                try container.encode(item)
            }
        case .object(let dict):
            var container = encoder.container(keyedBy: DynamicCodingKey.self)
            for key in dict.keys.sorted() {
                try container.encode(dict[key] ?? .null, forKey: DynamicCodingKey(key))
            }
        }
    }

    public func encodedString() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        return String(decoding: data, as: UTF8.self)
    }

    private struct DynamicCodingKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }

        init(_ value: String) {
            self.stringValue = value
        }

        init?(stringValue: String) {
            self.stringValue = stringValue
        }

        init?(intValue: Int) {
            nil
        }
    }
}

/// Snapshot of Sparkle update preferences exposed through `miri settings` when the app runs.
public struct MiriCLIUpdaterState: Equatable, Sendable {
    public let supported: Bool
    public let autoCheckUpdates: Bool
    public let autoInstallUpdates: Bool

    public init(supported: Bool, autoCheckUpdates: Bool, autoInstallUpdates: Bool) {
        self.supported = supported
        self.autoCheckUpdates = autoCheckUpdates
        self.autoInstallUpdates = autoInstallUpdates
    }
}

/// Every user-editable setting exposed by `miri settings`.
public enum MiriCLISettingKey: String, CaseIterable, Equatable, Sendable {
    // General
    case launchAtLogin = "launch_at_login"
    case showInDock = "show_in_dock"
    case focusFollowsMouse = "focus_follows_mouse"
    case mouseFollowsFocus = "mouse_follows_focus"
    case autoCheckUpdates = "auto_check_updates"
    case autoInstallUpdates = "auto_install_updates"

    // Layout
    case innerGap = "inner_gap"
    case outerGap = "outer_gap"
    case widthPresets = "width_presets"
    case newWindowWidth = "new_window_width"
    case stackLimit = "stack_limit"
    case stackLayout = "stack_layout"
    case maximizedWindowSide = "maximized_window_side"
    case focusOnClose = "focus_on_close"
    case autoCenter = "auto_center"
    case focusBorder = "focus_border"
    case focusBorderColor = "focus_border_color"
    case focusBorderWidth = "focus_border_width"
    case animations = "animations"
    case sharedEdgeSlices = "shared_edge_slices"
    case slideWindowPictures = "slide_window_pictures"
    case overviewPreviews = "overview_previews"
    case dimInactiveWindows = "dim_inactive_windows"
    case dimInactivePercent = "dim_inactive_percent"
    case dimFloatingWindows = "dim_floating_windows"
    case miriDock = "miri_dock"
    case miriDockPlacement = "miri_dock_placement"
    case miriDockVisibility = "miri_dock_visibility"
    case miriDockHideDelayMs = "miri_dock_hide_delay_ms"
    case miriDockDimInactive = "miri_dock_dim_inactive"
    case displayLayoutPolicy = "display_layout_policy"
    case portableDisplayTransfer = "portable_display_transfer"

    // Shortcuts
    case cheatSheetHold = "cheat_sheet_hold"

    // Gestures
    case stripGesture = "strip_gesture"
    case reverseSwipe = "reverse_swipe"
    case stripScrolling = "strip_scrolling"
    case swipeTarget = "swipe_target"
    case overviewGesture = "overview_gesture"

    public static func parse(_ raw: String) -> MiriCLISettingKey? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
        return MiriCLISettingKey(rawValue: normalized)
    }

    public var isUpdaterSetting: Bool {
        self == .autoCheckUpdates || self == .autoInstallUpdates
    }

    public var requiresScreenRecording: Bool {
        self == .sharedEdgeSlices || self == .slideWindowPictures || self == .overviewPreviews
    }

    public var section: String {
        switch self {
        case .launchAtLogin, .showInDock, .focusFollowsMouse, .mouseFollowsFocus,
            .autoCheckUpdates, .autoInstallUpdates:
            "general"
        case .cheatSheetHold:
            "shortcuts"
        case .stripGesture, .reverseSwipe, .stripScrolling, .swipeTarget, .overviewGesture:
            "gestures"
        default:
            "layout"
        }
    }

    public var typeName: String {
        switch self {
        case .launchAtLogin, .showInDock, .focusFollowsMouse, .mouseFollowsFocus,
            .autoCheckUpdates, .autoInstallUpdates, .focusBorder, .animations,
            .sharedEdgeSlices, .slideWindowPictures, .overviewPreviews, .dimInactiveWindows,
            .dimFloatingWindows, .miriDock, .miriDockDimInactive,
            .portableDisplayTransfer, .cheatSheetHold, .reverseSwipe:
            "bool"
        case .innerGap, .outerGap, .dimInactivePercent, .miriDockHideDelayMs:
            "int"
        case .focusBorderWidth:
            "number"
        case .focusBorderColor:
            "hex_color"
        case .widthPresets:
            // Not interface text
            "number[]"
        case .newWindowWidth:
            "ratio_or_app"
        case .stackLimit:
            "int_or_fit"
        case .stackLayout, .maximizedWindowSide, .focusOnClose, .autoCenter,
            .miriDockPlacement, .miriDockVisibility, .displayLayoutPolicy,
            .stripGesture, .stripScrolling, .swipeTarget, .overviewGesture:
            "enum"
        }
    }

    public var allowedDescription: String {
        switch self {
        case .launchAtLogin, .showInDock, .focusFollowsMouse, .mouseFollowsFocus,
            .autoCheckUpdates, .autoInstallUpdates, .focusBorder, .animations,
            .sharedEdgeSlices, .slideWindowPictures, .overviewPreviews, .dimInactiveWindows,
            .dimFloatingWindows, .miriDock, .miriDockDimInactive,
            .portableDisplayTransfer, .cheatSheetHold, .reverseSwipe:
            // Not interface text
            "true | false"
        case .innerGap, .outerGap:
            // Not interface text
            "integer \(MiriSettings.gapRange.lowerBound)...\(MiriSettings.gapRange.upperBound)"
        case .widthPresets:
            // Not interface text
            "1..10 increasing ratios in 0.05...1.0 (e.g. 0.25,0.33,0.5,0.66,0.75)"
        case .newWindowWidth:
            // Not interface text
            "ratio in (0, 1] or \"app\""
        case .stackLimit:
            // Not interface text
            "integer >= 1 or \"fit\""
        case .stackLayout:
            // Not interface text
            "split | full_height"
        case .maximizedWindowSide:
            // Not interface text
            "left | right"
        case .focusOnClose:
            // Not interface text
            "left | right"
        case .autoCenter:
            // Not interface text
            "off | wide | always (aliases: false, true)"
        case .focusBorderColor:
            // Not interface text
            "#RRGGBB"
        case .focusBorderWidth:
            // Not interface text
            "number >= 0 (recommended 1...6)"
        case .dimInactivePercent:
            // Not interface text
            "integer \(MiriSettings.dimInactivePercentRange.lowerBound)...\(MiriSettings.dimInactivePercentRange.upperBound)"
        case .miriDockPlacement:
            // Not interface text
            "top_left | left | right | bottom"
        case .miriDockVisibility:
            // Not interface text
            "contextual_peek | always"
        case .miriDockHideDelayMs:
            // Not interface text
            "integer \(MiriSettings.dockHideDelayMsRange.lowerBound)...\(MiriSettings.dockHideDelayMsRange.upperBound)"
        case .displayLayoutPolicy:
            // Not interface text
            "restore | keep | rules"
        case .stripGesture, .overviewGesture:
            // Not interface text
            "off | three | four"
        case .stripScrolling:
            // Not interface text
            "continuous | window"
        case .swipeTarget:
            // Not interface text
            "pointer | focused"
        }
    }

    public var summary: String {
        switch self {
        // Not interface text
        case .launchAtLogin: "Launch Miri automatically at login."
        // Not interface text
        case .showInDock: "Show Miri's icon in the macOS Dock and Cmd-Tab."
        // Not interface text
        case .focusFollowsMouse: "Focus the window under the pointer as it moves."
        // Not interface text
        case .mouseFollowsFocus: "Move the pointer to windows focused by Miri commands."
        // Not interface text
        case .autoCheckUpdates: "Check for updates automatically (direct DMG installs only)."
        // Not interface text
        case .autoInstallUpdates: "Install updates silently in the background (direct DMG installs only)."
        // Not interface text
        case .innerGap: "Gap in points between adjacent tiled windows."
        // Not interface text
        case .outerGap: "Gap in points between tiled windows and display edges."
        // Not interface text
        case .widthPresets: "Ordered column width ratios cycled by resize commands."
        // Not interface text
        case .newWindowWidth: "Initial width ratio for new windows, or \"app\" to keep the app's width."
        // Not interface text
        case .stackLimit: "Maximum windows per stack, or \"fit\" (fit display / no limit in full_height)."
        // Not interface text
        case .stackLayout: "Split stacked windows vertically or show the active window at full height."
        // Not interface text
        case .maximizedWindowSide: "Side of its stack where a maximized stacked window opens."
        // Not interface text
        case .focusOnClose: "Adjacent column focused when the active window closes."
        // Not interface text
        case .autoCenter: "When focusing a column automatically centers it on its display."
        // Not interface text
        case .focusBorder: "Draw a rounded border around the focused window."
        // Not interface text
        case .focusBorderColor: "Hex color (#RRGGBB) for the focused window border."
        // Not interface text
        case .focusBorderWidth: "Width in points for the focused window border."
        // Not interface text
        case .animations: "Animate strip and window movement."
        // Not interface text
        case .sharedEdgeSlices: "Show off-screen window edge slices next to another display (Screen Recording)."
        // Not interface text
        case .slideWindowPictures: "Slide captured window pictures during strip motion (Screen Recording)."
        // Not interface text
        case .overviewPreviews: "Show window pictures in the window overview (Screen Recording)."
        // Not interface text
        case .dimInactiveWindows: "Dim unfocused windows across displays."
        // Not interface text
        case .dimInactivePercent: "Dimming strength percentage for unfocused windows."
        // Not interface text
        case .dimFloatingWindows: "Also dim unfocused floating and Picture-in-Picture windows."
        // Not interface text
        case .miriDock: "Show the Miri strip dock."
        // Not interface text
        case .miriDockPlacement: "Display edge holding the Miri dock."
        // Not interface text
        case .miriDockVisibility: "Show the Miri dock on peek or always."
        // Not interface text
        case .miriDockHideDelayMs: "Auto-hide delay in milliseconds for contextual peek."
        // Not interface text
        case .miriDockDimInactive: "Dim the Miri dock when inactive-window dimming is active."
        // Not interface text
        case .displayLayoutPolicy: "How layouts respond when monitors connect or disconnect."
        // Not interface text
        case .portableDisplayTransfer: "Carry a disconnected display's layout onto a new display under restore."
        // Not interface text
        case .cheatSheetHold: "Show the shortcut cheat sheet when holding Control-Option."
        // Not interface text
        case .stripGesture: "Trackpad swipe finger count for strip scrolling."
        // Not interface text
        case .reverseSwipe: "Reverse trackpad strip swipe direction."
        // Not interface text
        case .stripScrolling: "Continuous strip scrolling or window-by-window stepping."
        // Not interface text
        case .swipeTarget: "Whether swipes move the strip under the pointer or the focused strip."
        // Not interface text
        case .overviewGesture: "Trackpad swipe finger count for opening (up) and closing (down) the window overview."
        }
    }

    public func defaultJSONValue() -> MiriCLIJSON {
        let defaults = MiriSettings()
        let updaterDefaults = MiriCLIUpdaterState(supported: true, autoCheckUpdates: true, autoInstallUpdates: false)
        return readJSONValue(from: defaults, updater: updaterDefaults)
    }

    public func readJSONValue(from settings: MiriSettings, updater: MiriCLIUpdaterState? = nil) -> MiriCLIJSON {
        switch self {
        case .launchAtLogin: return .bool(settings.launchAtLogin)
        case .showInDock: return .bool(settings.showInDock)
        case .focusFollowsMouse: return .bool(settings.focusFollowsMouse)
        case .mouseFollowsFocus: return .bool(settings.mouseFollowsFocus)
        case .autoCheckUpdates:
            guard let updater, updater.supported else { return .null }
            return .bool(updater.autoCheckUpdates)
        case .autoInstallUpdates:
            guard let updater, updater.supported else { return .null }
            return .bool(updater.autoInstallUpdates)
        case .innerGap: return .int(settings.innerGap)
        case .outerGap: return .int(settings.outerGap)
        case .widthPresets: return .array(settings.widthPresets.map(MiriCLIJSON.double))
        case .newWindowWidth:
            switch settings.newWindowWidth {
            case .ratio(let ratio): return .double(ratio)
            case .appSize: return .string("app")
            }
        case .stackLimit:
            switch settings.stackLimit {
            case .fit: return .string("fit")
            case .count(let count): return .int(count)
            }
        case .stackLayout: return .string(settings.stackLayout.rawValue)
        case .maximizedWindowSide: return .string(settings.maximizedWindowSide.rawValue)
        case .focusOnClose: return .string(settings.focusOnClose.rawValue)
        case .autoCenter:
            switch settings.autoCenter {
            case .off: return .string("off")
            case .wide: return .string("wide")
            case .always: return .string("always")
            }
        case .focusBorder: return .bool(settings.focusBorder)
        case .focusBorderColor: return .string(settings.focusBorderColor)
        case .focusBorderWidth: return .double(settings.focusBorderWidth)
        case .animations: return .bool(settings.animations)
        case .sharedEdgeSlices: return .bool(settings.sharedEdgeSlices)
        case .slideWindowPictures: return .bool(settings.slideWindowPictures)
        case .overviewPreviews: return .bool(settings.overviewPreviews)
        case .dimInactiveWindows: return .bool(settings.dimInactiveWindows)
        case .dimInactivePercent: return .int(settings.dimInactivePercent)
        case .dimFloatingWindows: return .bool(settings.dimFloatingWindows)
        case .miriDock: return .bool(settings.miriDock)
        case .miriDockPlacement: return .string(settings.miriDockPlacement.rawValue)
        case .miriDockVisibility: return .string(settings.miriDockVisibility.rawValue)
        case .miriDockHideDelayMs: return .int(settings.miriDockHideDelayMs)
        case .miriDockDimInactive: return .bool(settings.miriDockDimInactive)
        case .displayLayoutPolicy: return .string(settings.displayLayoutPolicy.rawValue)
        case .portableDisplayTransfer: return .bool(settings.portableDisplayTransfer)
        case .cheatSheetHold: return .bool(settings.cheatSheetHold)
        case .stripGesture: return .string(settings.stripGesture.rawValue)
        case .reverseSwipe: return .bool(settings.reverseSwipe)
        case .stripScrolling: return .string(settings.stripScrolling.rawValue)
        case .swipeTarget: return .string(settings.swipeTarget.rawValue)
        case .overviewGesture:
            switch settings.overviewFingers {
            case nil: return .string("off")
            case .three: return .string("three")
            case .four: return .string("four")
            }
        }
    }

    /// Parses and applies a string value to `settings`. Fails with `MiriCLIUsageError` for invalid syntax/ranges.
    public func apply(_ input: String, to settings: inout MiriSettings) throws(MiriCLIUsageError) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        switch self {
        case .launchAtLogin: settings.launchAtLogin = try Self.parseBool(trimmed, key: rawValue)
        case .showInDock: settings.showInDock = try Self.parseBool(trimmed, key: rawValue)
        case .focusFollowsMouse: settings.focusFollowsMouse = try Self.parseBool(trimmed, key: rawValue)
        case .mouseFollowsFocus: settings.mouseFollowsFocus = try Self.parseBool(trimmed, key: rawValue)
        case .autoCheckUpdates, .autoInstallUpdates:
            _ = try Self.parseBool(trimmed, key: rawValue)
        case .innerGap:
            settings.innerGap = try Self.parseInt(trimmed, in: MiriSettings.gapRange, key: rawValue)
        case .outerGap:
            settings.outerGap = try Self.parseInt(trimmed, in: MiriSettings.gapRange, key: rawValue)
        case .widthPresets:
            settings.widthPresets = try Self.parseWidthPresets(trimmed)
        case .newWindowWidth:
            if trimmed.lowercased() == "app" {
                settings.newWindowWidth = .appSize
            } else if let ratio = Double(trimmed), ratio.isFinite, ratio > 0, ratio <= 1 {
                settings.newWindowWidth = .ratio(ratio)
            } else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Invalid value '\(trimmed)' for '\(rawValue)'. Expected \(allowedDescription).",
                    topic: .settings)
            }
        case .stackLimit:
            if trimmed.lowercased() == "fit" {
                settings.stackLimit = .fit
            } else if let count = Int(trimmed), count >= 1 {
                settings.stackLimit = .count(count)
            } else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Invalid value '\(trimmed)' for '\(rawValue)'. Expected \(allowedDescription).",
                    topic: .settings)
            }
        case .stackLayout:
            let normalized = trimmed.lowercased().replacingOccurrences(of: "-", with: "_")
            guard let parsed = StackLayout(rawValue: normalized) else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Invalid value '\(trimmed)' for '\(rawValue)'. Expected \(allowedDescription).",
                    topic: .settings)
            }
            settings.stackLayout = parsed
        case .maximizedWindowSide:
            guard let parsed = MaximizedWindowSide(rawValue: trimmed.lowercased()) else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Invalid value '\(trimmed)' for '\(rawValue)'. Expected \(allowedDescription).",
                    topic: .settings)
            }
            settings.maximizedWindowSide = parsed
        case .focusOnClose:
            guard let parsed = FocusOnClose(rawValue: trimmed.lowercased()) else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Invalid value '\(trimmed)' for '\(rawValue)'. Expected \(allowedDescription).",
                    topic: .settings)
            }
            settings.focusOnClose = parsed
        case .autoCenter:
            switch trimmed.lowercased() {
            case "off", "false": settings.autoCenter = .off
            case "wide": settings.autoCenter = .wide
            case "always", "true": settings.autoCenter = .always
            default:
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Invalid value '\(trimmed)' for '\(rawValue)'. Expected \(allowedDescription).",
                    topic: .settings)
            }
        case .focusBorder: settings.focusBorder = try Self.parseBool(trimmed, key: rawValue)
        case .focusBorderColor:
            guard let normalized = MiriSettings.normalizedHexColor(trimmed) else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Invalid value '\(trimmed)' for '\(rawValue)'. Expected \(allowedDescription).",
                    topic: .settings)
            }
            settings.focusBorderColor = normalized
        case .focusBorderWidth:
            guard let width = Double(trimmed), width.isFinite, width >= 0 else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Invalid value '\(trimmed)' for '\(rawValue)'. Expected \(allowedDescription).",
                    topic: .settings)
            }
            settings.focusBorderWidth = width
        case .animations: settings.animations = try Self.parseBool(trimmed, key: rawValue)
        case .sharedEdgeSlices: settings.sharedEdgeSlices = try Self.parseBool(trimmed, key: rawValue)
        case .slideWindowPictures: settings.slideWindowPictures = try Self.parseBool(trimmed, key: rawValue)
        case .overviewPreviews: settings.overviewPreviews = try Self.parseBool(trimmed, key: rawValue)
        case .dimInactiveWindows: settings.dimInactiveWindows = try Self.parseBool(trimmed, key: rawValue)
        case .dimInactivePercent:
            settings.dimInactivePercent = try Self.parseInt(
                trimmed, in: MiriSettings.dimInactivePercentRange, key: rawValue)
        case .dimFloatingWindows: settings.dimFloatingWindows = try Self.parseBool(trimmed, key: rawValue)
        case .miriDock: settings.miriDock = try Self.parseBool(trimmed, key: rawValue)
        case .miriDockPlacement:
            let normalized = trimmed.lowercased().replacingOccurrences(of: "-", with: "_")
            guard let parsed = MiriDockPlacement(rawValue: normalized) else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Invalid value '\(trimmed)' for '\(rawValue)'. Expected \(allowedDescription).",
                    topic: .settings)
            }
            settings.miriDockPlacement = parsed
        case .miriDockVisibility:
            let normalized = trimmed.lowercased().replacingOccurrences(of: "-", with: "_")
            guard let parsed = MiriDockVisibility(rawValue: normalized) else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Invalid value '\(trimmed)' for '\(rawValue)'. Expected \(allowedDescription).",
                    topic: .settings)
            }
            settings.miriDockVisibility = parsed
        case .miriDockHideDelayMs:
            settings.miriDockHideDelayMs = try Self.parseInt(
                trimmed, in: MiriSettings.dockHideDelayMsRange, key: rawValue)
        case .miriDockDimInactive: settings.miriDockDimInactive = try Self.parseBool(trimmed, key: rawValue)
        case .displayLayoutPolicy:
            guard let parsed = DisplayLayoutPolicy(rawValue: trimmed.lowercased()) else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Invalid value '\(trimmed)' for '\(rawValue)'. Expected \(allowedDescription).",
                    topic: .settings)
            }
            settings.displayLayoutPolicy = parsed
        case .portableDisplayTransfer:
            settings.portableDisplayTransfer = try Self.parseBool(trimmed, key: rawValue)
        case .cheatSheetHold: settings.cheatSheetHold = try Self.parseBool(trimmed, key: rawValue)
        case .stripGesture:
            guard let parsed = StripGesture(rawValue: trimmed.lowercased()) else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Invalid value '\(trimmed)' for '\(rawValue)'. Expected \(allowedDescription).",
                    topic: .settings)
            }
            settings.stripGesture = parsed
        case .reverseSwipe: settings.reverseSwipe = try Self.parseBool(trimmed, key: rawValue)
        case .stripScrolling:
            guard let parsed = StripScrolling(rawValue: trimmed.lowercased()) else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Invalid value '\(trimmed)' for '\(rawValue)'. Expected \(allowedDescription).",
                    topic: .settings)
            }
            settings.stripScrolling = parsed
        case .swipeTarget:
            guard let parsed = SwipeTarget(rawValue: trimmed.lowercased()) else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Invalid value '\(trimmed)' for '\(rawValue)'. Expected \(allowedDescription).",
                    topic: .settings)
            }
            settings.swipeTarget = parsed
        case .overviewGesture:
            switch trimmed.lowercased() {
            case "off": settings.overviewFingers = nil
            case "three": settings.overviewFingers = .three
            case "four": settings.overviewFingers = .four
            default:
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Invalid value '\(trimmed)' for '\(rawValue)'. Expected \(allowedDescription).",
                    topic: .settings)
            }
        }
    }

    public func reset(in settings: inout MiriSettings) {
        let defaults = MiriSettings()
        switch self {
        case .launchAtLogin: settings.launchAtLogin = defaults.launchAtLogin
        case .showInDock: settings.showInDock = defaults.showInDock
        case .focusFollowsMouse: settings.focusFollowsMouse = defaults.focusFollowsMouse
        case .mouseFollowsFocus: settings.mouseFollowsFocus = defaults.mouseFollowsFocus
        case .autoCheckUpdates, .autoInstallUpdates: break
        case .innerGap: settings.innerGap = defaults.innerGap
        case .outerGap: settings.outerGap = defaults.outerGap
        case .widthPresets: settings.widthPresets = defaults.widthPresets
        case .newWindowWidth: settings.newWindowWidth = defaults.newWindowWidth
        case .stackLimit: settings.stackLimit = defaults.stackLimit
        case .stackLayout: settings.stackLayout = defaults.stackLayout
        case .maximizedWindowSide: settings.maximizedWindowSide = defaults.maximizedWindowSide
        case .focusOnClose: settings.focusOnClose = defaults.focusOnClose
        case .autoCenter: settings.autoCenter = defaults.autoCenter
        case .focusBorder: settings.focusBorder = defaults.focusBorder
        case .focusBorderColor: settings.focusBorderColor = defaults.focusBorderColor
        case .focusBorderWidth: settings.focusBorderWidth = defaults.focusBorderWidth
        case .animations: settings.animations = defaults.animations
        case .sharedEdgeSlices: settings.sharedEdgeSlices = defaults.sharedEdgeSlices
        case .slideWindowPictures: settings.slideWindowPictures = defaults.slideWindowPictures
        case .overviewPreviews: settings.overviewPreviews = defaults.overviewPreviews
        case .dimInactiveWindows: settings.dimInactiveWindows = defaults.dimInactiveWindows
        case .dimInactivePercent: settings.dimInactivePercent = defaults.dimInactivePercent
        case .dimFloatingWindows: settings.dimFloatingWindows = defaults.dimFloatingWindows
        case .miriDock: settings.miriDock = defaults.miriDock
        case .miriDockPlacement: settings.miriDockPlacement = defaults.miriDockPlacement
        case .miriDockVisibility: settings.miriDockVisibility = defaults.miriDockVisibility
        case .miriDockHideDelayMs: settings.miriDockHideDelayMs = defaults.miriDockHideDelayMs
        case .miriDockDimInactive: settings.miriDockDimInactive = defaults.miriDockDimInactive
        case .displayLayoutPolicy: settings.displayLayoutPolicy = defaults.displayLayoutPolicy
        case .portableDisplayTransfer: settings.portableDisplayTransfer = defaults.portableDisplayTransfer
        case .cheatSheetHold: settings.cheatSheetHold = defaults.cheatSheetHold
        case .stripGesture: settings.stripGesture = defaults.stripGesture
        case .reverseSwipe: settings.reverseSwipe = defaults.reverseSwipe
        case .stripScrolling: settings.stripScrolling = defaults.stripScrolling
        case .swipeTarget: settings.swipeTarget = defaults.swipeTarget
        case .overviewGesture: settings.overviewFingers = defaults.overviewFingers
        }
    }

    public static func parseBool(_ raw: String, key: String) throws(MiriCLIUsageError) -> Bool {
        switch raw.lowercased() {
        case "true", "1", "yes", "on": return true
        case "false", "0", "no", "off": return false
        default:
            // Not interface text
            throw MiriCLIUsageError(
                message: "Invalid boolean '\(raw)' for '\(key)'. Expected true or false.", topic: .settings)
        }
    }

    private static func parseInt(
        _ raw: String, in range: ClosedRange<Int>, key: String
    ) throws(MiriCLIUsageError) -> Int {
        guard let value = Int(raw), range.contains(value) else {
            // Not interface text
            throw MiriCLIUsageError(
                message: "Invalid integer '\(raw)' for '\(key)'. Expected \(range.lowerBound)...\(range.upperBound).",
                topic: .settings)
        }
        return value
    }

    private static func parseWidthPresets(_ raw: String) throws(MiriCLIUsageError) -> [Double] {
        var stripped = raw
        if stripped.hasPrefix("["), stripped.hasSuffix("]") {
            stripped = String(stripped.dropFirst().dropLast())
        }
        do {
            return try MiriSettings.parseWidthPresets(stripped)
        } catch {
            // Not interface text
            throw MiriCLIUsageError(
                message:
                    "Invalid value '\(raw)' for 'width_presets'. Expected 1..10 increasing ratios in 0.05...1.0 (e.g. 0.25,0.33,0.5,0.66,0.75).",
                topic: .settings)
        }
    }
}

/// Shared JSON formatting and rule/shortcut/settings helpers used by both `Miri.app` and offline `miri` CLI.
public enum MiriCLIConfig {
    public static let schemaVersion = 1

    public static func encodeJSON(_ value: MiriCLIJSON) -> AppControlResponse {
        do {
            return .success(stdout: try value.encodedString() + "\n")
        } catch {
            // Not interface text
            return .failure(stderr: "Error: Failed to encode JSON output.\n")
        }
    }

    // MARK: - Settings payloads

    public static func settingsListJSON(
        settings: MiriSettings,
        updater: MiriCLIUpdaterState?,
        configPath: String,
        appliedLive: Bool,
        configurationIssue: ConfigurationIssue? = nil
    ) -> MiriCLIJSON {
        var map: [String: MiriCLIJSON] = [:]
        for key in MiriCLISettingKey.allCases {
            map[key.rawValue] = key.readJSONValue(from: settings, updater: updater)
        }
        return .object([
            "version": .int(schemaVersion),
            "applied_live": .bool(appliedLive),
            "config_path": .string(configPath),
            "configuration_issue": configurationIssue.map { .string($0.description) } ?? .null,
            "settings": .object(map),
        ])
    }

    public static func settingsSchemaJSON() -> MiriCLIJSON {
        let items: [MiriCLIJSON] = MiriCLISettingKey.allCases.map { key in
            .object([
                "key": .string(key.rawValue),
                "section": .string(key.section),
                "type": .string(key.typeName),
                "allowed": .string(key.allowedDescription),
                "default": key.defaultJSONValue(),
                "requires_screen_recording": .bool(key.requiresScreenRecording),
                "description": .string(key.summary),
            ])
        }
        return .object([
            "version": .int(schemaVersion),
            "count": .int(items.count),
            "settings": .array(items),
        ])
    }

    public static func settingGetJSON(
        key: MiriCLISettingKey,
        settings: MiriSettings,
        updater: MiriCLIUpdaterState?,
        configurationIssue: ConfigurationIssue? = nil
    ) -> MiriCLIJSON {
        .object([
            "version": .int(schemaVersion),
            "key": .string(key.rawValue),
            "section": .string(key.section),
            "type": .string(key.typeName),
            "allowed": .string(key.allowedDescription),
            "value": key.readJSONValue(from: settings, updater: updater),
            "default": key.defaultJSONValue(),
            "configuration_issue": configurationIssue.map { .string($0.description) } ?? .null,
        ])
    }

    public static func settingMutationJSON(
        key: MiriCLISettingKey,
        value: MiriCLIJSON,
        changed: Bool,
        appliedLive: Bool,
        extra: [String: MiriCLIJSON] = [:]
    ) -> MiriCLIJSON {
        var dict: [String: MiriCLIJSON] = [
            "version": .int(schemaVersion),
            "key": .string(key.rawValue),
            "value": value,
            "changed": .bool(changed),
            "applied_live": .bool(appliedLive),
        ]
        for (extraKey, extraValue) in extra {
            dict[extraKey] = extraValue
        }
        return .object(dict)
    }

    // MARK: - Window Rules helpers

    public static func ruleJSON(_ rule: WindowRule, managed: Bool) -> MiriCLIJSON {
        let matcherObj: MiriCLIJSON =
            switch rule.matcher {
            case .allWindows:
                .object(["kind": .string("all"), "value": .null])
            case .identifier(let value):
                .object(["kind": .string("identifier"), "value": .string(value)])
            case .subrole(let value):
                .object(["kind": .string("subrole"), "value": .string(value)])
            case .exactTitle(let value):
                .object(["kind": .string("exact_title"), "value": .string(value)])
            case .titleContains(let value):
                .object(["kind": .string("title_contains"), "value": .string(value)])
            }
        let placementValue: MiriCLIJSON =
            switch rule.placement {
            case .float: .string("float")
            case .keepTiled: .string("keep_tiled")
            case nil: .null
            }
        let displayValue: MiriCLIJSON = rule.display.map { .string($0.tomlValue) } ?? .null
        let widthValue: MiriCLIJSON =
            switch rule.initialWidth {
            case .ratio(let ratio): .double(ratio)
            case .complementFocused: .string("complement_focused")
            case nil: .null
            }
        return .object([
            "id": .string(rule.id),
            "managed": .bool(managed),
            "bundle_id": rule.bundleID.isEmpty ? .null : .string(rule.bundleID),
            "matcher": matcherObj,
            "placement": placementValue,
            "open_in_background": .bool(rule.openInBackground),
            "display": displayValue,
            "initial_width": widthValue,
        ])
    }

    public static func rulesListJSON(_ windowRules: WindowRules) -> MiriCLIJSON {
        let managed = windowRules.rules.map { ruleJSON($0, managed: true) }
        return .object([
            "version": .int(schemaVersion),
            "count": .int(managed.count),
            "rules": .array(managed),
        ])
    }

    public static func parseRuleInitialWidth(_ raw: String) throws(MiriCLIUsageError) -> WindowRule.InitialWidth {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.lowercased().replacingOccurrences(of: "-", with: "_")
        if normalized == "complement_focused" {
            return .complementFocused
        }
        if let ratio = Double(trimmed), ratio.isFinite, ratio > 0, ratio <= 1 {
            return .ratio(ratio)
        }
        // Not interface text
        throw MiriCLIUsageError(
            message: "Invalid rule width '\(trimmed)'. Expected a ratio in (0, 1] or 'complement-focused'.",
            topic: .rules)
    }

    public static func buildNewRule(from mutation: AppControlRuleMutation) throws(MiriCLIUsageError) -> WindowRule {
        let bundleID = (mutation.bundleID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty else {
            // Not interface text
            throw MiriCLIUsageError(message: "Missing required flag '--bundle-id <bundle-id>'.", topic: .rules)
        }
        let matcher = (mutation.matcher ?? .all).windowRuleMatcher
        let placement: WindowRule.Placement?
        if let explicit = mutation.placement {
            placement = explicit.windowRulePlacement
        } else if mutation.openInBackground == true || mutation.display != nil || mutation.width != nil {
            placement = nil
        } else {
            placement = .float
        }
        let display: WindowRule.DisplayTarget?
        if let rawDisplay = mutation.display {
            guard let parsed = WindowRule.DisplayTarget(tomlValue: rawDisplay) else {
                // Not interface text
                throw MiriCLIUsageError(message: "Display target cannot be empty.", topic: .rules)
            }
            display = parsed
        } else {
            display = nil
        }
        let initialWidth: WindowRule.InitialWidth? =
            if let rawWidth = mutation.width {
                try parseRuleInitialWidth(rawWidth)
            } else {
                nil
            }
        let rule = WindowRule(
            bundleID: bundleID,
            matcher: matcher,
            placement: placement,
            openInBackground: mutation.openInBackground ?? false,
            display: display,
            initialWidth: initialWidth)
        guard rule.isValidToSave else {
            // Not interface text
            throw MiriCLIUsageError(
                message:
                    "Rule must specify a non-empty matcher and at least one effect (--placement, --open-in-background true, --display, or --width).",
                topic: .rules)
        }
        return rule
    }

    public static func buildUpdatedRule(
        existing: WindowRule,
        mutation: AppControlRuleMutation
    ) throws(MiriCLIUsageError) -> WindowRule {
        var rule = existing
        if let rawBundle = mutation.bundleID {
            let trimmed = rawBundle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                // Not interface text
                throw MiriCLIUsageError(message: "--bundle-id cannot be empty.", topic: .rules)
            }
            rule.bundleID = trimmed
        }
        if let matcher = mutation.matcher {
            rule.matcher = matcher.windowRuleMatcher
        }
        if let placement = mutation.placement {
            rule.placement = placement.windowRulePlacement
        }
        if let openInBackground = mutation.openInBackground {
            rule.openInBackground = openInBackground
        }
        if mutation.clearDisplay {
            rule.display = nil
        } else if let rawDisplay = mutation.display {
            guard let parsed = WindowRule.DisplayTarget(tomlValue: rawDisplay) else {
                // Not interface text
                throw MiriCLIUsageError(message: "Display target cannot be empty.", topic: .rules)
            }
            rule.display = parsed
        }
        if mutation.clearWidth {
            rule.initialWidth = nil
        } else if let rawWidth = mutation.width {
            rule.initialWidth = try parseRuleInitialWidth(rawWidth)
        }
        guard rule.isValidToSave else {
            // Not interface text
            throw MiriCLIUsageError(
                message:
                    "Updated rule must keep a non-empty matcher and at least one effect (--placement, --open-in-background true, --display, or --width).",
                topic: .rules)
        }
        return rule
    }

    // MARK: - Shortcuts helpers

    public static func actionIdentifier(for action: ShortcutAction) -> String {
        switch action {
        case .engine(let command): command
        case .findWindow: "find_window"
        case .cheatSheet: "cheat_sheet"
        case .stop: "stop"
        }
    }

    public static func parseShortcutAction(_ raw: String) -> ShortcutAction? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.lowercased().replacingOccurrences(of: "-", with: "_")
        switch normalized {
        case "find_window", "find_window_shortcut": return .findWindow
        case "cheat_sheet", "cheat_sheet_shortcut": return .cheatSheet
        case "stop", "stop_shortcut": return .stop
        default:
            if let canonical = EngineCommand.canonical(normalized) {
                let candidate = ShortcutAction.engine(command: canonical)
                if ShortcutAction.editable.contains(candidate) {
                    return candidate
                }
            }
            return nil
        }
    }

    public static func parseShortcutChord(
        _ raw: String,
        layout: KeyLayout
    ) throws(MiriCLIUsageError) -> Chord {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            // Not interface text
            throw MiriCLIUsageError(message: "Shortcut chord cannot be empty.", topic: .shortcuts)
        }
        if let problem = EngineKey.problem(in: trimmed, keyCode: { layout.keyCode(for: $0) }) {
            // Not interface text
            throw MiriCLIUsageError(
                message: "Invalid shortcut chord '\(trimmed)': \(problem.message)", topic: .shortcuts)
        }
        guard let chord = Chord(exactEngineText: trimmed) else {
            // Not interface text
            throw MiriCLIUsageError(
                message: "Invalid shortcut chord '\(trimmed)'. Use syntax like 'ctrl+alt-h' or 'ctrl+alt-leftarrow'.",
                topic: .shortcuts)
        }
        return chord
    }

    public static func shortcutsListJSON(_ shortcuts: Shortcuts) -> MiriCLIJSON {
        let actions: [MiriCLIJSON] = ShortcutAction.editable.map { action in
            let chords = shortcuts.chords(for: action)
            var exclusionsMap: [String: MiriCLIJSON] = [:]
            for chord in chords {
                let apps = shortcuts.excludedApps(for: chord)
                if !apps.isEmpty {
                    exclusionsMap[chord.description] = .array(apps.map(MiriCLIJSON.string))
                }
            }
            return .object([
                "action": .string(actionIdentifier(for: action)),
                "title": .string(action.title),
                "chords": .array(chords.map { .string($0.description) }),
                "exclusions": .object(exclusionsMap),
            ])
        }
        let others: [MiriCLIJSON] = shortcuts.others.map { binding in
            .object([
                "key": .string(binding.key),
                "chords": .array(binding.chords.map { .string($0.description) }),
            ])
        }
        return .object([
            "version": .int(schemaVersion),
            "count": .int(actions.count),
            "actions": .array(actions),
            "other_bindings": .array(others),
        ])
    }

    public static func formatShortcutRejection(
        _ rejection: ShortcutRejection,
        chord: Chord,
        targetAction: ShortcutAction
    ) -> String {
        switch rejection {
        case .alreadyAssigned:
            // Not interface text
            return "Shortcut '\(chord.description)' is already assigned to '\(actionIdentifier(for: targetAction))'."
        case .usedBy(let owner):
            if let ownerAction = owner.action {
                let ownerID = actionIdentifier(for: ownerAction)
                let targetID = actionIdentifier(for: targetAction)
                // Not interface text
                return
                    // Not interface text
                    "Shortcut '\(chord.description)' is already assigned to '\(ownerID)' (\(owner.title)). Run 'miri shortcuts move \(targetID) \(chord.description)' to reassign it."
            }
            // Not interface text
            return "Shortcut '\(chord.description)' is already assigned to custom binding '\(owner.title)'."
        }
    }

    // MARK: - Offline execution (when Miri.app is not running)

    /// Executes a `settings`, `rules`, or `shortcuts` request directly against `config.toml` when `Miri.app` is not running.
    /// Read-only commands, failed validations, and no-op mutations never create or rewrite `config.toml`.
    public static func executeOffline(
        _ request: AppControlRequest,
        configURL: URL,
        bundleID: String,
        layout: KeyLayout = .positional,
        reduceMotion: Bool = false
    ) -> AppControlResponse {
        let preserved = readExistingGestureState(at: configURL)
        func attachPreservedGestureFingers(to store: ConfigurationStore) {
            guard let preserved else { return }
            store.gestureFingers = { next in
                guard next.stripGesture == preserved.stripGesture,
                    next.reverseSwipe == preserved.reverseSwipe
                else { return nil }
                return preserved.fingers
            }
        }

        let readStore = ConfigurationStore(url: configURL, appBundleIdentifier: bundleID, layout: layout)
        attachPreservedGestureFingers(to: readStore)
        readStore.loadReadOnly(reduceMotion: reduceMotion)

        func makeWritableStore() -> ConfigurationStore {
            let writeStore = ConfigurationStore(url: configURL, appBundleIdentifier: bundleID, layout: layout)
            attachPreservedGestureFingers(to: writeStore)
            writeStore.load(reduceMotion: reduceMotion)
            return writeStore
        }

        switch request {
        case .settingsList:
            if let issue = readStore.issue, readStore.shortcuts == nil {
                // Not interface text
                return .failure(stderr: "Error: \(issue.description)\n")
            }
            return encodeJSON(
                settingsListJSON(
                    settings: readStore.settings,
                    updater: nil,
                    configPath: configURL.path,
                    appliedLive: false,
                    configurationIssue: readStore.issue))

        case .settingsGet(let rawKey):
            guard let key = MiriCLISettingKey.parse(rawKey) else {
                // Not interface text
                return .failure(
                    exitCode: MiriCLI.exitUsageError,
                    stderr: unknownSettingMessage(rawKey))
            }
            if let issue = readStore.issue, readStore.shortcuts == nil {
                // Not interface text
                return .failure(stderr: "Error: \(issue.description)\n")
            }
            return encodeJSON(
                settingGetJSON(
                    key: key,
                    settings: readStore.settings,
                    updater: nil,
                    configurationIssue: readStore.issue))

        case .settingsSet(let rawKey, let rawValue):
            guard let key = MiriCLISettingKey.parse(rawKey) else {
                return .failure(exitCode: MiriCLI.exitUsageError, stderr: unknownSettingMessage(rawKey))
            }
            if key.isUpdaterSetting {
                // Not interface text
                return .failure(
                    stderr: "Error: '\(key.rawValue)' requires Miri to be running (direct DMG installs only).\n")
            }
            if key.requiresScreenRecording {
                do {
                    if try MiriCLISettingKey.parseBool(rawValue, key: key.rawValue) {
                        // Not interface text
                        return .failure(
                            stderr:
                                "Error: Enabling '\(key.rawValue)' requires Miri to be running with Screen Recording permission.\n"
                        )
                    }
                } catch {
                    // Not interface text
                    return .failure(exitCode: MiriCLI.exitUsageError, stderr: "Error: \(error.message)\n")
                }
            }
            guard readStore.shortcuts != nil else {
                // Not interface text
                let message = readStore.issue?.description ?? "Could not read configuration."
                // Not interface text
                return .failure(stderr: "Error: \(message)\n")
            }
            var candidate = readStore.settings
            do {
                try key.apply(rawValue, to: &candidate)
            } catch {
                // Not interface text
                return .failure(exitCode: MiriCLI.exitUsageError, stderr: "Error: \(error.message)\n")
            }
            let changed = candidate != readStore.settings
            if !changed {
                return encodeJSON(
                    settingMutationJSON(
                        key: key,
                        value: key.readJSONValue(from: readStore.settings, updater: nil),
                        changed: false,
                        appliedLive: false))
            }
            let writeStore = makeWritableStore()
            do {
                try writeStore.update(reduceMotion: reduceMotion) { $0 = candidate }
            } catch {
                // Not interface text
                return .failure(stderr: "Error: \(error.description)\n")
            }
            return encodeJSON(
                settingMutationJSON(
                    key: key,
                    value: key.readJSONValue(from: writeStore.settings, updater: nil),
                    changed: true,
                    appliedLive: false))

        case .settingsReset(let rawKey):
            if let rawKey {
                guard let key = MiriCLISettingKey.parse(rawKey) else {
                    return .failure(exitCode: MiriCLI.exitUsageError, stderr: unknownSettingMessage(rawKey))
                }
                if key.isUpdaterSetting {
                    // Not interface text
                    return .failure(
                        stderr: "Error: '\(key.rawValue)' requires Miri to be running (direct DMG installs only).\n")
                }
                guard readStore.shortcuts != nil else {
                    // Not interface text
                    let message = readStore.issue?.description ?? "Could not read configuration."
                    // Not interface text
                    return .failure(stderr: "Error: \(message)\n")
                }
                var candidate = readStore.settings
                key.reset(in: &candidate)
                let changed = candidate != readStore.settings
                if !changed {
                    return encodeJSON(
                        settingMutationJSON(
                            key: key,
                            value: key.readJSONValue(from: readStore.settings, updater: nil),
                            changed: false,
                            appliedLive: false))
                }
                let writeStore = makeWritableStore()
                do {
                    try writeStore.update(reduceMotion: reduceMotion) { $0 = candidate }
                } catch {
                    // Not interface text
                    return .failure(stderr: "Error: \(error.description)\n")
                }
                return encodeJSON(
                    settingMutationJSON(
                        key: key,
                        value: key.readJSONValue(from: writeStore.settings, updater: nil),
                        changed: true,
                        appliedLive: false))
            } else {
                guard readStore.shortcuts != nil else {
                    // Not interface text
                    let message = readStore.issue?.description ?? "Could not read configuration."
                    // Not interface text
                    return .failure(stderr: "Error: \(message)\n")
                }
                let defaults = MiriSettings()
                let changed = readStore.settings != defaults
                if changed {
                    let writeStore = makeWritableStore()
                    do {
                        try writeStore.update(reduceMotion: reduceMotion) { $0 = defaults }
                    } catch {
                        // Not interface text
                        return .failure(stderr: "Error: \(error.description)\n")
                    }
                }
                return encodeJSON(
                    .object([
                        "version": .int(schemaVersion),
                        "changed": .bool(changed),
                        "applied_live": .bool(false),
                    ]))
            }

        case .rulesList:
            guard let rules = readStore.windowRules else {
                let message = readStore.issue?.description ?? "Could not read configuration."  // Not interface text
                return .failure(stderr: "Error: \(message)\n")
            }
            return encodeJSON(rulesListJSON(rules))

        case .rulesAdd(let mutation):
            guard readStore.windowRules != nil else {
                let message = readStore.issue?.description ?? "Could not read configuration."  // Not interface text
                return .failure(stderr: "Error: \(message)\n")
            }
            let rule: WindowRule
            do {
                rule = try buildNewRule(from: mutation)
            } catch {
                // Not interface text
                return .failure(exitCode: MiriCLI.exitUsageError, stderr: "Error: \(error.message)\n")
            }
            let writeStore = makeWritableStore()
            let beforeIDs = Set(writeStore.windowRules?.rules.map(\.id) ?? [])
            do {
                try writeStore.apply(.save(rule))
            } catch {
                // Not interface text
                return .failure(stderr: "Error: \(error.description)\n")
            }
            let created = writeStore.windowRules?.rules.first { !beforeIDs.contains($0.id) } ?? rule
            return encodeJSON(
                .object([
                    "version": .int(schemaVersion),
                    "applied_live": .bool(false),
                    "rule": ruleJSON(created, managed: true),
                ]))

        case .rulesUpdate(let id, let mutation):
            guard let rules = readStore.windowRules else {
                let message = readStore.issue?.description ?? "Could not read configuration."  // Not interface text
                return .failure(stderr: "Error: \(message)\n")
            }
            guard let existing = rules.rules.first(where: { $0.id == id }) else {
                // Not interface text
                let msg = "Error: Window rule '\(id)' was not found. Run 'miri rules list' to inspect IDs.\n"
                return .failure(stderr: msg)
            }
            let updated: WindowRule
            do {
                updated = try buildUpdatedRule(existing: existing, mutation: mutation)
            } catch {
                // Not interface text
                return .failure(exitCode: MiriCLI.exitUsageError, stderr: "Error: \(error.message)\n")
            }
            if updated == existing {
                return encodeJSON(
                    .object([
                        "version": .int(schemaVersion),
                        "applied_live": .bool(false),
                        "rule": ruleJSON(existing, managed: true),
                    ]))
            }
            let writeStore = makeWritableStore()
            do {
                try writeStore.apply(.save(updated))
            } catch {
                // Not interface text
                return .failure(stderr: "Error: \(error.description)\n")
            }
            let saved = writeStore.windowRules?.rules.first(where: { $0.id == id }) ?? updated
            return encodeJSON(
                .object([
                    "version": .int(schemaVersion),
                    "applied_live": .bool(false),
                    "rule": ruleJSON(saved, managed: true),
                ]))

        case .rulesRemove(let id):
            guard let rules = readStore.windowRules else {
                let message = readStore.issue?.description ?? "Could not read configuration."  // Not interface text
                return .failure(stderr: "Error: \(message)\n")
            }
            guard rules.rules.contains(where: { $0.id == id }) else {
                // Not interface text
                let msg = "Error: Window rule '\(id)' was not found. Run 'miri rules list' to inspect IDs.\n"
                return .failure(stderr: msg)
            }
            let writeStore = makeWritableStore()
            do {
                try writeStore.apply(.remove(id: id))
            } catch {
                // Not interface text
                return .failure(stderr: "Error: \(error.description)\n")
            }
            return encodeJSON(
                .object([
                    "version": .int(schemaVersion),
                    "removed_id": .string(id),
                    "applied_live": .bool(false),
                ]))

        case .rulesMove(let id, let offset):
            guard offset != 0 else {
                // Not interface text
                return .failure(
                    exitCode: MiriCLI.exitUsageError,
                    stderr: "Error: Move offset must be a non-zero integer.\n")
            }
            guard let rules = readStore.windowRules else {
                let message = readStore.issue?.description ?? "Could not read configuration."  // Not interface text
                return .failure(stderr: "Error: \(message)\n")
            }
            guard rules.rules.contains(where: { $0.id == id }) else {
                // Not interface text
                let msg = "Error: Window rule '\(id)' was not found. Run 'miri rules list' to inspect IDs.\n"
                return .failure(stderr: msg)
            }
            let changed = rules.moveTargetIndex(for: id, offset: offset) != nil
            if !changed {
                return encodeJSON(
                    .object([
                        "version": .int(schemaVersion),
                        "id": .string(id),
                        "changed": .bool(false),
                        "applied_live": .bool(false),
                        "rules": .array(rules.rules.map { ruleJSON($0, managed: true) }),
                    ]))
            }
            let writeStore = makeWritableStore()
            do {
                try writeStore.apply(.move(id: id, offset: offset))
            } catch {
                // Not interface text
                return .failure(stderr: "Error: \(error.description)\n")
            }
            return encodeJSON(
                .object([
                    "version": .int(schemaVersion),
                    "id": .string(id),
                    "changed": .bool(true),
                    "applied_live": .bool(false),
                    "rules": .array((writeStore.windowRules?.rules ?? []).map { ruleJSON($0, managed: true) }),
                ]))

        case .shortcutsList:
            guard let shortcuts = readStore.shortcuts else {
                let message = readStore.issue?.description ?? "Could not read configuration."  // Not interface text
                return .failure(stderr: "Error: \(message)\n")
            }
            return encodeJSON(shortcutsListJSON(shortcuts))

        case .shortcutsAdd(let rawAction, let rawChord, let allowSystemConflict):
            return executeOfflineShortcutMutation(
                readStore: readStore, makeWritableStore: makeWritableStore,
                rawAction: rawAction, rawChord: rawChord, move: false,
                allowSystemConflict: allowSystemConflict, layout: layout)

        case .shortcutsMove(let rawAction, let rawChord, let allowSystemConflict):
            return executeOfflineShortcutMutation(
                readStore: readStore, makeWritableStore: makeWritableStore,
                rawAction: rawAction, rawChord: rawChord, move: true,
                allowSystemConflict: allowSystemConflict, layout: layout)

        case .shortcutsRemove(let rawAction, let rawChord):
            guard let shortcuts = readStore.shortcuts else {
                let message = readStore.issue?.description ?? "Could not read configuration."  // Not interface text
                return .failure(stderr: "Error: \(message)\n")
            }
            guard let action = parseShortcutAction(rawAction) else {
                return .failure(exitCode: MiriCLI.exitUsageError, stderr: unknownActionMessage(rawAction))
            }
            let chord: Chord
            do {
                chord = try parseShortcutChord(rawChord, layout: layout)
            } catch {
                // Not interface text
                return .failure(exitCode: MiriCLI.exitUsageError, stderr: "Error: \(error.message)\n")
            }
            let matching = shortcuts.chords(for: action).filter { layout.conflicts($0, chord) }
            if matching.isEmpty {
                let currentChords = shortcuts.chords(for: action).map(\.description)
                return encodeJSON(
                    .object([
                        "version": .int(schemaVersion),
                        "action": .string(actionIdentifier(for: action)),
                        "chords": .array(currentChords.map(MiriCLIJSON.string)),
                        "changed": .bool(false),
                        "applied_live": .bool(false),
                    ]))
            }
            let writeStore = makeWritableStore()
            for existing in matching {
                do {
                    try writeStore.apply(.remove(existing, from: action))
                } catch {
                    // Not interface text
                    return .failure(stderr: "Error: \(error)\n")
                }
            }
            let updatedChords = writeStore.shortcuts?.chords(for: action).map(\.description) ?? []
            return encodeJSON(
                .object([
                    "version": .int(schemaVersion),
                    "action": .string(actionIdentifier(for: action)),
                    "chords": .array(updatedChords.map(MiriCLIJSON.string)),
                    "changed": .bool(true),
                    "applied_live": .bool(false),
                ]))

        case .shortcutsExclude(let rawChord, let bundleID):
            return executeOfflineExclusion(
                readStore: readStore, makeWritableStore: makeWritableStore,
                rawChord: rawChord, bundleID: bundleID, adding: true, layout: layout)

        case .shortcutsUnexclude(let rawChord, let bundleID):
            return executeOfflineExclusion(
                readStore: readStore, makeWritableStore: makeWritableStore,
                rawChord: rawChord, bundleID: bundleID, adding: false, layout: layout)

        case .shortcutsReset:
            guard readStore.shortcuts != nil else {
                let message = readStore.issue?.description ?? "Could not read configuration."  // Not interface text
                return .failure(stderr: "Error: \(message)\n")
            }
            let writeStore = makeWritableStore()
            do {
                try writeStore.apply(.resetToDefaults)
            } catch {
                // Not interface text
                return .failure(stderr: "Error: \(error)\n")
            }
            return encodeJSON(
                .object([
                    "version": .int(schemaVersion),
                    "reset": .bool(true),
                    "applied_live": .bool(false),
                ]))

        case .status, .start, .stop, .restart, .quit, .open:
            // Not interface text
            return .failure(stderr: "Error: Miri is not running. Open Miri first.\n")
        }
    }

    private static func executeOfflineShortcutMutation(
        readStore: ConfigurationStore,
        makeWritableStore: () -> ConfigurationStore,
        rawAction: String,
        rawChord: String,
        move: Bool,
        allowSystemConflict: Bool,
        layout: KeyLayout
    ) -> AppControlResponse {
        guard let shortcuts = readStore.shortcuts else {
            let message = readStore.issue?.description ?? "Could not read configuration."  // Not interface text
            return .failure(stderr: "Error: \(message)\n")
        }
        guard let action = parseShortcutAction(rawAction) else {
            return .failure(exitCode: MiriCLI.exitUsageError, stderr: unknownActionMessage(rawAction))
        }
        let chord: Chord
        do {
            chord = try parseShortcutChord(rawChord, layout: layout)
        } catch {
            // Not interface text
            return .failure(exitCode: MiriCLI.exitUsageError, stderr: "Error: \(error.message)\n")
        }

        if let rejection = shortcuts.rejection(adding: chord, to: action) {
            switch rejection {
            case .alreadyAssigned:
                return encodeJSON(
                    .object([
                        "version": .int(schemaVersion),
                        "action": .string(actionIdentifier(for: action)),
                        "chord": .string(chord.description),
                        "chords": .array(shortcuts.chords(for: action).map { .string($0.description) }),
                        "changed": .bool(false),
                        "applied_live": .bool(false),
                    ]))
            case .usedBy(let owner):
                if move, let ownerAction = owner.action {
                    if !allowSystemConflict, let conflict = SystemShortcuts.load(layout: layout).conflict(for: chord) {
                        // Not interface text
                        return .failure(
                            stderr:
                                "Error: Shortcut '\(chord.description)' conflicts with macOS shortcut '\(conflict.name)'. Re-run with --allow-system-conflict to override.\n"
                        )
                    }
                    let writeStore = makeWritableStore()
                    do {
                        try writeStore.apply(.move(chord, from: ownerAction, to: action))
                    } catch {
                        // Not interface text
                        return .failure(stderr: "Error: \(error)\n")
                    }
                    let updatedChords = writeStore.shortcuts?.chords(for: action).map(\.description) ?? []
                    return encodeJSON(
                        .object([
                            "version": .int(schemaVersion),
                            "action": .string(actionIdentifier(for: action)),
                            "chord": .string(chord.description),
                            "moved_from": .string(actionIdentifier(for: ownerAction)),
                            "chords": .array(updatedChords.map(MiriCLIJSON.string)),
                            "changed": .bool(true),
                            "applied_live": .bool(false),
                        ]))
                }
                let detail = formatShortcutRejection(rejection, chord: chord, targetAction: action)
                // Not interface text
                return .failure(stderr: "Error: \(detail)\n")
            }
        }

        if !allowSystemConflict, let conflict = SystemShortcuts.load(layout: layout).conflict(for: chord) {
            // Not interface text
            return .failure(
                stderr:
                    "Error: Shortcut '\(chord.description)' conflicts with macOS shortcut '\(conflict.name)'. Re-run with --allow-system-conflict to override.\n"
            )
        }

        let writeStore = makeWritableStore()
        do {
            try writeStore.apply(.add(chord, to: action))
        } catch {
            // Not interface text
            return .failure(stderr: "Error: \(error)\n")
        }
        let updatedChords = writeStore.shortcuts?.chords(for: action).map(\.description) ?? []
        return encodeJSON(
            .object([
                "version": .int(schemaVersion),
                "action": .string(actionIdentifier(for: action)),
                "chord": .string(chord.description),
                "chords": .array(updatedChords.map(MiriCLIJSON.string)),
                "changed": .bool(true),
                "applied_live": .bool(false),
            ]))
    }

    private static func executeOfflineExclusion(
        readStore: ConfigurationStore,
        makeWritableStore: () -> ConfigurationStore,
        rawChord: String,
        bundleID: String,
        adding: Bool,
        layout: KeyLayout
    ) -> AppControlResponse {
        guard let shortcuts = readStore.shortcuts else {
            let message = readStore.issue?.description ?? "Could not read configuration."  // Not interface text
            return .failure(stderr: "Error: \(message)\n")
        }
        let trimmedBundle = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBundle.isEmpty else {
            // Not interface text
            return .failure(exitCode: MiriCLI.exitUsageError, stderr: "Error: Bundle ID cannot be empty.\n")
        }
        let chord: Chord
        do {
            chord = try parseShortcutChord(rawChord, layout: layout)
        } catch {
            // Not interface text
            return .failure(exitCode: MiriCLI.exitUsageError, stderr: "Error: \(error.message)\n")
        }
        if adding, shortcuts.owner(of: chord) == nil {
            let msg =
                // Not interface text
                "Error: Shortcut '\(chord.description)' is not assigned to any action. Assign it with 'miri shortcuts add <action> \(chord.description)' before excluding an app.\n"
            return .failure(stderr: msg)
        }
        let before = shortcuts.excludedApps(for: chord)
        let alreadyExcluded = before.contains(trimmedBundle)
        let changed = adding ? !alreadyExcluded : alreadyExcluded
        if !changed {
            return encodeJSON(
                .object([
                    "version": .int(schemaVersion),
                    "chord": .string(chord.description),
                    "bundle_id": .string(trimmedBundle),
                    "excluded_apps": .array(before.map(MiriCLIJSON.string)),
                    "changed": .bool(false),
                    "applied_live": .bool(false),
                ]))
        }
        let writeStore = makeWritableStore()
        do {
            let edit: ShortcutEdit =
                adding
                ? .addExclusion(bundleID: trimmedBundle, for: chord)
                : .removeExclusion(bundleID: trimmedBundle, for: chord)
            try writeStore.apply(edit)
        } catch {
            // Not interface text
            return .failure(stderr: "Error: \(error)\n")
        }
        let after = writeStore.shortcuts?.excludedApps(for: chord) ?? before
        return encodeJSON(
            .object([
                "version": .int(schemaVersion),
                "chord": .string(chord.description),
                "bundle_id": .string(trimmedBundle),
                "excluded_apps": .array(after.map(MiriCLIJSON.string)),
                "changed": .bool(after != before),
                "applied_live": .bool(false),
            ]))
    }

    private struct PreservedGestureState {
        let stripGesture: StripGesture
        let reverseSwipe: Bool
        let fingers: GestureFingers
    }

    private static func readExistingGestureState(at url: URL) -> PreservedGestureState? {
        guard let text = try? String(contentsOf: url, encoding: .utf8),
            let doc = try? TOMLDocument(text),
            let settings = try? MiriSettings(document: doc),
            case .integer(let count) = doc.value(at: ["swipe", "gesture", "fingers_count"]),
            let raw = Int(exactly: count),
            let fingers = GestureFingers(rawValue: raw)
        else { return nil }
        return PreservedGestureState(
            stripGesture: settings.stripGesture,
            reverseSwipe: settings.reverseSwipe,
            fingers: fingers)
    }

    public static func unknownSettingMessage(_ rawKey: String) -> String {
        let valid = MiriCLISettingKey.allCases.map(\.rawValue).joined(separator: ", ")
        // Not interface text
        return "Error: Unknown setting '\(rawKey)'. Valid keys: \(valid)\n"
    }

    public static func unknownActionMessage(_ rawAction: String) -> String {
        // Not interface text
        return "Error: Unknown shortcut action '\(rawAction)'. Run 'miri shortcuts list' to see valid action names.\n"
    }
}
