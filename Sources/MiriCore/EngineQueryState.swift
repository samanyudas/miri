import Foundation

/// Decoded snapshot from `miri-engine query state --json`.
public struct EngineQueryState: Decodable, Equatable, Sendable {
    public struct Active: Decodable, Equatable, Sendable {
        public var displayId: UInt32?
        public var nativeWorkspaceId: UInt64?
        public var virtualWorkspaceNumber: UInt32?
        public var focusedWindowId: Int32?

        public init(
            displayId: UInt32? = nil,
            nativeWorkspaceId: UInt64? = nil,
            virtualWorkspaceNumber: UInt32? = nil,
            focusedWindowId: Int32? = nil
        ) {
            self.displayId = displayId
            self.nativeWorkspaceId = nativeWorkspaceId
            self.virtualWorkspaceNumber = virtualWorkspaceNumber
            self.focusedWindowId = focusedWindowId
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
        public var visible: Bool
        public var column: UInt32?
        public var row: UInt32?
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
            visible: Bool = false,
            column: UInt32? = nil,
            row: UInt32? = nil,
            frame: Frame? = nil,
            autoFloats: Bool? = nil,
            manualOverride: Bool? = nil
        ) {
            self.windowId = windowId
            self.bundleId = bundleId
            self.appName = appName
            self.title = title
            self.role = role
            self.subrole = subrole
            self.focused = focused
            self.floating = floating
            self.visible = visible
            self.column = column
            self.row = row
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
            case visible
            case column
            case row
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
            visible = try container.decodeIfPresent(Bool.self, forKey: .visible) ?? false
            column = try container.decodeIfPresent(UInt32.self, forKey: .column)
            row = try container.decodeIfPresent(UInt32.self, forKey: .row)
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

    public var active: Active
    public var virtualWorkspaces: [Workspace]

    public init(active: Active = Active(), virtualWorkspaces: [Workspace] = []) {
        self.active = active
        self.virtualWorkspaces = virtualWorkspaces
    }

    private enum CodingKeys: String, CodingKey {
        case active
        case virtualWorkspaces
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        active = try container.decodeIfPresent(Active.self, forKey: .active) ?? Active()
        virtualWorkspaces = try container.decode([Workspace].self, forKey: .virtualWorkspaces)
    }

    public init(json: Data) throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        self = try decoder.decode(Self.self, from: json)
    }

    /// Windows of the virtual workspace the engine's swipe moves: the active one on the focused display.
    public var activeWorkspaceWindows: [Window] {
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

/// Decoded line from `miri-engine subscribe --json`.
public enum MiriDockEngineEvent: Equatable, Sendable {
    case windowFocused(windowId: Int32?)
    case onScreenChanged(visibleWindowIds: Set<Int32>, focusedWindowId: Int32?)
    case layoutChanged

    public static func parse(line: Data) -> MiriDockEngineEvent? {
        struct WindowRef: Decodable {
            let windowId: Int32

            enum CodingKeys: String, CodingKey {
                case windowId = "window_id"
            }
        }
        struct ActiveRef: Decodable {
            let focusedWindowId: Int32?

            enum CodingKeys: String, CodingKey {
                case focusedWindowId = "focused_window_id"
            }
        }
        struct Envelope: Decodable {
            let event: String
            let windowId: Int32?
            let windows: [WindowRef]?
            let active: ActiveRef?

            enum CodingKeys: String, CodingKey {
                case event
                case windowId = "window_id"
                case windows
                case active
            }
        }
        let decoder = JSONDecoder()
        guard let envelope = try? decoder.decode(Envelope.self, from: line) else { return nil }
        return switch envelope.event {
        case "window_focused": .windowFocused(windowId: envelope.windowId)
        case "on_screen_changed":
            .onScreenChanged(
                visibleWindowIds: Set((envelope.windows ?? []).map(\.windowId)),
                focusedWindowId: envelope.active?.focusedWindowId)
        default: .layoutChanged
        }
    }
}
