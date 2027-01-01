import Foundation

/// Typed JSON value used for deterministic sorted-key CLI payloads across `settings`, `rules`, `shortcuts`, and `status`.
public enum MiriCLIJSON: Encodable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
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
    case keepEmptyDesktops = "keep_empty_desktops"
    case desktopNumberOnSwitch = "desktop_number_on_switch"
    case menuBarDesktopNumber = "menu_bar_desktop_number"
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

    public var section: String { spec.section }
    public var typeName: String { spec.typeName }
    public var allowedDescription: String { spec.allowed }
    public var summary: String { spec.summary }

    public func defaultJSONValue() -> MiriCLIJSON {
        let defaults = MiriSettings()
        let updaterDefaults = MiriCLIUpdaterState(supported: true, autoCheckUpdates: true, autoInstallUpdates: false)
        return readJSONValue(from: defaults, updater: updaterDefaults)
    }

    public func readJSONValue(from settings: MiriSettings, updater: MiriCLIUpdaterState? = nil) -> MiriCLIJSON {
        spec.read(settings, updater)
    }

    /// Parses and applies a string value to `settings`. Fails with `MiriCLIUsageError` for invalid syntax/ranges.
    public func apply(_ input: String, to settings: inout MiriSettings) throws(MiriCLIUsageError) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        try spec.apply(trimmed, rawValue, &settings)
    }

    public func reset(in settings: inout MiriSettings) {
        spec.reset(&settings, MiriSettings())
    }

    public static func parseBool(_ raw: String, key: String) throws(MiriCLIUsageError) -> Bool {
        switch raw.lowercased() {
        case "true", "1", "yes", "on": return true
        case "false", "0", "no", "off": return false
        default:
            throw MiriCLIUsageError(
                message: "Invalid boolean '\(raw)' for '\(key)'. Expected true or false.", topic: .settings)
        }
    }

    fileprivate static func parseInt(
        _ raw: String, in range: ClosedRange<Int>, key: String
    ) throws(MiriCLIUsageError) -> Int {
        guard let value = Int(raw), range.contains(value) else {
            throw MiriCLIUsageError(
                message: "Invalid integer '\(raw)' for '\(key)'. Expected \(range.lowerBound)...\(range.upperBound).",
                topic: .settings)
        }
        return value
    }

    fileprivate static func invalidValue(_ raw: String, key: String, allowed: String) -> MiriCLIUsageError {
        MiriCLIUsageError(
            message: "Invalid value '\(raw)' for '\(key)'. Expected \(allowed).",
            topic: .settings)
    }

    private var spec: SettingSpec {
        switch self {
        case .launchAtLogin:
            .bool(section: "general", \.launchAtLogin, summary: "Launch Miri automatically at login.")
        case .showInDock:
            .bool(section: "general", \.showInDock, summary: "Show Miri's icon in the macOS Dock and Cmd-Tab.")
        case .focusFollowsMouse:
            .bool(
                section: "general", \.focusFollowsMouse,
                summary: "Focus the window under the pointer as it moves.")
        case .mouseFollowsFocus:
            .bool(
                section: "general", \.mouseFollowsFocus,
                summary: "Move the pointer to windows focused by Miri commands.")
        case .autoCheckUpdates:
            .updater(
                \.autoCheckUpdates,
                summary: "Check for updates automatically (direct DMG installs only).")
        case .autoInstallUpdates:
            .updater(
                \.autoInstallUpdates,
                summary: "Install updates silently in the background (direct DMG installs only).")
        case .innerGap:
            .int(\.innerGap, in: MiriSettings.gapRange, summary: "Gap in points between adjacent tiled windows.")
        case .outerGap:
            .int(
                \.outerGap, in: MiriSettings.gapRange,
                summary: "Gap in points between tiled windows and display edges.")
        case .widthPresets:
            .custom(
                typeName: "number[]",
                allowed: "1..10 increasing ratios in 0.05...1.0 (e.g. 0.25,0.33,0.5,0.66,0.75)",
                \.widthPresets,
                summary: "Ordered column width ratios cycled by resize commands.",
                read: { .array($0.map(MiriCLIJSON.double)) },
                parse: { raw, key, allowed throws(MiriCLIUsageError) in
                    let stripped =
                        raw.hasPrefix("[") && raw.hasSuffix("]") ? String(raw.dropFirst().dropLast()) : raw
                    do {
                        return try MiriSettings.parseWidthPresets(stripped)
                    } catch {
                        throw Self.invalidValue(raw, key: key, allowed: allowed)
                    }
                })
        case .newWindowWidth:
            .custom(
                typeName: "ratio_or_app",
                allowed: "ratio in (0, 1] or \"app\"",
                \.newWindowWidth,
                summary: "Initial width ratio for new windows, or \"app\" to keep the app's width.",
                read: { value in
                    switch value {
                    case .ratio(let ratio): .double(ratio)
                    case .appSize: .string("app")
                    }
                },
                parse: { raw, key, allowed throws(MiriCLIUsageError) in
                    if raw.lowercased() == "app" { return .appSize }
                    if let ratio = Double(raw), ratio.isFinite, ratio > 0, ratio <= 1 { return .ratio(ratio) }
                    throw Self.invalidValue(raw, key: key, allowed: allowed)
                })
        case .stackLimit:
            .custom(
                typeName: "int_or_fit",
                allowed: "integer >= 1 or \"fit\"",
                \.stackLimit,
                summary: "Maximum windows per stack, or \"fit\" (fit display / no limit in full_height).",
                read: { value in
                    switch value {
                    case .fit: .string("fit")
                    case .count(let count): .int(count)
                    }
                },
                parse: { raw, key, allowed throws(MiriCLIUsageError) in
                    if raw.lowercased() == "fit" { return .fit }
                    if let count = Int(raw), count >= 1 { return .count(count) }
                    throw Self.invalidValue(raw, key: key, allowed: allowed)
                })
        case .stackLayout:
            .rawEnum(
                \.stackLayout, allowed: "split | full_height", normalizeHyphens: true,
                summary: "Split stacked windows vertically or show the active window at full height.")
        case .maximizedWindowSide:
            .rawEnum(
                \.maximizedWindowSide, allowed: "left | right",
                summary: "Side of its stack where a maximized stacked window opens.")
        case .focusOnClose:
            .rawEnum(
                \.focusOnClose, allowed: "left | right",
                summary: "Adjacent column focused when the active window closes.")
        case .autoCenter:
            .custom(
                typeName: "enum",
                allowed: "off | wide | always (aliases: false, true)",
                \.autoCenter,
                summary: "When focusing a column automatically centers it on its display.",
                read: { value in
                    switch value {
                    case .off: .string("off")
                    case .wide: .string("wide")
                    case .always: .string("always")
                    }
                },
                parse: { raw, key, allowed throws(MiriCLIUsageError) in
                    switch raw.lowercased() {
                    case "off", "false": .off
                    case "wide": .wide
                    case "always", "true": .always
                    default: throw Self.invalidValue(raw, key: key, allowed: allowed)
                    }
                })
        case .focusBorder:
            .bool(\.focusBorder, summary: "Draw a rounded border around the focused window.")
        case .focusBorderColor:
            .custom(
                typeName: "hex_color",
                allowed: "#RRGGBB",
                \.focusBorderColor,
                summary: "Hex color (#RRGGBB) for the focused window border.",
                read: { .string($0) },
                parse: { raw, key, allowed throws(MiriCLIUsageError) in
                    guard let normalized = MiriSettings.normalizedHexColor(raw) else {
                        throw Self.invalidValue(raw, key: key, allowed: allowed)
                    }
                    return normalized
                })
        case .focusBorderWidth:
            .custom(
                typeName: "number",
                allowed: "number >= 0 (recommended 1...6)",
                \.focusBorderWidth,
                summary: "Width in points for the focused window border.",
                read: { .double($0) },
                parse: { raw, key, allowed throws(MiriCLIUsageError) in
                    guard let width = Double(raw), width.isFinite, width >= 0 else {
                        throw Self.invalidValue(raw, key: key, allowed: allowed)
                    }
                    return width
                })
        case .animations:
            .bool(\.animations, summary: "Animate strip and window movement.")
        case .sharedEdgeSlices:
            .bool(
                \.sharedEdgeSlices,
                summary: "Show off-screen window edge slices next to another display (Screen Recording).")
        case .slideWindowPictures:
            .bool(
                \.slideWindowPictures,
                summary: "Slide captured window pictures during strip motion (Screen Recording).")
        case .overviewPreviews:
            .bool(\.overviewPreviews, summary: "Show window pictures in the window overview (Screen Recording).")
        case .dimInactiveWindows:
            .bool(\.dimInactiveWindows, summary: "Dim unfocused windows across displays.")
        case .dimInactivePercent:
            .int(
                \.dimInactivePercent, in: MiriSettings.dimInactivePercentRange,
                summary: "Dimming strength percentage for unfocused windows.")
        case .dimFloatingWindows:
            .bool(\.dimFloatingWindows, summary: "Also dim unfocused floating and Picture-in-Picture windows.")
        case .miriDock:
            .bool(\.miriDock, summary: "Show the Miri strip dock.")
        case .miriDockPlacement:
            .rawEnum(
                \.miriDockPlacement, allowed: "top_left | left | right | bottom", normalizeHyphens: true,
                summary: "Display edge holding the Miri dock.")
        case .miriDockVisibility:
            .rawEnum(
                \.miriDockVisibility, allowed: "contextual_peek | always", normalizeHyphens: true,
                summary: "Show the Miri dock on peek or always.")
        case .miriDockHideDelayMs:
            .int(
                \.miriDockHideDelayMs, in: MiriSettings.dockHideDelayMsRange,
                summary: "Auto-hide delay in milliseconds for contextual peek.")
        case .miriDockDimInactive:
            .bool(\.miriDockDimInactive, summary: "Dim the Miri dock when inactive-window dimming is active.")
        case .keepEmptyDesktops:
            .bool(\.keepEmptyDesktops, summary: "Keep an empty desktop when you go to another one.")
        case .desktopNumberOnSwitch:
            .bool(
                \.desktopNumberOnSwitch, summary: "Show the desktop number on the screen for a moment after a switch.")
        case .menuBarDesktopNumber:
            .bool(\.menuBarDesktopNumber, summary: "Show the desktop number beside the menu bar icon.")
        case .displayLayoutPolicy:
            .rawEnum(
                \.displayLayoutPolicy, allowed: "restore | keep | rules",
                summary: "How layouts respond when monitors connect or disconnect.")
        case .portableDisplayTransfer:
            .bool(
                \.portableDisplayTransfer,
                summary: "Carry a disconnected display's layout onto a new display under restore.")
        case .cheatSheetHold:
            .bool(
                section: "shortcuts", \.cheatSheetHold,
                summary: "Show the shortcut cheat sheet when holding Control-Option.")
        case .stripGesture:
            .rawEnum(
                section: "gestures", \.stripGesture, allowed: "off | three | four",
                summary: "Trackpad swipe finger count for strip scrolling.")
        case .reverseSwipe:
            .bool(section: "gestures", \.reverseSwipe, summary: "Reverse trackpad strip swipe direction.")
        case .stripScrolling:
            .rawEnum(
                section: "gestures", \.stripScrolling, allowed: "continuous | window",
                summary: "Continuous strip scrolling or window-by-window stepping.")
        case .swipeTarget:
            .rawEnum(
                section: "gestures", \.swipeTarget, allowed: "pointer | focused",
                summary: "Whether swipes move the strip under the pointer or the focused strip.")
        case .overviewGesture:
            .custom(
                section: "gestures",
                typeName: "enum",
                allowed: "off | three | four",
                \.overviewFingers,
                summary: "Trackpad swipe finger count for the window overview (up opens it, down picks a window).",
                read: { value in
                    switch value {
                    case nil: .string("off")
                    case .three: .string("three")
                    case .four: .string("four")
                    }
                },
                parse: { raw, key, allowed throws(MiriCLIUsageError) in
                    switch raw.lowercased() {
                    case "off": nil
                    case "three": .three
                    case "four": .four
                    default: throw Self.invalidValue(raw, key: key, allowed: allowed)
                    }
                })
        }
    }
}

