import Darwin
import Dispatch
import Foundation
import Synchronization
import os

@_silgen_name("bootstrap_look_up")
private func miriBootstrapLookUp(
    _ bp: mach_port_t,
    _ serviceName: UnsafePointer<CChar>,
    _ sp: UnsafeMutablePointer<mach_port_t>
) -> kern_return_t

private let machEngineRequestQueue = DispatchQueue(
    label: "io.github.samanyudas.miri.mach-request", qos: .userInitiated, attributes: .concurrent)

extension EngineClient {
    public init(machService: String) {
        self.init(transport: MachEngineTransport(serviceName: machService))
    }
}

/// Direct Mach-port client for `miri-engine` speaking Paneru's `async-mach-ports` + `MessagePack` protocol.
/// Avoids spawning a helper subprocess on every query, window command, and event subscription.
final class MachEngineTransport: EngineTransport, Sendable {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? AppIdentity.releaseBundleID,
        category: "MachEngineTransport")

    private let serviceName: String
    private let fixedServicePort: mach_port_t?
    private let onEventDecodeFailure: (@Sendable (EngineClientError) -> Void)?
    private let cachedPort = Mutex<mach_port_t>(mach_port_t(MACH_PORT_NULL))

    init(serviceName: String) {
        self.serviceName = serviceName
        self.fixedServicePort = nil
        self.onEventDecodeFailure = nil
    }

    /// Internal seam for unit tests driving a real in-process Mach receive port without touching launchd's bootstrap namespace.
    init(
        fixedServicePort: mach_port_t,
        onEventDecodeFailure: (@Sendable (EngineClientError) -> Void)? = nil
    ) {
        self.serviceName = ""
        self.fixedServicePort = fixedServicePort
        self.onEventDecodeFailure = onEventDecodeFailure
    }

    deinit {
        let port = cachedPort.withLock { current -> mach_port_t in
            let old = current
            current = mach_port_t(MACH_PORT_NULL)
            return old
        }
        if port != mach_port_t(MACH_PORT_NULL) {
            mach_port_deallocate(mach_task_self_, port)
        }
    }

    func queryState(timeout: Duration) async throws -> EngineQueryState {
        let timeoutMs = machTimeoutMilliseconds(from: timeout)
        let runner = MachRequestRunner(
            transport: self, payload: PaneruWire.queryStatePayload, timeout: timeout, timeoutMs: timeoutMs)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                runner.start(continuation: continuation)
            }
        } onCancel: {
            runner.cancel()
        }
    }

    func send(_ request: EngineRequest, timeout: Duration) async throws {
        let payload = try PaneruWire.encodeRequest(request)
        let timeoutMs = machTimeoutMilliseconds(from: timeout)
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            machEngineRequestQueue.async {
                do {
                    try self.sendWithRetry(
                        payload: payload, replyPort: nil, carryPort: nil, timeoutMs: timeoutMs)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func openEventStream() -> AsyncStream<MiriDockEngineEvent> {
        AsyncStream { continuation in
            let session = MachSubscriptionSession<MiriDockEngineEvent>(
                transport: self,
                failOnDisconnect: false,
                decode: { try PaneruWire.decodeSubscribeEvent($0) },
                yield: { continuation.yield($0) },
                finish: { _ in continuation.finish() })
            continuation.onTermination = { _ in
                session.stop()
            }
            session.start()
        }
    }

    func openCLISubscribeStream() -> AsyncThrowingStream<EngineSubscribeEvent, any Error> {
        AsyncThrowingStream { continuation in
            let session = MachSubscriptionSession<EngineSubscribeEvent>(
                transport: self,
                failOnDisconnect: true,
                decode: PaneruWire.decodeCLISubscribeEvent,
                yield: { continuation.yield($0) },
                finish: { error in
                    if let error {
                        continuation.finish(throwing: error)
                    } else {
                        continuation.finish()
                    }
                })
            continuation.onTermination = { _ in
                session.stop()
            }
            session.start()
        }
    }

    /// Borrows a retained send right to the engine's Mach service port; caller MUST `mach_port_deallocate` it.
    private func borrowServicePort(forceRefresh: Bool) throws -> mach_port_t {
        let selfTask = mach_task_self_
        if let fixed = fixedServicePort {
            let kr = mach_port_mod_refs(selfTask, fixed, MACH_PORT_RIGHT_SEND, 1)
            guard kr == KERN_SUCCESS else {
                throw EngineClientError.transportFailed("Invalid Mach service port (\(kr))")
            }
            return fixed
        }

        if !forceRefresh {
            let existing: mach_port_t? = cachedPort.withLock { current in
                guard current != mach_port_t(MACH_PORT_NULL) else { return nil }
                if mach_port_mod_refs(selfTask, current, MACH_PORT_RIGHT_SEND, 1) == KERN_SUCCESS {
                    return current
                }
                mach_port_deallocate(selfTask, current)
                current = mach_port_t(MACH_PORT_NULL)
                return nil
            }
            if let existing {
                return existing
            }
        }

        var taskBootstrap = mach_port_t(MACH_PORT_NULL)
        let bpKr = task_get_special_port(selfTask, TASK_BOOTSTRAP_PORT, &taskBootstrap)
        guard bpKr == KERN_SUCCESS, taskBootstrap != mach_port_t(MACH_PORT_NULL) else {
            throw EngineClientError.transportFailed("Failed to read task bootstrap port (\(bpKr))")
        }
        defer { mach_port_deallocate(selfTask, taskBootstrap) }

        var lookedUp = mach_port_t(MACH_PORT_NULL)
        let kr = serviceName.withCString { cName in
            miriBootstrapLookUp(taskBootstrap, cName, &lookedUp)
        }
        guard kr == KERN_SUCCESS, lookedUp != mach_port_t(MACH_PORT_NULL) else {
            throw EngineClientError.transportFailed("Engine Mach service '\(serviceName)' unavailable (\(kr))")
        }

        let refKr = mach_port_mod_refs(selfTask, lookedUp, MACH_PORT_RIGHT_SEND, 1)
        guard refKr == KERN_SUCCESS else {
            mach_port_deallocate(selfTask, lookedUp)
            throw EngineClientError.transportFailed("Failed to retain Mach service port (\(refKr))")
        }

        let evicted = cachedPort.withLock { current -> mach_port_t in
            let old = current
            current = lookedUp
            return old
        }
        if evicted != mach_port_t(MACH_PORT_NULL) {
            mach_port_deallocate(selfTask, evicted)
        }
        return lookedUp
    }

    private func invalidateCachedPort(_ stale: mach_port_t) {
        guard fixedServicePort == nil else { return }
        let evicted = cachedPort.withLock { current -> mach_port_t in
            guard current == stale else { return mach_port_t(MACH_PORT_NULL) }
            current = mach_port_t(MACH_PORT_NULL)
            return stale
        }
        if evicted != mach_port_t(MACH_PORT_NULL) {
            mach_port_deallocate(mach_task_self_, evicted)
        }
    }

    /// Sends one `async-mach-ports` complex OOL message, transparently re-looking up the bootstrap name once
    /// if a cached send right became stale after an engine restart.
    fileprivate func sendWithRetry(
        payload: Data,
        replyPort: mach_port_name_t?,
        carryPort: mach_port_name_t?,
        timeoutMs: mach_msg_timeout_t
    ) throws {
        var attempt = 0
        while true {
            let servicePort = try borrowServicePort(forceRefresh: attempt > 0)
            defer { mach_port_deallocate(mach_task_self_, servicePort) }

            let rc = machSendOolMessage(
                destination: servicePort,
                payload: payload,
                replyPort: replyPort,
                carryPort: carryPort,
                timeoutMs: timeoutMs)
            if rc == KERN_SUCCESS {
                return
            }
            if rc == MACH_SEND_TIMED_OUT {
                throw EngineClientError.timedOut
            }
            if rc == MACH_SEND_INVALID_DEST, fixedServicePort == nil, attempt == 0 {
                invalidateCachedPort(servicePort)
                attempt += 1
                continue
            }
            throw EngineClientError.transportFailed("Mach send failed (\(rc))")
        }
    }

    fileprivate func reportEventDecodeFailure(_ error: EngineClientError, payloadByteCount: Int? = nil) {
        if case .transportFailed = error {
            Self.logger.error(
                "Failed to receive engine event: \(String(describing: error), privacy: .public)"
            )
        } else if let payloadByteCount {
            Self.logger.error(
                "Dropped malformed engine event (\(payloadByteCount) bytes): \(String(describing: error), privacy: .public)"
            )
        } else {
            Self.logger.error(
                "Dropped malformed engine event packet: \(String(describing: error), privacy: .public)"
            )
        }
        onEventDecodeFailure?(error)
    }
}

// MARK: - Low-level Mach wire framing matching `async-mach-ports` (`msg.rs`)

private let machHeaderSize = MemoryLayout<mach_msg_header_t>.size  // 24
private let machBodySize = MemoryLayout<mach_msg_body_t>.size  // 4
private let machOolSize = MemoryLayout<mach_msg_ool_descriptor_t>.size  // 16
private let machPortDescSize = MemoryLayout<mach_msg_port_descriptor_t>.size  // 12
private let machOolMsgSize = machHeaderSize + machBodySize + machOolSize  // 44
private let machOolPortMsgSize = machOolMsgSize + machPortDescSize  // 56
private let machRecvBufferBytes = 256

private enum MachReceiveResult<Value> {
    case message(Value)
    case wouldBlock
    case peerGone
    case failed(EngineClientError, payloadByteCount: Int?)
}

private func machTimeoutMilliseconds(from duration: Duration) -> mach_msg_timeout_t {
    let (seconds, attoseconds) = duration.components
    let millis = seconds * 1_000 + attoseconds / 1_000_000_000_000_000
    let clamped = max(1, min(millis, Int64(UInt32.max)))
    return mach_msg_timeout_t(clamped)
}

private func machDispatchInterval(from duration: Duration) -> DispatchTimeInterval {
    let (seconds, attoseconds) = duration.components
    let nanos = seconds * 1_000_000_000 + attoseconds / 1_000_000_000
    return .nanoseconds(Int(max(1, min(nanos, Int64(Int.max)))))
}

private func machSendOolMessage(
    destination: mach_port_t,
    payload: Data,
    replyPort: mach_port_name_t?,
    carryPort: mach_port_name_t?,
    timeoutMs: mach_msg_timeout_t
) -> mach_msg_return_t {
    let totalSize = carryPort != nil ? machOolPortMsgSize : machOolMsgSize
    var sendBuffer = [UInt8](repeating: 0, count: totalSize)
    var localBits: UInt32 = 0
    if replyPort != nil {
        localBits = UInt32(MACH_MSG_TYPE_MAKE_SEND_ONCE) << 8
    }

    return payload.withUnsafeBytes { rawPayload in
        sendBuffer.withUnsafeMutableBytes { buf in
            guard let base = buf.baseAddress else { return KERN_FAILURE }
            var header = mach_msg_header_t()
            header.msgh_bits = UInt32(MACH_MSGH_BITS_COMPLEX) | UInt32(MACH_MSG_TYPE_COPY_SEND) | localBits
            header.msgh_size = mach_msg_size_t(totalSize)
            header.msgh_remote_port = destination
            header.msgh_local_port = replyPort ?? mach_port_t(MACH_PORT_NULL)
            header.msgh_voucher_port = mach_port_t(MACH_PORT_NULL)
            header.msgh_id = 0
            buf.storeBytes(of: header, toByteOffset: 0, as: mach_msg_header_t.self)

            let body = mach_msg_body_t(msgh_descriptor_count: carryPort != nil ? 2 : 1)
            buf.storeBytes(of: body, toByteOffset: machHeaderSize, as: mach_msg_body_t.self)

            var ool = mach_msg_ool_descriptor_t()
            ool.address = UnsafeMutableRawPointer(mutating: rawPayload.baseAddress)
            ool.deallocate = 0
            ool.copy = mach_msg_copy_options_t(MACH_MSG_VIRTUAL_COPY)
            ool.pad1 = 0
            ool.type = mach_msg_descriptor_type_t(MACH_MSG_OOL_DESCRIPTOR)
            ool.size = mach_msg_size_t(rawPayload.count)
            withUnsafeBytes(of: ool) { oolBytes in
                if let src = oolBytes.baseAddress {
                    base.advanced(by: machHeaderSize + machBodySize).copyMemory(from: src, byteCount: machOolSize)
                }
            }

            if let carryPort {
                var portDesc = mach_msg_port_descriptor_t()
                portDesc.name = carryPort
                portDesc.pad1 = 0
                portDesc.pad2 = 0
                portDesc.disposition = mach_msg_type_name_t(MACH_MSG_TYPE_MAKE_SEND)
                portDesc.type = mach_msg_descriptor_type_t(MACH_MSG_PORT_DESCRIPTOR)
                withUnsafeBytes(of: portDesc) { portBytes in
                    if let src = portBytes.baseAddress {
                        base.advanced(by: machOolMsgSize).copyMemory(from: src, byteCount: machPortDescSize)
                    }
                }
            }

            return mach_msg(
                base.assumingMemoryBound(to: mach_msg_header_t.self),
                MACH_SEND_MSG | MACH_SEND_TIMEOUT,
                mach_msg_size_t(totalSize),
                0,
                mach_port_name_t(MACH_PORT_NULL),
                timeoutMs,
                mach_port_name_t(MACH_PORT_NULL))
        }
    }
}

private func machTryReceiveOolMessage<Value>(
    from port: mach_port_name_t,
    decode: (UnsafeRawBufferPointer) throws -> Value
) -> MachReceiveResult<Value> {
    var recvBuffer = [UInt64](repeating: 0, count: machRecvBufferBytes / MemoryLayout<UInt64>.size)
    return recvBuffer.withUnsafeMutableBytes { buf in
        guard let base = buf.baseAddress else {
            return .failed(.transportFailed("Failed to allocate Mach receive buffer"), payloadByteCount: nil)
        }
        let headerPtr = base.assumingMemoryBound(to: mach_msg_header_t.self)
        let rc = mach_msg(
            headerPtr,
            MACH_RCV_MSG | MACH_RCV_TIMEOUT,
            0,
            mach_msg_size_t(buf.count),
            port,
            0,
            mach_port_name_t(MACH_PORT_NULL))
        if rc == MACH_RCV_TIMED_OUT {
            return .wouldBlock
        }
        if rc == MACH_RCV_PORT_DIED || rc == MACH_RCV_INVALID_NAME {
            return .peerGone
        }
        guard rc == KERN_SUCCESS else {
            return .failed(.transportFailed("Mach receive failed (\(rc))"), payloadByteCount: nil)
        }

        let header = buf.load(fromByteOffset: 0, as: mach_msg_header_t.self)
        if header.msgh_id == MACH_NOTIFY_SEND_ONCE || header.msgh_id == MACH_NOTIFY_NO_SENDERS {
            return .peerGone
        }
        guard (header.msgh_bits & UInt32(MACH_MSGH_BITS_COMPLEX)) != 0 else {
            if header.msgh_remote_port != mach_port_t(MACH_PORT_NULL) {
                mach_port_deallocate(mach_task_self_, header.msgh_remote_port)
            }
            return .failed(.decodingFailed("Expected complex Mach message"), payloadByteCount: nil)
        }

        let body = buf.load(fromByteOffset: machHeaderSize, as: mach_msg_body_t.self)
        guard body.msgh_descriptor_count == 1 else {
            mach_msg_destroy(headerPtr)
            return .failed(
                .decodingFailed("Unexpected Mach descriptor count \(body.msgh_descriptor_count)"),
                payloadByteCount: nil)
        }

        var ool = mach_msg_ool_descriptor_t()
        withUnsafeMutableBytes(of: &ool) { oolBytes in
            if let dst = oolBytes.baseAddress {
                dst.copyMemory(from: base.advanced(by: machHeaderSize + machBodySize), byteCount: machOolSize)
            }
        }
        guard ool.type == mach_msg_descriptor_type_t(MACH_MSG_OOL_DESCRIPTOR) else {
            mach_msg_destroy(headerPtr)
            return .failed(.decodingFailed("Expected OOL payload descriptor"), payloadByteCount: nil)
        }

        if header.msgh_remote_port != mach_port_t(MACH_PORT_NULL) {
            mach_port_deallocate(mach_task_self_, header.msgh_remote_port)
        }

        let byteCount = Int(ool.size)
        let buffer = UnsafeRawBufferPointer(start: ool.address, count: byteCount)
        defer {
            if let address = ool.address, ool.size > 0 {
                mach_vm_deallocate(
                    mach_task_self_,
                    mach_vm_address_t(UInt(bitPattern: address)),
                    mach_vm_size_t(ool.size))
            }
        }
        do {
            return .message(try decode(buffer))
        } catch let error as EngineClientError {
            return .failed(error, payloadByteCount: byteCount)
        } catch {
            return .failed(.decodingFailed(String(describing: error)), payloadByteCount: byteCount)
        }
    }
}

// MARK: - Non-blocking request/reply runner

private final class MachRequestRunner: Sendable {
    private struct State {
        var continuation: CheckedContinuation<EngineQueryState, any Error>?
        var source: (any DispatchSourceMachReceive)?
        var timer: (any DispatchSourceTimer)?
        var cancelled = false
        var finished = false
    }

    private let transport: MachEngineTransport
    private let payload: Data
    private let timeout: Duration
    private let timeoutMs: mach_msg_timeout_t
    private let state = Mutex(State())

    init(transport: MachEngineTransport, payload: Data, timeout: Duration, timeoutMs: mach_msg_timeout_t) {
        self.transport = transport
        self.payload = payload
        self.timeout = timeout
        self.timeoutMs = timeoutMs
    }

    func start(continuation: CheckedContinuation<EngineQueryState, any Error>) {
        let alreadyCancelled = state.withLock { current -> Bool in
            if current.cancelled {
                current.finished = true
                return true
            }
            current.continuation = continuation
            return false
        }
        if alreadyCancelled {
            continuation.resume(throwing: CancellationError())
            return
        }

        machEngineRequestQueue.async {
            self.sendAndAwaitReply()
        }
    }

    func cancel() {
        let continuation = state.withLock { current -> CheckedContinuation<EngineQueryState, any Error>? in
            current.cancelled = true
            guard !current.finished else { return nil }
            current.finished = true
            let cont = current.continuation
            current.continuation = nil
            current.timer?.cancel()
            current.timer = nil
            current.source?.cancel()
            current.source = nil
            return cont
        }
        continuation?.resume(throwing: CancellationError())
    }

    private func sendAndAwaitReply() {
        if state.withLock({ $0.finished || $0.cancelled }) {
            return
        }

        let selfTask = mach_task_self_
        var replyPort = mach_port_name_t(MACH_PORT_NULL)
        let allocRc = mach_port_allocate(selfTask, MACH_PORT_RIGHT_RECEIVE, &replyPort)
        guard allocRc == KERN_SUCCESS else {
            finish(with: .failure(EngineClientError.transportFailed("Failed to allocate Mach reply port (\(allocRc))")))
            return
        }

        do {
            try transport.sendWithRetry(
                payload: payload, replyPort: replyPort, carryPort: nil, timeoutMs: timeoutMs)
        } catch {
            mach_port_mod_refs(selfTask, replyPort, MACH_PORT_RIGHT_RECEIVE, -1)
            finish(with: .failure(error))
            return
        }

        let source = DispatchSource.makeMachReceiveSource(port: replyPort, queue: machEngineRequestQueue)
        source.setEventHandler { [weak self] in
            self?.handleReceive(port: replyPort)
        }
        source.setCancelHandler {
            mach_port_mod_refs(selfTask, replyPort, MACH_PORT_RIGHT_RECEIVE, -1)
        }

        let timer = DispatchSource.makeTimerSource(queue: machEngineRequestQueue)
        timer.schedule(deadline: .now() + machDispatchInterval(from: timeout))
        timer.setEventHandler { [weak self] in
            self?.finish(with: .failure(EngineClientError.timedOut))
        }

        state.withLock { current in
            if current.finished || current.cancelled {
                timer.cancel()
                timer.resume()
                source.cancel()
                source.resume()
                return
            }
            current.source = source
            current.timer = timer
            source.resume()
            timer.resume()
        }
    }

    private func handleReceive(port: mach_port_name_t) {
        switch machTryReceiveOolMessage(from: port, decode: PaneruWire.decodeQueryState) {
        case .wouldBlock:
            return
        case .peerGone:
            finish(with: .failure(EngineClientError.transportFailed("Engine exited before answering Mach request")))
        case .failed(let error, _):
            finish(with: .failure(error))
        case .message(let state):
            finish(with: .success(state))
        }
    }

    private func finish(with result: Result<EngineQueryState, any Error>) {
        let continuation = state.withLock { current -> CheckedContinuation<EngineQueryState, any Error>? in
            guard !current.finished else { return nil }
            current.finished = true
            let cont = current.continuation
            current.continuation = nil
            current.timer?.cancel()
            current.timer = nil
            current.source?.cancel()
            current.source = nil
            return cont
        }
        continuation?.resume(with: result)
    }
}

// MARK: - Persistent Mach event subscription session (zero subprocesses)

private final class MachSubscriptionSession<Event: Sendable>: Sendable {
    private struct State {
        var source: (any DispatchSourceMachReceive)?
        var stopped = false
    }

    private let transport: MachEngineTransport
    private let failOnDisconnect: Bool
    private let decode: @Sendable (UnsafeRawBufferPointer) throws -> Event?
    private let yield: @Sendable (Event) -> Void
    private let finish: @Sendable ((any Error)?) -> Void
    private let queue = DispatchQueue(label: "io.github.samanyudas.miri.mach-subscribe", qos: .userInitiated)
    private let state = Mutex(State())

    init(
        transport: MachEngineTransport,
        failOnDisconnect: Bool,
        decode: @escaping @Sendable (UnsafeRawBufferPointer) throws -> Event?,
        yield: @escaping @Sendable (Event) -> Void,
        finish: @escaping @Sendable ((any Error)?) -> Void
    ) {
        self.transport = transport
        self.failOnDisconnect = failOnDisconnect
        self.decode = decode
        self.yield = yield
        self.finish = finish
    }

    func start() {
        queue.async {
            self.connectOnQueue()
        }
    }

    func stop(throwing error: (any Error)? = nil) {
        let shouldFinish = state.withLock { current -> Bool in
            guard !current.stopped else { return false }
            current.stopped = true
            current.source?.cancel()
            current.source = nil
            return true
        }
        guard shouldFinish else { return }
        finish(error)
    }

    private func connectOnQueue() {
        if state.withLock({ $0.stopped }) {
            return
        }

        let selfTask = mach_task_self_
        var subPort = mach_port_name_t(MACH_PORT_NULL)
        let allocRc = mach_port_allocate(selfTask, MACH_PORT_RIGHT_RECEIVE, &subPort)
        guard allocRc == KERN_SUCCESS else {
            stop(throwing: EngineClientError.transportFailed("Failed to allocate Mach receive port (\(allocRc))"))
            return
        }

        do {
            try transport.sendWithRetry(
                payload: PaneruWire.subscribePayload,
                replyPort: nil,
                carryPort: subPort,
                timeoutMs: 1_000)
        } catch {
            mach_port_mod_refs(selfTask, subPort, MACH_PORT_RIGHT_RECEIVE, -1)
            stop(throwing: error)
            return
        }

        // Arm NO_SENDERS after the send so the kernel watches the send right we just handed to the engine.
        var previous = mach_port_t(MACH_PORT_NULL)
        let notifyRc = mach_port_request_notification(
            selfTask,
            subPort,
            MACH_NOTIFY_NO_SENDERS,
            1,
            subPort,
            mach_msg_type_name_t(MACH_MSG_TYPE_MAKE_SEND_ONCE),
            &previous)
        if previous != mach_port_t(MACH_PORT_NULL) {
            mach_port_deallocate(selfTask, previous)
        }
        guard notifyRc == KERN_SUCCESS else {
            mach_port_mod_refs(selfTask, subPort, MACH_PORT_RIGHT_RECEIVE, -1)
            stop(throwing: EngineClientError.transportFailed("Failed to arm Mach notification (\(notifyRc))"))
            return
        }

        let source = DispatchSource.makeMachReceiveSource(port: subPort, queue: queue)
        source.setEventHandler { [weak self] in
            self?.drainEvents(port: subPort)
        }
        source.setCancelHandler {
            mach_port_mod_refs(selfTask, subPort, MACH_PORT_RIGHT_RECEIVE, -1)
        }

        state.withLock { current in
            if current.stopped {
                source.cancel()
                source.resume()
            } else {
                current.source = source
                source.resume()
            }
        }
    }

    private func drainEvents(port: mach_port_name_t) {
        while !state.withLock({ $0.stopped }) {
            switch machTryReceiveOolMessage(from: port, decode: decode) {
            case .wouldBlock:
                return
            case .peerGone:
                stop(
                    throwing: failOnDisconnect
                        ? EngineClientError.transportFailed("Miri stopped managing windows.") : nil)
                return
            case .failed(let error, let payloadByteCount):
                if !state.withLock({ $0.stopped }) {
                    // Surface malformed packet errors while keeping the subscription live.
                    transport.reportEventDecodeFailure(error, payloadByteCount: payloadByteCount)
                }
                if case .transportFailed = error {
                    if failOnDisconnect {
                        stop(throwing: error)
                    }
                    return
                }
                continue
            case .message(let maybeEvent):
                if let event = maybeEvent {
                    yield(event)
                }
            }
        }
    }
}

/// Wire encoding and decoding for Paneru's `Request`, `Response`, and `StateEvent` MessagePack messages.
enum PaneruWire {
    private static let queryTag = "Query"
    private static let commandTag = "Command"
    private static let subscribeTag = "Subscribe"

    private enum SubscribeEventTag {
        case windowFocused
        case onScreenChanged
        case cheatSheetHold
        case desktopsChanged
        case other
    }

    private enum CLISubscribeEventTag {
        case windowFocused
        case onScreenChanged
        case windowsChanged
        case virtualWorkspaceChanged
        case windowTitleChanged
        case displayChanged
        case ignored
    }

    static let queryStatePayload: Data = MessagePack.encode(.map([.init(.string(queryTag), .string("state"))]))
    static let subscribePayload: Data = MessagePack.encode(.string(subscribeTag))

    static func encodeRequest(_ request: EngineRequest) throws -> Data {
        switch request {
        case .focusWindow(let id):
            try encodeWindowOperation(.focusId(id))
        case .floatWindow(let id):
            try encodeWindowOperation(.floatId(id))
        case .window(let operation):
            try encodeWindowOperation(operation)
        case .overview:
            MessagePack.encode(.map([.init(.string(commandTag), .string("overview"))]))
        }
    }

    private static func encodeWindowOperation(_ operation: EngineWindowOperation) throws -> Data {
        let encodedOperation: MessagePackValue =
            switch operation {
            case .focus(let direction):
                .map([.init(.string("focus"), encodeFocusDirection(direction))])
            case .focusPrevious:
                .string("focus_previous")
            case .focusBack:
                .string("focus_back")
            case .focusForward:
                .string("focus_forward")
            case .focusManaged:
                .string("focus_managed")
            case .focusUnmanaged:
                .string("focus_unmanaged")
            case .focusId(let id):
                try encodeWindowIdOperation(key: "focus_id", id: id)
            case .swap(let direction):
                .map([.init(.string("swap"), .string(direction.rawValue))])
            case .center:
                .string("center")
            case .resize(let direction):
                .map([.init(.string("resize"), .string(direction.rawValue))])
            case .resizeVertical(let direction):
                .map([.init(.string("resize_vertical"), .string(direction.rawValue))])
            case .resizeStep(let direction):
                .map([.init(.string("resize_step"), .string(direction.rawValue))])
            case .resizeVerticalStep(let direction):
                .map([.init(.string("resize_vertical_step"), .string(direction.rawValue))])
            case .maximize:
                .string("maximize")
            case .manage:
                .string("manage")
            case .floatId(let id):
                try encodeWindowIdOperation(key: "float_id", id: id)
            case .equalize:
                .string("equalize")
            case .balance:
                .string("balance")
            case .stack(let side):
                .map([.init(.string("stack"), .string(side.rawValue))])
            case .unstack(let side):
                .map([.init(.string("unstack"), .string(side.rawValue))])
            case .consume:
                .string("consume")
            case .expel:
                .string("expel")
            case .toNextDisplay(let moveFocus):
                .map([.init(.string("to_next_display"), .string(moveFocus.rawValue))])
            case .toDisplay(let displayId, let moveFocus):
                .map([
                    .init(.string("to_display"), .array([.uint(UInt64(displayId)), .string(moveFocus.rawValue)]))
                ])
            case .focusDisplay(let direction):
                .map([.init(.string("focus_display"), .string(direction.rawValue))])
            case .moveToDisplay(let direction):
                .map([.init(.string("move_to_display"), .string(direction.rawValue))])
            case .focusEdge(let side):
                .map([.init(.string("focus_edge"), .array([.string(side.rawValue), .string("display")]))])
            case .moveEdge(let side):
                .map([.init(.string("move_edge"), .array([.string(side.rawValue), .string("display")]))])
            case .raiseFloating:
                .string("raise_floating")
            case .toggleFloatingLayer:
                .string("toggle_floating_layer")
            case .snap:
                .string("snap")
            case .copyRule:
                .string("copy_rule")
            case .virtual(let direction):
                .map([.init(.string("virtual"), .string(direction.rawValue))])
            case .virtualNumber(let index):
                .map([.init(.string("virtual_number"), .uint(UInt64(index)))])
            case .virtualAdd:
                .string("virtual_add")
            case .virtualClose:
                .string("virtual_close")
            case .virtualMove(let direction, let moveFocus):
                .map([
                    .init(.string("virtual_move"), .array([.string(direction.rawValue), .string(moveFocus.rawValue)]))
                ])
            case .virtualMoveNumber(let index, let moveFocus):
                .map([
                    .init(.string("virtual_move_number"), .array([.uint(UInt64(index)), .string(moveFocus.rawValue)]))
                ])
            }
        return MessagePack.encode(
            .map([.init(.string(commandTag), .map([.init(.string("window"), encodedOperation)]))]))
    }

    private static func encodeWindowIdOperation(key: String, id: Int32) throws -> MessagePackValue {
        guard id > 0 else {
            throw EngineClientError.transportFailed("Invalid window id: \(id)")
        }
        return .map([.init(.string(key), .int(Int64(id)))])
    }

    private static func encodeFocusDirection(_ direction: EngineWindowOperation.FocusDirection) -> MessagePackValue {
        switch direction {
        case .north:
            return .string("north")
        case .south:
            return .string("south")
        case .west:
            return .string("west")
        case .east:
            return .string("east")
        case .first:
            return .string("first")
        case .last:
            return .string("last")
        case .nth(let zeroBasedIndex):
            return .map([.init(.string("nth"), .uint(zeroBasedIndex))])
        }
    }

    static func decodeQueryState(_ payload: Data) throws -> EngineQueryState {
        try payload.withUnsafeBytes { try decodeQueryState($0) }
    }

    static func decodeQueryState(_ buffer: UnsafeRawBufferPointer) throws -> EngineQueryState {
        do {
            var reader = MessagePackReader(buffer)
            let marker = try reader.peekByte()
            guard MessagePackReader.isMapMarker(marker) else {
                try reader.skipValue(depth: 0, requireJSONCompatible: false)
                if reader.remaining > 0 {
                    throw MessagePackError.trailingBytes(reader.remaining)
                }
                throw EngineClientError.decodingFailed("Unexpected Mach response payload")
            }

            let rootCount = try reader.readMapCount(depth: 0)
            var errorMessage: String?
            var decodedState: EngineQueryState?

            for _ in 0..<rootCount {
                guard let key = try reader.readOptionalStringKeySlice(depth: 1) else {
                    try reader.skipValue(depth: 1, requireJSONCompatible: false)
                    continue
                }
                if key.count == 5, MessagePackReader.equalsASCII(key, "Error") {
                    if errorMessage == nil, MessagePackReader.isStringMarker(try reader.peekByte()) {
                        errorMessage = try reader.readString()
                    } else {
                        try reader.skipValue(depth: 1, requireJSONCompatible: false)
                    }
                } else if key.count == 5, MessagePackReader.equalsASCII(key, "Query"),
                    decodedState == nil, errorMessage == nil
                {
                    if MessagePackReader.isMapMarker(try reader.peekByte()) {
                        let queryCount = try reader.readMapCount(depth: 1)
                        for _ in 0..<queryCount {
                            guard let queryKey = try reader.readOptionalStringKeySlice(depth: 2) else {
                                try reader.skipValue(depth: 2, requireJSONCompatible: false)
                                continue
                            }
                            if queryKey.count == 5, MessagePackReader.equalsASCII(queryKey, "State"),
                                decodedState == nil
                            {
                                decodedState = try EngineQueryState.decode(from: &reader, depth: 2)
                            } else {
                                guard MessagePackReader.isValidUTF8(queryKey) else {
                                    throw MessagePackError.invalidUTF8
                                }
                                try reader.skipValue(depth: 2, requireJSONCompatible: false)
                            }
                        }
                    } else {
                        try reader.skipValue(depth: 1, requireJSONCompatible: false)
                    }
                } else {
                    guard MessagePackReader.isValidUTF8(key) else {
                        throw MessagePackError.invalidUTF8
                    }
                    try reader.skipValue(depth: 1, requireJSONCompatible: false)
                }
            }

            if reader.remaining > 0 {
                throw MessagePackError.trailingBytes(reader.remaining)
            }
            if let errorMessage {
                throw EngineClientError.transportFailed(errorMessage)
            }
            guard let decodedState else {
                throw EngineClientError.decodingFailed("Unexpected Mach response payload")
            }
            return decodedState
        } catch let error as EngineClientError {
            throw error
        } catch let error as MessagePackError {
            throw EngineClientError.decodingFailed("Invalid MessagePack response: \(error)")
        } catch {
            throw EngineClientError.decodingFailed("Failed to decode state payload: \(error)")
        }
    }

    private static func decodeStateEventEnvelope<Tag, Event>(
        _ buffer: UnsafeRawBufferPointer,
        classifyTag: (UnsafeRawBufferPointer) throws -> Tag,
        bareEvent: (Tag) -> Event,
        decodeMapFields: (Tag, inout MessagePackReader, Int) throws -> Event
    ) throws -> Event {
        do {
            var reader = MessagePackReader(buffer)
            let marker = try reader.peekByte()
            let event: Event

            if MessagePackReader.isStringMarker(marker) {
                let tag = try reader.readStringSlice()
                event = bareEvent(try classifyTag(tag))
            } else if MessagePackReader.isMapMarker(marker) {
                let count = try reader.readMapCount(depth: 0)
                guard count == 1 else {
                    for _ in 0..<count {
                        try reader.skipValue(depth: 1, requireJSONCompatible: false)
                        try reader.skipValue(depth: 1, requireJSONCompatible: false)
                    }
                    if reader.remaining > 0 {
                        throw MessagePackError.trailingBytes(reader.remaining)
                    }
                    throw EngineClientError.decodingFailed("Unexpected StateEvent wire shape")
                }

                let keyMarker = try reader.peekByte()
                guard MessagePackReader.isStringMarker(keyMarker) else {
                    try reader.skipValue(depth: 1, requireJSONCompatible: false)
                    try reader.skipValue(depth: 1, requireJSONCompatible: false)
                    if reader.remaining > 0 {
                        throw MessagePackError.trailingBytes(reader.remaining)
                    }
                    throw EngineClientError.decodingFailed("Non-string StateEvent tag")
                }

                let tagKind = try classifyTag(try reader.readStringSlice())
                let valueMarker = try reader.peekByte()
                if MessagePackReader.isMapMarker(valueMarker) {
                    event = try decodeMapFields(tagKind, &reader, 1)
                } else {
                    try reader.skipValue(depth: 1, requireJSONCompatible: true)
                    event = bareEvent(tagKind)
                }
            } else {
                try reader.skipValue(depth: 0, requireJSONCompatible: false)
                if reader.remaining > 0 {
                    throw MessagePackError.trailingBytes(reader.remaining)
                }
                throw EngineClientError.decodingFailed("Unexpected StateEvent wire shape")
            }

            if reader.remaining > 0 {
                throw MessagePackError.trailingBytes(reader.remaining)
            }
            return event
        } catch let error as EngineClientError {
            throw error
        } catch let error as MessagePackError {
            throw EngineClientError.decodingFailed("Invalid MessagePack event: \(error)")
        } catch {
            throw EngineClientError.decodingFailed("Failed to decode StateEvent payload: \(error)")
        }
    }

    static func decodeSubscribeEvent(_ payload: Data) throws -> MiriDockEngineEvent {
        try payload.withUnsafeBytes { try decodeSubscribeEvent($0) }
    }

    static func decodeSubscribeEvent(_ buffer: UnsafeRawBufferPointer) throws -> MiriDockEngineEvent {
        try decodeStateEventEnvelope(
            buffer,
            classifyTag: { tag in
                if tag.count == 14, MessagePackReader.equalsASCII(tag, "window_focused") {
                    return SubscribeEventTag.windowFocused
                } else if tag.count == 17, MessagePackReader.equalsASCII(tag, "on_screen_changed") {
                    return .onScreenChanged
                } else if tag.count == 16, MessagePackReader.equalsASCII(tag, "cheat_sheet_hold") {
                    return .cheatSheetHold
                } else if MessagePackReader.equalsASCII(tag, "virtual_workspace_changed")
                    || MessagePackReader.equalsASCII(tag, "windows_changed")
                    || MessagePackReader.equalsASCII(tag, "display_changed")
                {
                    return .desktopsChanged
                } else {
                    guard MessagePackReader.isValidUTF8(tag) else { throw MessagePackError.invalidUTF8 }
                    return .other
                }
            },
            bareEvent: { tagKind in
                switch tagKind {
                case .windowFocused: .windowFocused(windowId: nil)
                case .onScreenChanged: .onScreenChanged(focusedWindowId: nil)
                case .cheatSheetHold: .cheatSheetHold(visible: false, shift: false, command: false)
                case .desktopsChanged: .desktopsChanged
                case .other: .layoutChanged
                }
            },
            decodeMapFields: { tagKind, reader, depth in
                try decodeSubscribeEventFields(tag: tagKind, reader: &reader, depth: depth)
            })
    }

    private static func decodeSubscribeEventFields(
        tag: SubscribeEventTag,
        reader: inout MessagePackReader,
        depth: Int
    ) throws -> MiriDockEngineEvent {
        let count = try reader.readMapCount(depth: depth)
        let fieldDepth = depth + 1
        switch tag {
        case .windowFocused:
            var windowId: Int32?
            for _ in 0..<count {
                let key = try reader.readMapKeySlice(depth: fieldDepth)
                if key.count == 9, MessagePackReader.equalsASCII(key, "window_id") {
                    windowId = try reader.consumeNilIfPresent() ? nil : reader.readInteger(Int32.self)
                } else {
                    guard MessagePackReader.isValidUTF8(key) else { throw MessagePackError.invalidUTF8 }
                    try reader.skipValue(depth: fieldDepth, requireJSONCompatible: true)
                }
            }
            return .windowFocused(windowId: windowId)
        case .onScreenChanged:
            var focusedWindowId: Int32?
            for _ in 0..<count {
                let key = try reader.readMapKeySlice(depth: fieldDepth)
                if key.count == 6, MessagePackReader.equalsASCII(key, "active") {
                    focusedWindowId =
                        try reader.consumeNilIfPresent()
                        ? nil : decodeActiveFocusedWindowId(reader: &reader, depth: fieldDepth)
                } else {
                    guard MessagePackReader.isValidUTF8(key) else { throw MessagePackError.invalidUTF8 }
                    try reader.skipValue(depth: fieldDepth, requireJSONCompatible: true)
                }
            }
            return .onScreenChanged(focusedWindowId: focusedWindowId)
        case .cheatSheetHold:
            var visible = false
            var shift = false
            var command = false
            for _ in 0..<count {
                let key = try reader.readMapKeySlice(depth: fieldDepth)
                switch key.count {
                case 5 where MessagePackReader.equalsASCII(key, "shift"):
                    shift = try reader.consumeNilIfPresent() ? false : reader.readBool()
                case 7 where MessagePackReader.equalsASCII(key, "visible"):
                    visible = try reader.consumeNilIfPresent() ? false : reader.readBool()
                case 7 where MessagePackReader.equalsASCII(key, "command"):
                    command = try reader.consumeNilIfPresent() ? false : reader.readBool()
                default:
                    guard MessagePackReader.isValidUTF8(key) else { throw MessagePackError.invalidUTF8 }
                    try reader.skipValue(depth: fieldDepth, requireJSONCompatible: true)
                }
            }
            return .cheatSheetHold(visible: visible, shift: shift, command: command)
        case .desktopsChanged, .other:
            for _ in 0..<count {
                let key = try reader.readMapKeySlice(depth: fieldDepth)
                guard MessagePackReader.isValidUTF8(key) else { throw MessagePackError.invalidUTF8 }
                try reader.skipValue(depth: fieldDepth, requireJSONCompatible: true)
            }
            return tag == .desktopsChanged ? .desktopsChanged : .layoutChanged
        }
    }

    private static func decodeActiveFocusedWindowId(
        reader: inout MessagePackReader,
        depth: Int
    ) throws -> Int32? {
        let count = try reader.readMapCount(depth: depth)
        let fieldDepth = depth + 1
        var focusedWindowId: Int32?
        for _ in 0..<count {
            let key = try reader.readMapKeySlice(depth: fieldDepth)
            if key.count == 17, MessagePackReader.equalsASCII(key, "focused_window_id") {
                focusedWindowId = try reader.consumeNilIfPresent() ? nil : reader.readInteger(Int32.self)
            } else {
                guard MessagePackReader.isValidUTF8(key) else { throw MessagePackError.invalidUTF8 }
                try reader.skipValue(depth: fieldDepth, requireJSONCompatible: true)
            }
        }
        return focusedWindowId
    }

    static func decodeCLISubscribeEvent(_ payload: Data) throws -> EngineSubscribeEvent? {
        try payload.withUnsafeBytes { try decodeCLISubscribeEvent($0) }
    }

    static func decodeCLISubscribeEvent(_ buffer: UnsafeRawBufferPointer) throws -> EngineSubscribeEvent? {
        try decodeStateEventEnvelope(
            buffer,
            classifyTag: classifyCLISubscribeTag,
            bareEvent: { tagKind in
                switch tagKind {
                case .windowFocused: .windowFocused(windowId: nil, bundleId: nil, title: nil)
                case .displayChanged: .displayChanged(displayId: nil)
                case .onScreenChanged, .windowsChanged, .virtualWorkspaceChanged, .windowTitleChanged, .ignored:
                    nil
                }
            },
            decodeMapFields: { tagKind, reader, depth in
                try decodeCLISubscribeEventFields(tag: tagKind, reader: &reader, depth: depth)
            })
    }

    private static func classifyCLISubscribeTag(_ tag: UnsafeRawBufferPointer) throws -> CLISubscribeEventTag {
        switch tag.count {
        case 14 where MessagePackReader.equalsASCII(tag, "window_focused"):
            return .windowFocused
        case 15 where MessagePackReader.equalsASCII(tag, "windows_changed"):
            return .windowsChanged
        case 15 where MessagePackReader.equalsASCII(tag, "display_changed"):
            return .displayChanged
        case 16 where MessagePackReader.equalsASCII(tag, "cheat_sheet_hold"):
            return .ignored
        case 17 where MessagePackReader.equalsASCII(tag, "on_screen_changed"):
            return .onScreenChanged
        case 20 where MessagePackReader.equalsASCII(tag, "window_title_changed"):
            return .windowTitleChanged
        case 25 where MessagePackReader.equalsASCII(tag, "virtual_workspace_changed"):
            return .virtualWorkspaceChanged
        default:
            guard MessagePackReader.isValidUTF8(tag) else { throw MessagePackError.invalidUTF8 }
            return .ignored
        }
    }

    private static func decodeCLISubscribeEventFields(
        tag: CLISubscribeEventTag,
        reader: inout MessagePackReader,
        depth: Int
    ) throws -> EngineSubscribeEvent? {
        let count = try reader.readMapCount(depth: depth)
        let fieldDepth = depth + 1
        switch tag {
        case .windowFocused:
            var windowId: Int32?
            var bundleId: String?
            var title: String?
            for _ in 0..<count {
                let key = try reader.readMapKeySlice(depth: fieldDepth)
                switch key.count {
                case 5 where MessagePackReader.equalsASCII(key, "title"):
                    title = try reader.consumeNilIfPresent() ? nil : reader.readString()
                case 9 where MessagePackReader.equalsASCII(key, "window_id"):
                    windowId = try reader.consumeNilIfPresent() ? nil : reader.readInteger(Int32.self)
                case 9 where MessagePackReader.equalsASCII(key, "bundle_id"):
                    bundleId = try reader.consumeNilIfPresent() ? nil : reader.readString()
                default:
                    guard MessagePackReader.isValidUTF8(key) else { throw MessagePackError.invalidUTF8 }
                    try reader.skipValue(depth: fieldDepth, requireJSONCompatible: true)
                }
            }
            return .windowFocused(windowId: windowId, bundleId: bundleId, title: title)
        case .onScreenChanged:
            var active: EngineQueryState.Active?
            var windows: [EngineQueryState.Window]?
            for _ in 0..<count {
                let key = try reader.readMapKeySlice(depth: fieldDepth)
                switch key.count {
                case 6 where MessagePackReader.equalsASCII(key, "active"):
                    active =
                        try reader.consumeNilIfPresent()
                        ? nil : EngineQueryState.Active.decode(from: &reader, depth: fieldDepth)
                case 7 where MessagePackReader.equalsASCII(key, "windows"):
                    if try reader.consumeNilIfPresent() {
                        windows = nil
                    } else {
                        let windowCount = try reader.readArrayCount(depth: fieldDepth)
                        var decodedWindows: [EngineQueryState.Window] = []
                        decodedWindows.reserveCapacity(min(windowCount, 256))
                        for _ in 0..<windowCount {
                            decodedWindows.append(
                                try EngineQueryState.Window.decode(from: &reader, depth: fieldDepth + 1))
                        }
                        windows = decodedWindows
                    }
                default:
                    guard MessagePackReader.isValidUTF8(key) else { throw MessagePackError.invalidUTF8 }
                    try reader.skipValue(depth: fieldDepth, requireJSONCompatible: true)
                }
            }
            guard let active, let windows else { return nil }
            return .onScreenChanged(active: active, windows: windows)
        case .windowsChanged:
            var active: EngineQueryState.Active?
            for _ in 0..<count {
                let key = try reader.readMapKeySlice(depth: fieldDepth)
                if key.count == 6, MessagePackReader.equalsASCII(key, "active") {
                    active =
                        try reader.consumeNilIfPresent()
                        ? nil : EngineQueryState.Active.decode(from: &reader, depth: fieldDepth)
                } else {
                    guard MessagePackReader.isValidUTF8(key) else { throw MessagePackError.invalidUTF8 }
                    try reader.skipValue(depth: fieldDepth, requireJSONCompatible: true)
                }
            }
            return active.map(EngineSubscribeEvent.windowsChanged)
        case .virtualWorkspaceChanged:
            var active: EngineQueryState.Active?
            for _ in 0..<count {
                let key = try reader.readMapKeySlice(depth: fieldDepth)
                if key.count == 6, MessagePackReader.equalsASCII(key, "active") {
                    active =
                        try reader.consumeNilIfPresent()
                        ? nil : EngineQueryState.Active.decode(from: &reader, depth: fieldDepth)
                } else {
                    guard MessagePackReader.isValidUTF8(key) else { throw MessagePackError.invalidUTF8 }
                    try reader.skipValue(depth: fieldDepth, requireJSONCompatible: true)
                }
            }
            return active.map(EngineSubscribeEvent.stripChanged)
        case .windowTitleChanged:
            var windowId: Int32?
            var title: String?
            for _ in 0..<count {
                let key = try reader.readMapKeySlice(depth: fieldDepth)
                switch key.count {
                case 5 where MessagePackReader.equalsASCII(key, "title"):
                    title = try reader.consumeNilIfPresent() ? nil : reader.readString()
                case 9 where MessagePackReader.equalsASCII(key, "window_id"):
                    windowId = try reader.consumeNilIfPresent() ? nil : reader.readInteger(Int32.self)
                default:
                    guard MessagePackReader.isValidUTF8(key) else { throw MessagePackError.invalidUTF8 }
                    try reader.skipValue(depth: fieldDepth, requireJSONCompatible: true)
                }
            }
            guard let windowId, let title else { return nil }
            return .windowTitleChanged(windowId: windowId, title: title)
        case .displayChanged:
            var displayId: UInt32?
            for _ in 0..<count {
                let key = try reader.readMapKeySlice(depth: fieldDepth)
                if key.count == 10, MessagePackReader.equalsASCII(key, "display_id") {
                    displayId = try reader.consumeNilIfPresent() ? nil : reader.readInteger(UInt32.self)
                } else {
                    guard MessagePackReader.isValidUTF8(key) else { throw MessagePackError.invalidUTF8 }
                    try reader.skipValue(depth: fieldDepth, requireJSONCompatible: true)
                }
            }
            return .displayChanged(displayId: displayId)
        case .ignored:
            for _ in 0..<count {
                let key = try reader.readMapKeySlice(depth: fieldDepth)
                guard MessagePackReader.isValidUTF8(key) else { throw MessagePackError.invalidUTF8 }
                try reader.skipValue(depth: fieldDepth, requireJSONCompatible: true)
            }
            return nil
        }
    }
}
