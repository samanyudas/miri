import Darwin
import Dispatch
import Foundation
import Synchronization

/// Socket and support-directory path resolution shared by `Miri.app` and the bundled `miri` CLI.
public enum AppControlPaths {
    // Not interface text
    public static let socketFileName = "app.sock"
    /// macOS `sockaddr_un.sun_path` holds 104 bytes including the trailing NUL byte.
    static let maxSocketPathUTF8Bytes = 100

    public static func defaultAppName(for bundleID: String) -> String {
        // Not interface text
        bundleID == AppIdentity.developerBundleID ? "Miri Developer" : "Miri"
    }

    public static func supportDirectory(appName: String) -> URL {
        URL.applicationSupportDirectory.appending(path: appName, directoryHint: .isDirectory)
    }

    /// Resolves the per-bundle Unix domain socket path, keeping `Miri` and `Miri Developer` isolated.
    /// Uses `<supportDirectory>/app.sock` when it fits `sockaddr_un.sun_path`, falling back to the
    /// per-user Darwin temporary directory when a long home or test path would overflow `sun_path`.
    public static func socketPath(supportDirectory: URL, bundleID: String) -> String {
        let primary = supportDirectory.appending(path: socketFileName).path
        if primary.utf8.count <= maxSocketPathUTF8Bytes {
            return primary
        }
        let fallbackDir = darwinUserTempDirectory() ?? FileManager.default.temporaryDirectory
        // Not interface text
        return fallbackDir.appending(path: "\(bundleID).app.sock").path
    }

    private static func darwinUserTempDirectory() -> URL? {
        let required = confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
        guard required > 1 else { return nil }
        var buffer = [CChar](repeating: 0, count: required)
        let written = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, required)
        guard written > 1 else { return nil }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let path = String(decoding: bytes, as: UTF8.self)
        guard !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}

/// Settings pages that `miri open settings <page>` can target.
public enum AppControlSettingsPage: String, Codable, CaseIterable, Equatable, Sendable {
    case setup
    case general
    case layout
    case rules
    case shortcuts
    case gestures
    case diagnostics
    case license
}

/// App UI surfaces that `miri open <target>` can present.
public enum AppControlOpenTarget: Codable, Equatable, Sendable {
    case findWindow
    case cheatSheet
    case diagnostics
    case settings(page: AppControlSettingsPage?)
}

/// Window-rule matcher passed across the app-control IPC boundary.
public enum AppControlRuleMatcher: Codable, Equatable, Sendable {
    case all
    case identifier(String)
    case subrole(String)
    case exactTitle(String)
    case titleContains(String)

    public var windowRuleMatcher: WindowRule.Matcher {
        switch self {
        case .all: .allWindows
        case .identifier(let value): .identifier(value)
        case .subrole(let value): .subrole(value)
        case .exactTitle(let value): .exactTitle(value)
        case .titleContains(let value): .titleContains(value)
        }
    }
}

/// Window-rule placement passed across the app-control IPC boundary.
public enum AppControlRulePlacement: String, Codable, Equatable, Sendable {
    case float
    case keepTiled = "keep_tiled"
    case none

    public var windowRulePlacement: WindowRule.Placement? {
        switch self {
        case .float: .float
        case .keepTiled: .keepTiled
        case .none: nil
        }
    }
}

/// Fields supplied to `miri rules add` and `miri rules update`.
public struct AppControlRuleMutation: Codable, Equatable, Sendable {
    public var bundleID: String?
    public var matcher: AppControlRuleMatcher?
    public var placement: AppControlRulePlacement?
    public var openInBackground: Bool?
    public var display: String?
    public var clearDisplay: Bool
    public var width: String?
    public var clearWidth: Bool

    public init(
        bundleID: String? = nil,
        matcher: AppControlRuleMatcher? = nil,
        placement: AppControlRulePlacement? = nil,
        openInBackground: Bool? = nil,
        display: String? = nil,
        clearDisplay: Bool = false,
        width: String? = nil,
        clearWidth: Bool = false
    ) {
        self.bundleID = bundleID
        self.matcher = matcher
        self.placement = placement
        self.openInBackground = openInBackground
        self.display = display
        self.clearDisplay = clearDisplay
        self.width = width
        self.clearWidth = clearWidth
    }
}