private struct SettingSpec {
    let section: String
    let typeName: String
    let allowed: String
    let summary: String
    let read: (MiriSettings, MiriCLIUpdaterState?) -> MiriCLIJSON
    let apply: (String, String, inout MiriSettings) throws(MiriCLIUsageError) -> Void
    let reset: (inout MiriSettings, MiriSettings) -> Void

    static func bool(
        section: String = "layout",
        _ keyPath: WritableKeyPath<MiriSettings, Bool>,
        summary: String
    ) -> SettingSpec {
        SettingSpec(
            section: section,
            typeName: "bool",
            allowed: "true | false",
            summary: summary,
            read: { settings, _ in .bool(settings[keyPath: keyPath]) },
            apply: { raw, key, settings throws(MiriCLIUsageError) in
                settings[keyPath: keyPath] = try MiriCLISettingKey.parseBool(raw, key: key)
            },
            reset: { settings, defaults in settings[keyPath: keyPath] = defaults[keyPath: keyPath] })
    }

    static func updater(
        _ keyPath: KeyPath<MiriCLIUpdaterState, Bool>,
        summary: String
    ) -> SettingSpec {
        SettingSpec(
            section: "general",
            typeName: "bool",
            allowed: "true | false",
            summary: summary,
            read: { _, updater in
                guard let updater, updater.supported else { return .null }
                return .bool(updater[keyPath: keyPath])
            },
            apply: { raw, key, _ throws(MiriCLIUsageError) in
                _ = try MiriCLISettingKey.parseBool(raw, key: key)
            },
            reset: { _, _ in })
    }

