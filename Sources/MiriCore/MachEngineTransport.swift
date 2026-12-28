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
        let encoded = try PaneruWire.encodeRequest(request)
        if encoded.expectsReply {
            _ = try await queryState(timeout: timeout)
            return
        }
        let timeoutMs = machTimeoutMilliseconds(from: timeout)
        try Task.checkCancellation()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            machEngineRequestQueue.async {
                do {
                    try self.sendWithRetry(
                        payload: encoded.payload, replyPort: nil, carryPort: nil, timeoutMs: timeoutMs)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func openEventStream() -> AsyncStream<MiriDockEngineEvent> {
        return AsyncStream { continuation in
            let session = MachSubscriptionSession(transport: self, continuation: continuation)
            continuation.onTermination = { _ in
                session.stop()
            }
            session.start()
        }
    }

    func openEventJSONStream() -> AsyncThrowingStream<Data, any Error> {
        return AsyncThrowingStream { continuation in
            let session = MachRawJSONSubscriptionSession(transport: self, continuation: continuation)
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
                // Not interface text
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
            // Not interface text
            throw EngineClientError.transportFailed("Failed to read task bootstrap port (\(bpKr))")
        }
        defer { mach_port_deallocate(selfTask, taskBootstrap) }

        var lookedUp = mach_port_t(MACH_PORT_NULL)
        let kr = serviceName.withCString { cName in
            miriBootstrapLookUp(taskBootstrap, cName, &lookedUp)
        }
        guard kr == KERN_SUCCESS, lookedUp != mach_port_t(MACH_PORT_NULL) else {
            // Not interface text
            throw EngineClientError.transportFailed("Engine Mach service '\(serviceName)' unavailable (\(kr))")
        }

        let refKr = mach_port_mod_refs(selfTask, lookedUp, MACH_PORT_RIGHT_SEND, 1)
        guard refKr == KERN_SUCCESS else {
            mach_port_deallocate(selfTask, lookedUp)
            // Not interface text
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
            // Not interface text
            throw EngineClientError.transportFailed("Mach send failed (\(rc))")
        }
    }

    fileprivate func reportEventDecodeFailure(_ error: EngineClientError, payloadByteCount: Int? = nil) {
        if case .transportFailed = error {
            // Not interface text
            Self.logger.error(
                "Failed to receive engine event: \(String(describing: error), privacy: .public)"
            )
        } else if let payloadByteCount {
            // Not interface text
            Self.logger.error(
                "Dropped malformed engine event (\(payloadByteCount) bytes): \(String(describing: error), privacy: .public)"
            )
        } else {
            // Not interface text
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
            // Not interface text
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
            // Not interface text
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
            // Not interface text
            return .failed(.decodingFailed("Expected complex Mach message"), payloadByteCount: nil)
        }

        let body = buf.load(fromByteOffset: machHeaderSize, as: mach_msg_body_t.self)
        guard body.msgh_descriptor_count == 1 else {
            mach_msg_destroy(headerPtr)
            // Not interface text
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
            // Not interface text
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
            // Not interface text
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
            // Not interface text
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

private final class MachSubscriptionSession: Sendable {
    private struct State {
        var source: (any DispatchSourceMachReceive)?
        var stopped = false
    }

    private let transport: MachEngineTransport
    private let continuation: AsyncStream<MiriDockEngineEvent>.Continuation
    private let queue = DispatchQueue(label: "io.github.samanyudas.miri.mach-subscribe", qos: .userInitiated)
    private let state = Mutex(State())

    init(transport: MachEngineTransport, continuation: AsyncStream<MiriDockEngineEvent>.Continuation) {
        self.transport = transport
        self.continuation = continuation
    }

    func start() {
        queue.async {
            self.connectOnQueue()
        }
    }

    func stop() {
        state.withLock { current in
            guard !current.stopped else { return }
            current.stopped = true
            current.source?.cancel()
            current.source = nil
        }
        continuation.finish()
    }

    private func connectOnQueue() {
        if state.withLock({ $0.stopped }) {
            continuation.finish()
            return
        }

        let selfTask = mach_task_self_
        var subPort = mach_port_name_t(MACH_PORT_NULL)
        let allocRc = mach_port_allocate(selfTask, MACH_PORT_RIGHT_RECEIVE, &subPort)
        guard allocRc == KERN_SUCCESS else {
            continuation.finish()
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
            continuation.finish()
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
            continuation.finish()
            return
        }

        let source = DispatchSource.makeMachReceiveSource(port: subPort, queue: queue)
        source.setEventHandler { [weak self] in
            self?.drainEvents(port: subPort)
        }
        source.setCancelHandler {
            mach_port_mod_refs(selfTask, subPort, MACH_PORT_RIGHT_RECEIVE, -1)
        }

        let stopped = state.withLock { current -> Bool in
            if current.stopped {
                source.cancel()
                source.resume()
                return true
            }
            current.source = source
            source.resume()
            return false
        }
        if stopped {
            continuation.finish()
        }
    }

    private func drainEvents(port: mach_port_name_t) {
        while !state.withLock({ $0.stopped }) {
            switch machTryReceiveOolMessage(from: port, decode: PaneruWire.decodeSubscribeEvent) {
            case .wouldBlock:
                return
            case .peerGone:
                stop()
                return
            case .failed(let error, let payloadByteCount):
                if !state.withLock({ $0.stopped }) {
                    // Surface malformed packet errors while keeping the subscription live.
                    transport.reportEventDecodeFailure(error, payloadByteCount: payloadByteCount)
                }
                if case .transportFailed = error {
                    return
                }
                continue
            case .message(let event):
                continuation.yield(event)
            }
        }
    }
}

private final class MachRawJSONSubscriptionSession: Sendable {
    private struct State {
        var source: (any DispatchSourceMachReceive)?
        var stopped = false
    }

    private let transport: MachEngineTransport
    private let continuation: AsyncThrowingStream<Data, any Error>.Continuation
    private let queue = DispatchQueue(label: "io.github.samanyudas.miri.mach-subscribe-json", qos: .userInitiated)
    private let state = Mutex(State())

    init(transport: MachEngineTransport, continuation: AsyncThrowingStream<Data, any Error>.Continuation) {
        self.transport = transport
        self.continuation = continuation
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
        if let error {
            continuation.finish(throwing: error)
        } else {
            continuation.finish()
        }
    }

    private func connectOnQueue() {
        if state.withLock({ $0.stopped }) {
            return
        }

        let selfTask = mach_task_self_
        var subPort = mach_port_name_t(MACH_PORT_NULL)
        let allocRc = mach_port_allocate(selfTask, MACH_PORT_RIGHT_RECEIVE, &subPort)
        guard allocRc == KERN_SUCCESS else {
            // Not interface text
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
            // Not interface text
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

        let alreadyStopped = state.withLock { current -> Bool in
            if current.stopped {
                source.cancel()
                source.resume()
                return true
            }
            current.source = source
            source.resume()
            return false
        }
        if alreadyStopped {
            return
        }
    }

    private func drainEvents(port: mach_port_name_t) {
        while !state.withLock({ $0.stopped }) {
            let result = machTryReceiveOolMessage(from: port) { buffer in
                try PaneruWire.decodeSubscribeEventJSON(Data(buffer))
            }
            switch result {
            case .wouldBlock:
                return
            case .peerGone:
                // Not interface text
                stop(throwing: EngineClientError.transportFailed("Miri stopped managing windows."))
                return
            case .failed(let error, let payloadByteCount):
                if !state.withLock({ $0.stopped }) {
                    transport.reportEventDecodeFailure(error, payloadByteCount: payloadByteCount)
                }
                if case .transportFailed = error {
                    stop(throwing: error)
                    return
                }
                continue
            case .message(let payload):
                continuation.yield(payload)
            }
        }
    }
}

/// Wire encoding and decoding for Paneru's `Request`, `Response`, and `StateEvent` MessagePack messages.
enum PaneruWire {
    private static let queryTag = "Query"  // Not interface text
    private static let commandTag = "Command"  // Not interface text
    private static let subscribeTag = "Subscribe"  // Not interface text
    private static let stateTag = "State"  // Not interface text
    private static let errorTag = "Error"  // Not interface text

    private enum SubscribeEventTag {
        case windowFocused
        case onScreenChanged
        case cheatSheetHold
        case other
    }

    struct EncodedRequest: Equatable, Sendable {
        let payload: Data
        let expectsReply: Bool
    }

    static let queryStatePayload: Data = MessagePack.encode(.map([.init(.string(queryTag), .string("state"))]))
    static let subscribePayload: Data = MessagePack.encode(.string(subscribeTag))

    static func encodeRequest(_ request: EngineRequest) throws -> EncodedRequest {
        switch request {
        case .queryState:
            return EncodedRequest(payload: queryStatePayload, expectsReply: true)
        case .focusWindow(let id):
            return try encodeWindowOperation(.focusId(id))
        case .floatWindow(let id):
            return try encodeWindowOperation(.floatId(id))
        case .window(let operation):
            return try encodeWindowOperation(operation)
        case .overview:
            let payload = MessagePack.encode(.map([.init(.string(commandTag), .string("overview"))]))
            return EncodedRequest(payload: payload, expectsReply: false)
        }
    }

    private static func encodeWindowOperation(_ operation: EngineWindowOperation) throws -> EncodedRequest {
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
            }
        let payload = MessagePack.encode(
            .map([.init(.string(commandTag), .map([.init(.string("window"), encodedOperation)]))]))
        return EncodedRequest(payload: payload, expectsReply: false)
    }

    private static func encodeWindowIdOperation(key: String, id: Int32) throws -> MessagePackValue {
        guard id > 0 else {
            // Not interface text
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
                // Not interface text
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
                // Not interface text
                if key.count == 5, MessagePackReader.equalsASCII(key, "Error") {
                    if errorMessage == nil, MessagePackReader.isStringMarker(try reader.peekByte()) {
                        errorMessage = try reader.readString()
                    } else {
                        try reader.skipValue(depth: 1, requireJSONCompatible: false)
                    }
                    // Not interface text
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
                            // Not interface text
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
                // Not interface text
                throw EngineClientError.decodingFailed("Unexpected Mach response payload")
            }
            return decodedState
        } catch let error as EngineClientError {
            throw error
        } catch let error as MessagePackError {
            // Not interface text
            throw EngineClientError.decodingFailed("Invalid MessagePack response: \(error)")
        } catch {
            // Not interface text
            throw EngineClientError.decodingFailed("Failed to decode state payload: \(error)")
        }
    }

    static func decodeSubscribeEvent(_ payload: Data) throws -> MiriDockEngineEvent {
        try payload.withUnsafeBytes { try decodeSubscribeEvent($0) }
    }

    static func decodeSubscribeEvent(_ buffer: UnsafeRawBufferPointer) throws -> MiriDockEngineEvent {
        do {
            var reader = MessagePackReader(buffer)
            let marker = try reader.peekByte()
            let event: MiriDockEngineEvent

            if MessagePackReader.isStringMarker(marker) {
                let tag = try reader.readStringSlice()
                if tag.count == 14, MessagePackReader.equalsASCII(tag, "window_focused") {
                    event = .windowFocused(windowId: nil)
                } else if tag.count == 17, MessagePackReader.equalsASCII(tag, "on_screen_changed") {
                    event = .onScreenChanged(focusedWindowId: nil)
                } else if tag.count == 16, MessagePackReader.equalsASCII(tag, "cheat_sheet_hold") {
                    event = .cheatSheetHold(visible: false, shift: false, command: false)
                } else {
                    guard MessagePackReader.isValidUTF8(tag) else { throw MessagePackError.invalidUTF8 }
                    event = .layoutChanged
                }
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
                    // Not interface text
                    throw EngineClientError.decodingFailed("Unexpected StateEvent wire shape")
                }

                let keyMarker = try reader.peekByte()
                guard MessagePackReader.isStringMarker(keyMarker) else {
                    try reader.skipValue(depth: 1, requireJSONCompatible: false)
                    try reader.skipValue(depth: 1, requireJSONCompatible: false)
                    if reader.remaining > 0 {
                        throw MessagePackError.trailingBytes(reader.remaining)
                    }
                    // Not interface text
                    throw EngineClientError.decodingFailed("Non-string StateEvent tag")
                }

                let tag = try reader.readStringSlice()
                let tagKind: SubscribeEventTag
                if tag.count == 14, MessagePackReader.equalsASCII(tag, "window_focused") {
                    tagKind = .windowFocused
                } else if tag.count == 17, MessagePackReader.equalsASCII(tag, "on_screen_changed") {
                    tagKind = .onScreenChanged
                } else if tag.count == 16, MessagePackReader.equalsASCII(tag, "cheat_sheet_hold") {
                    tagKind = .cheatSheetHold
                } else {
                    guard MessagePackReader.isValidUTF8(tag) else { throw MessagePackError.invalidUTF8 }
                    tagKind = .other
                }

                let valueMarker = try reader.peekByte()
                if MessagePackReader.isMapMarker(valueMarker) {
                    event = try decodeSubscribeEventFields(tag: tagKind, reader: &reader, depth: 1)
                } else {
                    try reader.skipValue(depth: 1, requireJSONCompatible: true)
                    event =
                        switch tagKind {
                        case .windowFocused: .windowFocused(windowId: nil)
                        case .onScreenChanged: .onScreenChanged(focusedWindowId: nil)
                        case .cheatSheetHold: .cheatSheetHold(visible: false, shift: false, command: false)
                        case .other: .layoutChanged
                        }
                }
            } else {
                try reader.skipValue(depth: 0, requireJSONCompatible: false)
                if reader.remaining > 0 {
                    throw MessagePackError.trailingBytes(reader.remaining)
                }
                // Not interface text
                throw EngineClientError.decodingFailed("Unexpected StateEvent wire shape")
            }

            if reader.remaining > 0 {
                throw MessagePackError.trailingBytes(reader.remaining)
            }
            return event
        } catch let error as EngineClientError {
            throw error
        } catch let error as MessagePackError {
            // Not interface text
            throw EngineClientError.decodingFailed("Invalid MessagePack event: \(error)")
        } catch {
            // Not interface text
            throw EngineClientError.decodingFailed("Failed to decode StateEvent payload: \(error)")
        }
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
        case .other:
            for _ in 0..<count {
                let key = try reader.readMapKeySlice(depth: fieldDepth)
                guard MessagePackReader.isValidUTF8(key) else { throw MessagePackError.invalidUTF8 }
                try reader.skipValue(depth: fieldDepth, requireJSONCompatible: true)
            }
            return .layoutChanged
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

    static func decodeQueryStateJSON(_ payload: Data) throws -> Data {
        let root: MessagePackValue
        do {
            root = try MessagePack.decode(payload)
        } catch {
            // Not interface text
            throw EngineClientError.decodingFailed("Invalid MessagePack response: \(error)")
        }
        if case .string(let message) = root[errorTag] {
            throw EngineClientError.transportFailed(message)
        }
        guard let query = root[queryTag], let state = query[stateTag] else {
            // Not interface text
            throw EngineClientError.decodingFailed("Unexpected Mach response payload")
        }
        do {
            return try MessagePack.jsonData(from: state)
        } catch {
            // Not interface text
            throw EngineClientError.decodingFailed("Failed to convert state payload: \(error)")
        }
    }

    /// Flattens Paneru's externally tagged `StateEvent` (`{"window_focused": {...}}`) into
    /// `{"event": "window_focused", ...}`, matching `paneru_types::json::flatten_tag`.
    static func decodeSubscribeEventJSON(_ payload: Data) throws -> Data {
        let root: MessagePackValue
        do {
            root = try MessagePack.decode(payload)
        } catch {
            // Not interface text
            throw EngineClientError.decodingFailed("Invalid MessagePack event: \(error)")
        }
        let flattened: MessagePackValue
        switch root {
        case .string(let tag):
            flattened = .map([.init(.string("event"), .string(tag))])
        case .map(let entries) where entries.count == 1:
            guard case .string(let tag) = entries[0].key else {
                // Not interface text
                throw EngineClientError.decodingFailed("Non-string StateEvent tag")
            }
            if case .map(let fields) = entries[0].value {
                flattened = .map([.init(.string("event"), .string(tag))] + fields)
            } else {
                flattened = .map([.init(.string("event"), .string(tag)), .init(.string("value"), entries[0].value)])
            }
        default:
            // Not interface text
            throw EngineClientError.decodingFailed("Unexpected StateEvent wire shape")
        }
        do {
            return try MessagePack.jsonData(from: flattened)
        } catch {
            // Not interface text
            throw EngineClientError.decodingFailed("Failed to convert StateEvent payload: \(error)")
        }
    }
}
