import Darwin
import Foundation
import Synchronization
import Testing

@testable import MiriCore

struct AppControlIPCTests {
    private func makeShortTempDir() throws -> URL {
        // Keep socket path well under sockaddr_un.sun_path (104 bytes).
        let dir = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appending(path: "miri-ipc-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func unixServerAndClientRoundTripConcurrentRequestsAndEnforceOwnerPermissions() async throws {
        let dir = try makeShortTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketPath = dir.appending(path: "app.sock").path

        let handledCount = Mutex(0)
        let server = UnixAppControlServer(socketPath: socketPath) { request in
            handledCount.withLock { $0 += 1 }
            switch request {
            case .status:
                return .success(stdout: "{\"app_running\":true}\n")
            case .settingsSet(let key, let value):
                return .success(stdout: "\(key)=\(value)\n")
            default:
                return .failure(stderr: "unexpected\n")
            }
        }
        try server.start()
        defer { server.stop() }

        // Socket file exists with strict owner-only 0600 permissions.
        var st = stat()
        #expect(Darwin.lstat(socketPath, &st) == 0)
        #expect((st.st_mode & S_IFMT) == S_IFSOCK)
        #expect((st.st_mode & 0o777) == 0o600)

        let client = UnixAppControlClient(socketPath: socketPath)
        let status = try await client.send(.status)
        #expect(status == .success(stdout: "{\"app_running\":true}\n"))

        // Concurrent requests all succeed without frame corruption.
        try await withThrowingTaskGroup(of: AppControlResponse.self) { group in
            for i in 0..<8 {
                group.addTask {
                    try await client.send(.settingsSet(key: "k\(i)", value: String(repeating: "x", count: 1024)))
                }
            }
            var responses: [AppControlResponse] = []
            for try await response in group {
                responses.append(response)
            }
            #expect(responses.count == 8)
            #expect(responses.allSatisfy { $0.exitCode == 0 && $0.stdout.count > 1024 })
        }
        #expect(handledCount.withLock { $0 } == 9)

        // Stop unlinks the owned socket cleanly.
        server.stop()
        #expect(!FileManager.default.fileExists(atPath: socketPath))
    }

    @Test func missingOrStaleSocketReportsAppNotRunningAndServerRecoversStaleSocket() async throws {
        let dir = try makeShortTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketPath = dir.appending(path: "app.sock").path

        let client = UnixAppControlClient(socketPath: socketPath)
        await #expect(throws: AppControlClientError.appNotRunning) {
            _ = try await client.send(.status)
        }

        // Create a stale socket left behind after an abrupt crash (bind, close without unlink).
        let staleFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        #expect(staleFD >= 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            let utf8 = Array(socketPath.utf8)
            for i in 0..<utf8.count { raw[i] = utf8[i] }
            raw[utf8.count] = 0
        }
        let bindRC = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(staleFD, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        #expect(bindRC == 0)
        Darwin.close(staleFD)

        // Client sees ECONNREFUSED as appNotRunning.
        await #expect(throws: AppControlClientError.appNotRunning) {
            _ = try await client.send(.status)
        }

        // Server recovers the stale socket and refuses a second live server on the same path.
        let server1 = UnixAppControlServer(socketPath: socketPath) { _ in .success(stdout: "ok\n") }
        try server1.start()
        defer { server1.stop() }