/// Request sent from `miri` CLI to the running `Miri.app` control server.
public enum AppControlRequest: Codable, Equatable, Sendable {
    case status
    case start
    case stop
    case restart
    case quit
    case open(AppControlOpenTarget)
    case settingsList
    case settingsGet(key: String)
    case settingsSet(key: String, value: String)
    case settingsReset(key: String?)
    case rulesList
    case rulesAdd(AppControlRuleMutation)
    case rulesUpdate(id: String, mutation: AppControlRuleMutation)
    case rulesRemove(id: String)
    case rulesMove(id: String, offset: Int)
    case shortcutsList
    case shortcutsAdd(action: String, chord: String, allowSystemConflict: Bool)
    case shortcutsRemove(action: String, chord: String)
    case shortcutsMove(action: String, chord: String, allowSystemConflict: Bool)
    case shortcutsExclude(chord: String, bundleID: String)
    case shortcutsUnexclude(chord: String, bundleID: String)
    case shortcutsReset
}

/// Response returned from `Miri.app` to one `miri` CLI invocation.
public struct AppControlResponse: Codable, Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String = "", stderr: String = "") {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }

    public static func success(stdout: String = "") -> AppControlResponse {
        AppControlResponse(exitCode: MiriCLI.exitSuccess, stdout: stdout)
    }

    public static func failure(exitCode: Int32 = MiriCLI.exitRuntimeError, stderr: String) -> AppControlResponse {
        AppControlResponse(exitCode: exitCode, stderr: stderr)
    }
}

public enum AppControlClientError: Error, LocalizedError, Equatable, Sendable {
    case appNotRunning
    case timedOut
    case transportFailed(String)

    public var errorDescription: String? {
        switch self {
        case .appNotRunning:
            // Not interface text
            "Miri is not running."
        case .timedOut:
            // Not interface text
            "Timed out waiting for Miri control socket."
        case .transportFailed(let message):
            message
        }
    }
}

/// Server handler result pairing the wire response with an optional action that runs strictly after the reply is sent.
public struct AppControlDispatchResult: Sendable {
    public let response: AppControlResponse
    public let afterSend: (@Sendable () -> Void)?

    public init(_ response: AppControlResponse, afterSend: (@Sendable () -> Void)? = nil) {
        self.response = response
        self.afterSend = afterSend
    }
}

public protocol AppControlClient: Sendable {
    func send(_ request: AppControlRequest, timeout: Duration) async throws -> AppControlResponse
}

extension AppControlClient {
    public func send(_ request: AppControlRequest) async throws -> AppControlResponse {
        try await send(request, timeout: .seconds(5))
    }
}

private let maxControlFrameBytes = 1 << 20  // 1 MiB
private let appControlClientQueue = DispatchQueue(
    label: "io.github.samanyudas.miri.app-control-client", qos: .userInitiated, attributes: .concurrent)

/// POSIX `AF_UNIX` client talking to `Miri.app`'s local owner-only control socket.
public final class UnixAppControlClient: AppControlClient, Sendable {
    public let socketPath: String

    public init(socketPath: String) {
        self.socketPath = socketPath
    }

    private final class ClientCancelState: Sendable {
        private let state = Mutex<(fd: Int32, cancelled: Bool)>((-1, false))

        var isCancelled: Bool {
            state.withLock { $0.cancelled }
        }

        /// Records the live socket FD, returning `false` if already cancelled.
        func attach(fd: Int32) -> Bool {
            state.withLock { current in
                if current.cancelled { return false }
                current.fd = fd
                return true
            }
        }

        /// Detaches and closes the live socket FD atomically under the lock so `cancel()` cannot shut down a reused FD.
        func detachAndClose() {
            state.withLock { current in
                if current.fd >= 0 {
                    Darwin.close(current.fd)
                    current.fd = -1
                }
            }
        }

