import AppKit
import MiriCore
import Observation

/// One run of the gesture test. It turns on the selected swipe, watches the engine's strip move while the user
/// swipes, fails on a macOS Space switch, and saves a result only after the user confirms it.
@Observable final class GestureTest {
    enum Phase: Equatable {
        case idle
        case watching(movementSeen: Bool)
        case passedAwaitingConfirmation
        case failed(String, detail: String? = nil)
        case inconclusive
    }

    private static let pollInterval: Duration = .milliseconds(150)
    static let timeout: Duration = .seconds(20)
    /// How long the test keeps watching after the strip moved both ways, so a late Space switch still fails it.
    private static let settle: Duration = .seconds(1)

    private(set) var phase = Phase.idle
    private(set) var fingers: GestureFingers?

    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private var candidate: GestureVerification?
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var spaceObserver: NSObjectProtocol?

    init(model: AppModel) {
        self.model = model
    }

    isolated deinit {
        stop()
    }

    func start() {
        stop()
        do {
            let candidate = try model.beginGestureTest()
            self.candidate = candidate
            fingers = candidate.fingers
        } catch {
            phase = .failed(error.message)
            return
        }
        phase = .watching(movementSeen: false)
        watchForMacOSActions()
        let client = model.engineClient
        watcher = Task { [weak self] in await self?.watch(client) }
    }

    func confirm() {
        guard phase == .passedAwaitingConfirmation, var verification = candidate else { return }
        verification.date = .now
        stop()
        phase = .idle
        model.finishGestureTest(.confirmed(verification))
    }

    func deny() {
        guard phase == .passedAwaitingConfirmation else { return }
        fail(
            .failed(
                String(localized: "The strip did not follow your fingers."),
                detail: String(
                    localized: "The swipe stays off. Check Direction or macOS Trackpad settings, then try again.")
            ))
    }

    func cancel() {
        guard candidate != nil else { return }
        stop()
        phase = .idle
        model.finishGestureTest(.cancelled)
    }

    private func fail(_ phase: Phase) {
        stop()
        self.phase = phase
        model.finishGestureTest(.failed)
    }

    private func stop() {
        watcher?.cancel()
        watcher = nil
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        spaceObserver = nil
        candidate = nil
    }

    private func watch(_ client: EngineClient) async {
        let clock = ContinuousClock()
        let deadline = clock.now + Self.timeout
        var previous = try? await client.queryState()
        var directions: Set<StripMovement> = []
        var passAt: ContinuousClock.Instant?
        while !Task.isCancelled, case .watching = phase {
            // Poll: read engine strip state during interactive trackpad gesture test.
            try? await Task.sleep(for: Self.pollInterval)
            guard !Task.isCancelled, case .watching = phase else { return }
            let current = try? await client.queryState()
            if let previous, let current, let movement = StripMovement.between(previous, current) {
                directions.insert(movement)
                phase = .watching(movementSeen: true)
                if directions.count == 2, passAt == nil { passAt = clock.now + Self.settle }
            }
            previous = current ?? previous
            if let passAt, clock.now >= passAt {
                phase = .passedAwaitingConfirmation
                return
            }
            if clock.now >= deadline {
                fail(.inconclusive)
                return
            }
        }
    }

    /// The horizontal macOS swipes that clash with the strip swipe all switch Spaces. An app switch is not one:
    /// the strip focuses the window it lands on, which activates that window's app.
    private func watchForMacOSActions() {
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.macOSActed(
                    String(localized: "macOS switched Spaces instead."),
                    detail: String(
                        localized:
                            "The swipe stays off. Change the conflicting gesture in System Settings > Trackpad > More Gestures, then try again."
                    ))
            }
        }
    }

    private func macOSActed(_ reason: String, detail: String?) {
        switch phase {
        case .watching, .passedAwaitingConfirmation: fail(.failed(reason, detail: detail))
        case .idle, .failed, .inconclusive: break
        }
    }
}
