import Foundation
import MachO

/// Resolved bundle identity and version for the running `miri` CLI binary.
public struct MiriCLIBundleInfo: Equatable, Sendable {
    // Not interface text
    public static let unbundledVersion = "0.0.1-dev"

    public let bundleID: String
    public let machService: String
    public let version: String

    public init(bundleID: String, version: String) {
        self.bundleID = bundleID
        self.machService = AppIdentity.engineServiceName(for: bundleID)
        self.version = version
    }

    /// Resolves bundle identity from `_NSGetExecutablePath()`, walking up from
    /// `Contents/Resources/bin/miri` to `Contents/Info.plist`.
    public static func resolveCurrent() -> MiriCLIBundleInfo {
        guard let executableURL = currentExecutableURL() else {
            return unbundledDefault()
        }
        return resolve(executableURL: executableURL)
    }

    /// Resolves bundle identity from an executable URL, following symlinks first.
    /// Falls back to Miri Developer's Mach service when invoked outside an `.app` bundle.
    public static func resolve(executableURL: URL) -> MiriCLIBundleInfo {
        let resolved = executableURL.resolvingSymlinksInPath().standardizedFileURL
        let binDir = resolved.deletingLastPathComponent()
        let resourcesDir = binDir.deletingLastPathComponent()
        let contentsDir = resourcesDir.deletingLastPathComponent()
        guard binDir.lastPathComponent == "bin",
            resourcesDir.lastPathComponent == "Resources",  // Not interface text
            contentsDir.lastPathComponent == "Contents"  // Not interface text
        else {
            return unbundledDefault()
        }
        let plistURL = contentsDir.appending(path: "Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let rawBundleID = plist["CFBundleIdentifier"] as? String
        else {
            return unbundledDefault()
        }
        let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty else {
            return unbundledDefault()
        }
        let rawVersion = (plist["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let version = (rawVersion?.isEmpty == false ? rawVersion : nil) ?? unbundledVersion
        return MiriCLIBundleInfo(bundleID: bundleID, version: version)
    }

    private static func unbundledDefault() -> MiriCLIBundleInfo {
        MiriCLIBundleInfo(
            bundleID: AppIdentity.developerBundleID,
            version: unbundledVersion)
    }

    static func currentExecutableURL() -> URL? {
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        guard size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(size))
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return nil }
        let utf8Bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let path = String(decoding: utf8Bytes, as: UTF8.self)
        guard !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path)
    }
}

/// Help topics exposed by `miri --help`.
public enum MiriCLIHelpTopic: Equatable, Sendable {
    case general
    case window
    case query
}

/// Parsed command for a `miri` CLI invocation.
public enum MiriCLICommand: Equatable, Sendable {
    case help(MiriCLIHelpTopic)
    case version
    case window(EngineWindowOperation)
    case queryState
}

/// Usage or argument validation error resulting in exit code `2`.
public struct MiriCLIUsageError: Error, Equatable, Sendable {
    public let message: String
    public let topic: MiriCLIHelpTopic?

    public init(message: String, topic: MiriCLIHelpTopic? = nil) {
        self.message = message
        self.topic = topic
    }
}

/// Process exit code and captured output streams for one `miri` CLI invocation.
public struct MiriCLIResult: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String = "", stderr: String = "") {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

/// Miri-owned versioned JSON snapshot printed by `miri query state`.
public struct MiriCLIState: Encodable, Equatable, Sendable {
    public static let schemaVersion: UInt32 = 1

    public struct Active: Encodable, Equatable, Sendable {
        public let displayId: UInt32?
        public let nativeWorkspaceId: UInt64?
        public let focusedWindowId: Int32?
        public let focusedBundleId: String?
        public let focusedAppName: String?
        public let focusedWindowTitle: String?

        public init(
            displayId: UInt32? = nil,
            nativeWorkspaceId: UInt64? = nil,
            focusedWindowId: Int32? = nil,
            focusedBundleId: String? = nil,
            focusedAppName: String? = nil,
            focusedWindowTitle: String? = nil
        ) {
            self.displayId = displayId
            self.nativeWorkspaceId = nativeWorkspaceId
            self.focusedWindowId = focusedWindowId
            self.focusedBundleId = focusedBundleId
            self.focusedAppName = focusedAppName
            self.focusedWindowTitle = focusedWindowTitle
        }