        func cancel() {
            state.withLock { current in
                current.cancelled = true
                if current.fd >= 0 {
                    _ = Darwin.shutdown(current.fd, SHUT_RDWR)
                }
            }
        }
    }

    public func send(_ request: AppControlRequest, timeout: Duration = .seconds(5)) async throws -> AppControlResponse {
        try Task.checkCancellation()
        let path = socketPath
        let cancelState = ClientCancelState()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                appControlClientQueue.async {
                    do {
                        let response = try Self.sendBlocking(
                            request, to: path, timeout: timeout, cancelState: cancelState)
                        continuation.resume(returning: response)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            cancelState.cancel()
        }
    }

    private static func sendBlocking(
        _ request: AppControlRequest,
        to socketPath: String,
        timeout: Duration,
        cancelState: ClientCancelState
    ) throws -> AppControlResponse {
        if cancelState.isCancelled {
            throw CancellationError()
        }
        let deadline = ContinuousClock.now + timeout
        let address = try makeUnixAddress(path: socketPath)
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            // Not interface text
            throw AppControlClientError.transportFailed("Could not create control socket (errno \(errno)).")
        }
        guard cancelState.attach(fd: fd) else {
            Darwin.close(fd)
            throw CancellationError()
        }
        defer { cancelState.detachAndClose() }

        guard configureSocket(fd, timeout: timeout) else {
            // Not interface text
            throw AppControlClientError.transportFailed("Could not configure control socket (errno \(errno)).")
        }

        let connectRC = withSockaddrPointer(address) { ptr, len in
            Darwin.connect(fd, ptr, len)
        }
        if connectRC != 0 {
            if cancelState.isCancelled { throw CancellationError() }
            let err = errno
            if err == ENOENT || err == ECONNREFUSED || err == ENOTDIR {
                throw AppControlClientError.appNotRunning
            }
            if err == ETIMEDOUT || err == EAGAIN || err == EWOULDBLOCK {
                throw AppControlClientError.timedOut
            }
            // Not interface text
            throw AppControlClientError.transportFailed("Could not connect to Miri (errno \(err)).")
        }

        let encoder = JSONEncoder()
        var payload = try encoder.encode(request)
        payload.append(0x0A)
        do {
            try writeAll(fd: fd, data: payload, deadline: deadline)
            let replyLine = try readLine(fd: fd, maxBytes: maxControlFrameBytes, deadline: deadline)
            return try JSONDecoder().decode(AppControlResponse.self, from: replyLine)
        } catch {
            if cancelState.isCancelled { throw CancellationError() }
            if error is AppControlClientError { throw error }
            // Not interface text
            throw AppControlClientError.transportFailed("Miri returned an unreadable control response.")
        }
    }
}

/// Owner-only (`0600`, same-UID `getpeereid`) POSIX `AF_UNIX` server hosted by `Miri.app`.
public final class UnixAppControlServer: Sendable {
    private static let maxConcurrentConnections = 16
    private static let defaultConnectionTimeout: Duration = .seconds(5)

    private struct State {
        var listenFD: Int32 = -1
        var source: (any DispatchSourceRead)?
        var boundInode: ino_t?
        var stopped = false
        var activeConnections = 0
    }

    public let socketPath: String
    private let handler: @Sendable (AppControlRequest) async -> AppControlDispatchResult
    private let connectionTimeout: Duration
    private let acceptQueue = DispatchQueue(label: "io.github.samanyudas.miri.app-control-accept", qos: .userInitiated)
    private let workerQueue = DispatchQueue(
        label: "io.github.samanyudas.miri.app-control-worker", qos: .userInitiated, attributes: .concurrent)
    private let state = Mutex(State())

    public init(
        socketPath: String,
        connectionTimeout: Duration = .seconds(5),
        handler: @escaping @Sendable (AppControlRequest) async -> AppControlResponse
    ) {
        self.socketPath = socketPath
        self.connectionTimeout = connectionTimeout
        self.handler = { request in AppControlDispatchResult(await handler(request)) }
    }

