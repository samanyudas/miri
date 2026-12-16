import Foundation
import Testing

@testable import MiriCore

struct RedactorTests {
    let redactor = Redactor(
        homeDirectory: "/Users/sam", userNames: ["sam", "Samanyu Das"],
        sensitiveStrings: ["Quarterly report.numbers", "ok"])

    @Test func removesTitlesPathsQuotesAndUserNames() {
        let log = """
            \u{1B}[32m INFO\u{1B}[0m focused window Quarterly report.numbers on display 2
            watching the config '/Users/sam/Library/Application Support/Miri/config.toml': gone
            opened /Users/sam/Documents/plan.pages and /Volumes/Backup/x.txt
            window title: "Inbox - sam@example.com"
            user sam logged in as Samanyu Das, samantha unchanged
            engine at /Applications/Miri.app/Contents/Helpers/miri-engine ok
            """
        let redacted = redactor.redact(log)
        #expect(
            redacted == """
                 INFO focused window <title> on display 2
                watching the config '<redacted>': gone
                opened <path> and <path>
                window title: "<redacted>"
                user <user> logged in as <user>, samantha unchanged
                engine at /Applications/Miri.app/Contents/Helpers/miri-engine ok
                """)
    }

    @Test func redactsUnquotedUserPaths() {
        #expect(redactor.redact("saved /Users/sam/Desktop/a.txt") == "saved <path>")
        #expect(!redactor.redact("dir /Users/other/Secret/file").contains("Secret"))
    }
}

struct DiagnosticsReportTests {
    @Test func rendersEveryRequiredSectionWithoutRawConfiguration() {
        let report = DiagnosticsReport(
            appVersion: "0.0.1 (1)", engineRevision: "9ca903c", macOSVersion: "27.0", architecture: "arm64",
            displays: [
                .init(width: 2560, height: 1440, scale: 2, x: 0, y: 0, isMain: true),
                .init(width: 1470, height: 956, scale: 2, x: 251, y: -956, isMain: false),
            ],
            engineState: .restarting(crashes: 2),
            setupChecks: SetupChecker.evaluate(
                SetupObservation(
                    accessibilityTrusted: true, spansDisplays: false, stageManager: nil, threeFingerSwipe: 0,
                    fourFingerSwipe: 2, threeFingerDrag: false, edgeTiling: false, menuBarTiling: false,
                    optionDragTiling: false, runningBundleIdentifiers: [], runningProcessNames: [],
                    macOSMajorVersion: 27)),
            configurationIssue: .invalidTOML(TOMLError(line: 4, message: "Expected a value.")),
            log: "open /Users/sam/Documents/secret.txt\n")
        let text = report.rendered(with: Redactor(homeDirectory: "/Users/sam", userNames: ["sam"]))
        #expect(text.contains("- Miri: 0.0.1 (1)\n- Engine: 9ca903c\n- macOS: 27.0 (arm64)\n"))
        #expect(text.contains("- Engine status: restarting after 2 crashes\n"))
        #expect(text.contains("Line 4: Expected a value."))
        #expect(text.contains("- Display 1 (main): 2560 x 1440 points at 2x, origin (0, 0)\n"))
        #expect(text.contains("- Display 2: 1470 x 956 points at 2x, origin (251, -956)\n"))
        #expect(text.contains("- Accessibility permission: passed\n"))
        #expect(text.contains("- Stage Manager: not checked\n"))
        #expect(text.contains("- Four-finger strip swipe: problem: "))
        #expect(text.contains("```\nopen <path>\n```\n"))
        #expect(!text.contains("secret") && !text.contains("sam"))
    }

