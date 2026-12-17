import Foundation
import Testing

@testable import MiriCore

@MainActor final class FakeEngine: EngineProcess {
    let pid: Int32
    let onExit: @MainActor (Int32) -> Void
    var interrupts = 0
    var kills = 0
    /// When true, the fake exits as soon as it is interrupted, like an engine whose cleanup finishes.
    var exitsOnInterrupt = true

    init(pid: Int32, onExit: @escaping @MainActor (Int32) -> Void) {
        self.pid = pid
        self.onExit = onExit
    }

    func interrupt() {
        interrupts += 1
        if exitsOnInterrupt { onExit(0) }
    }

    func kill() {
        kills += 1
        onExit(9)
    }

    func crash() { onExit(6) }
}

@MainActor final class FakeLauncher: EngineLauncher {
    var engines: [FakeEngine] = []
    var failure: Error?

    func launch(onExit: @escaping @MainActor (Int32) -> Void) throws -> any EngineProcess {
        if let failure { throw failure }
        let engine = FakeEngine(pid: Int32(100 + engines.count), onExit: onExit)
        engines.append(engine)
        return engine
    }
}

@MainActor struct EngineSupervisorTests {
    let launcher = FakeLauncher()

    private func supervisor(
        recovered: @escaping () -> Void = {},
        shouldStart: @escaping () -> Bool = { true },
        now: @escaping () -> Date = { .now },
        sleep: @escaping @Sendable (Duration) async -> Void = { _ in await Task.yield() }
    ) -> EngineSupervisor {
        EngineSupervisor(
            launcher: launcher, recoverWindows: recovered, shouldStart: shouldStart, now: now, sleep: sleep)
    }

    @Test func startsAndStopsCleanlyAndRecoversWindows() async {
        var recovered = 0
        let engine = supervisor(recovered: { recovered += 1 })
        engine.start()
        #expect(engine.state == .running(pid: 100))
        engine.start()
        #expect(launcher.engines.count == 1)
        var stopped = false
        engine.stop { stopped = true }
        #expect(stopped)
        #expect(engine.state == .stopped)
        #expect(launcher.engines[0].interrupts == 1)
        #expect(recovered == 1)
    }

    @Test(.timeLimit(.minutes(1))) func killsAnEngineThatIgnoresTheStopRequest() async {
        let engine = supervisor()
        engine.start()
        let states = AsyncStream<EngineState> { continuation in
            engine.onChange = { continuation.yield($0) }
        }
        launcher.engines[0].exitsOnInterrupt = false
        var stopped = false
        engine.stop { stopped = true }
        #expect(!stopped)
        _ = await states.first(where: { @Sendable in $0 == .stopped })
        #expect(launcher.engines[0].kills == 1)
        #expect(stopped)
        #expect(engine.state == .stopped)
    }

    @Test(.timeLimit(.minutes(1))) func restartsAfterACrashAndRecoversWindowsFirst() async {
        var recovered = 0
        let engine = supervisor(recovered: { recovered += 1 })
        engine.start()
        let states = AsyncStream<EngineState> { continuation in
            engine.onChange = { continuation.yield($0) }
        }
        launcher.engines[0].crash()
        #expect(engine.state == .restarting(crashes: 1))
        #expect(recovered == 1)
        _ = await states.first(where: { @Sendable in $0 == .running(pid: 101) })
        #expect(engine.state == .running(pid: 101))
    }

    @Test func stopsRetryingAfterThreeCrashesWithinFiveMinutes() async throws {
        var now = Date(timeIntervalSince1970: 0)
        let engine = supervisor(now: { now })
        engine.start()
        // A crash older than the five-minute window ages out before three recent crashes accumulate.
        launcher.engines.last?.crash()
        #expect(engine.state == .restarting(crashes: 1))
        engine.start()
        now += CrashPolicy.window + 1
        for crash in 1...3 {
            launcher.engines.last?.crash()
            if crash < 3 {
                #expect(engine.state == .restarting(crashes: crash))
                engine.start()
                now += 60
            }
        }
        guard case .failed = engine.state else {
            Issue.record("Expected failure, got \(engine.state)")
            return
        }
        engine.restartManually()
        #expect(engine.state == .running(pid: 104))
        launcher.engines.last?.crash()
        #expect(engine.state == .restarting(crashes: 1))
        engine.stop()
    }

