import AppKit
import MiriCore

/// Strands one window of a test fixture off-screen, recovers it, and reports the frames. It touches no other app.
enum RecoverySelftest {
    struct Report: Encodable {
        let schemaVersion = 1
        let trusted: Bool
        var original: CGRect?
        var stranded: CGRect?
        var strandedNeededRecovery: Bool?
        var recovered: CGRect?
        var recoveredIsReachable: Bool?
        var summary: WindowRecovery.Summary?
        var failure: String?
    }

    static func run(targetPid: pid_t) -> Report {
        var report = Report(trusted: AccessibilityWindows.isTrusted)
        guard report.trusted else { return report }
        let displays = AccessibilityWindows.displays()
        guard let window = AccessibilityWindows.standardWindows(of: targetPid)?.first,
            let original = AccessibilityWindows.frame(of: window)
        else {
            report.failure = String(localized: "The fixture has no standard window.")
            return report
        }
        report.original = original
        let farRight = displays.map(\.visibleFrame.maxX).max() ?? 0
        AccessibilityWindows.setFrame(original.offsetBy(dx: farRight + 2000 - original.minX, dy: 0), of: window)
        report.stranded = AccessibilityWindows.frame(of: window)
        report.strandedNeededRecovery = report.stranded.map {
            WindowRecovery.target(for: $0, displays: displays) != nil
        }
        report.summary = WindowRestorer.recover(processes: [targetPid], resetBrightness: false)
        report.recovered = AccessibilityWindows.frame(of: window)
        report.recoveredIsReachable = report.recovered.map { WindowRecovery.target(for: $0, displays: displays) == nil }
        return report
    }
}
