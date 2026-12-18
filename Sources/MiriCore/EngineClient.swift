import Darwin
import Foundation

public enum EngineClientError: Error, Equatable, Sendable {
    case launchFailed(String)
    case nonZeroExit(Int32)
    case timedOut
    case decodingFailed(String)
    case transportFailed(String)
}

/// IPC seam between `EngineClient` and the bundled engine helper process.
public protocol EngineTransport: Sendable {
    func request(_ arguments: [String], timeout: Duration) async throws -> Data
    func openEventStream(_ arguments: [String]) -> AsyncStream<Data>
}

/// Typed client for `miri-engine` IPC queries, window commands, and event subscriptions.
public struct EngineClient: Sendable {
    public static let defaultRequestTimeout: Duration = .seconds(1)
    public static let defaultSubscribeInitialBackoff: Duration = .milliseconds(250)
    public static let defaultSubscribeMaxBackoff: Duration = .seconds(1)
    public static let defaultSubscribeHealthyDuration: Duration = .seconds(1)

    private let transport: any EngineTransport
    private let requestTimeout: Duration
    private let subscribeInitialBackoff: Duration
    private let subscribeMaxBackoff: Duration
    private let subscribeHealthyDuration: Duration
    private let sleep: @Sendable (Duration) async -> Void

    public init(
        machService: String,
        requestTimeout: Duration = defaultRequestTimeout,
        subscribeInitialBackoff: Duration = defaultSubscribeInitialBackoff,
        subscribeMaxBackoff: Duration = defaultSubscribeMaxBackoff,
        subscribeHealthyDuration: Duration = defaultSubscribeHealthyDuration
    ) {
        self.init(
            transport: MachEngineTransport(serviceName: machService),
            requestTimeout: requestTimeout,
            subscribeInitialBackoff: subscribeInitialBackoff,
            subscribeMaxBackoff: subscribeMaxBackoff,
            subscribeHealthyDuration: subscribeHealthyDuration)
    }

    public init(
        paths: EnginePaths,
        requestTimeout: Duration = defaultRequestTimeout,
        subscribeInitialBackoff: Duration = defaultSubscribeInitialBackoff,
        subscribeMaxBackoff: Duration = defaultSubscribeMaxBackoff,
        subscribeHealthyDuration: Duration = defaultSubscribeHealthyDuration
    ) {
        self.init(
            transport: ProcessEngineTransport(paths: paths),
            requestTimeout: requestTimeout,
            subscribeInitialBackoff: subscribeInitialBackoff,
            subscribeMaxBackoff: subscribeMaxBackoff,
            subscribeHealthyDuration: subscribeHealthyDuration)
    }

    public init(
        transport: any EngineTransport,
        requestTimeout: Duration = defaultRequestTimeout,
        subscribeInitialBackoff: Duration = defaultSubscribeInitialBackoff,
        subscribeMaxBackoff: Duration = defaultSubscribeMaxBackoff,
        subscribeHealthyDuration: Duration = defaultSubscribeHealthyDuration,
        sleep: @escaping @Sendable (Duration) async -> Void = { duration in
            try? await Task.sleep(for: duration)
        }
    ) {
        self.transport = transport
        self.requestTimeout = requestTimeout
        self.subscribeInitialBackoff = subscribeInitialBackoff
        self.subscribeMaxBackoff = subscribeMaxBackoff
        self.subscribeHealthyDuration = subscribeHealthyDuration
        self.sleep = sleep
    }

    public func queryState() async throws -> EngineQueryState {
        let data = try await transport.request(["query", "state", "--json"], timeout: requestTimeout)
        do {
            return try EngineQueryState(json: data)
        } catch {
            throw EngineClientError.decodingFailed(String(describing: error))
        }
    }

    public func focusWindow(id: Int32) async throws {
        _ = try await transport.request(["send-cmd", "window", "focus", "id", String(id)], timeout: requestTimeout)
    }

    public func floatWindow(id: UInt32) async throws {
        _ = try await transport.request(["send-cmd", "window", "float", "id", String(id)], timeout: requestTimeout)
    }

