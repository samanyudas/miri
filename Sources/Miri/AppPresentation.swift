import MiriCore
import SwiftUI

extension AppModel {
    func setting<Value>(_ key: WritableKeyPath<MiriSettings, Value>) -> Binding<Value> {
        Binding(get: { self.settings[keyPath: key] }, set: { value in self.update { $0[keyPath: key] = value } })
    }

    var visibleSetupChecks: [SetupCheck] {
        SetupChecker.visibleChecks(setupChecks, stripGesture: settings.stripGesture, hasTrackpad: hasTrackpad)
            + [hasTrackpad ? overviewGestureCheck : nil].compactMap(\.self)
    }

    /// The setup check of the swipe that opens the window overview, or `nil` while that swipe is off.
    var overviewGestureCheck: SetupCheck? {
        settings.overviewFingers.map {
            SetupChecker.overviewGestureCheck(
                fingers: $0, stripGesture: settings.stripGesture, snapshot: gestureEnvironment.gestureSettings)
        }
    }

    /// How many setup checks to review: only the blockers while Miri waits for setup, otherwise every problem.
    /// The Setup badge and the menu use this count, so they never disagree with the waiting banner.
    var setupReviewCount: Int {
        if !startBlockers.isEmpty { return startBlockers.count }
        return visibleSetupChecks.filter { if case .problem = $0.status { true } else { false } }.count
    }

    /// What happens while Miri waits for setup, in the same words in Settings, Set Up Miri, and the menu.
    static let startsWhenReadySentence = String(localized: "Miri starts automatically once the required checks pass.")

    /// The action that keeps Miri stopped while it waits for setup, which would otherwise start it by itself.
    static let cancelAutomaticStartTitle = String(localized: "Cancel Automatic Start")

    /// Whether the engine stopped itself because another app kept moving windows. Nothing broke, so it is a warning.
    var stoppedAfterClash: Bool { engineState == .failed(EngineSupervisor.windowConflictFailureReason) }

    /// The notice kind of a failed engine: a warning after a window clash, otherwise an error.
    var failureKind: NoticeKind { stoppedAfterClash ? .warning : .error }

    var statusText: String {
        switch engineState {
        case .running: String(localized: "Managing windows")
        case .restarting: String(localized: "Restarting the engine…")
        case .failed:
            stoppedAfterClash
                ? String(localized: "Stopped after a window clash")
                : String(localized: "Stopped after engine failures")
        case .stopped:
            if isLicenseBlockingStart {
                if case .leaseExpired = license.accessState {
                    String(localized: "License check required")
                } else {
                    String(localized: "License required")
                }
            } else if let blocker = startBlockers.first {
                String(localized: "Waiting for setup: \(blocker.title)")
            } else {
                stoppedByUser ? String(localized: "Stopped manually") : String(localized: "Stopped")
            }
        }
    }

    var sidebarStatus: String {
        switch engineState {
        case .running:
            let count = screenNames.count
            // The catalog holds the singular and plural forms.
            return String(localized: "Running · \(count) displays")
        case .restarting: return String(localized: "Restarting the engine")
        case .failed:
            return stoppedAfterClash
                ? String(localized: "Stopped after a window clash")
                : String(localized: "Stopped after engine failures")
        case .stopped:
            if !startBlockers.isEmpty { return String(localized: "Waiting for setup") }
            return stoppedByUser ? String(localized: "Stopped manually") : String(localized: "Stopped")
        }
    }

    var stateColor: Color {
        switch engineState {
        case .running: Palette.green
        case .restarting: Palette.orange
        case .failed: stoppedAfterClash ? Palette.orange : Palette.red
        case .stopped: startBlockers.isEmpty ? Palette.gray : Palette.orange
        }
    }

    /// The desktop whose number stands beside the menu bar icon, or `nil` while there is no number to show.
    var menuBarDesktop: VirtualDesktop? {
        settings.menuBarDesktopNumber ? desktops.first(where: \.isInView) : nil
    }

    var menuIcon: Image {
        if EngineLifecycleDecision.menuIconTarget(
            engineState: engineState,
            isLicenseBlockingStart: isLicenseBlockingStart,
            hasStartBlockers: !startBlockers.isEmpty) != nil
        {
            return Image(nsImage: menuIconAnimator.image)
        }
        return Image(systemName: "exclamationmark.triangle")
    }

    func showLogsInFinder() {
        SetupProbe.revealInFinder(log.url)
    }

    func showConfigurationInFinder() {
        SetupProbe.revealInFinder(paths.configuration)
    }
}