        private enum CodingKeys: String, CodingKey {
            case displayId = "display_id"
            case nativeWorkspaceId = "native_workspace_id"
            case focusedWindowId = "focused_window_id"
            case focusedBundleId = "focused_bundle_id"
            case focusedAppName = "focused_app_name"
            case focusedWindowTitle = "focused_window_title"
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(displayId, forKey: .displayId)
            try container.encode(nativeWorkspaceId, forKey: .nativeWorkspaceId)
            try container.encode(focusedWindowId, forKey: .focusedWindowId)
            try container.encode(focusedBundleId, forKey: .focusedBundleId)
            try container.encode(focusedAppName, forKey: .focusedAppName)
            try container.encode(focusedWindowTitle, forKey: .focusedWindowTitle)
        }
    }

    public struct Frame: Encodable, Equatable, Sendable {
        public let x: Int
        public let y: Int
        public let width: Int
        public let height: Int

        public init(x: Int, y: Int, width: Int, height: Int) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    public struct Window: Encodable, Equatable, Sendable {
        public let windowId: Int32
        public let bundleId: String
        public let appName: String
        public let title: String
        public let focused: Bool
        public let floating: Bool
        public let minimized: Bool
        public let visible: Bool
        public let displayId: UInt32?
        public let column: UInt32?
        public let row: UInt32?
        public let columnActive: Bool?
        public let frame: Frame?

        public init(
            windowId: Int32,
            bundleId: String,
            appName: String,
            title: String,
            focused: Bool,
            floating: Bool,
            minimized: Bool,
            visible: Bool,
            displayId: UInt32?,
            column: UInt32?,
            row: UInt32?,
            columnActive: Bool?,
            frame: Frame?
        ) {
            self.windowId = windowId
            self.bundleId = bundleId
            self.appName = appName
            self.title = title
            self.focused = focused
            self.floating = floating
            self.minimized = minimized
            self.visible = visible
            self.displayId = displayId
            self.column = column
            self.row = row
            self.columnActive = columnActive
            self.frame = frame
        }

        private enum CodingKeys: String, CodingKey {
            case windowId = "window_id"
            case bundleId = "bundle_id"
            case appName = "app_name"
            case title
            case focused
            case floating
            case minimized
            case visible
            case displayId = "display_id"
            case column
            case row
            case columnActive = "column_active"
            case frame
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(windowId, forKey: .windowId)
            try container.encode(bundleId, forKey: .bundleId)
            try container.encode(appName, forKey: .appName)
            try container.encode(title, forKey: .title)
            try container.encode(focused, forKey: .focused)
            try container.encode(floating, forKey: .floating)
            try container.encode(minimized, forKey: .minimized)
            try container.encode(visible, forKey: .visible)
            try container.encode(displayId, forKey: .displayId)
            try container.encode(column, forKey: .column)
            try container.encode(row, forKey: .row)
            try container.encode(columnActive, forKey: .columnActive)
            try container.encode(frame, forKey: .frame)
        }
    }

    public struct Strip: Encodable, Equatable, Sendable {
        public let nativeWorkspaceId: UInt64
        public let active: Bool
        public let shown: Bool
        public let windows: [Window]

        public init(nativeWorkspaceId: UInt64, active: Bool, shown: Bool, windows: [Window]) {
            self.nativeWorkspaceId = nativeWorkspaceId
            self.active = active
            self.shown = shown
            self.windows = windows
        }

        private enum CodingKeys: String, CodingKey {
            case nativeWorkspaceId = "native_workspace_id"
            case active
            case shown
            case windows
        }
    }

    public let version: UInt32
    public let timestamp: UInt64
    public let active: Active
    public let strips: [Strip]