    static func int(
        section: String = "layout",
        _ keyPath: WritableKeyPath<MiriSettings, Int>,
        in range: ClosedRange<Int>,
        summary: String
    ) -> SettingSpec {
        SettingSpec(
            section: section,
            typeName: "int",
            allowed: "integer \(range.lowerBound)...\(range.upperBound)",
            summary: summary,
            read: { settings, _ in .int(settings[keyPath: keyPath]) },
            apply: { raw, key, settings throws(MiriCLIUsageError) in
                settings[keyPath: keyPath] = try MiriCLISettingKey.parseInt(raw, in: range, key: key)
            },
            reset: { settings, defaults in settings[keyPath: keyPath] = defaults[keyPath: keyPath] })
    }

    static func rawEnum<Value: RawRepresentable>(
        section: String = "layout",
        _ keyPath: WritableKeyPath<MiriSettings, Value>,
        allowed: String,
        normalizeHyphens: Bool = false,
        summary: String
    ) -> SettingSpec where Value.RawValue == String {
        SettingSpec(
            section: section,
            typeName: "enum",
            allowed: allowed,
            summary: summary,
            read: { settings, _ in .string(settings[keyPath: keyPath].rawValue) },
            apply: { raw, key, settings throws(MiriCLIUsageError) in
                let normalized =
                    normalizeHyphens ? raw.lowercased().replacingOccurrences(of: "-", with: "_") : raw.lowercased()
                guard let parsed = Value(rawValue: normalized) else {
                    throw MiriCLISettingKey.invalidValue(raw, key: key, allowed: allowed)
                }
                settings[keyPath: keyPath] = parsed
            },
            reset: { settings, defaults in settings[keyPath: keyPath] = defaults[keyPath: keyPath] })
    }

    static func custom<Value>(
        section: String = "layout",
        typeName: String,
        allowed: String,
        _ keyPath: WritableKeyPath<MiriSettings, Value>,
        summary: String,
        read: @escaping (Value) -> MiriCLIJSON,
        parse: @escaping (String, String, String) throws(MiriCLIUsageError) -> Value
    ) -> SettingSpec {
        SettingSpec(
            section: section,
            typeName: typeName,
            allowed: allowed,
            summary: summary,
            read: { settings, _ in read(settings[keyPath: keyPath]) },
            apply: { raw, key, settings throws(MiriCLIUsageError) in
                settings[keyPath: keyPath] = try parse(raw, key, allowed)
            },
            reset: { settings, defaults in settings[keyPath: keyPath] = defaults[keyPath: keyPath] })
    }
}