        let server2 = UnixAppControlServer(socketPath: socketPath) { _ in .success(stdout: "dup\n") }
        #expect(throws: AppControlClientError.self) {
            try server2.start()
        }

        let response = try await client.send(.status)
        #expect(response == .success(stdout: "ok\n"))
    }

    @Test func socketPathUsesSupportDirectoryWhenShortAndFallsBackWhenLong() {
        let shortDir = URL(fileURLWithPath: "/tmp/miri", isDirectory: true)
        let shortPath = AppControlPaths.socketPath(
            supportDirectory: shortDir, bundleID: AppIdentity.developerBundleID)
        #expect(shortPath == "/tmp/miri/app.sock")

        let longSegment = String(repeating: "a", count: 120)
        let longDir = URL(fileURLWithPath: "/tmp/\(longSegment)", isDirectory: true)
        let fallbackPath = AppControlPaths.socketPath(
            supportDirectory: longDir, bundleID: AppIdentity.developerBundleID)
        #expect(fallbackPath != longDir.appending(path: "app.sock").path)
        #expect(fallbackPath.hasSuffix("\(AppIdentity.developerBundleID).app.sock"))
        #expect(fallbackPath.utf8.count <= AppControlPaths.maxSocketPathUTF8Bytes)
    }

    @Test func afterSendRunsStrictlyAfterClientReceivesReplyAndCancelUnblocksFast() async throws {
        let dir = try makeShortTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketPath = dir.appending(path: "app.sock").path

        let afterRan = Mutex(false)
        let server = UnixAppControlServer(
            socketPath: socketPath,
            connectionTimeout: .milliseconds(300),
            dispatchHandler: { request in
                switch request {
                case .quit:
                    return AppControlDispatchResult(
                        .success(stdout: "{\"status\":\"quitting\"}\n"),
                        afterSend: { afterRan.withLock { $0 = true } })
                case .status:
                    try? await Task.sleep(for: .seconds(60))
                    return AppControlDispatchResult(.success(stdout: "late\n"))
                default:
                    return AppControlDispatchResult(.success(stdout: "ok\n"))
                }
            })
        try server.start()
        defer { server.stop() }

        let client = UnixAppControlClient(socketPath: socketPath)
        let quitReply = try await client.send(.quit)
        #expect(quitReply == .success(stdout: "{\"status\":\"quitting\"}\n"))
        // Wait briefly for server's post-close afterSend callback to fire.
        let waitDeadline = ContinuousClock.now + .seconds(30)
        while !afterRan.withLock({ $0 }) && ContinuousClock.now < waitDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(afterRan.withLock { $0 } == true)

        // Cancelling unblocks a waiting request without waiting for its 60 s timeout. The bound is half of that, because
        // a busy CI machine can take seconds to run the cancelled task.
        let started = ContinuousClock.now
        let slowTask = Task {
            try await client.send(.status, timeout: .seconds(60))
        }
        try await Task.sleep(for: .milliseconds(50))
        slowTask.cancel()
        let result = await slowTask.result
        let elapsed = ContinuousClock.now - started
        #expect(elapsed < .seconds(30))
        if case .success = result {
            Issue.record("Expected cancelled request to throw")
        }
    }

    @Test func serverRejectsOversizedPartialAndSlowTrickleFrames() async throws {
        let dir = try makeShortTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketPath = dir.appending(path: "app.sock").path

        let server = UnixAppControlServer(socketPath: socketPath, connectionTimeout: .milliseconds(250)) { _ in
            .success(stdout: "ok\n")
        }
        try server.start()
        defer { server.stop() }

        func connectRaw() throws -> Int32 {
            let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            #expect(fd >= 0)
            var addr = sockaddr_un()
            addr.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &addr.sun_path) { raw in
                let utf8 = Array(socketPath.utf8)
                for i in 0..<utf8.count { raw[i] = utf8[i] }
                raw[utf8.count] = 0
            }
            let rc = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            #expect(rc == 0)
            var noSigPipe: Int32 = 1
            _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            return fd
        }

        // 1. Partial invalid JSON frame followed by EOF returns usage error cleanly.
        let partialFD = try connectRaw()
        defer { Darwin.close(partialFD) }
        let partialBytes = Array("{truncated".utf8)
        _ = partialBytes.withUnsafeBufferPointer { Darwin.write(partialFD, $0.baseAddress, $0.count) }
        _ = Darwin.shutdown(partialFD, SHUT_WR)
        var replyBuf = [UInt8](repeating: 0, count: 4096)
        let partialRead = Darwin.read(partialFD, &replyBuf, replyBuf.count)
        #expect(partialRead > 0)
        let partialText = String(decoding: replyBuf[0..<partialRead], as: UTF8.self)
        #expect(partialText.contains("Unreadable control request"))

        // 2. Oversized frame (> 1 MiB without newline) closes the connection without crashing the server.
        let bigFD = try connectRaw()
        defer { Darwin.close(bigFD) }
        let chunk = [UInt8](repeating: UInt8(ascii: "a"), count: 65_536)
        for _ in 0..<20 {
            let w = chunk.withUnsafeBufferPointer { Darwin.write(bigFD, $0.baseAddress, $0.count) }
            if w <= 0 { break }
        }
        let bigRead = Darwin.read(bigFD, &replyBuf, replyBuf.count)
        #expect(bigRead <= 0)

        // 3. Slow trickle client (sending 1 byte every 50 ms without newline) is evicted after total 250 ms deadline.
        let slowFD = try connectRaw()
        let trickleResult: (evicted: Bool, elapsed: Duration) = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                defer { Darwin.close(slowFD) }
                let start = ContinuousClock.now
                var closedByServer = false
                let oneByte: [UInt8] = [UInt8(ascii: "{")]
                for _ in 0..<25 {
                    let w = oneByte.withUnsafeBufferPointer { Darwin.write(slowFD, $0.baseAddress, 1) }
                    if w <= 0 {
                        closedByServer = true
                        break
                    }
                    Darwin.usleep(50_000)
                }
                var buf = [UInt8](repeating: 0, count: 64)
                let readAfterTrickle = closedByServer ? 0 : Darwin.read(slowFD, &buf, buf.count)
                continuation.resume(returning: (closedByServer || readAfterTrickle <= 0, ContinuousClock.now - start))
            }
        }
        #expect(trickleResult.evicted)
        #expect(trickleResult.elapsed < .seconds(2))

        // Server remains healthy for normal clients afterward.
        let client = UnixAppControlClient(socketPath: socketPath)
        let healthy = try await client.send(.status)
        #expect(healthy == .success(stdout: "ok\n"))
    }

    @Test func serverSurvivesEarlyDisconnectingClientsWithoutSigpipe() async throws {
        let dir = try makeShortTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let socketPath = dir.appending(path: "app.sock").path

        let server = UnixAppControlServer(socketPath: socketPath) { _ in
            .success(stdout: "{\"app_running\":true}\n")
        }
        try server.start()
        defer { server.stop() }

        let client = UnixAppControlClient(socketPath: socketPath)
        let payload = Array("{\"status\":{}}\n".utf8)
        for _ in 0..<4 {
            for _ in 0..<30 {
                let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
                #expect(fd >= 0)
                var addr = sockaddr_un()
                addr.sun_family = sa_family_t(AF_UNIX)
                withUnsafeMutableBytes(of: &addr.sun_path) { raw in
                    let utf8 = Array(socketPath.utf8)
                    for i in 0..<utf8.count { raw[i] = utf8[i] }
                    raw[utf8.count] = 0
                }
                let rc = withUnsafePointer(to: &addr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                        Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
                    }
                }
                if rc == 0 {
                    _ = payload.withUnsafeBufferPointer { Darwin.write(fd, $0.baseAddress, $0.count) }
                }
                Darwin.close(fd)
            }
            // Server stays alive and serves normal requests cleanly between bursts.
            let reply = try await client.send(.status)
            #expect(reply == .success(stdout: "{\"app_running\":true}\n"))
        }
    }
}