    @Test(.timeLimit(.minutes(1))) func stopCancelsAPendingRestart() async {
        let sleepFinished = AsyncStream<Void>.makeStream()
        let engine = supervisor(sleep: { _ in
            try? await Task.sleep(for: .seconds(60))
            sleepFinished.continuation.yield()
            sleepFinished.continuation.finish()
        })
        engine.start()
        launcher.engines[0].crash()
        #expect(engine.state == .restarting(crashes: 1))
        engine.stop()
        #expect(engine.state == .stopped)
        for await _ in sleepFinished.stream { break }
        await Task.yield()
        #expect(engine.state == .stopped)
        #expect(launcher.engines.count == 1)
    }

    @Test func manualRestartStartsAgainOnceTheEngineExits() {
        let engine = supervisor()
        engine.start()
        launcher.engines[0].exitsOnInterrupt = false
        engine.restartManually()
        #expect(launcher.engines.count == 1)
        launcher.engines[0].onExit(0)
        #expect(engine.state == .running(pid: 101))
    }

    @Test func stopAfterAManualRestartCancelsRelaunchAndRunsCompletion() {
        let engine = supervisor()
        engine.start()
        launcher.engines[0].exitsOnInterrupt = false
        engine.restartManually()
        var launchesAtCompletion: Int?
        engine.stop { launchesAtCompletion = launcher.engines.count }
        launcher.engines[0].onExit(0)
        #expect(launchesAtCompletion == 1)
        #expect(launcher.engines.count == 1)
        #expect(engine.state == .stopped)
    }

    @Test(.timeLimit(.minutes(1))) func pendingRestartSkipsLaunchWhenShouldStartBecomesFalse() async {
        var allowed = true
        let gate = AsyncStream<Void>.makeStream()
        let sleepStarted = AsyncStream<Void>.makeStream()
        let engine = supervisor(
            shouldStart: { allowed },
            sleep: { _ in
                sleepStarted.continuation.yield()
                for await _ in gate.stream { break }
            })
        let states = AsyncStream<EngineState> { continuation in
            engine.onChange = { continuation.yield($0) }
        }
        engine.start()
        launcher.engines[0].crash()
        #expect(engine.state == .restarting(crashes: 1))
        for await _ in sleepStarted.stream { break }
        allowed = false
        gate.continuation.yield()
        gate.continuation.finish()
        _ = await states.first(where: { @Sendable in $0 == .stopped })
        #expect(engine.state == .stopped)
        #expect(launcher.engines.count == 1)
    }

    @Test func manualRestartSkipsRelaunchWhenShouldStartBecomesFalseBeforeExit() {
        var allowed = true
        let engine = supervisor(shouldStart: { allowed })
        engine.start()
        launcher.engines[0].exitsOnInterrupt = false
        engine.restartManually()
        allowed = false
        launcher.engines[0].onExit(0)
        #expect(engine.state == .stopped)
        #expect(launcher.engines.count == 1)
    }

    @Test func unexpectedExitWhenShouldStartIsFalseStopsWithoutRecordingCrash() {
        var allowed = true
        var recovered = 0
        let engine = supervisor(recovered: { recovered += 1 }, shouldStart: { allowed })
        // Simulate revoking Accessibility trust and re-enabling it more than CrashPolicy.limit times.
        for cycle in 1...(CrashPolicy.limit + 1) {
            allowed = true
            engine.start()
            #expect(engine.state == .running(pid: Int32(99 + cycle)))
            allowed = false
            launcher.engines.last?.onExit(0)
            #expect(engine.state == .stopped)
            #expect(launcher.engines.count == cycle)
            #expect(recovered == cycle)
        }
        // A real crash afterwards still gets the full crash budget.
        allowed = true
        engine.start()
        launcher.engines.last?.crash()
        #expect(engine.state == .restarting(crashes: 1))
        engine.stop()
    }

    @Test func repeatedStopWhileStoppingDoesNotInterruptTwice() {
        let engine = supervisor()
        engine.start()
        launcher.engines[0].exitsOnInterrupt = false
        var completions = 0
        engine.stop()
        engine.stop { completions += 1 }
        #expect(launcher.engines[0].interrupts == 1)
        launcher.engines[0].onExit(0)
        #expect(completions == 1)
        #expect(engine.state == .stopped)
    }

