import Foundation
import MachO

/// Resolved bundle identity, version, and local IPC/config paths for the running `miri` CLI binary.
public struct MiriCLIBundleInfo: Equatable, Sendable {
    // Not interface text
    public static let unbundledVersion = "0.0.1-dev"

    public let bundleID: String
    public let appName: String
    public let machService: String
    public let version: String
    public let supportDirectory: URL
    public let socketPath: String

    public var configURL: URL {
        supportDirectory.appending(path: "config.toml")
    }

    public init(
        bundleID: String,
        version: String,
        appName: String? = nil,
        supportDirectory: URL? = nil,
        socketPath: String? = nil
    ) {
        let resolvedAppName = appName ?? AppControlPaths.defaultAppName(for: bundleID)
        let resolvedSupport = supportDirectory ?? AppControlPaths.supportDirectory(appName: resolvedAppName)
        self.bundleID = bundleID
        self.appName = resolvedAppName
        self.machService = AppIdentity.engineServiceName(for: bundleID)
        self.version = version
        self.supportDirectory = resolvedSupport
        self.socketPath =
            socketPath
            ?? AppControlPaths.socketPath(supportDirectory: resolvedSupport, bundleID: bundleID)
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
    /// Falls back to Miri Developer's Mach service and support directory when invoked outside an `.app` bundle.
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
        let rawAppName = (plist["CFBundleName"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let appName = (rawAppName?.isEmpty == false ? rawAppName : nil) ?? AppControlPaths.defaultAppName(for: bundleID)
        return MiriCLIBundleInfo(bundleID: bundleID, version: version, appName: appName)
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

/// Help topics exposed by `miri --help` and `miri <command> --help`.
public enum MiriCLIHelpTopic: Equatable, Sendable {
    case general
    case window
    case query
    case subscribe
    case lifecycle
    case open
    case settings
    case rules
    case shortcuts
}

/// Parsed command for a `miri` CLI invocation.
public enum MiriCLICommand: Equatable, Sendable {
    case help(MiriCLIHelpTopic)
    case version
    case window(EngineWindowOperation)
    case queryState
    case queryActive
    case queryOnScreen
    case subscribe(count: Int?)
    case settingsSchema
    case appControl(AppControlRequest)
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
                windows: workspace.windows.map(Self.makeWindow))
        }
    }

    static func makeActive(_ active: EngineQueryState.Active) -> Active {
        Active(
            displayId: active.displayId,
            nativeWorkspaceId: active.nativeWorkspaceId,
            focusedWindowId: active.focusedWindowId,
            focusedBundleId: active.focusedBundleId,
            focusedAppName: active.focusedAppName,
            focusedWindowTitle: active.focusedWindowTitle)
    }

    static func makeWindow(_ window: EngineQueryState.Window) -> Window {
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
    }

    public func encodedJSON() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        return String(decoding: data, as: UTF8.self)
    }
}

/// Miri-owned versioned JSON printed by `miri query active`.
public struct MiriCLIActiveState: Encodable, Equatable, Sendable {
    public let version: UInt32
    public let timestamp: UInt64
    public let active: MiriCLIState.Active

    public init(from state: EngineQueryState) {
        let full = MiriCLIState(from: state)
        self.version = MiriCLIState.schemaVersion
        self.timestamp = full.timestamp
        self.active = full.active
    }

    public func encodedJSON() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(self)
        return String(decoding: data, as: UTF8.self)
    }
}

/// Miri-owned versioned JSON printed by `miri query on-screen`.
public struct MiriCLIOnScreenState: Encodable, Equatable, Sendable {
    public let version: UInt32
    public let timestamp: UInt64
    public let windows: [MiriCLIState.Window]

    public init(from state: EngineQueryState) {
        self.version = MiriCLIState.schemaVersion
        self.timestamp = state.timestamp
        let visible = state.virtualWorkspaces
            .flatMap(\.windows)
            .filter(\.visible)
            .map(MiriCLIState.makeWindow)
            .sorted { lhs, rhs in
                if lhs.displayId != rhs.displayId {
                    return Self.optionalLessThan(lhs.displayId, rhs.displayId)
                }
                if lhs.frame?.x != rhs.frame?.x {
                    return Self.optionalLessThan(lhs.frame?.x, rhs.frame?.x)
                }
                return lhs.windowId < rhs.windowId
            }
        self.windows = visible
    }

