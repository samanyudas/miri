import Foundation

public enum EngineClientError: Error, Equatable, Sendable {
    case timedOut
    case decodingFailed(String)
    case transportFailed(String)
}

/// Allowlisted Miri window operations supported over `miri-engine`'s Mach IPC protocol.
public enum EngineWindowOperation: Equatable, Sendable {
    public enum FocusDirection: Equatable, Sendable {
        case north
        case south
        case west
        case east
        case first
        case last
        /// Zero-based column index (`1` on the CLI encodes as `.nth(0)`).
        case nth(UInt64)
    }

    public enum Direction: String, Equatable, Sendable {
        case north
        case south
        case west
        case east
        case first
        case last
    }

    public enum CompassDirection: String, Equatable, Sendable {
        case north
        case south
        case west
        case east
    }

    public enum Side: String, Equatable, Sendable {
        case west
        case east
    }

    public enum ResizeDirection: String, Equatable, Sendable {
        case grow
        case shrink
    }

    public enum MoveFocus: String, Equatable, Sendable {
        case follow
        case stay
    }

    case focus(FocusDirection)
    case focusPrevious
    case focusBack
    case focusForward
    case focusManaged
    case focusUnmanaged
    case focusId(Int32)
    case swap(Direction)
    case center
    case resize(ResizeDirection)
    case resizeVertical(ResizeDirection)
    case resizeStep(ResizeDirection)
    case resizeVerticalStep(ResizeDirection)
    case maximize
    case manage
    case floatId(Int32)
    case equalize
    case balance
    case stack(Side)
    case unstack(Side)
    case consume
    case expel
    case toNextDisplay(MoveFocus)
    case toDisplay(UInt32, MoveFocus)
    case focusDisplay(CompassDirection)
    case moveToDisplay(CompassDirection)
    case focusEdge(Side)
    case moveEdge(Side)
    case raiseFloating
    case toggleFloatingLayer
    case snap
    case copyRule
    case virtual(Direction)
    /// Zero-based desktop index (`1` on the CLI encodes as `0`), as in `virtualMoveNumber`.
    case virtualNumber(UInt32)
    case virtualAdd
    case virtualClose
    case virtualMove(Direction, MoveFocus)
    case virtualMoveNumber(UInt32, MoveFocus)
}

enum EngineRequest: Equatable, Sendable {
    case focusWindow(id: Int32)
    case floatWindow(id: Int32)
    case window(EngineWindowOperation)
    case overview
}

protocol EngineTransport: Sendable {
    func queryState(timeout: Duration) async throws -> EngineQueryState
    func send(_ request: EngineRequest, timeout: Duration) async throws
    func openEventStream() -> AsyncStream<MiriDockEngineEvent>
    func openCLISubscribeStream() -> AsyncThrowingStream<EngineSubscribeEvent, any Error>
}

extension EngineTransport {
    func openCLISubscribeStream() -> AsyncThrowingStream<EngineSubscribeEvent, any Error> {
        AsyncThrowingStream { continuation in
            // Not interface text
            continuation.finish(
                throwing: EngineClientError.transportFailed("CLI event streaming not supported."))
        }
    }
}

/// Typed client for `miri-engine` IPC queries, window commands, and event subscriptions.
public struct EngineClient: Sendable {
    static let defaultRequestTimeout: Duration = .seconds(1)
    static let defaultSubscribeInitialBackoff: Duration = .milliseconds(250)
    static let defaultSubscribeMaxBackoff: Duration = .seconds(1)
    static let defaultSubscribeHealthyDuration: Duration = .seconds(1)

    private let transport: any EngineTransport
    private let requestTimeout: Duration
    private let subscribeInitialBackoff: Duration
    private let subscribeMaxBackoff: Duration
    private let subscribeHealthyDuration: Duration
    private let now: @Sendable () -> ContinuousClock.Instant
    private let sleep: @Sendable (Duration) async -> Void

    init(
        transport: any EngineTransport,
        requestTimeout: Duration = defaultRequestTimeout,
        subscribeInitialBackoff: Duration = defaultSubscribeInitialBackoff,
        subscribeMaxBackoff: Duration = defaultSubscribeMaxBackoff,
        subscribeHealthyDuration: Duration = defaultSubscribeHealthyDuration,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now },
        sleep: @escaping @Sendable (Duration) async -> Void = { duration in
            try? await Task.sleep(for: duration)
        }
    ) {
        self.transport = transport
        self.requestTimeout = requestTimeout
        self.subscribeInitialBackoff = subscribeInitialBackoff
        self.subscribeMaxBackoff = subscribeMaxBackoff
        self.subscribeHealthyDuration = subscribeHealthyDuration
        self.now = now
        self.sleep = sleep
    }

    public func queryState() async throws -> EngineQueryState {
        try await transport.queryState(timeout: requestTimeout)
    }

    public func queryState(timeout: Duration) async throws -> EngineQueryState {
        try await transport.queryState(timeout: timeout)
    }

    public func focusWindow(id: Int32) async throws {
        try await transport.send(.focusWindow(id: id), timeout: requestTimeout)
    }

    public func floatWindow(id: UInt32) async throws {
        guard let targetId = Int32(exactly: id), targetId > 0 else {
            // Not interface text
            throw EngineClientError.transportFailed("Invalid window id: \(id)")
        }
        try await transport.send(.floatWindow(id: targetId), timeout: requestTimeout)
    }

    public func sendWindowOperation(_ operation: EngineWindowOperation) async throws {
        try await transport.send(.window(operation), timeout: requestTimeout)
    }

    /// Opens a single typed engine event stream without auto-reconnecting, failing immediately
    /// if the engine Mach service is unavailable. Used by `miri subscribe`.
    public func subscribeCLIEvents() -> AsyncThrowingStream<EngineSubscribeEvent, any Error> {
        transport.openCLISubscribeStream()
    }

    /// Opens the window overview, or closes an open one.
    public func toggleOverview() async throws {
        try await transport.send(.overview, timeout: requestTimeout)
    }

    /// Streams decoded engine state events, reconnecting with bounded exponential backoff until cancelled.
    public func subscribeEvents(
        onDisconnect: (@Sendable () -> Void)? = nil
    ) -> AsyncStream<MiriDockEngineEvent> {
        let transport = self.transport
        let initialBackoff = self.subscribeInitialBackoff
        let maxBackoff = self.subscribeMaxBackoff
        let healthyDuration = self.subscribeHealthyDuration
        let now = self.now
        let sleep = self.sleep
        return AsyncStream { continuation in
            let task = Task {
                var backoff = initialBackoff
                while !Task.isCancelled {
                    let openedAt = now()
                    var receivedEvent = false
                    let events = transport.openEventStream()
                    for await event in events {
                        if Task.isCancelled { break }
                        receivedEvent = true
                        backoff = initialBackoff
                        continuation.yield(event)
                    }
                    if Task.isCancelled { break }
                    onDisconnect?()
                    let stayedHealthy = receivedEvent || (now() - openedAt) >= healthyDuration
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