    @Test func deniedLaunchFromStoppedInvokesOnStartBlocked() {
        var blocked = 0
        let engine = supervisor(shouldStart: { false })
        engine.onStartBlocked = { blocked += 1 }
        engine.restartManually()
        #expect(engine.state == .stopped)
        #expect(launcher.engines.isEmpty)
        #expect(blocked == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func permissionRevokedExitCodeAfterQuickRegrantRestartsWithDelayAndPreservesCrashBudget()
        async
    {
        var now = Date(timeIntervalSince1970: 0)
        let engine = supervisor(shouldStart: { true }, now: { now })
        // Exhaust two of the three real crash retries first.
        engine.start()
        launcher.engines.last?.crash()
        #expect(engine.state == .restarting(crashes: 1))
        now += 10
        engine.start()
        launcher.engines.last?.crash()
        #expect(engine.state == .restarting(crashes: 2))
        now += 10
        engine.start()
        #expect(engine.state == .running(pid: 102))
        // Permission-revoked exit arrives after trust is already re-granted (shouldStart() == true).
        let states = AsyncStream<EngineState> { continuation in
            engine.onChange = { continuation.yield($0) }
        }
        launcher.engines.last?.onExit(EngineSupervisor.permissionRevokedExitCode)
        // Enters delayed restart instead of failing or resetting the real crash budget.
        #expect(engine.state == .restarting(crashes: 1))
        _ = await states.first(where: { @Sendable in $0 == .running(pid: 103) })
        #expect(engine.state == .running(pid: 103))
        // One more real crash still trips the 3-crash limit, proving the prior 2 crashes were preserved.
        launcher.engines.last?.crash()
        guard case .failed = engine.state else {
            Issue.record("Expected failure on third real crash, got \(engine.state)")
            return
        }
    }

    @Test func repeatedPermissionRevokedExitsWhileTrustedHitRetryLimit() {
        var now = Date(timeIntervalSince1970: 0)
        let engine = supervisor(shouldStart: { true }, now: { now })
        engine.start()
        for attempt in 1...CrashPolicy.limit {
            launcher.engines.last?.onExit(EngineSupervisor.permissionRevokedExitCode)
            if attempt < CrashPolicy.limit {
                #expect(engine.state == .restarting(crashes: attempt))
                engine.start()
                now += 10
            }
        }
        guard case .failed = engine.state else {
            Issue.record("Expected failure after repeated EX_NOPERM exits while trusted, got \(engine.state)")
            return
        }
    }

    @Test(.timeLimit(.minutes(1))) func shorterStopTimeoutTightensAnInFlightStop() async {
        let engine = supervisor(sleep: { duration in
            try? await Task.sleep(
                for: duration == EngineSupervisor.revocationStopTimeout ? .milliseconds(20) : .seconds(30))
        })
        engine.start()
        launcher.engines[0].exitsOnInterrupt = false
        let states = AsyncStream<EngineState> { continuation in
            engine.onChange = { continuation.yield($0) }
        }
        engine.stop(timeout: EngineSupervisor.stopTimeout)
        engine.stop(timeout: EngineSupervisor.revocationStopTimeout)
        #expect(launcher.engines[0].interrupts == 1)
        _ = await states.first(where: { @Sendable in $0 == .stopped })
        #expect(launcher.engines[0].kills == 1)
    }

    @Test func restartDuringInFlightQuitDoesNotLaunchWhenShouldStartBecomesFalse() {
        var allowed = true
        let engine = supervisor(shouldStart: { allowed })
        engine.start()
        launcher.engines[0].exitsOnInterrupt = false
        var quitCompleted = false
        allowed = false
        engine.stop { quitCompleted = true }
        engine.restartManually()
        launcher.engines[0].onExit(0)
        #expect(quitCompleted)
        #expect(launcher.engines.count == 1)
        #expect(engine.state == .stopped)
    }

    @Test func reportsALaunchFailure() {
        launcher.failure = CocoaError(.fileNoSuchFile)
        let engine = supervisor()
        engine.start()
        guard case .failed(let message) = engine.state else {
            Issue.record("Expected failure, got \(engine.state)")
            return
        }
        #expect(message.hasPrefix("The engine could not start."))
    }

    @Test func exposesIsStoppingDuringInFlightShutdownAndRecoversWhenRestarted() {
        let engine = supervisor()
        #expect(!engine.isStopping)
        engine.start()
        #expect(!engine.isStopping)
        launcher.engines[0].exitsOnInterrupt = false
        engine.stop()
        #expect(engine.state == .running(pid: 100))
        #expect(engine.isStopping)
        engine.restartManually()
        #expect(engine.isStopping)
        launcher.engines[0].onExit(0)
        #expect(!engine.isStopping)
        #expect(engine.state == .running(pid: 101))
    }

    @Test func backwardWallClockJumpDropsFutureCrashTimestamps() {
        var now = Date(timeIntervalSince1970: 10_000)
        let engine = supervisor(now: { now })
        engine.start()
        launcher.engines.last?.crash()
        #expect(engine.state == .restarting(crashes: 1))
        engine.start()
        launcher.engines.last?.crash()
        #expect(engine.state == .restarting(crashes: 2))
        engine.start()
        // Clock jumps backward by 1 hour: earlier future-dated crashes must not remain pinned inside the 5-minute window.
        now = Date(timeIntervalSince1970: 6_400)
        launcher.engines.last?.crash()
        #expect(engine.state == .restarting(crashes: 1))
        engine.stop()
    }
}

struct EngineEnvironmentTests {
    @Test func isolatesTheEngineFromStandalonePaneru() {
        let support = URL(filePath: "/Users/test/Library/Application Support/Miri")
        let paths = EnginePaths(
            executable: URL(filePath: "/Applications/Miri.app/Contents/Helpers/miri-engine"), support: support,
            serviceName: "io.github.samanyudas.miri.engine")
        let environment = paths.environment(from: [
            "HOME": "/Users/test", "PANERU_CONFIG": "/Users/test/.paneru.toml", "PANERU_LUA_PATH": "x",
            "XDG_CONFIG_HOME": "/Users/test/.config", "PATH": "/usr/bin",
        ])
        #expect(environment["PANERU_CONFIG"] == support.path + "/config.toml")
        #expect(environment["PANERU_MACH_SERVICE"] == "io.github.samanyudas.miri.engine")
        #expect(environment["PANERU_LUA_PATH"] == nil)
        #expect(environment["PATH"] == "/usr/bin")
        for key in ["XDG_CONFIG_HOME", "XDG_CONFIG_DIRS", "XDG_STATE_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME"] {
            #expect(environment[key]?.hasPrefix(support.path + "/Engine/") == true, "\(key)")
        }
    }
}

struct RotatingLogTests {
    @Test func keepsAtMostTwoFilesOfTheLimit() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "miri-log-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = RotatingLog(url: directory.appending(path: "engine.log"), limit: 100)
        for line in 0..<50 { log.append(Data("line \(line)\n".utf8)) }
        let current = try Data(contentsOf: log.url)
        let previous = try Data(contentsOf: log.previousURL)
        #expect(current.count <= 100)
        #expect(previous.count <= 100)
        #expect(log.tail(maximum: 1000).hasSuffix("line 49\n"))
        #expect(log.tail(maximum: 8) == "line 49\n")
        log.append(Data(repeating: 65, count: 500))
        #expect(try Data(contentsOf: log.url).count == 100)
    }
}