    public init(
        socketPath: String,
        connectionTimeout: Duration = .seconds(5),
        dispatchHandler: @escaping @Sendable (AppControlRequest) async -> AppControlDispatchResult
    ) {
        self.socketPath = socketPath
        self.connectionTimeout = connectionTimeout
        self.handler = dispatchHandler
    }

    deinit {
        stop()
    }

    public func start() throws {
        let alreadyStarted = state.withLock { $0.source != nil || $0.stopped }
        guard !alreadyStarted else { return }

        let parentURL = URL(fileURLWithPath: socketPath).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentURL, withIntermediateDirectories: true)

        try removeStaleSocketIfPresent(at: socketPath)

        let address = try makeUnixAddress(path: socketPath)
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            // Not interface text
            throw AppControlClientError.transportFailed("Could not create app control socket (errno \(errno)).")
        }

        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        let bindRC = withSockaddrPointer(address) { ptr, len in
            Darwin.bind(fd, ptr, len)
        }
        guard bindRC == 0 else {
            let err = errno
            Darwin.close(fd)
            // Not interface text
            throw AppControlClientError.transportFailed("Could not bind app control socket (errno \(err)).")
        }

        guard Darwin.chmod(socketPath, 0o600) == 0 else {
            let err = errno
            Darwin.close(fd)
            _ = Darwin.unlink(socketPath)
            // Not interface text
            throw AppControlClientError.transportFailed(
                "Could not restrict app control socket permissions (errno \(err)).")
        }

        guard Darwin.listen(fd, SOMAXCONN) == 0 else {
            let err = errno
            Darwin.close(fd)
            _ = Darwin.unlink(socketPath)
            // Not interface text
            throw AppControlClientError.transportFailed("Could not listen on app control socket (errno \(err)).")
        }

        var st = stat()
        let inode: ino_t? = Darwin.lstat(socketPath, &st) == 0 ? st.st_ino : nil

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingConnections(listenFD: fd)
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }

        let shouldCancel = state.withLock { current -> Bool in
            if current.stopped {
                return true
            }
            current.listenFD = fd
            current.source = source
            current.boundInode = inode
            source.resume()
            return false
        }
        if shouldCancel {
            source.cancel()
            source.resume()
            unlinkIfOwned(path: socketPath, inode: inode)
        }
    }

    public func stop() {
        let (source, inode) = state.withLock { current -> ((any DispatchSourceRead)?, ino_t?) in
            current.stopped = true
            let existingSource = current.source
            let existingInode = current.boundInode
            current.source = nil
            current.listenFD = -1
            current.boundInode = nil
            return (existingSource, existingInode)
        }
        source?.cancel()
        unlinkIfOwned(path: socketPath, inode: inode)
    }

    private func acceptPendingConnections(listenFD: Int32) {
        while true {
            var addr = sockaddr()
            var addrLen = socklen_t(MemoryLayout<sockaddr>.size)
            let clientFD = Darwin.accept(listenFD, &addr, &addrLen)
            if clientFD < 0 {
                if errno == EINTR { continue }
                break
            }
            _ = fcntl(clientFD, F_SETFD, FD_CLOEXEC)
            // On macOS/BSD, accepted sockets inherit O_NONBLOCK from the listening socket,
            // which bypasses SO_RCVTIMEO and causes immediate EAGAIN before the client writes.
            let clientFlags = fcntl(clientFD, F_GETFL)
            if clientFlags >= 0, (clientFlags & O_NONBLOCK) != 0 {
                _ = fcntl(clientFD, F_SETFL, clientFlags & ~O_NONBLOCK)
            }
            // Checking SO_NOSIGPIPE is mandatory on macOS: if the peer already disconnected before accept(),
            // setsockopt returns EINVAL and a later write() would otherwise raise SIGPIPE and kill Miri.app.
            guard configureSocket(clientFD, timeout: connectionTimeout) else {
                Darwin.close(clientFD)
                continue
            }

            var peerUID: uid_t = 0
            var peerGID: gid_t = 0
            guard Darwin.getpeereid(clientFD, &peerUID, &peerGID) == 0, peerUID == Darwin.geteuid() else {
                Darwin.close(clientFD)
                continue
            }

            let admitted = state.withLock { current -> Bool in
                guard !current.stopped, current.activeConnections < Self.maxConcurrentConnections else {
                    return false
                }
                current.activeConnections += 1
                return true
            }
            guard admitted else {
                Darwin.close(clientFD)
                continue
            }

            let handler = self.handler
            let timeout = self.connectionTimeout
            workerQueue.async { [weak self] in
                Self.handleConnection(
                    clientFD: clientFD,
                    timeout: timeout,
                    handler: handler,
                    onDone: { [weak self] in
                        self?.state.withLock { $0.activeConnections = max(0, $0.activeConnections - 1) }
                    })
            }
        }
    }

    private static func handleConnection(
        clientFD: Int32,
        timeout: Duration,
        handler: @escaping @Sendable (AppControlRequest) async -> AppControlDispatchResult,
        onDone: @escaping @Sendable () -> Void
    ) {
        let deadline = ContinuousClock.now + timeout
        let requestData: Data
        do {
            requestData = try readLine(fd: clientFD, maxBytes: maxControlFrameBytes, deadline: deadline)
        } catch {
            Darwin.close(clientFD)
            onDone()
            return
        }

        let request: AppControlRequest
        do {
            request = try JSONDecoder().decode(AppControlRequest.self, from: requestData)
        } catch {
            // Not interface text
            let response = AppControlResponse.failure(
                exitCode: MiriCLI.exitUsageError,
                stderr: "Error: Unreadable control request.\n")
            Self.sendResponseAndClose(response, clientFD: clientFD, timeout: timeout, afterSend: nil)
            onDone()
            return
        }

        Task {
            let result = await handler(request)
            Self.sendResponseAndClose(
                result.response, clientFD: clientFD, timeout: timeout, afterSend: result.afterSend)
            onDone()
        }
    }

    private static func sendResponseAndClose(
        _ response: AppControlResponse,
        clientFD: Int32,
        timeout: Duration,
        afterSend: (@Sendable () -> Void)?
    ) {
        let writeDeadline = ContinuousClock.now + timeout
        if var payload = try? JSONEncoder().encode(response) {
            payload.append(0x0A)
            do {
                try writeAll(fd: clientFD, data: payload, deadline: writeDeadline)
            } catch {
                // Client disconnected before reading the reply.
            }
        }
        Darwin.close(clientFD)
        afterSend?()
    }

    private func removeStaleSocketIfPresent(at path: String) throws {
        var st = stat()
        guard Darwin.lstat(path, &st) == 0 else { return }
        guard (st.st_mode & S_IFMT) == S_IFSOCK else {
            // Not interface text
            throw AppControlClientError.transportFailed("Control path exists and is not a socket.")
        }

        // Probe whether another live process owns the socket before removing it.
        let probeFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        if probeFD >= 0 {
            defer { Darwin.close(probeFD) }
            let flags = fcntl(probeFD, F_GETFL)
            if flags >= 0 { _ = fcntl(probeFD, F_SETFL, flags | O_NONBLOCK) }
            if let address = try? makeUnixAddress(path: path) {
                let rc = withSockaddrPointer(address) { ptr, len in
                    Darwin.connect(probeFD, ptr, len)
                }
                if rc == 0 || errno == EINPROGRESS || errno == EISCONN {
                    // Not interface text
                    let message = "Another Miri instance already owns the control socket."
                    throw AppControlClientError.transportFailed(message)
                }
            }
        }
        _ = Darwin.unlink(path)
    }

    private func unlinkIfOwned(path: String, inode: ino_t?) {
        guard let inode else { return }
        var st = stat()
        guard Darwin.lstat(path, &st) == 0,
            (st.st_mode & S_IFMT) == S_IFSOCK,
            st.st_ino == inode
        else { return }
        _ = Darwin.unlink(path)
    }
}

