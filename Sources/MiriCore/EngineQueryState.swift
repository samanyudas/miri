import Foundation

/// Decoded snapshot from `miri-engine query state --json`.
public struct EngineQueryState: Decodable, Equatable, Sendable {
    public struct Active: Decodable, Equatable, Sendable {
        public var displayId: UInt32?
        public var nativeWorkspaceId: UInt64?
        public var virtualWorkspaceNumber: UInt32?
        public var focusedWindowId: Int32?
        public var focusedBundleId: String?
        public var focusedAppName: String?
        public var focusedWindowTitle: String?

        public init(
            displayId: UInt32? = nil,
            nativeWorkspaceId: UInt64? = nil,
            virtualWorkspaceNumber: UInt32? = nil,
            focusedWindowId: Int32? = nil,
            focusedBundleId: String? = nil,
            focusedAppName: String? = nil,
            focusedWindowTitle: String? = nil
        ) {
            self.displayId = displayId
            self.nativeWorkspaceId = nativeWorkspaceId
            self.virtualWorkspaceNumber = virtualWorkspaceNumber
            self.focusedWindowId = focusedWindowId
            self.focusedBundleId = focusedBundleId
            self.focusedAppName = focusedAppName
            self.focusedWindowTitle = focusedWindowTitle
        }
    }

    public struct Frame: Decodable, Equatable, Sendable {
        public var x: Int
        public var y: Int
        public var width: Int
        public var height: Int

        public init(x: Int, y: Int = 0, width: Int, height: Int = 0) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }

        private enum CodingKeys: String, CodingKey {
            case x
            case y
            case width
            case height
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            x = try container.decode(Int.self, forKey: .x)
            y = try container.decodeIfPresent(Int.self, forKey: .y) ?? 0
            width = try container.decode(Int.self, forKey: .width)
            height = try container.decodeIfPresent(Int.self, forKey: .height) ?? 0
        }
    }

    public struct Window: Decodable, Equatable, Identifiable, Sendable {
        public var windowId: Int32
        public var bundleId: String
        public var appName: String
        public var title: String
        public var role: String?
        public var subrole: String?
        public var focused: Bool
        public var floating: Bool
        public var minimized: Bool
        public var visible: Bool
        public var displayId: UInt32?
        public var column: UInt32?
        public var row: UInt32?
        public var columnActive: Bool?
        public var frame: Frame?
        public var autoFloats: Bool?
        public var manualOverride: Bool?

        public var id: Int32 { windowId }

        public init(
            windowId: Int32,
            bundleId: String = "",
            appName: String = "",
            title: String = "",
            role: String? = nil,
            subrole: String? = nil,
            focused: Bool = false,
            floating: Bool = false,
            minimized: Bool = false,
            visible: Bool = false,
            column: UInt32? = nil,
            row: UInt32? = nil,
            columnActive: Bool? = nil,
            frame: Frame? = nil,
            autoFloats: Bool? = nil,
            manualOverride: Bool? = nil,
            displayId: UInt32? = nil
        ) {
            self.windowId = windowId
            self.bundleId = bundleId
            self.appName = appName
            self.title = title
            self.role = role
            self.subrole = subrole
            self.focused = focused
            self.floating = floating
            self.minimized = minimized
            self.visible = visible
            self.displayId = displayId
            self.column = column
            self.row = row
            self.columnActive = columnActive
            self.frame = frame
            self.autoFloats = autoFloats
            self.manualOverride = manualOverride
        }

        private enum CodingKeys: String, CodingKey {
            case windowId
            case bundleId
            case appName
            case title
            case role
            case subrole
            case focused
            case floating
            case minimized
            case visible
            case displayId
            case column
            case row
            case columnActive
            case frame
            case autoFloats
            case manualOverride
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            windowId = try container.decode(Int32.self, forKey: .windowId)
            bundleId = try container.decodeIfPresent(String.self, forKey: .bundleId) ?? ""
            appName = try container.decodeIfPresent(String.self, forKey: .appName) ?? ""
            title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
            role = try container.decodeIfPresent(String.self, forKey: .role)
            subrole = try container.decodeIfPresent(String.self, forKey: .subrole)
            focused = try container.decodeIfPresent(Bool.self, forKey: .focused) ?? false
            floating = try container.decodeIfPresent(Bool.self, forKey: .floating) ?? false
            minimized = try container.decodeIfPresent(Bool.self, forKey: .minimized) ?? false
            visible = try container.decodeIfPresent(Bool.self, forKey: .visible) ?? false
            displayId = try container.decodeIfPresent(UInt32.self, forKey: .displayId)
            column = try container.decodeIfPresent(UInt32.self, forKey: .column)
            row = try container.decodeIfPresent(UInt32.self, forKey: .row)
            columnActive = try container.decodeIfPresent(Bool.self, forKey: .columnActive)
            frame = try container.decodeIfPresent(Frame.self, forKey: .frame)
            autoFloats = try container.decodeIfPresent(Bool.self, forKey: .autoFloats)
            manualOverride = try container.decodeIfPresent(Bool.self, forKey: .manualOverride)
        }
    }

    public struct Workspace: Decodable, Equatable, Sendable {
        public var number: UInt32
        public var nativeWorkspaceId: UInt64
        public var active: Bool
        public var shown: Bool
        public var windows: [Window]

        public init(
            number: UInt32 = 0,
            nativeWorkspaceId: UInt64 = 0,
            active: Bool = false,
            shown: Bool = false,
            windows: [Window] = []
        ) {
            self.number = number
            self.nativeWorkspaceId = nativeWorkspaceId
            self.active = active
            self.shown = shown
            self.windows = windows
        }

        private enum CodingKeys: String, CodingKey {
            case number
            case nativeWorkspaceId
            case active
            case shown
            case windows
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            number = try container.decodeIfPresent(UInt32.self, forKey: .number) ?? 0
            nativeWorkspaceId = try container.decodeIfPresent(UInt64.self, forKey: .nativeWorkspaceId) ?? 0
            active = try container.decodeIfPresent(Bool.self, forKey: .active) ?? false
            shown = try container.decodeIfPresent(Bool.self, forKey: .shown) ?? false
            windows = try container.decode([Window].self, forKey: .windows)
        }
    }

    public var timestamp: UInt64
    public var active: Active
    public var virtualWorkspaces: [Workspace]

    public init(
        active: Active = Active(),
        virtualWorkspaces: [Workspace] = [],
        timestamp: UInt64 = 0
    ) {
        self.timestamp = timestamp
        self.active = active
        self.virtualWorkspaces = virtualWorkspaces
    }

    private enum CodingKeys: String, CodingKey {
        case timestamp
        case active
        case virtualWorkspaces
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        timestamp = try container.decodeIfPresent(UInt64.self, forKey: .timestamp) ?? 0
        active = try container.decodeIfPresent(Active.self, forKey: .active) ?? Active()
        virtualWorkspaces = try container.decode([Workspace].self, forKey: .virtualWorkspaces)
    }

    public init(json: Data) throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        self = try decoder.decode(Self.self, from: json)
    }

    /// Windows of the virtual workspace the engine's swipe moves: the active one on the focused display.
    var activeWorkspaceWindows: [Window] {
        virtualWorkspaces.filter { workspace in
            workspace.nativeWorkspaceId == active.nativeWorkspaceId
                && workspace.number == active.virtualWorkspaceNumber
        }.flatMap(\.windows)
    }

    /// Collapses embedded newlines and runs of whitespace into single spaces so single-line labels never clip early.
    public static func normalizedTitle(_ raw: String) -> String {
        raw.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

public enum MiriDockEngineEvent: Equatable, Sendable {
    case windowFocused(windowId: Int32?)
    case onScreenChanged(focusedWindowId: Int32?)
    case cheatSheetHold(visible: Bool, shift: Bool, command: Bool)
    case layoutChanged

    public static func parse(line: Data) -> MiriDockEngineEvent? {
        struct ActiveRef: Decodable {
            let focusedWindowId: Int32?

            enum CodingKeys: String, CodingKey {
                case focusedWindowId = "focused_window_id"
            }
        }
        struct Envelope: Decodable {
            let event: String
            let windowId: Int32?
            let active: ActiveRef?
            let visible: Bool?
            let shift: Bool?
            let command: Bool?

            enum CodingKeys: String, CodingKey {
                case event
                case windowId = "window_id"
                case active
                case visible
                case shift
                case command
            }
        }
        let decoder = JSONDecoder()
        guard let envelope = try? decoder.decode(Envelope.self, from: line) else { return nil }
        return switch envelope.event {
        case "window_focused": .windowFocused(windowId: envelope.windowId)
        case "on_screen_changed":
            .onScreenChanged(focusedWindowId: envelope.active?.focusedWindowId)
        case "cheat_sheet_hold":
            .cheatSheetHold(
                visible: envelope.visible ?? false,
                shift: envelope.shift ?? false,
                command: envelope.command ?? false)
        default: .layoutChanged
        }
    }
}

// MARK: - Direct single-pass MessagePack decoding

extension EngineQueryState {
    static func decode(from reader: inout MessagePackReader, depth: Int) throws -> EngineQueryState {
        let count = try reader.readMapCount(depth: depth)
        let fieldDepth = depth + 1
        var timestamp: UInt64 = 0
        var active = Active()
        var virtualWorkspaces: [Workspace]?

        for _ in 0..<count {
            let key = try reader.readMapKeySlice(depth: fieldDepth)
            switch key.count {
            case 6 where MessagePackReader.equalsASCII(key, "active"):
                active = try reader.consumeNilIfPresent() ? Active() : Active.decode(from: &reader, depth: fieldDepth)
            case 9 where MessagePackReader.equalsASCII(key, "timestamp"):
                timestamp = try reader.consumeNilIfPresent() ? 0 : reader.readInteger(UInt64.self)
            case 18 where MessagePackReader.equalsASCII(key, "virtual_workspaces"):
                let wsCount = try reader.readArrayCount(depth: fieldDepth)
                var workspaces: [Workspace] = []
                workspaces.reserveCapacity(min(wsCount, 64))
                for _ in 0..<wsCount {
                    workspaces.append(try Workspace.decode(from: &reader, depth: fieldDepth + 1))
                }
                virtualWorkspaces = workspaces
            default:
                guard MessagePackReader.isValidUTF8(key) else { throw MessagePackError.invalidUTF8 }
                try reader.skipValue(depth: fieldDepth, requireJSONCompatible: true)
            }
        }

        guard let virtualWorkspaces else {
            throw MessagePackDecodeError.missingField("virtual_workspaces")
        }
        return EngineQueryState(
            active: active,
            virtualWorkspaces: virtualWorkspaces,
            timestamp: timestamp)
    }
}

extension EngineQueryState.Active {
    static func decode(from reader: inout MessagePackReader, depth: Int) throws -> EngineQueryState.Active {
        let count = try reader.readMapCount(depth: depth)
        let fieldDepth = depth + 1
        var active = EngineQueryState.Active()

        for _ in 0..<count {
            let key = try reader.readMapKeySlice(depth: fieldDepth)
            switch key.count {
            case 10 where MessagePackReader.equalsASCII(key, "display_id"):
                active.displayId = try reader.consumeNilIfPresent() ? nil : reader.readInteger(UInt32.self)
            case 16 where MessagePackReader.equalsASCII(key, "focused_app_name"):
                active.focusedAppName = try reader.consumeNilIfPresent() ? nil : reader.readString()
            case 17 where MessagePackReader.equalsASCII(key, "focused_window_id"):
                active.focusedWindowId = try reader.consumeNilIfPresent() ? nil : reader.readInteger(Int32.self)
            case 17 where MessagePackReader.equalsASCII(key, "focused_bundle_id"):
                active.focusedBundleId = try reader.consumeNilIfPresent() ? nil : reader.readString()
            case 19 where MessagePackReader.equalsASCII(key, "native_workspace_id"):
                active.nativeWorkspaceId = try reader.consumeNilIfPresent() ? nil : reader.readInteger(UInt64.self)
            case 20 where MessagePackReader.equalsASCII(key, "focused_window_title"):
                active.focusedWindowTitle = try reader.consumeNilIfPresent() ? nil : reader.readString()
            case 24 where MessagePackReader.equalsASCII(key, "virtual_workspace_number"):
                active.virtualWorkspaceNumber =
                    try reader.consumeNilIfPresent() ? nil : reader.readInteger(UInt32.self)
            default:
                guard MessagePackReader.isValidUTF8(key) else { throw MessagePackError.invalidUTF8 }
                try reader.skipValue(depth: fieldDepth, requireJSONCompatible: true)
            }
        }

        return active
    }
}

extension EngineQueryState.Workspace {
    static func decode(from reader: inout MessagePackReader, depth: Int) throws -> EngineQueryState.Workspace {
        let count = try reader.readMapCount(depth: depth)
        let fieldDepth = depth + 1
        var number: UInt32 = 0
        var nativeWorkspaceId: UInt64 = 0
        var active = false
        var shown = false
        var windows: [EngineQueryState.Window]?

        for _ in 0..<count {
            let key = try reader.readMapKeySlice(depth: fieldDepth)
            switch key.count {
            case 5 where MessagePackReader.equalsASCII(key, "shown"):
                shown = try reader.consumeNilIfPresent() ? false : reader.readBool()
            case 6 where MessagePackReader.equalsASCII(key, "number"):
                number = try reader.consumeNilIfPresent() ? 0 : reader.readInteger(UInt32.self)
            case 6 where MessagePackReader.equalsASCII(key, "active"):
                active = try reader.consumeNilIfPresent() ? false : reader.readBool()
            case 7 where MessagePackReader.equalsASCII(key, "windows"):
                let windowCount = try reader.readArrayCount(depth: fieldDepth)
                var decodedWindows: [EngineQueryState.Window] = []
                decodedWindows.reserveCapacity(min(windowCount, 256))
                for _ in 0..<windowCount {
                    decodedWindows.append(
                        try EngineQueryState.Window.decode(from: &reader, depth: fieldDepth + 1))
                }
                windows = decodedWindows
            case 19 where MessagePackReader.equalsASCII(key, "native_workspace_id"):
                nativeWorkspaceId = try reader.consumeNilIfPresent() ? 0 : reader.readInteger(UInt64.self)
            default:
                guard MessagePackReader.isValidUTF8(key) else { throw MessagePackError.invalidUTF8 }
                try reader.skipValue(depth: fieldDepth, requireJSONCompatible: true)
            }
        }

        guard let windows else {
            throw MessagePackDecodeError.missingField("windows")
        }
        return EngineQueryState.Workspace(
            number: number,
            nativeWorkspaceId: nativeWorkspaceId,
            active: active,
            shown: shown,
            windows: windows)
    }
}

extension EngineQueryState.Window {
    static func decode(from reader: inout MessagePackReader, depth: Int) throws -> EngineQueryState.Window {
        let count = try reader.readMapCount(depth: depth)
        let fieldDepth = depth + 1
        var windowId: Int32?
        var bundleId = ""
        var appName = ""
        var title = ""
        var role: String?
        var subrole: String?
        var focused = false
        var floating = false
        var minimized = false
        var visible = false
        var displayId: UInt32?
        var column: UInt32?
        var row: UInt32?
        var columnActive: Bool?
        var frame: EngineQueryState.Frame?
        var autoFloats: Bool?
        var manualOverride: Bool?

        for _ in 0..<count {
            let key = try reader.readMapKeySlice(depth: fieldDepth)
            switch key.count {
            case 3 where MessagePackReader.equalsASCII(key, "row"):
                row = try reader.consumeNilIfPresent() ? nil : reader.readInteger(UInt32.self)
            case 4 where MessagePackReader.equalsASCII(key, "role"):
                role = try reader.consumeNilIfPresent() ? nil : reader.readString()
            case 5 where MessagePackReader.equalsASCII(key, "title"):
                title = try reader.consumeNilIfPresent() ? "" : reader.readString()
            case 5 where MessagePackReader.equalsASCII(key, "frame"):
                frame =
                    try reader.consumeNilIfPresent()
                    ? nil : EngineQueryState.Frame.decode(from: &reader, depth: fieldDepth)
            case 6 where MessagePackReader.equalsASCII(key, "column"):
                column = try reader.consumeNilIfPresent() ? nil : reader.readInteger(UInt32.self)
            case 7 where MessagePackReader.equalsASCII(key, "focused"):
                focused = try reader.consumeNilIfPresent() ? false : reader.readBool()
            case 7 where MessagePackReader.equalsASCII(key, "visible"):
                visible = try reader.consumeNilIfPresent() ? false : reader.readBool()
            case 7 where MessagePackReader.equalsASCII(key, "subrole"):
                subrole = try reader.consumeNilIfPresent() ? nil : reader.readString()
            case 8 where MessagePackReader.equalsASCII(key, "app_name"):
                appName = try reader.consumeNilIfPresent() ? "" : reader.readString()
            case 8 where MessagePackReader.equalsASCII(key, "floating"):
                floating = try reader.consumeNilIfPresent() ? false : reader.readBool()
            case 9 where MessagePackReader.equalsASCII(key, "window_id"):
                windowId = try reader.readInteger(Int32.self)
            case 9 where MessagePackReader.equalsASCII(key, "bundle_id"):
                bundleId = try reader.consumeNilIfPresent() ? "" : reader.readString()
            case 9 where MessagePackReader.equalsASCII(key, "minimized"):
                minimized = try reader.consumeNilIfPresent() ? false : reader.readBool()
            case 10 where MessagePackReader.equalsASCII(key, "display_id"):
                displayId = try reader.consumeNilIfPresent() ? nil : reader.readInteger(UInt32.self)
            case 11 where MessagePackReader.equalsASCII(key, "auto_floats"):
                autoFloats = try reader.consumeNilIfPresent() ? nil : reader.readBool()
            case 13 where MessagePackReader.equalsASCII(key, "column_active"):
                columnActive = try reader.consumeNilIfPresent() ? nil : reader.readBool()
            case 15 where MessagePackReader.equalsASCII(key, "manual_override"):
                manualOverride = try reader.consumeNilIfPresent() ? nil : reader.readBool()
            default:
                guard MessagePackReader.isValidUTF8(key) else { throw MessagePackError.invalidUTF8 }
                try reader.skipValue(depth: fieldDepth, requireJSONCompatible: true)
            }
        }

        guard let windowId else {
            throw MessagePackDecodeError.missingField("window_id")
        }
        return EngineQueryState.Window(
            windowId: windowId,
            bundleId: bundleId,
            appName: appName,
            title: title,
            role: role,
            subrole: subrole,
            focused: focused,
            floating: floating,
            minimized: minimized,
            visible: visible,
            column: column,
            row: row,
            columnActive: columnActive,
            frame: frame,
            autoFloats: autoFloats,
            manualOverride: manualOverride,
            displayId: displayId)
    }
}

extension EngineQueryState.Frame {
    static func decode(from reader: inout MessagePackReader, depth: Int) throws -> EngineQueryState.Frame {
        let count = try reader.readMapCount(depth: depth)
        let fieldDepth = depth + 1
        var x: Int?
        var y = 0
        var width: Int?
        var height = 0

        for _ in 0..<count {
            let key = try reader.readMapKeySlice(depth: fieldDepth)
            switch key.count {
            case 1 where MessagePackReader.equalsASCII(key, "x"):
                x = try reader.readInteger(Int.self)
            case 1 where MessagePackReader.equalsASCII(key, "y"):
                y = try reader.consumeNilIfPresent() ? 0 : reader.readInteger(Int.self)
            case 5 where MessagePackReader.equalsASCII(key, "width"):
                width = try reader.readInteger(Int.self)
            case 6 where MessagePackReader.equalsASCII(key, "height"):
                height = try reader.consumeNilIfPresent() ? 0 : reader.readInteger(Int.self)
            default:
                guard MessagePackReader.isValidUTF8(key) else { throw MessagePackError.invalidUTF8 }
                try reader.skipValue(depth: fieldDepth, requireJSONCompatible: true)
            }
        }

        guard let x else {
            throw MessagePackDecodeError.missingField("x")
        }
        guard let width else {
            throw MessagePackDecodeError.missingField("width")
        }
        return EngineQueryState.Frame(x: x, y: y, width: width, height: height)
    }
}