    public init(from state: EngineQueryState) {
        self.version = Self.schemaVersion
        self.timestamp = state.timestamp
        self.active = Active(
            displayId: state.active.displayId,
            nativeWorkspaceId: state.active.nativeWorkspaceId,
            focusedWindowId: state.active.focusedWindowId,
            focusedBundleId: state.active.focusedBundleId,
            focusedAppName: state.active.focusedAppName,
            focusedWindowTitle: state.active.focusedWindowTitle)
        self.strips = state.virtualWorkspaces.map { workspace in
            Strip(
                nativeWorkspaceId: workspace.nativeWorkspaceId,
                active: workspace.active,
                shown: workspace.shown,
                windows: workspace.windows.map { window in
                    Window(
                        windowId: window.windowId,
                        bundleId: window.bundleId,
                        appName: window.appName,
                        title: window.title,
                        focused: window.focused,
                        floating: window.floating,
                        minimized: window.minimized,
                        visible: window.visible,
                        displayId: window.displayId,
                        column: window.column,
                        row: window.row,
                        columnActive: window.columnActive,
                        frame: window.frame.map {
                            Frame(x: $0.x, y: $0.y, width: $0.width, height: $0.height)
                        })
                })
        }
    }

    public func encodedJSON() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        return String(decoding: data, as: UTF8.self)
    }
}

/// Argument parser, formatter, and command runner for the public `miri` CLI.
public enum MiriCLI {
    public static let exitSuccess: Int32 = 0
    public static let exitRuntimeError: Int32 = 1
    public static let exitUsageError: Int32 = 2

    // Not interface text
    public static let notManagingWindowsMessage = "Miri is not managing windows. Open Miri to see why."

    private static let droppedVirtualVerbs: Set<String> = [
        "virtual",
        "virtualfocus",
        "virtualnum",
        "virtualadd",
        "virtualmove",
        "virtualmovenum",
        "virtualsend",
        "virtualsendnum",
    ]

    /// Parses CLI arguments (excluding `argv[0]`) into a validated `MiriCLICommand`.
    public static func parse(arguments: [String]) throws(MiriCLIUsageError) -> MiriCLICommand {
        guard let first = arguments.first else {
            // Not interface text
            throw MiriCLIUsageError(message: "Missing command.", topic: .general)
        }
        let rest = Array(arguments.dropFirst())

        switch first {
        case "-h", "--help":
            guard rest.isEmpty else {
                // Not interface text
                throw MiriCLIUsageError(message: "Unexpected argument '\(rest[0])' after '\(first)'.", topic: .general)
            }
            return .help(.general)
        case "help":
            switch rest {
            case []:
                return .help(.general)
            case ["window"]:
                return .help(.window)
            case ["query"]:
                return .help(.query)
            default:
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Unknown help topic '\(rest.joined(separator: " "))'.", topic: .general)
            }
        // Not interface text
        case "-V", "--version":
            guard rest.isEmpty else {
                // Not interface text
                throw MiriCLIUsageError(message: "Unexpected argument '\(rest[0])' after '\(first)'.", topic: .general)
            }
            return .version
        case "window":
            if rest == ["-h"] || rest == ["--help"] {
                return .help(.window)
            }
            return .window(try parseWindowOperation(rest))
        case "query":
            return try parseQuery(rest)
        case "--dev":
            // Not interface text
            throw MiriCLIUsageError(
                message: "Unknown option '--dev'. Each Miri bundle's CLI talks only to its own app.",
                topic: .general)
        default:
            if first.hasPrefix("-") {
                // Not interface text
                throw MiriCLIUsageError(message: "Unknown option '\(first)'.", topic: .general)
            }
            // Not interface text
            throw MiriCLIUsageError(
                message: "Unknown command '\(first)'. Supported commands: window, query.",
                topic: .general)
        }
    }