// MARK: - Low-level POSIX socket helpers

private func makeUnixAddress(path: String) throws -> sockaddr_un {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let pathBytes = Array(path.utf8)
    let capacity = MemoryLayout.size(ofValue: address.sun_path)
    guard pathBytes.count < capacity else {
        // Not interface text
        throw AppControlClientError.transportFailed("Control socket path exceeds \(capacity - 1) bytes.")
    }
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutableBytes(of: &address.sun_path) { buffer in
        for (index, byte) in pathBytes.enumerated() {
            buffer[index] = byte
        }
        buffer[pathBytes.count] = 0
    }
    return address
}

private func withSockaddrPointer<R>(
    _ address: sockaddr_un,
    body: (UnsafePointer<sockaddr>, socklen_t) -> R
) -> R {
    var copy = address
    let length = socklen_t(MemoryLayout<sockaddr_un>.size)
    return withUnsafePointer(to: &copy) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPtr in
            body(sockaddrPtr, length)
        }
    }
}

private func configureSocket(_ fd: Int32, timeout: Duration) -> Bool {
    var noSigPipe: Int32 = 1
    guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
        return false
    }
    applySocketTimeouts(fd, remaining: timeout)
    return true
}

private func applySocketTimeouts(_ fd: Int32, remaining: Duration) {
    let (seconds, attoseconds) = remaining.components
    let clampedSeconds = max(0, seconds)
    let micros = max(0, Int32(attoseconds / 1_000_000_000_000))
    var tv = timeval(
        tv_sec: Int(clampedSeconds),
        tv_usec: clampedSeconds == 0 && micros == 0 ? 1_000 : micros)
    _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
}