/// Runs the real launcher against a shell script that stands in for the engine.
@MainActor final class ProcessEngineLauncherTests {
    private let support = FileManager.default.temporaryDirectory.appending(path: "miri-engine-\(UUID().uuidString)")

    deinit {
        try? FileManager.default.removeItem(at: support)
    }

    private func launcher(script: String) throws -> ProcessEngineLauncher {
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let executable = support.appending(path: "fake-engine")
        try ("#!/bin/sh\n" + script).write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let paths = EnginePaths(executable: executable, support: support, serviceName: "test.miri.engine")
        try Data().write(to: paths.configuration)
        return ProcessEngineLauncher(paths: paths, log: RotatingLog(url: paths.logs.appending(path: "engine.log")))
    }

    private func waitForExit(_ exited: () -> Int32?) async throws -> Int32 {
        for _ in 0..<200 {
            if let status = exited() { return status }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw CancellationError()
    }

    private func waitForReady(_ launcher: ProcessEngineLauncher) async throws {
        _ = try await waitForExit { launcher.log.tail(maximum: 1000).contains("ready") ? 0 : nil }
    }

    @Test func passesTheEnvironmentAndCapturesOutput() async throws {
        let launcher = try launcher(
            script: "echo \"$1 $PANERU_CONFIG $PANERU_MACH_SERVICE $PANERU_PARENT_PID\"; echo oops >&2; exit 3\n")
        var status: Int32?
        _ = try launcher.launch { status = $0 }
        #expect(try await waitForExit { status } == 3)
        let log = launcher.log.tail(maximum: 10_000)
        #expect(log.contains("launch \(launcher.paths.configuration.path) test.miri.engine \(getpid())\n"))
        #expect(log.contains("oops\n"))
    }

    @Test func interruptLetsTheEngineCleanUp() async throws {
        let launcher = try launcher(
            script: "trap 'echo cleaned; exit 0' INT\necho ready\nwhile :; do sleep 0.05; done\n")
        var status: Int32?
        let engine = try launcher.launch { status = $0 }
        try await waitForReady(launcher)
        engine.interrupt()
        #expect(try await waitForExit { status } == 0)
        #expect(launcher.log.tail(maximum: 1000).contains("cleaned"))
    }

    @Test func killEndsAnEngineThatIgnoresInterrupt() async throws {
        let launcher = try launcher(script: "trap '' INT\necho ready\nwhile :; do sleep 0.05; done\n")
        var status: Int32?
        let engine = try launcher.launch { status = $0 }
        try await waitForReady(launcher)
        engine.interrupt()
        try await Task.sleep(for: .milliseconds(200))
        #expect(status == nil)
        engine.kill()
        #expect(try await waitForExit { status } == SIGKILL)
    }

    @Test func refusesToStartWithoutTheConfigurationFile() throws {
        let launcher = try launcher(script: "exit 0\n")
        try FileManager.default.removeItem(at: launcher.paths.configuration)
        #expect(throws: CocoaError.self) { try launcher.launch { _ in } }
    }

    @Test func reportsExitPromptlyEvenWhenAGrandchildInheritsOutputPipe() async throws {
        let pidFile = support.appending(path: "grandchild.pid")
        let launcher = try launcher(
            script: "sleep 30 &\necho $! > \"\(pidFile.path)\"\necho goodbye\nexit 0\n")
        var status: Int32?
        _ = try launcher.launch { status = $0 }
        defer {
            if let text = try? String(contentsOf: pidFile, encoding: .utf8),
                let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0
            {
                Darwin.kill(pid, SIGKILL)
            }
        }
        #expect(try await waitForExit { status } == 0)
        #expect(launcher.log.tail(maximum: 1000).contains("goodbye"))
    }
}

/// Runs a sleeping process under a test name, the way an engine runs either as Miri's child or after Miri dies.
final class OrphanedEnginesTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "miri-orphan-\(UUID().uuidString)")
    private let name = "fake-engine-\(UUID().uuidString.prefix(8))"
    /// Seconds the sleeper runs. A CI runner stalled one test run for over 30 seconds, so the sleeper must outlive
    /// such a stall, and still end by itself when a crashed run never kills it.
    private let lifetime = "600"

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Compiles the sleeper, because macOS 15 kills a copy of `/bin/sleep` at launch even after it is signed again.
    private func executable() throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appending(path: "sleeper.c")
        try Data("#include <stdlib.h>\n#include <unistd.h>\nint main(int c, char **v) { sleep(atoi(v[1])); }\n".utf8)
            .write(to: source)
        let executable = directory.appending(path: name)
        let compile = try Process.run(
            URL(filePath: "/usr/bin/xcrun"), arguments: ["clang", "-o", executable.path, source.path])
        compile.waitUntilExit()
        try #require(compile.terminationStatus == 0)
        return executable
    }

    /// Starts the process from a shell that exits at once, so launchd adopts it.
    private func startOrphan() throws -> pid_t {
        let executable = try executable()
        let pidFile = executable.deletingLastPathComponent().appending(path: "pid")
        let shell = Process()
        shell.executableURL = URL(filePath: "/bin/sh")
        shell.arguments = ["-c", "'\(executable.path)' \(lifetime) & echo $! > '\(pidFile.path)'"]
        try shell.run()
        shell.waitUntilExit()
        let pid = String(decoding: try Data(contentsOf: pidFile), as: UTF8.self)
        return try #require(pid_t(pid.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    /// A background job of `sh` ignores SIGINT, so this orphan also covers the kill after the timeout.
    @Test func findsAndStopsAnEngineThatOutlivedItsApp() async throws {
        let orphan = try startOrphan()
        defer { kill(orphan, SIGKILL) }
        var found: [pid_t] = []
        for _ in 0..<100 where found.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
            found = OrphanedEngines.find(executableName: name)
        }
        #expect(found == [orphan], "\(Self.describe(orphan))")
        OrphanedEngines.stop([orphan], timeout: .milliseconds(200))
        #expect(kill(orphan, 0) == -1)
        #expect(OrphanedEngines.find(executableName: name).isEmpty)
    }

    /// What `find` reads about `pid`, so a failure shows which of its checks the process did not pass.
    private static func describe(_ pid: pid_t) -> String {
        let alive = kill(pid, 0) == 0 ? "alive" : "gone (errno \(errno))"
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        let parent = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size ? "\(info.pbi_ppid)" : "unreadable"
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let path =
            proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0
            ? String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self) : "unreadable"
        return "process \(pid) is \(alive), parent \(parent), path \(path)"
    }

    @Test func leavesAnEngineThatStillHasItsApp() throws {
        let child = Process()
        child.executableURL = try executable()
        child.arguments = [lifetime]
        try child.run()
        defer { child.terminate() }
        try #require(child.isRunning)
        #expect(OrphanedEngines.find(executableName: name).isEmpty)
        #expect(child.isRunning)
    }
}