    /// The app compiles the catalog into one .lproj folder per language, and macOS picks the folder for the Mac's
    /// language. This test compiles the catalog the same way and renders the report from the German folder.
    @Test func followsTheLanguageThatItsBundlePicks() throws {
        let catalog = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../Localization/Localizable.xcstrings").standardized
        let folder = FileManager.default.temporaryDirectory.appending(path: "miri-strings-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let compile = Process()
        compile.executableURL = URL(filePath: "/usr/bin/xcrun")
        compile.arguments = ["xcstringstool", "compile", catalog.path, "--output-directory", folder.path]
        try compile.run()
        compile.waitUntilExit()
        try #require(compile.terminationStatus == 0)
        let german = try #require(Bundle(url: folder.appending(path: "de.lproj")))

        let strings = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: catalog)) as? [String: Any])["strings"]
        func translation(_ key: String) throws -> String {
            let entry = try #require((strings as? [String: Any])?[key] as? [String: Any])
            let unit = try #require(
                ((entry["localizations"] as? [String: Any])?["de"] as? [String: Any])?["stringUnit"] as? [String: Any])
            return try #require(unit["value"] as? String)
        }

        let report = DiagnosticsReport(
            appVersion: "0.0.1 (1)", engineRevision: "9ca903c", macOSVersion: "27.0", architecture: "arm64",
            displays: [], engineState: .running(pid: 42),
            setupChecks: [
                SetupCheck(
                    id: .stageManager, title: "Stage Manager", status: .passed, blocksStart: false, settingsURL: nil)
            ],
            configurationIssue: nil, log: "")
        let text = report.rendered(with: Redactor(homeDirectory: "/Users/sam", userNames: []), bundle: german)
        let heading = try translation("## Miri diagnostics")
        let status = try translation("- Engine status: %@").replacing("%@", with: translation("running"))
        #expect(heading != "## Miri diagnostics")
        #expect(text.hasPrefix(heading + "\n"))
        #expect(text.contains(status + "\n"))
        #expect(text.contains("- Stage Manager: \(try translation("passed"))\n"))
        #expect(text.contains(try translation("### Engine log (redacted)")))
    }

    @Test func parsesRedactedLocalCrashSummariesAndSlowTickHealth() throws {
        let ips = """
            {"app_name":"miri-engine","timestamp":"2026-12-16 04:00:00 +0400","bug_type":"309"}
            {"exception":{"type":"EXC_BAD_ACCESS","signal":"SIGSEGV"},"termination":{"indicator":"Namespace SIGNAL"},"faultingThread":0,"usedImages":[{"name":"miri-engine"}],"threads":[{"frames":[{"imageIndex":0,"symbol":"paneru::ecs::focus::step /Users/sam/secret"}]}]}
            """
        let summary = try #require(CrashReportSummary.parse(ipsData: Data(ips.utf8), fileName: "miri-engine-1.ips"))
        #expect(summary.appName == "miri-engine")
        #expect(summary.exception.contains("SIGSEGV"))
        #expect(summary.topFrames.count == 1)

        let log = """
            2026-12-16T04:01:00Z WARN paneru::perf: slow frame tick_ms=72
            2026-12-16T04:01:05Z WARN paneru::perf: slow frame tick_ms=118
            """
        let health = try #require(EngineHealthSummary.extract(fromLog: log))
        #expect(health == EngineHealthSummary(slowTickCount: 2, maxTickMs: 118))

        let report = DiagnosticsReport(
            appVersion: "0.1.3 (12)", engineRevision: "d64de5b1", macOSVersion: "27.0", architecture: "arm64",
            displays: [], engineState: .running(pid: 99), setupChecks: [], configurationIssue: nil,
            log: log, crashSummaries: [summary])
        let rendered = report.rendered(with: Redactor(homeDirectory: "/Users/sam", userNames: ["sam"]))
        #expect(rendered.contains("- slow_ticks: 2 (max_tick_ms=118)"))
        #expect(rendered.contains("### Crash reports (local, redacted)"))
        #expect(rendered.contains("miri-engine (EXC_BAD_ACCESS / SIGSEGV / Namespace SIGNAL)"))
        #expect(!rendered.contains("secret") && !rendered.contains("/Users/sam"))
    }
}