    /// Streams decoded events from `miri-engine subscribe --json`, reconnecting with bounded exponential backoff
    /// until the stream is cancelled or terminated.
    public func subscribeEvents() -> AsyncStream<MiriDockEngineEvent> {
        let transport = self.transport
        let initialBackoff = self.subscribeInitialBackoff
        let maxBackoff = self.subscribeMaxBackoff
        let healthyDuration = self.subscribeHealthyDuration
        let sleep = self.sleep
        return AsyncStream { continuation in
            let task = Task {
                let clock = ContinuousClock()
                var backoff = initialBackoff
                while !Task.isCancelled {
                    let openedAt = clock.now
                    var receivedLine = false
                    let lines = transport.openEventStream(["subscribe", "--json"])
                    for await line in lines {
                        if Task.isCancelled { break }
                        receivedLine = true
                        backoff = initialBackoff
                        if let event = MiriDockEngineEvent.parse(line: line) {
                            continuation.yield(event)
                        }
                    }
                    if Task.isCancelled { break }
                    let stayedHealthy = receivedLine || (clock.now - openedAt) >= healthyDuration
                    if stayedHealthy {
                        backoff = initialBackoff
                        await sleep(initialBackoff)
                    } else {
                        await sleep(backoff)
                        backoff = min(backoff * 2, maxBackoff)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}

/// Runs `miri-engine` helper subprocesses off Swift's cooperative thread pool using GCD I/O sources.
public struct ProcessEngineTransport: EngineTransport {
    private let paths: EnginePaths

    public init(paths: EnginePaths) {
        self.paths = paths
    }

    public func request(_ arguments: [String], timeout: Duration) async throws -> Data {
        let runner = ProcessRequestRunner(paths: paths, arguments: arguments, timeout: timeout)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                runner.start(continuation: continuation)
            }
        } onCancel: {
            runner.cancel()
        }
    }

    public func openEventStream(_ arguments: [String]) -> AsyncStream<Data> {
        let paths = self.paths
        return AsyncStream { continuation in
            let session = SubscriptionSession(paths: paths, arguments: arguments, continuation: continuation)
            continuation.onTermination = { _ in
                session.stop()
            }
            session.start()
        }
    }
}

private func makeEngineProcess(paths: EnginePaths, arguments: [String], output: Pipe) -> Process {
    let process = Process()
    process.executableURL = paths.executable
    process.arguments = arguments
    process.environment = paths.environment(from: ProcessInfo.processInfo.environment)
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    process.standardInput = FileHandle.nullDevice
    return process
}

private func enableNonBlocking(fileDescriptor: Int32) {
    let flags = fcntl(fileDescriptor, F_GETFL)
    if flags >= 0 {
        _ = fcntl(fileDescriptor, F_SETFL, flags | O_NONBLOCK)
    }
}

private func terminateAndEnsureExit(_ process: Process, queue: DispatchQueue) {
    guard process.isRunning else { return }
    let pid = process.processIdentifier
    process.terminate()
    queue.asyncAfter(deadline: .now() + .milliseconds(200)) {
        if process.isRunning {
            Darwin.kill(pid, SIGKILL)
        }
    }
}

private func dispatchTimeInterval(from duration: Duration) -> DispatchTimeInterval {
    let (seconds, attoseconds) = duration.components
    let totalNanoseconds = seconds * 1_000_000_000 + attoseconds / 1_000_000_000
    return .nanoseconds(Int(max(1, min(totalNanoseconds, Int64(Int.max)))))
}

private let engineRequestQueue = DispatchQueue(
    label: "io.github.samanyudas.miri.engine-request", qos: .userInitiated, attributes: .concurrent)

/// Coordinates one non-blocking helper subprocess request across pipe I/O, exit, timeout, and task cancellation.
private final class ProcessRequestRunner: @unchecked Sendable {
    private let paths: EnginePaths
    private let arguments: [String]
    private let timeout: Duration
    private let lock = NSLock()

    private var continuation: CheckedContinuation<Data, any Error>?
    private var process: Process?
    private var readSource: (any DispatchSourceRead)?
    private var timeoutItem: DispatchWorkItem?
    private var buffer = Data()
    private var eofReached = false
    private var terminationStatus: Int32?
    private var cancelled = false
    private var finished = false

    init(paths: EnginePaths, arguments: [String], timeout: Duration) {
        self.paths = paths
        self.arguments = arguments
        self.timeout = timeout
    }

    func start(continuation: CheckedContinuation<Data, any Error>) {
        let alreadyCancelled: Bool = lock.withLock {
            if cancelled {
                finished = true
                return true
            }
            self.continuation = continuation
            return false
        }
        if alreadyCancelled {
            continuation.resume(throwing: CancellationError())
            return
        }

        let pipe = Pipe()
        let readHandle = pipe.fileHandleForReading
        let process = makeEngineProcess(paths: paths, arguments: arguments, output: pipe)
        process.terminationHandler = { [weak self] exited in
            self?.handleExit(status: exited.terminationStatus)
        }

        do {
            try process.run()
        } catch {
            try? readHandle.close()
            finish(with: .failure(EngineClientError.launchFailed(error.localizedDescription)))
            return
        }

        let abortState: (shouldAbort: Bool, wasCancelled: Bool) = lock.withLock {
            if finished || cancelled {
                return (true, cancelled)
            }
            self.process = process
            return (false, false)
        }
        if abortState.shouldAbort {
            try? readHandle.close()
            terminateAndEnsureExit(process, queue: engineRequestQueue)
            if abortState.wasCancelled {
                finish(with: .failure(CancellationError()))
            }
            return
        }

        let fd = readHandle.fileDescriptor
        enableNonBlocking(fileDescriptor: fd)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: engineRequestQueue)
        source.setEventHandler { [weak self] in
            self?.drainPipe(fileDescriptor: fd, source: source)
        }
        source.setCancelHandler {
            try? readHandle.close()
        }

        let timeoutItem = DispatchWorkItem { [weak self] in
            self?.handleTimeout()
        }

        let attached: Bool = lock.withLock {
            if finished || cancelled {
                return false
            }
            self.readSource = source
            self.timeoutItem = timeoutItem
            return true
        }
        if attached {
            source.resume()
            engineRequestQueue.asyncAfter(deadline: .now() + dispatchTimeInterval(from: timeout), execute: timeoutItem)
        } else {
            source.cancel()
            source.resume()
            terminateAndEnsureExit(process, queue: engineRequestQueue)
        }
    }

    func cancel() {
        let proc: Process? = lock.withLock {
            cancelled = true
            return process
        }
        finish(with: .failure(CancellationError()))
        if let proc {
            terminateAndEnsureExit(proc, queue: engineRequestQueue)
        }
    }

    private func drainPipe(fileDescriptor: Int32, source: any DispatchSourceRead) {
        var chunk = [UInt8](repeating: 0, count: 8192)
        while true {
            let count = Darwin.read(fileDescriptor, &chunk, chunk.count)
            if count > 0 {
                lock.withLock {
                    if !finished {
                        buffer.append(contentsOf: chunk[0..<count])
                    }
                }
            } else if count == 0 {
                source.cancel()
                handleEOF()
                return
            } else if errno == EINTR {
                continue
            } else if errno == EAGAIN || errno == EWOULDBLOCK {
                return
            } else {
                source.cancel()
                handleEOF()
                return
            }
        }
    }

    private func handleEOF() {
        let readyResult: Result<Data, any Error>? = lock.withLock {
            guard !finished else { return nil }
            eofReached = true
            guard let status = terminationStatus else { return nil }
            return status == 0 ? .success(buffer) : .failure(EngineClientError.nonZeroExit(status))
        }
        if let readyResult {
            finish(with: readyResult)
        }
    }

    private func handleExit(status: Int32) {
        let readyResult: Result<Data, any Error>? = lock.withLock {
            guard !finished else { return nil }
            terminationStatus = status
            if status != 0 {
                return .failure(EngineClientError.nonZeroExit(status))
            }
            if eofReached {
                return .success(buffer)
            }
            return nil
        }
        if let readyResult {
            finish(with: readyResult)
        }
    }

    private func handleTimeout() {
        let proc: Process? = lock.withLock { process }
        finish(with: .failure(EngineClientError.timedOut))
        if let proc {
            terminateAndEnsureExit(proc, queue: engineRequestQueue)
        }
    }

    private func finish(with result: Result<Data, any Error>) {
        let teardown: (CheckedContinuation<Data, any Error>?, (any DispatchSourceRead)?, DispatchWorkItem?) =
            lock.withLock {
                guard !finished else { return (nil, nil, nil) }
                finished = true
                let cont = continuation
                continuation = nil
                let source = readSource
                readSource = nil
                let item = timeoutItem
                timeoutItem = nil
                return (cont, source, item)
            }
        teardown.2?.cancel()
        teardown.1?.cancel()
        teardown.0?.resume(with: result)
    }
}

/// Owns a single `miri-engine subscribe --json` subprocess and delivers newline-delimited chunks until EOF or stop.
private final class SubscriptionSession: @unchecked Sendable {
    private let paths: EnginePaths
    private let arguments: [String]
    private let continuation: AsyncStream<Data>.Continuation
    private let ioQueue = DispatchQueue(label: "io.github.samanyudas.miri.engine-subscribe", qos: .userInitiated)
    private let lock = NSLock()

    private var process: Process?
    private var readSource: (any DispatchSourceRead)?
    private var stopped = false
    /// Owned exclusively by `ioQueue`.
    private var pendingBytes = Data()

    init(paths: EnginePaths, arguments: [String], continuation: AsyncStream<Data>.Continuation) {
        self.paths = paths
        self.arguments = arguments
        self.continuation = continuation
    }

    func start() {
        if lock.withLock({ stopped }) {
            continuation.finish()
            return
        }

        let pipe = Pipe()
        let readHandle = pipe.fileHandleForReading
        let process = makeEngineProcess(paths: paths, arguments: arguments, output: pipe)
        process.terminationHandler = { [weak self] _ in
            guard let self else { return }
            // Give the read source a short window to drain buffered stdout before closing on grandchild-held fds.
            self.ioQueue.asyncAfter(deadline: .now() + .milliseconds(100)) { [weak self] in
                self?.finishFromIOQueue()
            }
        }

        do {
            try process.run()
        } catch {
            try? readHandle.close()
            continuation.finish()
            return
        }

        let aborted: Bool = lock.withLock {
            if stopped { return true }
            self.process = process
            return false
        }
        if aborted {
            try? readHandle.close()
            terminateAndEnsureExit(process, queue: ioQueue)
            continuation.finish()
            return
        }

        let fd = readHandle.fileDescriptor
        enableNonBlocking(fileDescriptor: fd)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: ioQueue)
        source.setEventHandler { [weak self] in
            self?.drainLines(fileDescriptor: fd)
        }
        source.setCancelHandler {
            try? readHandle.close()
        }

        let attached: Bool = lock.withLock {
            if stopped { return false }
            self.readSource = source
            return true
        }
        if attached {
            source.resume()
        } else {
            source.cancel()
            source.resume()
            terminateAndEnsureExit(process, queue: ioQueue)
        }
    }

    func stop() {
        let teardown: (Process?, (any DispatchSourceRead)?) = lock.withLock {
            guard !stopped else { return (nil, nil) }
            stopped = true
            let proc = process
            process = nil
            let source = readSource
            readSource = nil
            return (proc, source)
        }
        teardown.1?.cancel()
        if let proc = teardown.0 {
            terminateAndEnsureExit(proc, queue: ioQueue)
        }
        continuation.finish()
    }

    private func drainLines(fileDescriptor: Int32) {
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = Darwin.read(fileDescriptor, &chunk, chunk.count)
            if count > 0 {
                pendingBytes.append(contentsOf: chunk[0..<count])
                emitCompleteLines()
            } else if count == 0 {
                if !pendingBytes.isEmpty {
                    emitLine(pendingBytes)
                    pendingBytes.removeAll(keepingCapacity: false)
                }
                finishFromIOQueue()
                return
            } else if errno == EINTR {
                continue
            } else if errno == EAGAIN || errno == EWOULDBLOCK {
                return
            } else {
                finishFromIOQueue()
                return
            }
        }
    }

    private func emitCompleteLines() {
        while let newlineIndex = pendingBytes.firstIndex(of: 0x0A) {
            let line = Data(pendingBytes[pendingBytes.startIndex..<newlineIndex])
            pendingBytes.removeSubrange(pendingBytes.startIndex...newlineIndex)
            emitLine(line)
        }
    }

    private func emitLine(_ raw: Data) {
        var line = raw
        if line.last == 0x0D {
            line.removeLast()
        }
        guard !line.isEmpty else { return }
        continuation.yield(line)
    }

    private func finishFromIOQueue() {
        if !pendingBytes.isEmpty {
            emitLine(pendingBytes)
            pendingBytes.removeAll(keepingCapacity: false)
        }
        stop()
    }
}
