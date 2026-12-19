import Foundation

public enum EngineClientError: Error, Equatable, Sendable {
    case timedOut
    case decodingFailed(String)
    case transportFailed(String)
}

enum EngineRequest: Equatable, Sendable {
    case queryState
    case focusWindow(id: Int32)
    case floatWindow(id: Int32)
}

protocol EngineTransport: Sendable {
    func send(_ request: EngineRequest, timeout: Duration) async throws -> Data
    func openEventStream() -> AsyncStream<Data>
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
        let data = try await transport.send(.queryState, timeout: requestTimeout)
        do {
            return try EngineQueryState(json: data)
        } catch {
            throw EngineClientError.decodingFailed(String(describing: error))
        }
    }

    public func focusWindow(id: Int32) async throws {
        _ = try await transport.send(.focusWindow(id: id), timeout: requestTimeout)
    }

    public func floatWindow(id: UInt32) async throws {
        guard let targetId = Int32(exactly: id), targetId > 0 else {
            // Not interface text
            throw EngineClientError.transportFailed("Invalid window id: \(id)")
        }
        _ = try await transport.send(.floatWindow(id: targetId), timeout: requestTimeout)
    }

    /// Streams decoded engine state events, reconnecting with bounded exponential backoff until cancelled.
    public func subscribeEvents() -> AsyncStream<MiriDockEngineEvent> {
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
                    var receivedLine = false
                    let lines = transport.openEventStream()
                    for await line in lines {
                        if Task.isCancelled { break }
                        receivedLine = true
                        backoff = initialBackoff
                        if let event = MiriDockEngineEvent.parse(line: line) {
                            continuation.yield(event)
                        }
                    }
                    if Task.isCancelled { break }
                    let stayedHealthy = receivedLine || (now() - openedAt) >= healthyDuration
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