    private static func optionalLessThan<T: Comparable>(_ lhs: T?, _ rhs: T?) -> Bool {
        switch (lhs, rhs) {
        case (nil, .some): true
        case (.some, nil), (nil, nil): false
        case (.some(let a), .some(let b)): a < b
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
            return try parseHelpTopic(rest)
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
        case "subscribe":
            return try parseSubscribe(rest)
        case "status":
            if rest == ["-h"] || rest == ["--help"] { return .help(.lifecycle) }
            try requireNoArguments(rest, command: "status", topic: .lifecycle)
            return .appControl(.status)
        case "start":
            if rest == ["-h"] || rest == ["--help"] { return .help(.lifecycle) }
            try requireNoArguments(rest, command: "start", topic: .lifecycle)
            return .appControl(.start)
        case "stop":
            if rest == ["-h"] || rest == ["--help"] { return .help(.lifecycle) }
            try requireNoArguments(rest, command: "stop", topic: .lifecycle)
            return .appControl(.stop)
        case "restart":
            if rest == ["-h"] || rest == ["--help"] { return .help(.lifecycle) }
            try requireNoArguments(rest, command: "restart", topic: .lifecycle)
            return .appControl(.restart)
        case "quit":
            if rest == ["-h"] || rest == ["--help"] { return .help(.lifecycle) }
            try requireNoArguments(rest, command: "quit", topic: .lifecycle)
            return .appControl(.quit)
        case "open":
            return try parseOpen(rest)
        case "settings":
            return try parseSettings(rest)
        case "rules":
            return try parseRules(rest)
        case "shortcuts":
            return try parseShortcuts(rest)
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
                message:
                    "Unknown command '\(first)'. Supported commands: window, query, subscribe, status, start, stop, restart, quit, open, settings, rules, shortcuts.",
                topic: .general)
        }
    }

    /// Executes one CLI invocation against the given bundle identity (or injected test clients).
    public static func run(
        arguments: [String],
        bundleInfo: MiriCLIBundleInfo,
        client: EngineClient? = nil,
        appClient: (any AppControlClient)? = nil,
        layout: KeyLayout? = nil,
        reduceMotion: (@Sendable () -> Bool)? = nil,
        isAppRunning: (@Sendable (String) -> Bool)? = nil,
        appTransitionRetryLimit: Duration = .milliseconds(1500),
        streamStdout: (@Sendable (String) -> Bool)? = nil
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
        case .queryActive:
            let activeClient = client ?? EngineClient(machService: bundleInfo.machService)
            do {
                let state = try await activeClient.queryState()
                let output = try MiriCLIActiveState(from: state).encodedJSON()
                return MiriCLIResult(exitCode: exitSuccess, stdout: output + "\n")
            } catch {
                return MiriCLIResult(exitCode: exitRuntimeError, stderr: formatRuntimeError(error) + "\n")
            }
        case .queryOnScreen:
            let activeClient = client ?? EngineClient(machService: bundleInfo.machService)
            do {
                let state = try await activeClient.queryState()
                let output = try MiriCLIOnScreenState(from: state).encodedJSON()
                return MiriCLIResult(exitCode: exitSuccess, stdout: output + "\n")
            } catch {
                return MiriCLIResult(exitCode: exitRuntimeError, stderr: formatRuntimeError(error) + "\n")
            }
        case .subscribe(let count):
            let activeClient = client ?? EngineClient(machService: bundleInfo.machService)
            return await runSubscribe(client: activeClient, count: count, streamStdout: streamStdout)
        case .settingsSchema:
            let response = MiriCLIConfig.encodeJSON(MiriCLIConfig.settingsSchemaJSON())
            return MiriCLIResult(exitCode: response.exitCode, stdout: response.stdout, stderr: response.stderr)
        case .appControl(let request):
            let controlClient = appClient ?? UnixAppControlClient(socketPath: bundleInfo.socketPath)
            return await runAppControl(
                request,
                bundleInfo: bundleInfo,
                appClient: controlClient,
                layout: layout,
                reduceMotion: reduceMotion,
                isAppRunning: isAppRunning,
                appTransitionRetryLimit: appTransitionRetryLimit)
        }
    }

    private static func runSubscribe(
        client: EngineClient,
        count: Int?,
        streamStdout: (@Sendable (String) -> Bool)?
    ) async -> MiriCLIResult {
        var collected = ""
        var emitted = 0
        do {
            for try await rawEvent in client.subscribeEventJSON() {
                if Task.isCancelled {
                    return MiriCLIResult(exitCode: exitSuccess, stdout: collected)
                }
                guard let normalized = normalizeSubscribeEventJSON(rawEvent) else {
                    continue
                }
                let line = normalized + "\n"
                if let streamStdout {
                    guard streamStdout(line) else {
                        return MiriCLIResult(exitCode: exitSuccess)
                    }
                } else {
                    collected += line
                }
                emitted += 1
                if let count, emitted >= count {
                    return MiriCLIResult(exitCode: exitSuccess, stdout: collected)
                }
            }
            if Task.isCancelled {
                return MiriCLIResult(exitCode: exitSuccess, stdout: collected)
            }
            // Stream ended without reaching --count or cancellation: the engine disconnected.
            return MiriCLIResult(
                exitCode: exitRuntimeError,
                stdout: collected,
                stderr: notManagingWindowsMessage + "\n")
        } catch is CancellationError {
            return MiriCLIResult(exitCode: exitSuccess, stdout: collected)
        } catch {
            return MiriCLIResult(
                exitCode: exitRuntimeError,
                stdout: collected,
                stderr: formatRuntimeError(error) + "\n")
        }
    }

    private static func controlTimeout(for request: AppControlRequest) -> Duration {
        switch request {
        case .start, .stop, .restart:
            .seconds(10)
        default:
            .seconds(5)
        }
    }

    private static func runAppControl(
        _ request: AppControlRequest,
        bundleInfo: MiriCLIBundleInfo,
        appClient: any AppControlClient,
        layout: KeyLayout?,
        reduceMotion: (@Sendable () -> Bool)?,
        isAppRunning: (@Sendable (String) -> Bool)?,
        appTransitionRetryLimit: Duration
    ) async -> MiriCLIResult {
        let timeout = controlTimeout(for: request)
        let retryDeadline = ContinuousClock.now + appTransitionRetryLimit
        while true {
            do {
                let response = try await appClient.send(request, timeout: timeout)
                if case .quit = request, response.exitCode == exitSuccess, let isAppRunning {
                    await waitForAppExit(
                        bundleID: bundleInfo.bundleID,
                        isAppRunning: isAppRunning,
                        limit: appTransitionRetryLimit)
                }
                return MiriCLIResult(exitCode: response.exitCode, stdout: response.stdout, stderr: response.stderr)
            } catch AppControlClientError.appNotRunning {
                if isAppRunning?(bundleInfo.bundleID) == true, ContinuousClock.now < retryDeadline {
                    try? await Task.sleep(for: .milliseconds(100))
                    if Task.isCancelled {
                        return MiriCLIResult(exitCode: exitRuntimeError)
                    }
                    continue
                }
                return await handleAppNotRunning(
                    for: request,
                    bundleInfo: bundleInfo,
                    layout: layout,
                    reduceMotion: reduceMotion,
                    isAppRunning: isAppRunning)
            } catch is CancellationError {
                return MiriCLIResult(exitCode: exitRuntimeError)
            } catch AppControlClientError.timedOut {
                // Not interface text
                return MiriCLIResult(
                    exitCode: exitRuntimeError,
                    stderr: "Error: Miri did not respond in time. Open \(bundleInfo.appName) to check its status.\n")
            } catch {
                // Not interface text
                return MiriCLIResult(
                    exitCode: exitRuntimeError,
                    stderr: "Error: Could not communicate with \(bundleInfo.appName).\n")
            }
        }
    }

    private static func waitForAppExit(
        bundleID: String,
        isAppRunning: @Sendable (String) -> Bool,
        limit: Duration
    ) async {
        let deadline = ContinuousClock.now + limit
        while isAppRunning(bundleID), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
            if Task.isCancelled { return }
        }
    }

    private static func handleAppNotRunning(
        for request: AppControlRequest,
        bundleInfo: MiriCLIBundleInfo,
        layout: KeyLayout?,
        reduceMotion: (@Sendable () -> Bool)?,
        isAppRunning: (@Sendable (String) -> Bool)?
    ) async -> MiriCLIResult {
        if isAppRunning?(bundleInfo.bundleID) == true {
            let msg =
                // Not interface text
                "Error: \(bundleInfo.appName) is running, but its control socket is not accepting connections (it may be starting, quitting, or an older build). Try again or restart \(bundleInfo.appName).\n"
            return MiriCLIResult(exitCode: exitRuntimeError, stderr: msg)
        }
        switch request {
        case .status:
            let response = MiriCLIConfig.encodeJSON(
                .object([
                    "version": .int(MiriCLIConfig.schemaVersion),
                    "app_running": .bool(false),
                    "bundle_id": .string(bundleInfo.bundleID),
                    "app_version": .string(bundleInfo.version),
                    "engine_state": .string("stopped"),
                    "engine_pid": .null,
                    "engine_failure": .null,
                    "stopped_by_user": .bool(false),
                    "license_state": .string("unknown"),
                    "start_blockers": .array([]),
                    "setup_checks": .array([]),
                    "configuration_issue": .null,
                    "config_path": .string(bundleInfo.configURL.path),
                ]))
            return MiriCLIResult(exitCode: response.exitCode, stdout: response.stdout, stderr: response.stderr)
        case .stop, .quit:
            let response = MiriCLIConfig.encodeJSON(
                .object([
                    "version": .int(MiriCLIConfig.schemaVersion),
                    "status": .string("not_running"),
                ]))
            return MiriCLIResult(exitCode: response.exitCode, stdout: response.stdout, stderr: response.stderr)
        case .start, .restart, .open:
            // Not interface text
            return MiriCLIResult(
                exitCode: exitRuntimeError,
                stderr: "Error: \(bundleInfo.appName) is not running. Open \(bundleInfo.appName).app first.\n")
        case .settingsList, .settingsGet, .settingsSet, .settingsReset,
            .rulesList, .rulesAdd, .rulesUpdate, .rulesRemove, .rulesMove,
            .shortcutsList, .shortcutsAdd, .shortcutsRemove, .shortcutsMove,
            .shortcutsExclude, .shortcutsUnexclude, .shortcutsReset:
            // ConfigurationStore validates `[bindings]` (including punctuation defaults like `;` and `/`),
            // so offline config.toml reads and writes must use the current keyboard layout rather than `.positional`.
            let resolvedLayout: KeyLayout
            if let layout {
                resolvedLayout = layout
            } else {
                resolvedLayout = await MainActor.run { KeyLayout.current }
            }
            let response = MiriCLIConfig.executeOffline(
                request,
                configURL: bundleInfo.configURL,
                bundleID: bundleInfo.bundleID,
                layout: resolvedLayout,
                reduceMotion: reduceMotion?() ?? false)
            return MiriCLIResult(exitCode: response.exitCode, stdout: response.stdout, stderr: response.stderr)
        }
    }

    private struct RawSubscribeEvent: Decodable {
        let event: String
        let active: EngineQueryState.Active?
        let windows: [EngineQueryState.Window]?
        let windowId: Int32?
        let bundleId: String?
        let title: String?
        let displayId: UInt32?
    }

    private struct WindowFocusedEvent: Encodable {
        let version: UInt32
        let event: String
        let windowId: Int32?
        let bundleId: String?
        let title: String?

        private enum CodingKeys: String, CodingKey {
            case version
            case event
            case windowId = "window_id"
            case bundleId = "bundle_id"
            case title
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(version, forKey: .version)
            try container.encode(event, forKey: .event)
            try container.encode(windowId, forKey: .windowId)
            try container.encode(bundleId, forKey: .bundleId)
            try container.encode(title, forKey: .title)
        }
    }

    private struct OnScreenChangedEvent: Encodable {
        let version: UInt32
        let event: String
        let active: MiriCLIState.Active
        let windows: [MiriCLIState.Window]
    }

    private struct ActiveOnlyEvent: Encodable {
        let version: UInt32
        let event: String
        let active: MiriCLIState.Active
    }

    private struct WindowTitleChangedEvent: Encodable {
        let version: UInt32
        let event: String
        let windowId: Int32
        let title: String

        private enum CodingKeys: String, CodingKey {
            case version
            case event
            case windowId = "window_id"
            case title
        }
    }

    private struct DisplayChangedEvent: Encodable {
        let version: UInt32
        let event: String
        let displayId: UInt32?

        private enum CodingKeys: String, CodingKey {
            case version
            case event
            case displayId = "display_id"
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(version, forKey: .version)
            try container.encode(event, forKey: .event)
            try container.encode(displayId, forKey: .displayId)
        }
    }

    /// Normalizes a flattened engine `StateEvent` JSON object into Miri's allowlisted `version: 1` schema.
    /// Drops internal `cheat_sheet_hold`, unknown events, and unallowlisted engine-internal fields.
    public static func normalizeSubscribeEventJSON(_ rawJSON: Data) -> String? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let raw = try? decoder.decode(RawSubscribeEvent.self, from: rawJSON) else {
            return nil
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let encoded: Data?
        switch raw.event {
        case "window_focused":
            encoded = try? encoder.encode(
                WindowFocusedEvent(
                    version: MiriCLIState.schemaVersion,
                    event: "window_focused",
                    windowId: raw.windowId,
                    bundleId: raw.bundleId,
                    title: raw.title))
        case "on_screen_changed":
            guard let active = raw.active, let windows = raw.windows else { return nil }
            encoded = try? encoder.encode(
                OnScreenChangedEvent(
                    version: MiriCLIState.schemaVersion,
                    event: "on_screen_changed",
                    active: MiriCLIState.makeActive(active),
                    windows: windows.map(MiriCLIState.makeWindow)))
        case "windows_changed":
            guard let active = raw.active else { return nil }
            encoded = try? encoder.encode(
                ActiveOnlyEvent(
                    version: MiriCLIState.schemaVersion,
                    event: "windows_changed",
                    active: MiriCLIState.makeActive(active)))
        case "virtual_workspace_changed":
            guard let active = raw.active else { return nil }
            encoded = try? encoder.encode(
                ActiveOnlyEvent(
                    version: MiriCLIState.schemaVersion,
                    event: "strip_changed",
                    active: MiriCLIState.makeActive(active)))
        case "window_title_changed":
            guard let windowId = raw.windowId, let title = raw.title else { return nil }
            encoded = try? encoder.encode(
                WindowTitleChangedEvent(
                    version: MiriCLIState.schemaVersion,
                    event: "window_title_changed",
                    windowId: windowId,
                    title: title))
        case "display_changed":
            encoded = try? encoder.encode(
                DisplayChangedEvent(
                    version: MiriCLIState.schemaVersion,
                    event: "display_changed",
                    displayId: raw.displayId))
        default:
            return nil
        }
        guard let encoded else { return nil }
        return String(decoding: encoded, as: UTF8.self)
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

    // MARK: - Help text

    public static func helpText(for topic: MiriCLIHelpTopic) -> String {
        switch topic {
        case .general:
            // Not interface text
            return """
                Control, query, and configure a Miri session.

                Usage:
                  miri <command> [args...]
                  miri --help | -h
                  miri --version | -V

                Commands:
                  window      Send a window-management command over Mach IPC.
                  query       Print JSON state (`state`, `active`, `on-screen`).
                  subscribe   Stream live NDJSON state events (`[--count <N>]`).
                  status      Print JSON app, engine, license, and setup status.
                  start       Start window management.
                  stop        Stop window management.
                  restart     Restart the window-management engine.
                  quit        Quit Miri cleanly and recover hidden windows.
                  open        Open Miri UI (`find-window`, `cheat-sheet`, `settings`, `diagnostics`).
                  settings    List, inspect schema, read, change, or reset settings.
                  rules       List, add, update, remove, or reorder Window Rules.
                  shortcuts   List, add, remove, move, exclude, or reset keyboard shortcuts.

                Exit codes:
                  0   Success (including idempotent no-ops; `miri window` is fire-and-forget).
                  1   Runtime error (for example, Miri not managing windows or setup blocked).
                  2   Usage or validation error.

                Run `miri <command> --help` for subcommand details and examples.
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
                  miri query state       Full snapshot (`version`, `timestamp`, `active`, `strips`).
                  miri query active      Active display, Space, and focused window only.
                  miri query on-screen   Currently visible windows sorted by display and x.
                """ + "\n"
        case .subscribe:
            // Not interface text
            return """
                Stream live Miri state events as newline-delimited JSON (`version: 1`).

                Usage:
                  miri subscribe [--count <N>]

                Options:
                  --count <N>   Stop cleanly after emitting N events (positive integer).

                Events:
                  window_focused, on_screen_changed, windows_changed, strip_changed,
                  window_title_changed, display_changed.
                """ + "\n"
        case .lifecycle:
            // Not interface text
            return """
                Inspect and control Miri's lifecycle.

                Usage:
                  miri status    Print JSON app/engine/license/setup status.
                  miri start     Start window management (idempotent).
                  miri stop      Stop window management (idempotent).
                  miri restart   Restart the engine.
                  miri quit      Quit Miri cleanly and recover windows.
                """ + "\n"
        case .open:
            // Not interface text
            return """
                Open a Miri UI surface.

                Usage:
                  miri open find-window
                  miri open cheat-sheet
                  miri open diagnostics
                  miri open settings [setup|general|layout|rules|shortcuts|gestures|diagnostics|license]
                """ + "\n"
        case .settings:
            // Not interface text
            return """
                Read, discover, and update Miri settings (live when Miri runs, offline in config.toml otherwise).

                Usage:
                  miri settings list
                  miri settings schema
                  miri settings get <key>
                  miri settings set <key> <value>
                  miri settings reset [<key>]

                Examples:
                  miri settings schema
                  miri settings set inner_gap 12
                  miri settings set stack_layout full_height
                  miri settings set width_presets 0.33,0.5,0.66
                """ + "\n"
        case .rules:
            // Not interface text
            return """
                Manage Miri Window Rules (live when Miri runs, offline in config.toml otherwise).

                Usage:
                  miri rules list
                  miri rules add --bundle-id <id> [options...]
                  miri rules update <rule-id> [options...]
                  miri rules remove <rule-id>
                  miri rules move <rule-id> (--up | --down | --offset <int>)

                Options for add / update:
                  --bundle-id <id>               App bundle identifier (required for add).
                  --match-all                    Match every window of the app (default on add).
                  --identifier <value>           Match exact AXIdentifier.
                  --subrole <value>              Match exact AXSubrole.
                  --exact-title <value>          Match exact window title.
                  --title-contains <value>       Match window title substring.
                  --placement <float|keep-tiled|none>
                  --open-in-background <true|false>
                  --display <built-in|external|main|name-or-uuid>
                  --clear-display                (update only) Remove display target.
                  --width <ratio|complement-focused>
                  --clear-width                  (update only) Remove initial width.

                Examples:
                  miri rules add --bundle-id com.apple.calculator --placement float
                  miri rules update miri-rule-1 --display external --width 0.5
                  miri rules move miri-rule-2 --up
                """ + "\n"
        case .shortcuts:
            // Not interface text
            return """
                Manage Miri keyboard shortcuts and per-app exclusions.

                Usage:
                  miri shortcuts list
                  miri shortcuts add <action> <chord> [--allow-system-conflict]
                  miri shortcuts remove <action> <chord>
                  miri shortcuts move <action> <chord> [--allow-system-conflict]
                  miri shortcuts exclude <chord> <bundle-id>
                  miri shortcuts unexclude <chord> <bundle-id>
                  miri shortcuts reset

                Examples:
                  miri shortcuts list
                  miri shortcuts add find_window ctrl+alt-space
                  miri shortcuts move window_maximize ctrl+alt-m
                  miri shortcuts exclude ctrl+alt-h com.microsoft.VSCode
                """ + "\n"
        }
    }

    private static func usageSummary(for topic: MiriCLIHelpTopic) -> String {
        switch topic {
        case .general:
            return
                // Not interface text
                "Run `miri --help` for commands (window, query, subscribe, status, start, stop, restart, quit, open, settings, rules, shortcuts).\n"
        case .window:
            // Not interface text
            return "Run `miri window --help` for the supported window commands.\n"
        case .query:
            // Not interface text
            return "Usage: miri query <state|active|on-screen>\n"
        case .subscribe:
            // Not interface text
            return "Usage: miri subscribe [--count <N>]\n"
        case .lifecycle:
            // Not interface text
            return "Usage: miri <status|start|stop|restart|quit>\n"
        case .open:
            // Not interface text
            return "Usage: miri open <find-window|cheat-sheet|diagnostics|settings [page]>\n"
        case .settings:
            // Not interface text
            return "Run `miri settings --help` or `miri settings schema` for valid keys and values.\n"
        case .rules:
            // Not interface text
            return "Run `miri rules --help` for window-rule subcommands and flags.\n"
        case .shortcuts:
            // Not interface text
            return "Run `miri shortcuts --help` for shortcut subcommands and examples.\n"
        }
    }

    // MARK: - Subcommand parsers

    private static func parseHelpTopic(_ rest: [String]) throws(MiriCLIUsageError) -> MiriCLICommand {
        switch rest {
        case []: return .help(.general)
        case ["window"]: return .help(.window)
        case ["query"]: return .help(.query)
        case ["subscribe"]: return .help(.subscribe)
        case ["status"], ["start"], ["stop"], ["restart"], ["quit"]: return .help(.lifecycle)
        case ["open"]: return .help(.open)
        case ["settings"]: return .help(.settings)
        case ["rules"]: return .help(.rules)
        case ["shortcuts"]: return .help(.shortcuts)
        default:
            // Not interface text
            throw MiriCLIUsageError(
                message: "Unknown help topic '\(rest.joined(separator: " "))'.", topic: .general)
        }
    }

    private static func parseQuery(_ words: [String]) throws(MiriCLIUsageError) -> MiriCLICommand {
        guard let subcommand = words.first else {
            // Not interface text
            throw MiriCLIUsageError(
                message: "Missing query subcommand. Supported: state, active, on-screen.", topic: .query)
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
            if rest == ["-h"] || rest == ["--help"] { return .help(.query) }
            // Not interface text
            try requireNoArguments(rest, command: "miri query state", topic: .query)
            return .queryState
        case "active":
            if rest == ["-h"] || rest == ["--help"] { return .help(.query) }
            // Not interface text
            try requireNoArguments(rest, command: "miri query active", topic: .query)
            return .queryActive
        case "on-screen":
            if rest == ["-h"] || rest == ["--help"] { return .help(.query) }
            // Not interface text
            try requireNoArguments(rest, command: "miri query on-screen", topic: .query)
            return .queryOnScreen
        default:
            // Not interface text
            throw MiriCLIUsageError(
                message: "Unknown query subcommand '\(subcommand)'. Supported: state, active, on-screen.",
                topic: .query)
        }
    }

    private static func parseSubscribe(_ words: [String]) throws(MiriCLIUsageError) -> MiriCLICommand {
        if words == ["-h"] || words == ["--help"] {
            return .help(.subscribe)
        }
        if words.isEmpty {
            return .subscribe(count: nil)
        }
        var count: Int?
        var index = 0
        while index < words.count {
            let token = words[index]
            switch token {
            case "-h", "--help":
                return .help(.subscribe)
            case "--count":
                guard index + 1 < words.count else {
                    // Not interface text
                    throw MiriCLIUsageError(message: "Missing value for '--count'.", topic: .subscribe)
                }
                let raw = words[index + 1]
                guard let parsed = parseASCIIUInt64(raw), let value = Int(exactly: parsed), value > 0 else {
                    // Not interface text
                    throw MiriCLIUsageError(
                        message: "Invalid value '\(raw)' for '--count'. Expected a positive integer.",
                        topic: .subscribe)
                }
                count = value
                index += 2
            default:
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Unknown argument '\(token)' for 'miri subscribe'. Valid options: --count <N>.",
                    topic: .subscribe)
            }
        }
        return .subscribe(count: count)
    }

    private static func parseOpen(_ words: [String]) throws(MiriCLIUsageError) -> MiriCLICommand {
        guard let target = words.first else {
            // Not interface text
            throw MiriCLIUsageError(
                message: "Missing open target. Supported: find-window, cheat-sheet, diagnostics, settings.",
                topic: .open)
        }
        let rest = Array(words.dropFirst())
        switch target {
        case "-h", "--help":
            guard rest.isEmpty else {
                // Not interface text
                throw MiriCLIUsageError(message: "Unexpected argument '\(rest[0])' after '\(target)'.", topic: .open)
            }
            return .help(.open)
        case "find-window", "find_window":
            // Not interface text
            try requireNoArguments(rest, command: "miri open find-window", topic: .open)
            return .appControl(.open(.findWindow))
        case "cheat-sheet", "cheat_sheet":
            // Not interface text
            try requireNoArguments(rest, command: "miri open cheat-sheet", topic: .open)
            return .appControl(.open(.cheatSheet))
        case "diagnostics":
            // Not interface text
            try requireNoArguments(rest, command: "miri open diagnostics", topic: .open)
            return .appControl(.open(.diagnostics))
        case "settings":
            if rest == ["-h"] || rest == ["--help"] { return .help(.open) }
            guard rest.count <= 1 else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Unexpected argument '\(rest[1])' for 'miri open settings'.", topic: .open)
            }
            guard let rawPage = rest.first else {
                return .appControl(.open(.settings(page: nil)))
            }
            guard let page = parseSettingsPage(rawPage) else {
                let valid = AppControlSettingsPage.allCases.map(\.rawValue).joined(separator: ", ")
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Unknown settings page '\(rawPage)'. Supported: \(valid).", topic: .open)
            }
            return .appControl(.open(.settings(page: page)))
        default:
            // Not interface text
            throw MiriCLIUsageError(
                message: "Unknown open target '\(target)'. Supported: find-window, cheat-sheet, diagnostics, settings.",
                topic: .open)
        }
    }

    private static func parseSettingsPage(_ raw: String) -> AppControlSettingsPage? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "window-rules", "window_rules", "windowrules":
            return .rules
        default:
            return AppControlSettingsPage(rawValue: normalized)
        }
    }

    private static func parseSettings(_ words: [String]) throws(MiriCLIUsageError) -> MiriCLICommand {
        guard let subcommand = words.first else {
            // Not interface text
            throw MiriCLIUsageError(
                message: "Missing settings subcommand. Supported: list, schema, get, set, reset.", topic: .settings)
        }
        let rest = Array(words.dropFirst())
        switch subcommand {
        case "-h", "--help":
            guard rest.isEmpty else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Unexpected argument '\(rest[0])' after '\(subcommand)'.", topic: .settings)
            }
            return .help(.settings)
        case "list":
            if rest == ["-h"] || rest == ["--help"] { return .help(.settings) }
            // Not interface text
            try requireNoArguments(rest, command: "miri settings list", topic: .settings)
            return .appControl(.settingsList)
        case "schema":
            if rest == ["-h"] || rest == ["--help"] { return .help(.settings) }
            // Not interface text
            try requireNoArguments(rest, command: "miri settings schema", topic: .settings)
            return .settingsSchema
        case "get":
            if rest == ["-h"] || rest == ["--help"] { return .help(.settings) }
            // Not interface text
            let rawKey = try requireSingleArgument(rest, command: "miri settings get", topic: .settings)
            guard let key = MiriCLISettingKey.parse(rawKey) else {
                let valid = MiriCLISettingKey.allCases.map(\.rawValue).joined(separator: ", ")
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Unknown setting '\(rawKey)'. Valid keys: \(valid).", topic: .settings)
            }
            return .appControl(.settingsGet(key: key.rawValue))
        case "set":
            if rest == ["-h"] || rest == ["--help"] { return .help(.settings) }
            guard rest.count == 2 else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Usage: miri settings set <key> <value>", topic: .settings)
            }
            let rawKey = rest[0]
            let rawValue = rest[1]
            guard let key = MiriCLISettingKey.parse(rawKey) else {
                let valid = MiriCLISettingKey.allCases.map(\.rawValue).joined(separator: ", ")
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Unknown setting '\(rawKey)'. Valid keys: \(valid).", topic: .settings)
            }
            var scratch = MiriSettings()
            try key.apply(rawValue, to: &scratch)
            return .appControl(.settingsSet(key: key.rawValue, value: rawValue))
        case "reset":
            if rest == ["-h"] || rest == ["--help"] { return .help(.settings) }
            guard rest.count <= 1 else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Unexpected argument '\(rest[1])' for 'miri settings reset'.", topic: .settings)
            }
            guard let rawKey = rest.first else {
                return .appControl(.settingsReset(key: nil))
            }
            guard let key = MiriCLISettingKey.parse(rawKey) else {
                let valid = MiriCLISettingKey.allCases.map(\.rawValue).joined(separator: ", ")
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Unknown setting '\(rawKey)'. Valid keys: \(valid).", topic: .settings)
            }
            return .appControl(.settingsReset(key: key.rawValue))
        default:
            // Not interface text
            throw MiriCLIUsageError(
                message: "Unknown settings subcommand '\(subcommand)'. Supported: list, schema, get, set, reset.",
                topic: .settings)
        }
    }

    private static func parseRules(_ words: [String]) throws(MiriCLIUsageError) -> MiriCLICommand {
        guard let subcommand = words.first else {
            // Not interface text
            throw MiriCLIUsageError(
                message: "Missing rules subcommand. Supported: list, add, update, remove, move.", topic: .rules)
        }
        let rest = Array(words.dropFirst())
        switch subcommand {
        case "-h", "--help":
            guard rest.isEmpty else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Unexpected argument '\(rest[0])' after '\(subcommand)'.", topic: .rules)
            }
            return .help(.rules)
        case "list":
            if rest == ["-h"] || rest == ["--help"] { return .help(.rules) }
            // Not interface text
            try requireNoArguments(rest, command: "miri rules list", topic: .rules)
            return .appControl(.rulesList)
        case "add":
            if rest == ["-h"] || rest == ["--help"] { return .help(.rules) }
            let mutation = try parseRuleMutation(rest, isUpdate: false)
            _ = try MiriCLIConfig.buildNewRule(from: mutation)
            return .appControl(.rulesAdd(mutation))
        case "update":
            if rest == ["-h"] || rest == ["--help"] { return .help(.rules) }
            guard let id = rest.first, !id.hasPrefix("-") else {
                // Not interface text
                throw MiriCLIUsageError(message: "Usage: miri rules update <rule-id> [options...]", topic: .rules)
            }
            let flagWords = Array(rest.dropFirst())
            guard !flagWords.isEmpty else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Specify at least one field to update for rule '\(id)'.", topic: .rules)
            }
            let mutation = try parseRuleMutation(flagWords, isUpdate: true)
            return .appControl(.rulesUpdate(id: id, mutation: mutation))
        case "remove":
            if rest == ["-h"] || rest == ["--help"] { return .help(.rules) }
            // Not interface text
            let id = try requireSingleArgument(rest, command: "miri rules remove", topic: .rules)
            return .appControl(.rulesRemove(id: id))
        case "move":
            if rest == ["-h"] || rest == ["--help"] { return .help(.rules) }
            guard let id = rest.first, !id.hasPrefix("-") else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Usage: miri rules move <rule-id> (--up | --down | --offset <int>)", topic: .rules)
            }
            let moveArgs = Array(rest.dropFirst())
            let offset: Int
            switch moveArgs {
            case ["--up"]:
                offset = -1
            case ["--down"]:
                offset = 1
            case let pair where pair.count == 2 && pair[0] == "--offset":
                guard let parsed = Int(pair[1]), parsed != 0 else {
                    // Not interface text
                    throw MiriCLIUsageError(
                        message: "Invalid value '\(pair[1])' for '--offset'. Expected a non-zero integer.",
                        topic: .rules)
                }
                offset = parsed
            default:
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Usage: miri rules move <rule-id> (--up | --down | --offset <int>)", topic: .rules)
            }
            return .appControl(.rulesMove(id: id, offset: offset))
        default:
            // Not interface text
            throw MiriCLIUsageError(
                message: "Unknown rules subcommand '\(subcommand)'. Supported: list, add, update, remove, move.",
                topic: .rules)
        }
    }

    private static func parseRuleMutation(
        _ words: [String],
        isUpdate: Bool
    ) throws(MiriCLIUsageError) -> AppControlRuleMutation {
        var mutation = AppControlRuleMutation()
        var matcherSet = false
        var index = 0

        func nextValue(for flag: String) throws(MiriCLIUsageError) -> String {
            guard index + 1 < words.count else {
                // Not interface text
                throw MiriCLIUsageError(message: "Missing value for '\(flag)'.", topic: .rules)
            }
            let value = words[index + 1]
            index += 2
            return value
        }

        func setMatcher(_ matcher: AppControlRuleMatcher, flag: String) throws(MiriCLIUsageError) {
            guard !matcherSet else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Cannot combine multiple matcher flags (conflicting '\(flag)').", topic: .rules)
            }
            matcherSet = true
            mutation.matcher = matcher
        }

        while index < words.count {
            let token = words[index]
            switch token {
            case "--bundle-id":
                mutation.bundleID = try nextValue(for: token)
            case "--match-all":
                try setMatcher(.all, flag: token)
                index += 1
            case "--identifier":
                let value = try nextValue(for: token)
                guard !value.isEmpty else {
                    // Not interface text
                    throw MiriCLIUsageError(message: "--identifier cannot be empty.", topic: .rules)
                }
                try setMatcher(.identifier(value), flag: token)
            case "--subrole":
                let value = try nextValue(for: token)
                guard !value.isEmpty else {
                    // Not interface text
                    throw MiriCLIUsageError(message: "--subrole cannot be empty.", topic: .rules)
                }
                try setMatcher(.subrole(value), flag: token)
            case "--exact-title":
                let value = try nextValue(for: token)
                guard !value.isEmpty else {
                    // Not interface text
                    throw MiriCLIUsageError(message: "--exact-title cannot be empty.", topic: .rules)
                }
                try setMatcher(.exactTitle(value), flag: token)
            case "--title-contains":
                let value = try nextValue(for: token)
                guard !value.isEmpty else {
                    // Not interface text
                    throw MiriCLIUsageError(message: "--title-contains cannot be empty.", topic: .rules)
                }
                try setMatcher(.titleContains(value), flag: token)
            case "--placement":
                let raw = try nextValue(for: token).lowercased().replacingOccurrences(of: "-", with: "_")
                guard let parsed = AppControlRulePlacement(rawValue: raw) else {
                    // Not interface text
                    throw MiriCLIUsageError(
                        message: "Invalid placement '\(raw)'. Expected float, keep-tiled, or none.", topic: .rules)
                }
                mutation.placement = parsed
            case "--open-in-background":
                let raw = try nextValue(for: token)
                do {
                    mutation.openInBackground = try MiriCLISettingKey.parseBool(raw, key: "--open-in-background")
                } catch {
                    throw MiriCLIUsageError(message: error.message, topic: .rules)
                }
            case "--display":
                guard !mutation.clearDisplay else {
                    // Not interface text
                    throw MiriCLIUsageError(message: "Cannot use both --display and --clear-display.", topic: .rules)
                }
                let value = try nextValue(for: token)
                guard WindowRule.DisplayTarget(tomlValue: value) != nil else {
                    // Not interface text
                    throw MiriCLIUsageError(message: "--display cannot be empty.", topic: .rules)
                }
                mutation.display = value
            case "--clear-display":
                guard isUpdate else {
                    // Not interface text
                    throw MiriCLIUsageError(
                        message: "--clear-display is only valid with 'miri rules update'.", topic: .rules)
                }
                guard mutation.display == nil else {
                    // Not interface text
                    throw MiriCLIUsageError(message: "Cannot use both --display and --clear-display.", topic: .rules)
                }
                mutation.clearDisplay = true
                index += 1
            case "--width":
                guard !mutation.clearWidth else {
                    // Not interface text
                    throw MiriCLIUsageError(message: "Cannot use both --width and --clear-width.", topic: .rules)
                }
                let value = try nextValue(for: token)
                _ = try MiriCLIConfig.parseRuleInitialWidth(value)
                mutation.width = value
            case "--clear-width":
                guard isUpdate else {
                    // Not interface text
                    throw MiriCLIUsageError(
                        message: "--clear-width is only valid with 'miri rules update'.", topic: .rules)
                }
                guard mutation.width == nil else {
                    // Not interface text
                    throw MiriCLIUsageError(message: "Cannot use both --width and --clear-width.", topic: .rules)
                }
                mutation.clearWidth = true
                index += 1
            default:
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Unknown option '\(token)' for 'miri rules \(isUpdate ? "update" : "add")'.",
                    topic: .rules)
            }
        }
        return mutation
    }

    private static func parseShortcuts(_ words: [String]) throws(MiriCLIUsageError) -> MiriCLICommand {
        guard let subcommand = words.first else {
            // Not interface text
            throw MiriCLIUsageError(
                message: "Missing shortcuts subcommand. Supported: list, add, remove, move, exclude, unexclude, reset.",
                topic: .shortcuts)
        }
        let rest = Array(words.dropFirst())
        switch subcommand {
        case "-h", "--help":
            guard rest.isEmpty else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Unexpected argument '\(rest[0])' after '\(subcommand)'.", topic: .shortcuts)
            }
            return .help(.shortcuts)
        case "list":
            if rest == ["-h"] || rest == ["--help"] { return .help(.shortcuts) }
            // Not interface text
            try requireNoArguments(rest, command: "miri shortcuts list", topic: .shortcuts)
            return .appControl(.shortcutsList)
        case "add", "move":
            if rest == ["-h"] || rest == ["--help"] { return .help(.shortcuts) }
            let (action, chord, allowConflict) = try parseShortcutBindArgs(rest, verb: subcommand)
            return .appControl(
                subcommand == "add"
                    ? .shortcutsAdd(action: action, chord: chord, allowSystemConflict: allowConflict)
                    : .shortcutsMove(action: action, chord: chord, allowSystemConflict: allowConflict))
        case "remove":
            if rest == ["-h"] || rest == ["--help"] { return .help(.shortcuts) }
            guard rest.count == 2 else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Usage: miri shortcuts remove <action> <chord>", topic: .shortcuts)
            }
            guard MiriCLIConfig.parseShortcutAction(rest[0]) != nil else {
                // Not interface text
                throw MiriCLIUsageError(
                    message:
                        "Unknown shortcut action '\(rest[0])'. Run 'miri shortcuts list' to see valid action names.",
                    topic: .shortcuts)
            }
            return .appControl(.shortcutsRemove(action: rest[0], chord: rest[1]))
        case "exclude", "unexclude":
            if rest == ["-h"] || rest == ["--help"] { return .help(.shortcuts) }
            guard rest.count == 2 else {
                // Not interface text
                throw MiriCLIUsageError(
                    message: "Usage: miri shortcuts \(subcommand) <chord> <bundle-id>", topic: .shortcuts)
            }
            return .appControl(
                subcommand == "exclude"
                    ? .shortcutsExclude(chord: rest[0], bundleID: rest[1])
                    : .shortcutsUnexclude(chord: rest[0], bundleID: rest[1]))
        case "reset":
            if rest == ["-h"] || rest == ["--help"] { return .help(.shortcuts) }
            // Not interface text
            try requireNoArguments(rest, command: "miri shortcuts reset", topic: .shortcuts)
            return .appControl(.shortcutsReset)
        default:
            // Not interface text
            throw MiriCLIUsageError(
                message:
                    "Unknown shortcuts subcommand '\(subcommand)'. Supported: list, add, remove, move, exclude, unexclude, reset.",
                topic: .shortcuts)
        }
    }

    private static func parseShortcutBindArgs(
        _ words: [String],
        verb: String
    ) throws(MiriCLIUsageError) -> (action: String, chord: String, allowSystemConflict: Bool) {
        var positional: [String] = []
        var allowSystemConflict = false
        for token in words {
            if token == "--allow-system-conflict" {
                allowSystemConflict = true
            } else if token.hasPrefix("-") {
                let message =
                    // Not interface text
                    "Unknown option '\(token)' for 'miri shortcuts \(verb)'. Valid option: --allow-system-conflict."
                throw MiriCLIUsageError(message: message, topic: .shortcuts)
            } else {
                positional.append(token)
            }
        }
        guard positional.count == 2 else {
            // Not interface text
            throw MiriCLIUsageError(
                message: "Usage: miri shortcuts \(verb) <action> <chord> [--allow-system-conflict]",
                topic: .shortcuts)
        }
        guard MiriCLIConfig.parseShortcutAction(positional[0]) != nil else {
            // Not interface text
            throw MiriCLIUsageError(
                message:
                    "Unknown shortcut action '\(positional[0])'. Run 'miri shortcuts list' to see valid action names.",
                topic: .shortcuts)
        }
        return (positional[0], positional[1], allowSystemConflict)
    }

    // MARK: - Window operation parsers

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

    private static func requireNoArguments(
        _ args: [String],
        command: String,
        topic: MiriCLIHelpTopic = .window
    ) throws(MiriCLIUsageError) {
        guard let extra = args.first else { return }
        // Not interface text
        throw MiriCLIUsageError(message: "Unexpected argument '\(extra)' for '\(command)'.", topic: topic)
    }

    private static func requireSingleArgument(
        _ args: [String],
        command: String,
        topic: MiriCLIHelpTopic = .window
    ) throws(MiriCLIUsageError) -> String {
        guard let first = args.first else {
            // Not interface text
            throw MiriCLIUsageError(message: "Missing argument for '\(command)'.", topic: topic)
        }
        guard args.count == 1 else {
            // Not interface text
            throw MiriCLIUsageError(message: "Unexpected argument '\(args[1])' for '\(command)'.", topic: topic)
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