/// Read-only configuration snapshot shared by both live (`AppModel`) and offline (`ConfigurationStore`) CLI execution.
public struct MiriCLIConfigSnapshot: Sendable {
    public let appliedLive: Bool
    public let configPath: String
    public let keyLayout: KeyLayout
    public let updater: MiriCLIUpdaterState?
    public let configurationIssue: ConfigurationIssue?
    public let settings: MiriSettings
    /// `true` when `settings` can be served for read-only queries (live keeps last valid settings in memory;
    /// offline requires a parsed document or an absent file using defaults).
    public let hasReadableSettings: Bool
    public let windowRules: WindowRules?
    public let shortcuts: Shortcuts?

    public init(
        appliedLive: Bool,
        configPath: String,
        keyLayout: KeyLayout,
        updater: MiriCLIUpdaterState?,
        configurationIssue: ConfigurationIssue?,
        settings: MiriSettings,
        hasReadableSettings: Bool,
        windowRules: WindowRules?,
        shortcuts: Shortcuts?
    ) {
        self.appliedLive = appliedLive
        self.configPath = configPath
        self.keyLayout = keyLayout
        self.updater = updater
        self.configurationIssue = configurationIssue
        self.settings = settings
        self.hasReadableSettings = hasReadableSettings
        self.windowRules = windowRules
        self.shortcuts = shortcuts
    }
}

/// Validated execution plan produced by `MiriCLIConfig.plan(_:snapshot:)`.
/// Read-only queries, validation failures, and no-op mutations resolve directly to `.respond`.
public enum MiriCLIConfigPlan: Sendable {
    case respond(AppControlResponse)
    case setUpdater(key: MiriCLISettingKey, enabled: Bool)
    case saveSetting(key: MiriCLISettingKey, candidate: MiriSettings, changed: Bool, isReset: Bool)
    case resetAllSettings
    case saveRule(rule: WindowRule, existingID: String?)
    case removeRule(id: String)
    case moveRule(id: String, offset: Int)
    case addShortcut(action: ShortcutAction, chord: Chord, allowSystemConflict: Bool)
    case moveShortcut(action: ShortcutAction, from: ShortcutAction, chord: Chord, allowSystemConflict: Bool)
    case removeShortcuts(action: ShortcutAction, chords: [Chord])
    case setShortcutExclusion(chord: Chord, bundleID: String, adding: Bool, before: [String])
    case resetShortcuts
}

/// Shared JSON formatting, request planning, and rule/shortcut/settings helpers used by both `Miri.app` and offline `miri` CLI.
public enum MiriCLIConfig {
    public static let schemaVersion = 1

    public static func encodeJSON(_ value: MiriCLIJSON) -> AppControlResponse {
        do {
            return .success(stdout: try value.encodedString() + "\n")
        } catch {
            return .failure(stderr: "Error: Failed to encode JSON output.\n")
        }
    }

    public static func jsonResponse(_ fields: [String: MiriCLIJSON]) -> AppControlResponse {
        var payload = fields
        payload["version"] = .int(schemaVersion)
        return encodeJSON(.object(payload))
    }

    public static func errorResponse(_ message: String, exitCode: Int32 = MiriCLI.exitRuntimeError)
        -> AppControlResponse
    {
        .failure(exitCode: exitCode, stderr: "Error: \(message)\n")
    }

    // MARK: - Settings payloads

