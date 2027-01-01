import Foundation

/// Counts engine crashes and decides whether Miri restarts the engine or stops retrying.
struct CrashPolicy: Sendable {
    static let limit = 3
    static let window: TimeInterval = 5 * 60

    private(set) var crashes: [Date] = []

    /// Records a crash and returns `true` when Miri should restart the engine.
    mutating func recordCrash(at time: Date) -> Bool {
        crashes =
            crashes.filter {
                let elapsed = time.timeIntervalSince($0)
                return elapsed >= 0 && elapsed < Self.window
            } + [time]
        return crashes.count < Self.limit
    }

    mutating func reset() { crashes.removeAll() }
}

/// What the app shows about the engine.
public enum EngineState: Equatable, Sendable {
    case stopped
    case running(pid: Int32)
    /// The engine crashed and Miri is starting it again.
    case restarting(crashes: Int)
    /// The engine crashed repeatedly, or could not start. Miri waits for a manual restart.
    case failed(String)

    public var isRunning: Bool {
        if case .running = self { true } else { false }
    }
}

@MainActor protocol EngineProcess: AnyObject {
    var pid: Int32 { get }
    /// Asks the engine to exit so its cleanup runs.
    func interrupt()
    /// Asks the engine to bring back the windows of hidden desktops, to move nothing else, and to exit.
    func returnHiddenWindows()
    func kill()
}

@MainActor protocol EngineLauncher {
    /// Starts the engine. `onExit` runs on the main actor with the termination status when the process ends.
    func launch(onExit: @escaping @MainActor (Int32) -> Void) throws -> any EngineProcess
}

/// Starts, stops, and restarts the engine, and recovers windows whenever it stops.
@MainActor public final class EngineSupervisor {
    public nonisolated static let stopTimeout: Duration = .seconds(3)
    /// Tighter kill fallback when stopping due to revoked Accessibility permission,
    /// where the engine cannot move windows and must release its event tap within 2 seconds.
    public nonisolated static let revocationStopTimeout: Duration = .seconds(1)
    /// Exit status returned by `miri-engine` when it exits due to revoked Accessibility permission (`EX_NOPERM`).
    static let permissionRevokedExitCode: Int32 = 77
    /// Exit status returned by `miri-engine` when another app repeatedly overrides tiled window frames.
    public nonisolated static let windowConflictExitCode: Int32 = 78
    /// Failure message shown when the engine stops itself due to an external window-movement clash.
    public nonisolated static var windowConflictFailureReason: String {
        String(localized: "Another app kept moving Miri's windows. Quit it, then restart the engine.")
    }
    static let restartDelay: Duration = .seconds(1)

    private(set) var state: EngineState = .stopped {
        didSet { if state != oldValue { onChange(state) } }
    }
    public var onChange: (EngineState) -> Void = { _ in }
    /// Called whenever `start()` or an unrequested exit is blocked by `shouldStart()`, even if `state` was already `.stopped`.
    public var onStartBlocked: () -> Void = {}
    /// Called when the engine exits with `windowConflictExitCode` and no known competing manager blocked `shouldStart()`.
    public var onWindowConflict: () -> Void = {}
    /// Called when the engine keeps exiting with `permissionRevokedExitCode` although `shouldStart()` stays true.
    /// The engine reads Accessibility trust in a fresh process, so its answer is newer than the app's cached one.
    public var onPermissionMissing: () -> Void = {}

    private let launcher: any EngineLauncher
    private let recoverWindows: () -> Void
    private let resetBrightness: () -> Void
    private let canReturnHiddenWindows: () -> Bool
    public var shouldStart: () -> Bool
    private var process: (any EngineProcess)?
    private var policy = CrashPolicy()
    /// Separate retry budget for `permissionRevokedExitCode` exits that arrive while `shouldStart()` is true
    /// (for example quick re-grant before exit delivery, or a persistent `-25211` / `AXIsProcessTrusted()` disagreement),
    /// so quick re-grants do not consume real crash retries and persistent disagreements cannot spin without bound.
    private var permissionRevokedPolicy = CrashPolicy()
    private var stopRequested = false
    private var skipRecoveryOnExit = false
    public var isStopping: Bool { process != nil && stopRequested }
    /// The engine is ending for another window manager.
    public var isYielding: Bool { process != nil && skipRecoveryOnExit }
    private var activeStopDeadline: ContinuousClock.Instant?
    private var pendingKill: Task<Void, Never>?
    private var stopCompletions: [() -> Void] = []
    /// A restart waits for the engine to exit. A later `stop()` cancels it, so the latest command wins.
    private var restartAfterStop = false
    private var pendingRestart: Task<Void, Never>?
    private let now: () -> Date
    private let monotonicNow: @Sendable () -> ContinuousClock.Instant
    private let sleep: @Sendable (Duration) async -> Void