struct EngineQueryStateTests {
    @Test func decodesFullPaneruQueryStatePayload() throws {
        let json = Data(
            """
            {
              "version": 1,
              "timestamp": 1760000000,
              "active": {
                "display_id": 2,
                "native_workspace_id": 42,
                "virtual_workspace_number": 1,
                "focused_window_id": 301
              },
              "virtual_workspaces": [
                {
                  "number": 1,
                  "native_workspace_id": 42,
                  "active": true,
                  "shown": true,
                  "windows": [
                    {
                      "window_id": 301,
                      "bundle_id": "com.apple.Safari",
                      "app_name": "Safari",
                      "title": "Docs",
                      "role": "AXWindow",
                      "subrole": "AXStandardWindow",
                      "focused": true,
                      "floating": false,
                      "visible": true,
                      "column": 0,
                      "row": 0,
                      "frame": { "x": 10, "y": 30, "width": 800, "height": 900 },
                      "auto_floats": false,
                      "manual_override": true
                    }
                  ]
                }
              ]
            }
            """.utf8)
        let state = try EngineQueryState(json: json)
        #expect(state.active.displayId == 2)
        #expect(state.active.nativeWorkspaceId == 42)
        #expect(state.active.virtualWorkspaceNumber == 1)
        #expect(state.active.focusedWindowId == 301)
        #expect(state.virtualWorkspaces.count == 1)
        let workspace = try #require(state.virtualWorkspaces.first)
        #expect(workspace.number == 1)
        #expect(workspace.nativeWorkspaceId == 42)
        #expect(workspace.active)
        #expect(workspace.shown)
        let window = try #require(workspace.windows.first)
        #expect(window.windowId == 301)
        #expect(window.bundleId == "com.apple.Safari")
        #expect(window.appName == "Safari")
        #expect(window.title == "Docs")
        #expect(window.role == "AXWindow")
        #expect(window.subrole == "AXStandardWindow")
        #expect(window.focused)
        #expect(!window.floating)
        #expect(window.visible)
        #expect(window.column == 0)
        #expect(window.row == 0)
        #expect(window.frame == EngineQueryState.Frame(x: 10, y: 30, width: 800, height: 900))
        #expect(window.autoFloats == false)
        #expect(window.manualOverride == true)
    }

