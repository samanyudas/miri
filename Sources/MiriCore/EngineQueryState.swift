import Foundation

/// Decoded snapshot from `miri-engine` `Query::State`.
public struct EngineQueryState: Equatable, Sendable {
    public struct Active: Equatable, Sendable {
        public var displayId: UInt32? = nil
        public var nativeWorkspaceId: UInt64? = nil
        public var virtualWorkspaceNumber: UInt32? = nil
        public var focusedWindowId: Int32? = nil
        public var focusedBundleId: String? = nil
        public var focusedAppName: String? = nil
        public var focusedWindowTitle: String? = nil
    }

    public struct Frame: Equatable, Sendable {
        public var x: Int
        public var y: Int = 0
        public var width: Int
        public var height: Int = 0
    }

    public struct Window: Equatable, Identifiable, Sendable {
        public var windowId: Int32
        public var bundleId: String = ""
        public var appName: String = ""
        public var title: String = ""
        public var role: String? = nil
        public var subrole: String? = nil
        public var focused: Bool = false
        public var floating: Bool = false
        public var minimized: Bool = false
        public var visible: Bool = false
        public var column: UInt32? = nil
        public var row: UInt32? = nil
        public var columnActive: Bool? = nil
        public var frame: Frame? = nil
        public var autoFloats: Bool? = nil
        public var manualOverride: Bool? = nil
        public var displayId: UInt32? = nil

        public var id: Int32 { windowId }
    }

    public struct Workspace: Equatable, Sendable {
        public var number: UInt32 = 0
        public var nativeWorkspaceId: UInt64 = 0
        public var active: Bool = false
        public var shown: Bool = false
        public var windows: [Window] = []
    }

    public var active: Active = Active()
    public var virtualWorkspaces: [Workspace] = []
    public var timestamp: UInt64 = 0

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

/// Lightweight engine event decoded for `Miri.app`, skipping full window arrays.
public enum MiriDockEngineEvent: Equatable, Sendable {
    case windowFocused(windowId: Int32?)
    case onScreenChanged(focusedWindowId: Int32?)
    case cheatSheetHold(visible: Bool, shift: Bool, command: Bool)
    /// Another desktop or display came into view, or the windows of the desktops changed.
    case desktopsChanged
    case layoutChanged
}

/// Allowlisted engine subscription event decoded directly from MessagePack for `miri subscribe`.
public enum EngineSubscribeEvent: Equatable, Sendable {
    case windowFocused(windowId: Int32?, bundleId: String?, title: String?)
    case onScreenChanged(active: EngineQueryState.Active, windows: [EngineQueryState.Window])
    case windowsChanged(active: EngineQueryState.Active)
    case stripChanged(active: EngineQueryState.Active)
    case windowTitleChanged(windowId: Int32, title: String)
    case displayChanged(displayId: UInt32?)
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