    init(
        launcher: any EngineLauncher,
        recoverWindows: @escaping () -> Void,
        resetBrightness: @escaping () -> Void = {},
        canReturnHiddenWindows: @escaping () -> Bool = { false },
        shouldStart: @escaping () -> Bool = { true },
        now: @escaping () -> Date = Date.init,
        monotonicNow: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now },
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.launcher = launcher
        self.recoverWindows = recoverWindows
        self.resetBrightness = resetBrightness
        self.canReturnHiddenWindows = canReturnHiddenWindows
        self.shouldStart = shouldStart
        self.now = now
        self.monotonicNow = monotonicNow
        self.sleep = sleep
    }

    func start() {
        guard process == nil else { return }
        pendingRestart?.cancel()
        pendingRestart = nil
        stopRequested = false
        skipRecoveryOnExit = false
        guard shouldStart() else {
            state = .stopped
            onStartBlocked()
            return
        }
        do {
            let launched = try launcher.launch { [weak self] status in self?.exited(status: status) }
            process = launched
            state = .running(pid: launched.pid)
        } catch {
            state = .failed(String(localized: "The engine could not start. \(error.localizedDescription)"))
        }
    }

    /// Starts the engine after the user asks, resetting the crash count. While `isYielding`, it starts nothing, so
    /// that no engine runs beside the other window manager.
    public func restartManually() {
        policy.reset()
        permissionRevokedPolicy.reset()
        guard !isYielding else { return }
        if process != nil {
            stop()
            restartAfterStop = true
        } else {
            start()
        }
    }

    /// Asks the engine to exit, kills it after a timeout, then recovers windows. `completion` runs once it has exited.
    ///
    /// With `recoverWindows: false`, it yields to another window manager and recovers nothing. The engine gets at most
    /// `revocationStopTimeout` to bring back the windows of hidden desktops, and no time when it has none to bring back.
    public func stop(
        timeout: Duration = EngineSupervisor.stopTimeout,
        recoverWindows shouldRecover: Bool = true,
        completion: (() -> Void)? = nil
    ) {
        pendingRestart?.cancel()
        pendingRestart = nil
        restartAfterStop = false
        guard let running = process else {
            state = .stopped
            completion?()
            return
        }
        let alreadyStopping = stopRequested
        let alreadyYielding = isYielding
        stopRequested = true
        if let completion { stopCompletions.append(completion) }
        if !shouldRecover {
            skipRecoveryOnExit = true
            if !alreadyYielding {
                if canReturnHiddenWindows() { running.returnHiddenWindows() } else { running.kill() }
            }
        } else if !alreadyStopping {
            running.interrupt()
        }
        let limit = shouldRecover ? timeout : min(timeout, Self.revocationStopTimeout)
        let newDeadline = monotonicNow().advanced(by: limit)
        guard !alreadyStopping || activeStopDeadline.map({ newDeadline < $0 }) == true else { return }
        activeStopDeadline = newDeadline
        pendingKill?.cancel()
        let sleep = self.sleep
        let monotonicNow = self.monotonicNow
        pendingKill = Task { [weak self, weak running] in
            let remaining = newDeadline - monotonicNow()
            if remaining > .zero {
                await sleep(remaining)
            }
            guard !Task.isCancelled, let self, let running, self.process === running else { return }
            running.kill()
        }
    }

    private func exited(status: Int32) {
        process = nil
        activeStopDeadline = nil
        pendingKill?.cancel()
        pendingKill = nil
        let isConflictExit = !stopRequested && status == Self.windowConflictExitCode
        let skipRecovery = skipRecoveryOnExit || isConflictExit
        skipRecoveryOnExit = false
        if skipRecovery {
            resetBrightness()
        } else {
            recoverWindows()
        }
        if stopRequested {
            stopRequested = false
            state = .stopped
            let restart = restartAfterStop
            restartAfterStop = false
            let completions = stopCompletions
            stopCompletions.removeAll()
            for completion in completions { completion() }
            if restart { start() }
            return
        }
        guard shouldStart() else {
            state = .stopped
            onStartBlocked()
            return
        }
        if isConflictExit {
            state = .failed(Self.windowConflictFailureReason)
            onWindowConflict()
            return
        }
        if status == Self.permissionRevokedExitCode {
            guard permissionRevokedPolicy.recordCrash(at: now()) else {
                state = .stopped
                onPermissionMissing()
                return
            }
            state = .restarting(crashes: permissionRevokedPolicy.crashes.count)
            scheduleRestart()
            return
        }
        guard policy.recordCrash(at: now()) else {
            state = .failed(
                String(
                    localized:
                        "The engine stopped unexpectedly \(CrashPolicy.limit) times within five minutes. Miri stopped restarting it."
                )
            )
            return
        }
        state = .restarting(crashes: policy.crashes.count)
        scheduleRestart()
    }

    private func scheduleRestart() {
        let sleep = self.sleep
        pendingRestart = Task { [weak self] in
            await sleep(Self.restartDelay)
            guard !Task.isCancelled else { return }
            self?.start()
        }
    }
}