    @Test func rejectsMalformedOrMissingRequiredFields() {
        #expect(throws: Error.self) { _ = try EngineQueryState(json: Data("not json".utf8)) }
        #expect(throws: Error.self) { _ = try EngineQueryState(json: Data("{}".utf8)) }
        #expect(throws: Error.self) {
            _ = try EngineQueryState(json: Data(#"{"virtual_workspaces":[{"windows":[{}]}]}"#.utf8))
        }
    }

    @Test func normalizesTitlesAcrossWhitespaceAndNewlines() {
        #expect(EngineQueryState.normalizedTitle("  PR #592\n  Review\t\tcomments  ") == "PR #592 Review comments")
        #expect(EngineQueryState.normalizedTitle(" \n \t ") == "")
    }
}

private final class FakeEngineTransport: EngineTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [[String]] = []
    var requests: [[String]] { lock.withLock { _requests } }
    var requestHandler: @Sendable ([String], Duration) async throws -> Data = { _, _ in
        Data(#"{"virtual_workspaces":[]}"#.utf8)
    }
    var streamScripts: [(lines: [Data], keepOpen: Bool, delayBeforeClose: Duration?)] = []
    private var _openedStreams = 0
    var openedStreams: Int { lock.withLock { _openedStreams } }
    private var _terminatedStreams = 0
    var terminatedStreams: Int { lock.withLock { _terminatedStreams } }

    func request(_ arguments: [String], timeout: Duration) async throws -> Data {
        lock.withLock { _requests.append(arguments) }
        return try await requestHandler(arguments, timeout)
    }

    func openEventStream(_ arguments: [String]) -> AsyncStream<Data> {
        let script: (lines: [Data], keepOpen: Bool, delayBeforeClose: Duration?) = lock.withLock {
            _openedStreams += 1
            return streamScripts.isEmpty ? ([], false, nil) : streamScripts.removeFirst()
        }
        return AsyncStream { continuation in
            let delayTask: Task<Void, Never>?
            if let delay = script.delayBeforeClose {
                delayTask = Task {
                    try? await Task.sleep(for: delay)
                    continuation.finish()
                }
            } else {
                delayTask = nil
            }
            continuation.onTermination = { [weak self] _ in
                delayTask?.cancel()
                self?.lock.withLock { self?._terminatedStreams += 1 }
            }
            for line in script.lines {
                continuation.yield(line)
            }
            if !script.keepOpen && script.delayBeforeClose == nil {
                continuation.finish()
            }
        }
    }
}

private final class SleepRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var durations: [Duration] = []

