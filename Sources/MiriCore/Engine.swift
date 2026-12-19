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
    static let restartDelay: Duration = .seconds(1)

    private(set) var state: EngineState = .stopped {
        didSet { if state != oldValue { onChange(state) } }
    }
    public var onChange: (EngineState) -> Void = { _ in }
    /// Called whenever `start()` or an unrequested exit is blocked by `shouldStart()`, even if `state` was already `.stopped`.
    public var onStartBlocked: () -> Void = {}

    private let launcher: any EngineLauncher
    private let recoverWindows: () -> Void
    public var shouldStart: () -> Bool
    private var process: (any EngineProcess)?
    private var policy = CrashPolicy()
    /// Separate retry budget for `permissionRevokedExitCode` exits that arrive while `shouldStart()` is true
    /// (for example quick re-grant before exit delivery, or a persistent `-25211` / `AXIsProcessTrusted()` disagreement),
    /// so quick re-grants do not consume real crash retries and persistent disagreements cannot spin without bound.
    private var permissionRevokedPolicy = CrashPolicy()
    private var stopRequested = false
    public var isStopping: Bool { process != nil && stopRequested }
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
        shouldStart: @escaping () -> Bool = { true },
        now: @escaping () -> Date = Date.init,
        monotonicNow: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now },
        sleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.launcher = launcher
        self.recoverWindows = recoverWindows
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

    /// Starts the engine after the user asks, resetting the crash count.
    public func restartManually() {
        policy.reset()
        permissionRevokedPolicy.reset()
        if process != nil {
            stop()
            restartAfterStop = true
        } else {
            start()
        }
    }

    /// Asks the engine to exit, kills it after a timeout, then recovers windows. `completion` runs once it has exited.
    public func stop(timeout: Duration = EngineSupervisor.stopTimeout, completion: (() -> Void)? = nil) {
        pendingRestart?.cancel()
        pendingRestart = nil
        restartAfterStop = false
        guard let running = process else {
            state = .stopped
            completion?()
            return
        }
        let alreadyStopping = stopRequested
        stopRequested = true
        if let completion { stopCompletions.append(completion) }
        if !alreadyStopping {
            running.interrupt()
        }
        let newDeadline = monotonicNow().advanced(by: timeout)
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
        recoverWindows()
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
        let timestamp = now()
        let crashCount: Int? =
            if status == Self.permissionRevokedExitCode {
                permissionRevokedPolicy.recordCrash(at: timestamp) ? permissionRevokedPolicy.crashes.count : nil
            } else {
                policy.recordCrash(at: timestamp) ? policy.crashes.count : nil
            }
        guard let crashCount else {
            state = .failed(
                String(
                    localized:
                        "The engine stopped unexpectedly \(CrashPolicy.limit) times within five minutes. Miri stopped restarting it."
                )
            )
            return
        }
        state = .restarting(crashes: crashCount)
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