    /// Executes one CLI invocation against the given bundle identity (or injected test client).
    public static func run(
        arguments: [String],
        bundleInfo: MiriCLIBundleInfo,
        client: EngineClient? = nil
    ) async -> MiriCLIResult {
        let command: MiriCLICommand
        do {
            command = try parse(arguments: arguments)
        } catch {
            var stderr = "Error: \(error.message)\n"  // Not interface text
            if let topic = error.topic {
                stderr += "\n" + usageSummary(for: topic)
            }
            return MiriCLIResult(exitCode: exitUsageError, stderr: stderr)
        }

        switch command {
        case .help(let topic):
            return MiriCLIResult(exitCode: exitSuccess, stdout: helpText(for: topic))
        case .version:
            return MiriCLIResult(exitCode: exitSuccess, stdout: "miri \(bundleInfo.version)\n")
        case .window(let operation):
            let activeClient = client ?? EngineClient(machService: bundleInfo.machService)
            do {
                try await activeClient.sendWindowOperation(operation)
                return MiriCLIResult(exitCode: exitSuccess)
            } catch {
                return MiriCLIResult(exitCode: exitRuntimeError, stderr: formatRuntimeError(error) + "\n")
            }
        case .queryState:
            let activeClient = client ?? EngineClient(machService: bundleInfo.machService)
            do {
                let state = try await activeClient.queryState()
                let output = try MiriCLIState(from: state).encodedJSON()
                return MiriCLIResult(exitCode: exitSuccess, stdout: output + "\n")
            } catch {
                return MiriCLIResult(exitCode: exitRuntimeError, stderr: formatRuntimeError(error) + "\n")
            }
        }
    }

    /// Formats runtime errors in plain Miri wording (never Paneru wording).
    public static func formatRuntimeError(_ error: any Error) -> String {
        if let clientError = error as? EngineClientError {
            switch clientError {
            case .transportFailed:
                return notManagingWindowsMessage
            case .timedOut:
                // Not interface text
                return "Miri did not respond in time. Open Miri to check its status."
            case .decodingFailed:
                // Not interface text
                return "Miri returned an unreadable state response."
            }
        }
        return notManagingWindowsMessage
    }

    public static func helpText(for topic: MiriCLIHelpTopic) -> String {
        switch topic {
        case .general:
            // Not interface text
            return """
                Control and query a running Miri session.

                Usage:
                  miri window <command> [args...]
                  miri query state
                  miri --help | -h
                  miri --version | -V

                Commands:
                  window    Send an allowlisted window-management command over Mach IPC.
                  query     Print structured JSON state from Miri (`miri query state`).

                Exit codes:
                  0   Success. For `miri window`, exit 0 means the command was sent over Mach IPC
                      (fire-and-forget), not that window animation or focus has completed.
                  1   Runtime error (for example, Miri is not managing windows).
                  2   Usage or invalid-argument error.

                Run `miri window --help` or `miri query --help` for subcommand details.
                """ + "\n"
        case .window:
            // Not interface text
            return """
                Send an allowlisted window-management command to Miri over Mach IPC.

                Usage:
                  miri window <command> [args...]

                Commands:
                  focus <west|east|north|south|first|last|1..N|previous|back|forward|managed|unmanaged>
                  focus id <window-id>
                  swap <west|east|north|south|first|last>
                  center
                  resize [grow|shrink]
                  grow | shrink
                  step [grow|shrink]
                  vertical [resize|step] [grow|shrink]
                  maximize | fullwidth
                  manage
                  float id <window-id>
                  equalize
                  balance
                  stack [west|east]
                  unstack [west|east]
                  consume
                  expel
                  nextdisplay
                  nextdisplaysend
                  displaymove <display-id>
                  displaysend <display-id>
                  focusdisplay <north|south|west|east>
                  movedisplay <north|south|west|east>
                  focusedge <west|east>
                  moveedge <west|east>
                  raise floating
                  togglefloatlayer
                  snap
                  copyrule

                Note:
                  Exit 0 means the command was sent over Mach IPC (fire-and-forget), not that
                  window animation or focus has completed.
                """ + "\n"
        case .query:
            // Not interface text
            return """
                Query structured JSON state from a running Miri session.

                Usage:
                  miri query state

                Output:
                  Prints a single versioned JSON object (`version: 1`) with `timestamp`,
                  `active`, and `strips`.
                """ + "\n"
        }
    }

    private static func usageSummary(for topic: MiriCLIHelpTopic) -> String {
        switch topic {
        case .general:
            // Not interface text
            return "Usage: miri window <command> [args...] | miri query state | miri --help | miri --version\n"
        case .window:
            // Not interface text
            return "Run `miri window --help` for the supported window commands.\n"
        case .query:
            // Not interface text
            return "Usage: miri query state\n"
        }
    }