    func record(_ duration: Duration) {
        lock.withLock { durations.append(duration) }
    }

    var recorded: [Duration] { lock.withLock { durations } }
}

struct EngineClientTests {
    @Test func queriesStateAndDistinguishesIPCFailureFromDecodeFailure() async throws {
        let transport = FakeEngineTransport()
        transport.requestHandler = { _, _ in
            Data(#"{"active":{"focused_window_id":77},"virtual_workspaces":[]}"#.utf8)
        }
        let client = EngineClient(transport: transport)
        let state = try await client.queryState()
        #expect(state.active.focusedWindowId == 77)
        #expect(transport.requests == [["query", "state", "--json"]])

        transport.requestHandler = { _, _ in Data("not-json".utf8) }
        do {
            _ = try await client.queryState()
            Issue.record("Expected decodingFailed error")
        } catch let error as EngineClientError {
            guard case .decodingFailed = error else {
                Issue.record("Expected decodingFailed, got \(error)")
                return
            }
        }

        transport.requestHandler = { _, _ in throw EngineClientError.nonZeroExit(2) }
        await #expect(throws: EngineClientError.nonZeroExit(2)) {
            _ = try await client.queryState()
        }
    }

    @Test func sendsFocusAndFloatCommandsWithExactArguments() async throws {
        let transport = FakeEngineTransport()
        let client = EngineClient(transport: transport)
        try await client.focusWindow(id: 42)
        try await client.floatWindow(id: 99)
        #expect(
            transport.requests == [
                ["send-cmd", "window", "focus", "id", "42"],
                ["send-cmd", "window", "float", "id", "99"],
            ])

        transport.requestHandler = { _, _ in throw EngineClientError.timedOut }
        await #expect(throws: EngineClientError.timedOut) {
            try await client.focusWindow(id: 42)
        }
    }

    @Test(.timeLimit(.minutes(1))) func subscribeReconnectsWithBoundedBackoffAndResetsAfterEvents() async {
        let transport = FakeEngineTransport()
        transport.streamScripts = [
            ([], false, nil),
            ([], false, nil),
            ([], false, nil),
            ([], false, .milliseconds(250)),
            (
                [
                    Data("not-json".utf8),
                    Data(#"{"event":"window_focused","window_id":12}"#.utf8),
                ],
                false, nil
            ),
            (
                [
                    Data(#"{"event":"windows_changed"}"#.utf8)
                ],
                true, nil
            ),
        ]
        let sleeps = SleepRecorder()
        let client = EngineClient(
            transport: transport,
            subscribeInitialBackoff: .milliseconds(10),
            subscribeMaxBackoff: .milliseconds(25),
            subscribeHealthyDuration: .milliseconds(200),
            sleep: { duration in
                sleeps.record(duration)
                await Task.yield()
            })

        var received: [MiriDockEngineEvent] = []
        for await event in client.subscribeEvents() {
            received.append(event)
            if received.count == 2 { break }
        }

        #expect(received == [.windowFocused(windowId: 12), .layoutChanged])
        #expect(
            sleeps.recorded == [
                .milliseconds(10),
                .milliseconds(20),
                .milliseconds(25),
                .milliseconds(10),
                .milliseconds(10),
            ])
        let deadline = ContinuousClock.now + .seconds(2)
        while transport.terminatedStreams < 6 && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(transport.terminatedStreams == 6)
    }
}

/// Runs `EngineClient` and `ProcessEngineTransport` against real shell scripts to verify pipe I/O, errors, timeouts,
/// and subprocess cleanup on cancellation.
final class ProcessEngineTransportTests {
    private let support = FileManager.default.temporaryDirectory.appending(path: "miri-client-\(UUID().uuidString)")

    deinit {
        try? FileManager.default.removeItem(at: support)
    }

    private func makePaths(script: String) throws -> EnginePaths {
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let executable = support.appending(path: "fake-engine-\(UUID().uuidString.prefix(8))")
        try ("#!/bin/sh\n" + script).write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        return EnginePaths(executable: executable, support: support, serviceName: "test.miri.engine")
    }

