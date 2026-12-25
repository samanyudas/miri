import Foundation
import Testing
import os

@testable import MiriCore

@MainActor struct EngineSupervisorTests {
    let launcher = FakeLauncher()

    private func supervisor(
        recovered: @escaping () -> Void = {},
        resetBrightness: @escaping () -> Void = {},
        shouldStart: @escaping () -> Bool = { true },
        now: @escaping () -> Date = { .now },
        monotonicNow: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now },
        sleep: @escaping @Sendable (Duration) async -> Void = { _ in await Task.yield() }
    ) -> EngineSupervisor {
        EngineSupervisor(
            launcher: launcher, recoverWindows: recovered, resetBrightness: resetBrightness,
            shouldStart: shouldStart, now: now, monotonicNow: monotonicNow, sleep: sleep)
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

    @Test func repeatedPermissionRevokedExitsWhileTrustedReportMissingPermission() {
        var now = Date(timeIntervalSince1970: 0)
        var missing = 0
        let engine = supervisor(shouldStart: { true }, now: { now })
        engine.onPermissionMissing = { missing += 1 }
        engine.start()
        for attempt in 1...CrashPolicy.limit {
            launcher.engines.last?.onExit(EngineSupervisor.permissionRevokedExitCode)
            if attempt < CrashPolicy.limit {
                #expect(engine.state == .restarting(crashes: attempt))
                #expect(missing == 0)
                engine.start()
                now += 10
            }
        }
        // The engine reads the permission in a fresh process, so its answer wins over the app's cached one.
        #expect(engine.state == .stopped)
        #expect(missing == 1)
        #expect(launcher.engines.count == CrashPolicy.limit)
    }

    @Test func windowConflictExitStopsWithoutRestartingAndSkipsWindowRecovery() {
        var recovered = 0
        var brightnessResets = 0
        var conflicts = 0
        let engine = supervisor(
            recovered: { recovered += 1 },
            resetBrightness: { brightnessResets += 1 },
            shouldStart: { true })
        engine.onWindowConflict = { conflicts += 1 }
        engine.start()
        launcher.engines.last?.onExit(EngineSupervisor.windowConflictExitCode)
        #expect(engine.state == .failed(EngineSupervisor.windowConflictFailureReason))
        #expect(conflicts == 1)
        #expect(recovered == 0)
        #expect(brightnessResets == 1)
        #expect(launcher.engines.count == 1)
    }

    @Test func windowConflictExitWithCompetingManagerHandsOffToStartBlocked() {
        var recovered = 0
        var brightnessResets = 0
        var blocked = 0
        var conflicts = 0
        var allowStart = true
        let engine = supervisor(
            recovered: { recovered += 1 },
            resetBrightness: { brightnessResets += 1 },
            shouldStart: { allowStart })
        engine.onStartBlocked = { blocked += 1 }
        engine.onWindowConflict = { conflicts += 1 }
        engine.start()
        allowStart = false
        launcher.engines.last?.onExit(EngineSupervisor.windowConflictExitCode)
        #expect(engine.state == .stopped)
        #expect(blocked == 1)
        #expect(conflicts == 0)
        #expect(recovered == 0)
        #expect(brightnessResets == 1)
    }

    @Test func stopWithoutWindowRecoveryKillsImmediatelyAndOnlyResetsBrightness() {
        var recovered = 0
        var brightnessResets = 0
        let engine = supervisor(
            recovered: { recovered += 1 },
            resetBrightness: { brightnessResets += 1 })
        engine.start()
        engine.stop(recoverWindows: false)
        #expect(engine.state == .stopped)
        #expect(launcher.engines[0].kills == 1)
        #expect(launcher.engines[0].interrupts == 0)
        #expect(recovered == 0)
        #expect(brightnessResets == 1)
    }

    @Test(.timeLimit(.minutes(1))) func shorterStopTimeoutTightensAnInFlightStop() async {
        let sleeps = SleepRecorder()
        let fixedNow = ContinuousClock.now
        let shortTimeout = EngineSupervisor.revocationStopTimeout
        let releaseShortStop = AsyncStream<Void>.makeStream()
        let engine = supervisor(
            monotonicNow: { fixedNow },
            sleep: { duration in
                sleeps.record(duration)
                if duration == shortTimeout {
                    for await _ in releaseShortStop.stream { break }
                } else {
                    // Suspend until cancelled by the tighter stop request.
                    try? await Task.sleep(for: .seconds(60))
                }
            })
        engine.start()
        launcher.engines[0].exitsOnInterrupt = false
        let states = AsyncStream<EngineState> { continuation in
            engine.onChange = { continuation.yield($0) }
        }
        engine.stop(timeout: EngineSupervisor.stopTimeout)
        engine.stop(timeout: EngineSupervisor.revocationStopTimeout)
        #expect(launcher.engines[0].interrupts == 1)
        releaseShortStop.continuation.yield()
        releaseShortStop.continuation.finish()
        _ = await states.first(where: { @Sendable in $0 == .stopped })
        #expect(launcher.engines[0].kills == 1)
        #expect(sleeps.recorded.contains(EngineSupervisor.revocationStopTimeout))
    }

    @Test(.timeLimit(.minutes(1))) func shorterStopTimeoutDoesNotPostponeEarlierKillDeadline() async {
        final class FakeMonotonicClock: @unchecked Sendable {
            private let lock = NSLock()
            private var current = ContinuousClock.now
            func now() -> ContinuousClock.Instant { lock.withLock { current } }
            func advance(by duration: Duration) { lock.withLock { current = current.advanced(by: duration) } }
        }
        let clock = FakeMonotonicClock()
        let sleeps = SleepRecorder()
        let releaseInitialStop = AsyncStream<Void>.makeStream()
        let engine = supervisor(
            monotonicNow: { clock.now() },
            sleep: { duration in
                sleeps.record(duration)
                for await _ in releaseInitialStop.stream { break }
            })
        engine.start()
        launcher.engines[0].exitsOnInterrupt = false
        let states = AsyncStream<EngineState> { continuation in
            engine.onChange = { continuation.yield($0) }
        }
        engine.stop(timeout: EngineSupervisor.stopTimeout)
        // Advance 2.5s before the kill task runs: a 1s revocation stop must not push the deadline to 3.5s,
        // and the original kill task must sleep only the remaining 0.5s until the 3s deadline.
        clock.advance(by: .milliseconds(2500))
        engine.stop(timeout: EngineSupervisor.revocationStopTimeout)
        releaseInitialStop.continuation.yield()
        releaseInitialStop.continuation.finish()
        _ = await states.first(where: { @Sendable in $0 == .stopped })
        #expect(launcher.engines[0].kills == 1)
        #expect(sleeps.recorded == [.milliseconds(500)])
    }

    @Test(.timeLimit(.minutes(1)))
    func tighteningInFlightQuitStopOnRevocationKillsEarlyAndPreservesQuitCompletion() async {
        final class FakeMonotonicClock: @unchecked Sendable {
            private let lock = NSLock()
            private var current = ContinuousClock.now
            func now() -> ContinuousClock.Instant { lock.withLock { current } }
            func advance(by duration: Duration) { lock.withLock { current = current.advanced(by: duration) } }
        }
        let clock = FakeMonotonicClock()
        let sleeps = SleepRecorder()
        let shortTimeout = EngineSupervisor.revocationStopTimeout
        let releaseTightenedKill = AsyncStream<Void>.makeStream()
        let engine = supervisor(
            monotonicNow: { clock.now() },
            sleep: { duration in
                sleeps.record(duration)
                if duration == shortTimeout {
                    for await _ in releaseTightenedKill.stream { break }
                } else {
                    try? await Task.sleep(for: .seconds(60))
                }
            })
        engine.start()
        launcher.engines[0].exitsOnInterrupt = false
        let states = AsyncStream<EngineState> { continuation in
            engine.onChange = { continuation.yield($0) }
        }
        var quitCompleted = false
        engine.stop(timeout: EngineSupervisor.stopTimeout) { quitCompleted = true }
        #expect(engine.isStopping)
        #expect(!quitCompleted)

        // Accessibility is revoked 200 ms into Quit: deadline tightens to 1 s without interrupting twice
        // and without losing the pending Quit completion.
        clock.advance(by: .milliseconds(200))
        engine.stop(timeout: EngineSupervisor.revocationStopTimeout)
        #expect(launcher.engines[0].interrupts == 1)
        #expect(engine.isStopping)

        releaseTightenedKill.continuation.yield()
        releaseTightenedKill.continuation.finish()
        _ = await states.first(where: { @Sendable in $0 == .stopped })
        #expect(launcher.engines[0].kills == 1)
        #expect(quitCompleted)
        #expect(!engine.isStopping)
        #expect(sleeps.recorded.contains(EngineSupervisor.revocationStopTimeout))
    }

    @Test(.timeLimit(.minutes(1)))
    func tighteningInFlightLicenseStopOnRevocationKeepsShortDeadlineWhenQuitJoins() async {
        final class FakeMonotonicClock: @unchecked Sendable {
            private let lock = NSLock()
            private var current = ContinuousClock.now
            func now() -> ContinuousClock.Instant { lock.withLock { current } }
            func advance(by duration: Duration) { lock.withLock { current = current.advanced(by: duration) } }
        }
        let clock = FakeMonotonicClock()
        let sleeps = SleepRecorder()
        let releaseTightenedKill = AsyncStream<Void>.makeStream()
        let engine = supervisor(
            monotonicNow: { clock.now() },
            sleep: { duration in
                sleeps.record(duration)
                if duration <= EngineSupervisor.revocationStopTimeout {
                    for await _ in releaseTightenedKill.stream { break }
                } else {
                    try? await Task.sleep(for: .seconds(60))
                }
            })
        engine.start()
        launcher.engines[0].exitsOnInterrupt = false
        let states = AsyncStream<EngineState> { continuation in
            engine.onChange = { continuation.yield($0) }
        }
        // License-gate stop begins with the default 3 s timeout.
        engine.stop(timeout: EngineSupervisor.stopTimeout)
        clock.advance(by: .milliseconds(200))
        // Accessibility revocation tightens the in-flight stop to 1 s (t0 + 1.2 s).
        engine.stop(timeout: EngineSupervisor.revocationStopTimeout)
        clock.advance(by: .milliseconds(100))
        // A later Quit stop with default 3 s timeout appends its completion without pushing back the 1 s deadline.
        var quitCompleted = false
        engine.stop(timeout: EngineSupervisor.stopTimeout) { quitCompleted = true }
        #expect(launcher.engines[0].interrupts == 1)

        releaseTightenedKill.continuation.yield()
        releaseTightenedKill.continuation.finish()
        _ = await states.first(where: { @Sendable in $0 == .stopped })
        #expect(launcher.engines[0].kills == 1)
        #expect(quitCompleted)
        #expect(sleeps.recorded.contains { $0 <= EngineSupervisor.revocationStopTimeout })
    }

    @Test func onChangeCallbackCanTriggerManualRestartWithoutExclusivityTrap() {
        let engine = supervisor()
        engine.start()
        var restarted = false
        engine.onChange = { state in
            if case .restarting = state, !restarted {
                restarted = true
                engine.restartManually()
            }
        }
        launcher.engines[0].crash()
        #expect(restarted)
        #expect(engine.state == .running(pid: 101))
        engine.stop()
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
        #expect(!message.isEmpty)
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
                      "minimized": false,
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
        #expect(!window.minimized)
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
    private var _requests: [EngineRequest] = []
    var requests: [EngineRequest] { lock.withLock { _requests } }
    var requestHandler: @Sendable (EngineRequest, Duration) async throws -> Data = { _, _ in
        Data(#"{"virtual_workspaces":[]}"#.utf8)
    }
    var streamScripts: [(lines: [Data], keepOpen: Bool, onOpen: (@Sendable () -> Void)?)] = []
    private var _terminatedStreams = 0
    var terminatedStreams: Int { lock.withLock { _terminatedStreams } }
    let terminations = AsyncStream<Int>.makeStream()

    func queryState(timeout: Duration) async throws -> EngineQueryState {
        lock.withLock { _requests.append(.queryState) }
        let data = try await requestHandler(.queryState, timeout)
        do {
            return try EngineQueryState(json: data)
        } catch {
            throw EngineClientError.decodingFailed(String(describing: error))
        }
    }

    func send(_ request: EngineRequest, timeout: Duration) async throws {
        lock.withLock { _requests.append(request) }
        _ = try await requestHandler(request, timeout)
    }

    func openEventStream() -> AsyncStream<MiriDockEngineEvent> {
        let script: (lines: [Data], keepOpen: Bool, onOpen: (@Sendable () -> Void)?) = lock.withLock {
            streamScripts.isEmpty ? ([], false, nil) : streamScripts.removeFirst()
        }
        return AsyncStream { continuation in
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                let count = self.lock.withLock {
                    self._terminatedStreams += 1
                    return self._terminatedStreams
                }
                self.terminations.continuation.yield(count)
            }
            script.onOpen?()
            for line in script.lines {
                if let event = MiriDockEngineEvent.parse(line: line) {
                    continuation.yield(event)
                }
            }
            if !script.keepOpen {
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
        #expect(transport.requests == [.queryState])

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

        transport.requestHandler = { _, _ in throw EngineClientError.transportFailed("peer gone") }
        await #expect(throws: EngineClientError.transportFailed("peer gone")) {
            _ = try await client.queryState()
        }
    }

    @Test func sendsFocusAndFloatCommandsWithExactArguments() async throws {
        let transport = FakeEngineTransport()
        let client = EngineClient(transport: transport)
        try await client.focusWindow(id: 42)
        try await client.floatWindow(id: 99)
        #expect(transport.requests == [.focusWindow(id: 42), .floatWindow(id: 99)])

        transport.requestHandler = { _, _ in throw EngineClientError.timedOut }
        await #expect(throws: EngineClientError.timedOut) {
            try await client.focusWindow(id: 42)
        }
    }

    @Test(.timeLimit(.minutes(1))) func subscribeReconnectsWithBoundedBackoffAndResetsAfterEvents() async {
        final class FakeMonotonicClock: @unchecked Sendable {
            private let lock = NSLock()
            private var current = ContinuousClock.now
            func now() -> ContinuousClock.Instant { lock.withLock { current } }
            func advance(by duration: Duration) { lock.withLock { current = current.advanced(by: duration) } }
        }
        let clock = FakeMonotonicClock()
        let transport = FakeEngineTransport()
        transport.streamScripts = [
            ([], false, nil),
            ([], false, nil),
            ([], false, nil),
            // Stay open past healthy duration without emitting any lines -> resets backoff.
            ([], false, { clock.advance(by: .milliseconds(250)) }),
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
            now: { clock.now() },
            sleep: { duration in
                sleeps.record(duration)
                await Task.yield()
            })

        let disconnects = OSAllocatedUnfairLock(initialState: 0)
        var received: [MiriDockEngineEvent] = []
        for await event in client.subscribeEvents(onDisconnect: {
            disconnects.withLock { $0 += 1 }
        }) {
            received.append(event)
            if received.count == 2 { break }
        }

        #expect(received == [.windowFocused(windowId: 12), .layoutChanged])
        #expect(disconnects.withLock { $0 } == 5)
        #expect(
            sleeps.recorded == [
                .milliseconds(10),
                .milliseconds(20),
                .milliseconds(25),
                .milliseconds(10),
                .milliseconds(10),
            ])
        if transport.terminatedStreams < 6 {
            for await count in transport.terminations.stream where count >= 6 { break }
        }
        #expect(transport.terminatedStreams == 6)
    }
}