    private static func parseQuery(_ words: [String]) throws(MiriCLIUsageError) -> MiriCLICommand {
        guard let subcommand = words.first else {
            // Not interface text
            throw MiriCLIUsageError(message: "Missing query subcommand. Supported: state.", topic: .query)
        }
        let rest = Array(words.dropFirst())
        switch subcommand {
        case "-h", "--help":
            guard rest.isEmpty else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Unexpected argument '\(rest[0])' after '\(subcommand)'.", topic: .query)
            }
            return .help(.query)
        case "state":
            if rest == ["-h"] || rest == ["--help"] {
                return .help(.query)
            }
            guard rest.isEmpty else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Unexpected argument '\(rest[0])' for 'miri query state'.", topic: .query)
            }
            return .queryState
        default:
            // Not interface text
            throw MiriCLIUsageError(
                message: "Unknown query subcommand '\(subcommand)'. Supported: state.", topic: .query)
        }
    }

    private static func parseWindowOperation(_ words: [String]) throws(MiriCLIUsageError) -> EngineWindowOperation {
        guard let verb = words.first else {
            // Not interface text
            throw MiriCLIUsageError(message: "Missing window command.", topic: .window)
        }
        if verb == "tabbeddisplay" {
            // Not interface text
            throw MiriCLIUsageError(
                message: "The 'tabbeddisplay' command is not supported in Miri.", topic: .window)
        }
        if droppedVirtualVerbs.contains(verb) {
            // Not interface text
            throw MiriCLIUsageError(
                message: "Virtual workspace command '\(verb)' is not supported in Miri.", topic: .window)
        }

        let args = Array(words.dropFirst())
        let commandName = "window \(verb)"  // Not interface text
        switch verb {
        case "focus":
            return try parseFocus(args)
        case "swap":
            let dir = try requireSingleArgument(args, command: commandName)
            return .swap(try parseDirection(dir, command: commandName))
        case "center":
            try requireNoArguments(args, command: commandName)
            return .center
        case "resize":
            return .resize(try parseOptionalResizeDirection(args, command: commandName))
        case "grow":
            try requireNoArguments(args, command: commandName)
            return .resize(.grow)
        case "shrink":
            try requireNoArguments(args, command: commandName)
            return .resize(.shrink)
        case "step":
            return .resizeStep(try parseOptionalResizeDirection(args, command: commandName))
        case "vertical":
            return try parseVertical(args)
        case "maximize", "fullwidth":
            try requireNoArguments(args, command: commandName)
            return .maximize
        case "manage":
            try requireNoArguments(args, command: commandName)
            return .manage
        case "float":
            return try parseFloat(args)
        case "equalize":
            try requireNoArguments(args, command: commandName)
            return .equalize
        case "balance":
            try requireNoArguments(args, command: commandName)
            return .balance
        case "stack":
            return .stack(try parseOptionalSide(args, defaultSide: .west, command: commandName))
        case "unstack":
            return .unstack(try parseOptionalSide(args, defaultSide: .east, command: commandName))
        case "consume":
            try requireNoArguments(args, command: commandName)
            return .consume
        case "expel":
            try requireNoArguments(args, command: commandName)
            return .expel
        case "nextdisplay":
            try requireNoArguments(args, command: commandName)
            return .toNextDisplay(.follow)
        case "nextdisplaysend":
            try requireNoArguments(args, command: commandName)
            return .toNextDisplay(.stay)
        case "displaymove":
            let rawID = try requireSingleArgument(args, command: commandName)
            return .toDisplay(try parseDisplayID(rawID, command: commandName), .follow)
        case "displaysend":
            let rawID = try requireSingleArgument(args, command: commandName)
            return .toDisplay(try parseDisplayID(rawID, command: commandName), .stay)
        case "focusdisplay":
            let dir = try requireSingleArgument(args, command: commandName)
            return .focusDisplay(try parseCompassDirection(dir, command: commandName))
        case "movedisplay":
            let dir = try requireSingleArgument(args, command: commandName)
            return .moveToDisplay(try parseCompassDirection(dir, command: commandName))
        case "focusedge":
            let side = try requireSingleArgument(args, command: commandName)
            return .focusEdge(try parseSide(side, command: commandName))
        case "moveedge":
            let side = try requireSingleArgument(args, command: commandName)
            return .moveEdge(try parseSide(side, command: commandName))
        case "raise":
            let target = try requireSingleArgument(args, command: commandName)
            guard target == "floating" else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Expected 'floating' for 'window raise', got '\(target)'.", topic: .window)
            }
            return .raiseFloating
        case "togglefloatlayer":
            try requireNoArguments(args, command: commandName)
            return .toggleFloatingLayer
        case "snap":
            try requireNoArguments(args, command: commandName)
            return .snap
        case "copyrule":
            try requireNoArguments(args, command: commandName)
            return .copyRule
        default:
            // Not interface text
            throw MiriCLIUsageError(message: "Unknown window command '\(verb)'.", topic: .window)
        }
    }

    private static func parseFocus(_ args: [String]) throws(MiriCLIUsageError) -> EngineWindowOperation {
        guard let target = args.first else {
            // Not interface text
            throw MiriCLIUsageError(message: "Missing target for 'window focus'.", topic: .window)
        }
        if target == "id" {
            guard args.count == 2 else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Expected a single window ID for 'window focus id'.", topic: .window)
            }
            // Not interface text
            return .focusId(try parseWindowID(args[1], command: "window focus id"))
        }
        guard args.count == 1 else {
            // Not interface text
            throw MiriCLIUsageError(
                message: "Unexpected argument '\(args[1])' for 'window focus'.", topic: .window)
        }
        switch target {
        case "previous":
            return .focusPrevious
        case "back":
            return .focusBack
        case "forward":
            return .focusForward
        case "managed":
            return .focusManaged
        case "unmanaged":
            return .focusUnmanaged
        case "north":
            return .focus(.north)
        case "south":
            return .focus(.south)
        case "west":
            return .focus(.west)
        case "east":
            return .focus(.east)
        case "first":
            return .focus(.first)
        case "last":
            return .focus(.last)
        default:
            if let position = parseASCIIUInt64(target) {
                guard position > 0 else {
                    // Not interface text
                    throw MiriCLIUsageError(message: "Column numbers start at 1.", topic: .window)
                }
                return .focus(.nth(position - 1))
            }
            // Not interface text
            throw MiriCLIUsageError(
                message: "Invalid target '\(target)' for 'window focus'.", topic: .window)
        }
    }

    private static func parseFloat(_ args: [String]) throws(MiriCLIUsageError) -> EngineWindowOperation {
        guard args.count == 2, args[0] == "id" else {
            // Not interface text
            throw MiriCLIUsageError(message: "Usage: miri window float id <window-id>", topic: .window)
        }
        // Not interface text
        return .floatId(try parseWindowID(args[1], command: "window float id"))
    }

    private static func parseVertical(_ args: [String]) throws(MiriCLIUsageError) -> EngineWindowOperation {
        switch args.count {
        case 0:
            return .resizeVertical(.grow)
        case 1:
            switch args[0] {
            case "resize":
                return .resizeVertical(.grow)
            case "step":
                return .resizeVerticalStep(.grow)
            case "grow":
                return .resizeVertical(.grow)
            case "shrink":
                return .resizeVertical(.shrink)
            default:
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Invalid argument '\(args[0])' for 'window vertical'.", topic: .window)
            }
        case 2:
            switch args[0] {
            case "resize":
                // Not interface text
                return .resizeVertical(try parseResizeDirection(args[1], command: "window vertical resize"))
            case "step":
                // Not interface text
                return .resizeVerticalStep(try parseResizeDirection(args[1], command: "window vertical step"))
            default:
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Unexpected argument '\(args[1])' for 'window vertical \(args[0])'.", topic: .window)
            }
        default:
            // Not interface text
            throw MiriCLIUsageError(
                message: "Unexpected argument '\(args[2])' for 'window vertical'.", topic: .window)
        }
    }

    private static func requireNoArguments(_ args: [String], command: String) throws(MiriCLIUsageError) {
        guard let extra = args.first else { return }
        // Not interface text
        throw MiriCLIUsageError(message: "Unexpected argument '\(extra)' for '\(command)'.", topic: .window)
    }

    private static func requireSingleArgument(_ args: [String], command: String) throws(MiriCLIUsageError) -> String {
        guard let first = args.first else {
            // Not interface text
            throw MiriCLIUsageError(message: "Missing argument for '\(command)'.", topic: .window)
        }
        guard args.count == 1 else {
            // Not interface text
            throw MiriCLIUsageError(message: "Unexpected argument '\(args[1])' for '\(command)'.", topic: .window)
        }
        return first
    }

    private static func parseDirection(_ word: String, command: String)
        throws(MiriCLIUsageError) -> EngineWindowOperation.Direction
    {
        guard let direction = EngineWindowOperation.Direction(rawValue: word) else {
            // Not interface text
            throw MiriCLIUsageError(
                message:
                    "Invalid direction '\(word)' for '\(command)'. Expected north, south, west, east, first, or last.",
                topic: .window)
        }
        return direction
    }

    private static func parseCompassDirection(_ word: String, command: String)
        throws(MiriCLIUsageError) -> EngineWindowOperation.CompassDirection
    {
        guard let direction = EngineWindowOperation.CompassDirection(rawValue: word) else {
            // Not interface text
            throw MiriCLIUsageError(
                message: "Invalid direction '\(word)' for '\(command)'. Expected north, south, west, or east.",
                topic: .window)
        }
        return direction
    }

    private static func parseSide(_ word: String, command: String)
        throws(MiriCLIUsageError) -> EngineWindowOperation.Side
    {
        guard let side = EngineWindowOperation.Side(rawValue: word) else {
            // Not interface text
            throw MiriCLIUsageError(
                message: "Invalid side '\(word)' for '\(command)'. Expected west or east.", topic: .window)
        }
        return side
    }

    private static func parseOptionalSide(
        _ args: [String],
        defaultSide: EngineWindowOperation.Side,
        command: String
    ) throws(MiriCLIUsageError) -> EngineWindowOperation.Side {
        guard !args.isEmpty else { return defaultSide }
        let word = try requireSingleArgument(args, command: command)
        return try parseSide(word, command: command)
    }

    private static func parseResizeDirection(_ word: String, command: String)
        throws(MiriCLIUsageError) -> EngineWindowOperation.ResizeDirection
    {
        guard let direction = EngineWindowOperation.ResizeDirection(rawValue: word) else {
            // Not interface text
            throw MiriCLIUsageError(
                message: "Invalid resize direction '\(word)' for '\(command)'. Expected grow or shrink.",
                topic: .window)
        }
        return direction
    }

    private static func parseOptionalResizeDirection(_ args: [String], command: String)
        throws(MiriCLIUsageError) -> EngineWindowOperation.ResizeDirection
    {
        guard !args.isEmpty else { return .grow }
        let word = try requireSingleArgument(args, command: command)
        return try parseResizeDirection(word, command: command)
    }

    private static func parseWindowID(_ raw: String, command: String) throws(MiriCLIUsageError) -> Int32 {
        guard let value = parseASCIIUInt64(raw), let id = Int32(exactly: value), id > 0 else {
            // Not interface text
            throw MiriCLIUsageError(
                message: "Invalid window ID '\(raw)' for '\(command)'. Expected a positive integer.",
                topic: .window)
        }
        return id
    }

    private static func parseDisplayID(_ raw: String, command: String) throws(MiriCLIUsageError) -> UInt32 {
        guard let value = parseASCIIUInt64(raw), let id = UInt32(exactly: value) else {
            // Not interface text
            throw MiriCLIUsageError(
                message: "Invalid display ID '\(raw)' for '\(command)'. Expected an unsigned integer.",
                topic: .window)
        }
        return id
    }

    private static func parseASCIIUInt64(_ raw: String) -> UInt64? {
        guard !raw.isEmpty, raw.unicodeScalars.allSatisfy({ $0.value >= 0x30 && $0.value <= 0x39 }) else {
            return nil
        }
        return UInt64(raw)
    }
}
