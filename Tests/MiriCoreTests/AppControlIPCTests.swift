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
}