    private func waitUntilGone(_ pid: pid_t) async -> Bool {
        for _ in 0..<150 {
            if kill(pid, 0) == -1 { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return kill(pid, 0) == -1
    }

    @Test func queriesLargeStateAndForwardsEnvironment() async throws {
        // Emit >100 KB of valid JSON so any blocking pipe-buffer deadlock surfaces immediately.
        let paths = try makePaths(
            script: """
                if [ "$1" != "query" ] || [ "$2" != "state" ] || [ "$3" != "--json" ]; then exit 9; fi
                if [ "$PANERU_MACH_SERVICE" != "test.miri.engine" ]; then exit 8; fi
                padding=$(printf '%0.sA' $(seq 1 110000))
                printf '{"active":{"focused_window_id":5},"virtual_workspaces":[{"number":1,"native_workspace_id":1,"active":true,"shown":true,"windows":[{"window_id":5,"bundle_id":"org.test","app_name":"App","title":"%s","focused":true,"floating":false,"visible":true,"column":0,"row":0}]}]}' "$padding"
                """)
        let client = EngineClient(paths: paths, requestTimeout: .seconds(5))
        let state = try await client.queryState()
        #expect(state.active.focusedWindowId == 5)
        #expect(state.virtualWorkspaces.first?.windows.first?.title.count == 110_000)
    }

    @Test func reportsNonZeroExitAndLaunchFailure() async throws {
        let failingPaths = try makePaths(script: "echo fail; exit 7\n")
        let failingClient = EngineClient(paths: failingPaths)
        await #expect(throws: EngineClientError.nonZeroExit(7)) {
            _ = try await failingClient.queryState()
        }

        let missingPaths = EnginePaths(
            executable: support.appending(path: "does-not-exist"), support: support, serviceName: "test.miri.engine")
        let missingClient = EngineClient(paths: missingPaths)
        do {
            _ = try await missingClient.queryState()
            Issue.record("Expected launchFailed error")
        } catch let error as EngineClientError {
            guard case .launchFailed = error else {
                Issue.record("Expected launchFailed, got \(error)")
                return
            }
        }
    }

    @Test(.timeLimit(.minutes(1))) func timesOutHungRequestAndTerminatesProcess() async throws {
        let pidFile = support.appending(path: "hung-pid")
        let paths = try makePaths(
            script: """
                echo $$ > '\(pidFile.path)'
                while :; do sleep 0.1; done
                """)
        let client = EngineClient(paths: paths, requestTimeout: .milliseconds(150))
        await #expect(throws: EngineClientError.timedOut) {
            _ = try await client.queryState()
        }
        if let pidText = try? String(contentsOf: pidFile, encoding: .utf8),
            let pid = pid_t(pidText.trimmingCharacters(in: .whitespacesAndNewlines))
        {
            #expect(await waitUntilGone(pid))
        }
    }

    @Test(.timeLimit(.minutes(1))) func cancellingRequestTerminatesSubprocess() async throws {
        let pidFile = support.appending(path: "cancel-req-pid")
        let paths = try makePaths(
            script: """
                echo $$ > '\(pidFile.path)'
                while :; do sleep 0.1; done
                """)
        let client = EngineClient(paths: paths, requestTimeout: .seconds(10))
        let task = Task {
            try await client.queryState()
        }
        var pid: pid_t?
        for _ in 0..<100 where pid == nil {
            if let text = try? String(contentsOf: pidFile, encoding: .utf8),
                let parsed = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines))
            {
                pid = parsed
            } else {
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        let runningPid = try #require(pid)
        task.cancel()
        await #expect(throws: CancellationError.self) {
            _ = try await task.value
        }
        #expect(await waitUntilGone(runningPid))
    }

    @Test(.timeLimit(.minutes(1))) func subscribeStreamsRealEventsAndTerminatesSubprocessOnCancel() async throws {
        let pidFile = support.appending(path: "subscribe-pid")
        let paths = try makePaths(
            script: """
                echo $$ > '\(pidFile.path)'
                printf '{"event":"window_focused","window_id":101}\n'
                printf '{"event":"on_screen_changed","windows":[{"window_id":101}],"active":{"focused_window_id":101}}\n'
                while :; do sleep 0.1; done
                """)
        let client = EngineClient(paths: paths)
        let received = Task { () -> [MiriDockEngineEvent] in
            var events: [MiriDockEngineEvent] = []
            for await event in client.subscribeEvents() {
                events.append(event)
                if events.count == 2 {
                    break
                }
            }
            return events
        }
        let events = await received.value
        #expect(
            events == [
                .windowFocused(windowId: 101),
                .onScreenChanged(visibleWindowIds: [101], focusedWindowId: 101),
            ])
        let pidText = try String(contentsOf: pidFile, encoding: .utf8)
        let pid = try #require(pid_t(pidText.trimmingCharacters(in: .whitespacesAndNewlines)))
        #expect(await waitUntilGone(pid))
    }
}