    private static func settingsListJSON(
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

    private static func settingGetJSON(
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

    public static func settingMutationResponse(
        key: MiriCLISettingKey,
        value: MiriCLIJSON,
        changed: Bool,
        appliedLive: Bool,
        extra: [String: MiriCLIJSON] = [:]
    ) -> AppControlResponse {
        var dict: [String: MiriCLIJSON] = [
            "key": .string(key.rawValue),
            "value": value,
            "changed": .bool(changed),
            "applied_live": .bool(appliedLive),
        ]
        for (extraKey, extraValue) in extra {
            dict[extraKey] = extraValue
        }
        return jsonResponse(dict)
    }

    public static func settingsResetAllResponse(changed: Bool, appliedLive: Bool) -> AppControlResponse {
        jsonResponse(["changed": .bool(changed), "applied_live": .bool(appliedLive)])
    }

    // MARK: - Window Rules helpers

    private static func ruleJSON(_ rule: WindowRule, managed: Bool) -> MiriCLIJSON {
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

    private static func rulesListJSON(_ windowRules: WindowRules) -> MiriCLIJSON {
        let managed = windowRules.rules.map { ruleJSON($0, managed: true) }
        return .object([
            "version": .int(schemaVersion),
            "count": .int(managed.count),
            "rules": .array(managed),
        ])
    }

    public static func ruleSavedResponse(_ rule: WindowRule, appliedLive: Bool) -> AppControlResponse {
        jsonResponse(["applied_live": .bool(appliedLive), "rule": ruleJSON(rule, managed: true)])
    }

    public static func ruleRemovedResponse(id: String, appliedLive: Bool) -> AppControlResponse {
        jsonResponse(["removed_id": .string(id), "applied_live": .bool(appliedLive)])
    }

    public static func ruleMovedResponse(
        id: String, changed: Bool, rules: [WindowRule], appliedLive: Bool
    ) -> AppControlResponse {
        jsonResponse([
            "id": .string(id),
            "changed": .bool(changed),
            "applied_live": .bool(appliedLive),
            "rules": .array(rules.map { ruleJSON($0, managed: true) }),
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
        throw MiriCLIUsageError(
            message: "Invalid rule width '\(trimmed)'. Expected a ratio in (0, 1] or 'complement-focused'.",
            topic: .rules)
    }

    public static func buildNewRule(from mutation: AppControlRuleMutation) throws(MiriCLIUsageError) -> WindowRule {
        let bundleID = (mutation.bundleID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty else {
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
            throw MiriCLIUsageError(message: "Shortcut chord cannot be empty.", topic: .shortcuts)
        }
        if let problem = EngineKey.problem(in: trimmed, keyCode: { layout.keyCode(for: $0) }) {
            throw MiriCLIUsageError(
                message: "Invalid shortcut chord '\(trimmed)': \(problem.message)", topic: .shortcuts)
        }
        guard let chord = Chord(exactEngineText: trimmed) else {
            throw MiriCLIUsageError(
                message: "Invalid shortcut chord '\(trimmed)'. Use syntax like 'ctrl+alt-h' or 'ctrl+alt-leftarrow'.",
                topic: .shortcuts)
        }
        return chord
    }

    private static func shortcutsListJSON(_ shortcuts: Shortcuts) -> MiriCLIJSON {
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

    public static func shortcutMutationResponse(
        action: ShortcutAction,
        chord: Chord,
        chords: [Chord],
        changed: Bool,
        appliedLive: Bool,
        movedFrom: ShortcutAction? = nil
    ) -> AppControlResponse {
        var payload: [String: MiriCLIJSON] = [
            "action": .string(actionIdentifier(for: action)),
            "chord": .string(chord.description),
            "chords": .array(chords.map { .string($0.description) }),
            "changed": .bool(changed),
            "applied_live": .bool(appliedLive),
        ]
        if let movedFrom {
            payload["moved_from"] = .string(actionIdentifier(for: movedFrom))
        }
        return jsonResponse(payload)
    }

    public static func shortcutRemovedResponse(
        action: ShortcutAction, chords: [Chord], changed: Bool, appliedLive: Bool
    ) -> AppControlResponse {
        jsonResponse([
            "action": .string(actionIdentifier(for: action)),
            "chords": .array(chords.map { .string($0.description) }),
            "changed": .bool(changed),
            "applied_live": .bool(appliedLive),
        ])
    }

    public static func shortcutExclusionResponse(
        chord: Chord, bundleID: String, excludedApps: [String], changed: Bool, appliedLive: Bool
    ) -> AppControlResponse {
        jsonResponse([
            "chord": .string(chord.description),
            "bundle_id": .string(bundleID),
            "excluded_apps": .array(excludedApps.map(MiriCLIJSON.string)),
            "changed": .bool(changed),
            "applied_live": .bool(appliedLive),
        ])
    }

    public static func shortcutsResetResponse(appliedLive: Bool) -> AppControlResponse {
        jsonResponse(["reset": .bool(true), "applied_live": .bool(appliedLive)])
    }

    public static func formatShortcutRejection(
        _ rejection: ShortcutRejection,
        chord: Chord,
        targetAction: ShortcutAction
    ) -> String {
        switch rejection {
        case .alreadyAssigned:
            return "Shortcut '\(chord.description)' is already assigned to '\(actionIdentifier(for: targetAction))'."
        case .usedBy(let owner):
            if let ownerAction = owner.action {
                let ownerID = actionIdentifier(for: ownerAction)
                let targetID = actionIdentifier(for: targetAction)
                return
                    "Shortcut '\(chord.description)' is already assigned to '\(ownerID)' (\(owner.title)). Run 'miri shortcuts move \(targetID) \(chord.description)' to reassign it."
            }
            return "Shortcut '\(chord.description)' is already assigned to custom binding '\(owner.title)'."
        }
    }

    public static func systemShortcutConflictMessage(chord: Chord, name: String) -> String {
        "Shortcut '\(chord.description)' conflicts with macOS shortcut '\(name)'. Re-run with --allow-system-conflict to override."
    }

    // MARK: - Shared request planning (used by both live AppControlHandler and offline CLI)

    /// Validates a `settings`, `rules`, or `shortcuts` request against `snapshot` and either returns the completed
    /// response (for reads, errors, and no-ops) or the single state mutation that live or offline storage must persist.
    public static func plan(
        _ request: AppControlRequest,
        snapshot: MiriCLIConfigSnapshot
    ) -> MiriCLIConfigPlan {
        let unreadableMessage = snapshot.configurationIssue?.description ?? "Could not read configuration."

        switch request {
        case .settingsList:
            guard snapshot.hasReadableSettings else { return .respond(errorResponse(unreadableMessage)) }
            return .respond(
                encodeJSON(
                    settingsListJSON(
                        settings: snapshot.settings,
                        updater: snapshot.updater,
                        configPath: snapshot.configPath,
                        appliedLive: snapshot.appliedLive,
                        configurationIssue: snapshot.configurationIssue)))

        case .settingsGet(let rawKey):
            guard let key = MiriCLISettingKey.parse(rawKey) else {
                return .respond(.failure(exitCode: MiriCLI.exitUsageError, stderr: unknownSettingMessage(rawKey)))
            }
            guard snapshot.hasReadableSettings else { return .respond(errorResponse(unreadableMessage)) }
            return .respond(
                encodeJSON(
                    settingGetJSON(
                        key: key,
                        settings: snapshot.settings,
                        updater: snapshot.updater,
                        configurationIssue: snapshot.configurationIssue)))

        case .settingsSet(let rawKey, let rawValue):
            guard let key = MiriCLISettingKey.parse(rawKey) else {
                return .respond(.failure(exitCode: MiriCLI.exitUsageError, stderr: unknownSettingMessage(rawKey)))
            }
            if key.isUpdaterSetting {
                if !snapshot.appliedLive {
                    return .setUpdater(key: key, enabled: false)
                }
                do {
                    let enabled = try MiriCLISettingKey.parseBool(rawValue, key: key.rawValue)
                    return .setUpdater(key: key, enabled: enabled)
                } catch {
                    return .respond(errorResponse(error.message, exitCode: MiriCLI.exitUsageError))
                }
            }
            if !snapshot.appliedLive, key.requiresScreenRecording {
                do {
                    if try MiriCLISettingKey.parseBool(rawValue, key: key.rawValue) {
                        return .respond(
                            errorResponse(
                                "Enabling '\(key.rawValue)' requires Miri to be running with Screen Recording permission."
                            ))
                    }
                } catch {
                    return .respond(errorResponse(error.message, exitCode: MiriCLI.exitUsageError))
                }
            }
            guard snapshot.hasReadableSettings else { return .respond(errorResponse(unreadableMessage)) }
            var candidate = snapshot.settings
            do {
                try key.apply(rawValue, to: &candidate)
            } catch {
                return .respond(errorResponse(error.message, exitCode: MiriCLI.exitUsageError))
            }
            return .saveSetting(
                key: key, candidate: candidate, changed: candidate != snapshot.settings, isReset: false)

        case .settingsReset(let rawKey):
            guard let rawKey else {
                guard snapshot.hasReadableSettings else { return .respond(errorResponse(unreadableMessage)) }
                return .resetAllSettings
            }
            guard let key = MiriCLISettingKey.parse(rawKey) else {
                return .respond(.failure(exitCode: MiriCLI.exitUsageError, stderr: unknownSettingMessage(rawKey)))
            }
            if key.isUpdaterSetting {
                return .setUpdater(key: key, enabled: key == .autoCheckUpdates)
            }
            guard snapshot.hasReadableSettings else { return .respond(errorResponse(unreadableMessage)) }
            var candidate = snapshot.settings
            key.reset(in: &candidate)
            return .saveSetting(
                key: key, candidate: candidate, changed: candidate != snapshot.settings, isReset: true)

        case .rulesList:
            guard let rules = snapshot.windowRules else { return .respond(errorResponse(unreadableMessage)) }
            return .respond(encodeJSON(rulesListJSON(rules)))

        case .rulesAdd(let mutation):
            guard snapshot.windowRules != nil else { return .respond(errorResponse(unreadableMessage)) }
            let rule: WindowRule
            do {
                rule = try buildNewRule(from: mutation)
            } catch {
                return .respond(errorResponse(error.message, exitCode: MiriCLI.exitUsageError))
            }
            return .saveRule(rule: rule, existingID: nil)

        case .rulesUpdate(let id, let mutation):
            guard let rules = snapshot.windowRules else { return .respond(errorResponse(unreadableMessage)) }
            guard let existing = rules.rules.first(where: { $0.id == id }) else {
                return .respond(errorResponse(missingRuleMessage(id)))
            }
            let updated: WindowRule
            do {
                updated = try buildUpdatedRule(existing: existing, mutation: mutation)
            } catch {
                return .respond(errorResponse(error.message, exitCode: MiriCLI.exitUsageError))
            }
            if updated == existing {
                return .respond(ruleSavedResponse(existing, appliedLive: snapshot.appliedLive))
            }
            return .saveRule(rule: updated, existingID: id)

        case .rulesRemove(let id):
            guard let rules = snapshot.windowRules else { return .respond(errorResponse(unreadableMessage)) }
            guard rules.rules.contains(where: { $0.id == id }) else {
                return .respond(errorResponse(missingRuleMessage(id)))
            }
            return .removeRule(id: id)

        case .rulesMove(let id, let offset):
            guard offset != 0 else {
                return .respond(
                    errorResponse("Move offset must be a non-zero integer.", exitCode: MiriCLI.exitUsageError))
            }
            guard let rules = snapshot.windowRules else { return .respond(errorResponse(unreadableMessage)) }
            guard rules.rules.contains(where: { $0.id == id }) else {
                return .respond(errorResponse(missingRuleMessage(id)))
            }
            guard rules.moveTargetIndex(for: id, offset: offset) != nil else {
                return .respond(
                    ruleMovedResponse(id: id, changed: false, rules: rules.rules, appliedLive: snapshot.appliedLive))
            }
            return .moveRule(id: id, offset: offset)

        case .shortcutsList:
            guard let shortcuts = snapshot.shortcuts else { return .respond(errorResponse(unreadableMessage)) }
            return .respond(encodeJSON(shortcutsListJSON(shortcuts)))

        case .shortcutsAdd(let rawAction, let rawChord, let allowSystemConflict):
            return planShortcutMutation(
                snapshot: snapshot, unreadableMessage: unreadableMessage,
                rawAction: rawAction, rawChord: rawChord, move: false, allowSystemConflict: allowSystemConflict)

        case .shortcutsMove(let rawAction, let rawChord, let allowSystemConflict):
            return planShortcutMutation(
                snapshot: snapshot, unreadableMessage: unreadableMessage,
                rawAction: rawAction, rawChord: rawChord, move: true, allowSystemConflict: allowSystemConflict)

        case .shortcutsRemove(let rawAction, let rawChord):
            guard let shortcuts = snapshot.shortcuts else { return .respond(errorResponse(unreadableMessage)) }
            guard let action = parseShortcutAction(rawAction) else {
                return .respond(.failure(exitCode: MiriCLI.exitUsageError, stderr: unknownActionMessage(rawAction)))
            }
            let chord: Chord
            do {
                chord = try parseShortcutChord(rawChord, layout: snapshot.keyLayout)
            } catch {
                return .respond(errorResponse(error.message, exitCode: MiriCLI.exitUsageError))
            }
            let matching = shortcuts.chords(for: action).filter { snapshot.keyLayout.conflicts($0, chord) }
            if matching.isEmpty {
                return .respond(
                    shortcutRemovedResponse(
                        action: action, chords: shortcuts.chords(for: action), changed: false,
                        appliedLive: snapshot.appliedLive))
            }
            return .removeShortcuts(action: action, chords: matching)

        case .shortcutsExclude(let rawChord, let bundleID):
            return planShortcutExclusion(
                snapshot: snapshot, unreadableMessage: unreadableMessage,
                rawChord: rawChord, bundleID: bundleID, adding: true)

        case .shortcutsUnexclude(let rawChord, let bundleID):
            return planShortcutExclusion(
                snapshot: snapshot, unreadableMessage: unreadableMessage,
                rawChord: rawChord, bundleID: bundleID, adding: false)

        case .shortcutsReset:
            guard snapshot.shortcuts != nil else { return .respond(errorResponse(unreadableMessage)) }
            return .resetShortcuts

        case .status, .start, .stop, .restart, .quit, .open:
            return .respond(errorResponse("Miri is not running. Open Miri first."))
        }
    }

    private static func planShortcutMutation(
        snapshot: MiriCLIConfigSnapshot,
        unreadableMessage: String,
        rawAction: String,
        rawChord: String,
        move: Bool,
        allowSystemConflict: Bool
    ) -> MiriCLIConfigPlan {
        guard let shortcuts = snapshot.shortcuts else { return .respond(errorResponse(unreadableMessage)) }
        guard let action = parseShortcutAction(rawAction) else {
            return .respond(.failure(exitCode: MiriCLI.exitUsageError, stderr: unknownActionMessage(rawAction)))
        }
        let chord: Chord
        do {
            chord = try parseShortcutChord(rawChord, layout: snapshot.keyLayout)
        } catch {
            return .respond(errorResponse(error.message, exitCode: MiriCLI.exitUsageError))
        }
        if let rejection = shortcuts.rejection(adding: chord, to: action) {
            switch rejection {
            case .alreadyAssigned:
                return .respond(
                    shortcutMutationResponse(
                        action: action, chord: chord, chords: shortcuts.chords(for: action),
                        changed: false, appliedLive: snapshot.appliedLive))
            case .usedBy(let owner):
                if move, let ownerAction = owner.action {
                    return .moveShortcut(
                        action: action, from: ownerAction, chord: chord, allowSystemConflict: allowSystemConflict)
                }
                return .respond(errorResponse(formatShortcutRejection(rejection, chord: chord, targetAction: action)))
            }
        }
        return .addShortcut(action: action, chord: chord, allowSystemConflict: allowSystemConflict)
    }

    private static func planShortcutExclusion(
        snapshot: MiriCLIConfigSnapshot,
        unreadableMessage: String,
        rawChord: String,
        bundleID: String,
        adding: Bool
    ) -> MiriCLIConfigPlan {
        guard let shortcuts = snapshot.shortcuts else { return .respond(errorResponse(unreadableMessage)) }
        let trimmedBundle = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBundle.isEmpty else {
            return .respond(errorResponse("Bundle ID cannot be empty.", exitCode: MiriCLI.exitUsageError))
        }
        let chord: Chord
        do {
            chord = try parseShortcutChord(rawChord, layout: snapshot.keyLayout)
        } catch {
            return .respond(errorResponse(error.message, exitCode: MiriCLI.exitUsageError))
        }
        if adding, shortcuts.owner(of: chord) == nil {
            return .respond(
                errorResponse(
                    "Shortcut '\(chord.description)' is not assigned to any action. Assign it with 'miri shortcuts add <action> \(chord.description)' before excluding an app."
                ))
        }
        let before = shortcuts.excludedApps(for: chord)
        let alreadyExcluded = before.contains(trimmedBundle)
        let changed = adding ? !alreadyExcluded : alreadyExcluded
        if !changed {
            return .respond(
                shortcutExclusionResponse(
                    chord: chord, bundleID: trimmedBundle, excludedApps: before,
                    changed: false, appliedLive: snapshot.appliedLive))
        }
        return .setShortcutExclusion(chord: chord, bundleID: trimmedBundle, adding: adding, before: before)
    }

    private static func missingRuleMessage(_ id: String) -> String {
        "Window rule '\(id)' was not found. Run 'miri rules list' to inspect IDs."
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

        let snapshot = MiriCLIConfigSnapshot(
            appliedLive: false,
            configPath: configURL.path,
            keyLayout: layout,
            updater: nil,
            configurationIssue: readStore.issue,
            settings: readStore.settings,
            hasReadableSettings: readStore.shortcuts != nil,
            windowRules: readStore.windowRules,
            shortcuts: readStore.shortcuts)

        func commitStore(_ body: (ConfigurationStore) throws -> AppControlResponse) -> AppControlResponse {
            let writeStore = ConfigurationStore(url: configURL, appBundleIdentifier: bundleID, layout: layout)
            attachPreservedGestureFingers(to: writeStore)
            writeStore.load(reduceMotion: reduceMotion)
            do {
                return try body(writeStore)
            } catch let issue as ConfigurationIssue {
                return errorResponse(issue.description)
            } catch {
                return errorResponse("\(error)")
            }
        }

        func commitShortcutEdit(_ edit: ShortcutEdit, action: ShortcutAction, chord: Chord, movedFrom: ShortcutAction?)
            -> AppControlResponse
        {
            commitStore { writeStore in
                try writeStore.apply(edit)
                return shortcutMutationResponse(
                    action: action, chord: chord, chords: writeStore.shortcuts?.chords(for: action) ?? [],
                    changed: true, appliedLive: false, movedFrom: movedFrom)
            }
        }

        switch plan(request, snapshot: snapshot) {
        case .respond(let response):
            return response

        case .setUpdater(let key, _):
            return errorResponse("'\(key.rawValue)' requires Miri to be running (direct DMG installs only).")

        case .saveSetting(let key, let candidate, let changed, _):
            if !changed {
                return settingMutationResponse(
                    key: key, value: key.readJSONValue(from: readStore.settings, updater: nil),
                    changed: false, appliedLive: false)
            }
            return commitStore { writeStore in
                try writeStore.update(reduceMotion: reduceMotion) { $0 = candidate }
                return settingMutationResponse(
                    key: key, value: key.readJSONValue(from: writeStore.settings, updater: nil),
                    changed: true, appliedLive: false)
            }

        case .resetAllSettings:
            let defaults = MiriSettings()
            let changed = readStore.settings != defaults
            if !changed {
                return settingsResetAllResponse(changed: false, appliedLive: false)
            }
            return commitStore { writeStore in
                try writeStore.update(reduceMotion: reduceMotion) { $0 = defaults }
                return settingsResetAllResponse(changed: true, appliedLive: false)
            }

        case .saveRule(let rule, let existingID):
            return commitStore { writeStore in
                let beforeIDs = Set(writeStore.windowRules?.rules.map(\.id) ?? [])
                try writeStore.apply(.save(rule))
                let saved: WindowRule =
                    if let existingID {
                        writeStore.windowRules?.rules.first { $0.id == existingID } ?? rule
                    } else {
                        writeStore.windowRules?.rules.first { !beforeIDs.contains($0.id) } ?? rule
                    }
                return ruleSavedResponse(saved, appliedLive: false)
            }

        case .removeRule(let id):
            return commitStore { writeStore in
                try writeStore.apply(.remove(id: id))
                return ruleRemovedResponse(id: id, appliedLive: false)
            }

        case .moveRule(let id, let offset):
            return commitStore { writeStore in
                try writeStore.apply(.move(id: id, offset: offset))
                return ruleMovedResponse(
                    id: id, changed: true, rules: writeStore.windowRules?.rules ?? [], appliedLive: false)
            }

        case .addShortcut(let action, let chord, let allowSystemConflict):
            if !allowSystemConflict, let conflict = SystemShortcuts.load(layout: layout).conflict(for: chord) {
                return errorResponse(systemShortcutConflictMessage(chord: chord, name: conflict.name))
            }
            return commitShortcutEdit(.add(chord, to: action), action: action, chord: chord, movedFrom: nil)

        case .moveShortcut(let action, let ownerAction, let chord, let allowSystemConflict):
            if !allowSystemConflict, let conflict = SystemShortcuts.load(layout: layout).conflict(for: chord) {
                return errorResponse(systemShortcutConflictMessage(chord: chord, name: conflict.name))
            }
            return commitShortcutEdit(
                .move(chord, from: ownerAction, to: action), action: action, chord: chord, movedFrom: ownerAction)

        case .removeShortcuts(let action, let chords):
            return commitStore { writeStore in
                for existing in chords {
                    try writeStore.apply(.remove(existing, from: action))
                }
                return shortcutRemovedResponse(
                    action: action, chords: writeStore.shortcuts?.chords(for: action) ?? [],
                    changed: true, appliedLive: false)
            }

        case .setShortcutExclusion(let chord, let bundleID, let adding, let before):
            return commitStore { writeStore in
                let edit: ShortcutEdit =
                    adding
                    ? .addExclusion(bundleID: bundleID, for: chord)
                    : .removeExclusion(bundleID: bundleID, for: chord)
                try writeStore.apply(edit)
                let after = writeStore.shortcuts?.excludedApps(for: chord) ?? before
                return shortcutExclusionResponse(
                    chord: chord, bundleID: bundleID, excludedApps: after,
                    changed: after != before, appliedLive: false)
            }

        case .resetShortcuts:
            return commitStore { writeStore in
                try writeStore.apply(.resetToDefaults)
                return shortcutsResetResponse(appliedLive: false)
            }
        }
    }

    private struct PreservedGestureState {
        let stripGesture: StripGesture
        let reverseSwipe: Bool
        let fingers: GestureFingers
    }

    private static func readExistingGestureState(at url: URL) -> PreservedGestureState? {
        guard let data = try? Data(contentsOf: url),
            let text = String(validating: data, as: UTF8.self),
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
        return "Error: Unknown setting '\(rawKey)'. Valid keys: \(valid)\n"
    }

    public static func unknownActionMessage(_ rawAction: String) -> String {
        return "Error: Unknown shortcut action '\(rawAction)'. Run 'miri shortcuts list' to see valid action names.\n"
    }
}