private func remainingDuration(until deadline: ContinuousClock.Instant) throws -> Duration {
    let remaining = deadline - ContinuousClock.now
    guard remaining > .zero else {
        throw AppControlClientError.timedOut
    }
    return remaining
}

private func writeAll(fd: Int32, data: Data, deadline: ContinuousClock.Instant) throws {
    try data.withUnsafeBytes { rawBuffer in
        guard let base = rawBuffer.baseAddress else { return }
        var offset = 0
        while offset < rawBuffer.count {
            applySocketTimeouts(fd, remaining: try remainingDuration(until: deadline))
            let written = Darwin.write(fd, base.advanced(by: offset), rawBuffer.count - offset)
            if written > 0 {
                offset += written
            } else if written < 0, errno == EINTR {
                continue
            } else {
                let err = errno
                if err == EAGAIN || err == EWOULDBLOCK || err == ETIMEDOUT {
                    throw AppControlClientError.timedOut
                }
                // Not interface text
                throw AppControlClientError.transportFailed("Control socket write failed (errno \(err)).")
            }
        }
    }
}

private func readLine(fd: Int32, maxBytes: Int, deadline: ContinuousClock.Instant) throws -> Data {
    var result = Data()
    var chunk = [UInt8](repeating: 0, count: 4096)
    while true {
        applySocketTimeouts(fd, remaining: try remainingDuration(until: deadline))
        let count = Darwin.read(fd, &chunk, chunk.count)
        if count > 0 {
            if let newlineIndex = chunk[0..<count].firstIndex(of: 0x0A) {
                guard result.count + newlineIndex <= maxBytes else {
                    // Not interface text
                    throw AppControlClientError.transportFailed("Control message exceeded size limit.")
                }
                result.append(contentsOf: chunk[0..<newlineIndex])
                return result
            }
            guard result.count + count <= maxBytes else {
                // Not interface text
                throw AppControlClientError.transportFailed("Control message exceeded size limit.")
            }
            result.append(contentsOf: chunk[0..<count])
        } else if count == 0 {
            guard !result.isEmpty else {
                // Not interface text
                throw AppControlClientError.transportFailed("Control connection closed before reply.")
            }
            return result
        } else if errno == EINTR {
            continue
        } else {
            let err = errno
            if err == EAGAIN || err == EWOULDBLOCK || err == ETIMEDOUT {
                throw AppControlClientError.timedOut
            }
            // Not interface text
            throw AppControlClientError.transportFailed("Control socket read failed (errno \(err)).")
        }
    }
}
