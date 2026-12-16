import Foundation

/// Removes personal details from text before it leaves the Mac: window titles, user names, and document paths.
public struct Redactor: Sendable {
    let homeDirectory: String
    let userNames: [String]
    /// Exact strings to remove, such as the titles of open windows. Strings shorter than three characters are kept.
    let sensitiveStrings: [String]

    public init(homeDirectory: String, userNames: [String], sensitiveStrings: [String] = []) {
        self.homeDirectory = homeDirectory
        self.userNames = userNames.filter { $0.count >= 2 }
        self.sensitiveStrings = sensitiveStrings.filter { $0.count >= 3 }.sorted { $0.count > $1.count }
    }

    func redact(_ text: String) -> String {
        var result = text.replacing(/\x1B\[[0-9;]*[A-Za-z]/, with: "")
        for secret in sensitiveStrings { result = result.replacing(secret, with: "<title>") }
        if homeDirectory.count > 1 { result = result.replacing(homeDirectory, with: "~") }
        result = result.replacing(/(["'`])(?:(?!\1)[^\n])*\1/) { "\($0.1)<redacted>\($0.1)" }
        result = result.replacing(/(?:~|\/Users|\/Volumes|\/private\/var\/folders)\/[^\s"'`,;)\]]+/, with: "<path>")
        for name in userNames {
            let escaped = NSRegularExpression.escapedPattern(for: name)
            if let pattern = try? Regex("(?i)\\b\(escaped)\\b") { result = result.replacing(pattern, with: "<user>") }
        }
        return result
    }
}

/// Support email addresses for feedback and bug reports.
/// Each opens the user's own mail app with no diagnostics pre-filled, so opening one sends nothing from the Mac.
public enum Feedback {
    private static func staticURL(_ raw: StaticString) -> URL {
        guard let url = URL(string: "\(raw)") else { preconditionFailure("Invalid static URL: \(raw)") }
        return url
    }

    public static let email = staticURL(
        "mailto:support@miriwm.app?subject=Feedback:%20"  // Not interface text
    )
    public static let bugReport = staticURL(
        "mailto:support@miriwm.app?subject=Bug%20Report:%20"  // Not interface text
    )
    public static let licenseHelp = staticURL(
        "mailto:support@miriwm.app?subject=License%20Help:%20"  // Not interface text
    )
}

/// Redacted summary of one local macOS `.ips` crash report for Miri or `miri-engine`.
/// Read locally from `~/Library/Logs/DiagnosticReports` only when the user opens Copy Diagnostics; never uploaded.
public struct CrashReportSummary: Equatable, Sendable {
    public let fileName: String
    public let appName: String
    public let timestamp: String
    public let exception: String
    public let topFrames: [String]

    public init(fileName: String, appName: String, timestamp: String, exception: String, topFrames: [String]) {
        self.fileName = fileName
        self.appName = appName
        self.timestamp = timestamp
        self.exception = exception
        self.topFrames = topFrames
    }

    /// Parses a two-JSON-object macOS `.ips` file, returning `nil` if malformed or not a crash report.
    public static func parse(ipsData: Data, fileName: String) -> CrashReportSummary? {
        guard !ipsData.isEmpty, ipsData.count <= 262_144,
            let text = String(data: ipsData, encoding: .utf8),
            let split = text.firstIndex(of: "\n")
        else { return nil }
        let headerData = Data(text[..<split].utf8)
        let bodyData = Data(text[text.index(after: split)...].utf8)
        guard
            let header = (try? JSONSerialization.jsonObject(with: headerData)) as? [String: Any],
            let body = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any]
        else { return nil }

        let appName = (header["app_name"] as? String) ?? (body["procName"] as? String) ?? "unknown"
        let timestamp = (header["timestamp"] as? String) ?? (body["captureTime"] as? String) ?? "unknown"

        var exceptionParts: [String] = []
        if let exc = body["exception"] as? [String: Any] {
            if let type = exc["type"] as? String { exceptionParts.append(type) }
            if let signal = exc["signal"] as? String { exceptionParts.append(signal) }
        }
        if let term = body["termination"] as? [String: Any], let indicator = term["indicator"] as? String {
            exceptionParts.append(indicator)
        }
        let exception = exceptionParts.isEmpty ? "unknown" : exceptionParts.joined(separator: " / ")

        var topFrames: [String] = []
        let usedImages = (body["usedImages"] as? [[String: Any]]) ?? []
        if let faulting = body["faultingThread"] as? Int,
            let threads = body["threads"] as? [[String: Any]],
            threads.indices.contains(faulting),
            let frames = threads[faulting]["frames"] as? [[String: Any]]
        {
            for frame in frames.prefix(5) {
                let symbol = frame["symbol"] as? String
                let imageName: String? =
                    if let idx = frame["imageIndex"] as? Int, usedImages.indices.contains(idx) {
                        usedImages[idx]["name"] as? String
                    } else {
                        nil
                    }
                if let symbol, let imageName {
                    topFrames.append("\(imageName): \(symbol)")
                } else if let symbol {
                    topFrames.append(symbol)
                } else if let imageName {
                    topFrames.append(imageName)
                }
            }
        }
        return CrashReportSummary(
            fileName: fileName, appName: appName, timestamp: timestamp, exception: exception, topFrames: topFrames)
    }

    /// Scans `directory` (defaults to `~/Library/Logs/DiagnosticReports`) for recent Miri / `miri-engine` `.ips` files.
    public static func recentSummaries(
        in directory: URL = URL(filePath: NSHomeDirectory()).appending(path: "Library/Logs/DiagnosticReports"),
        limit: Int = 3
    ) -> [CrashReportSummary] {
        guard limit > 0,
            let files = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles])
        else { return [] }
        let matching =
            files
            .filter { url in
                let name = url.lastPathComponent
                // Not interface text: macOS DiagnosticReports filename prefixes.
                return name.hasSuffix(".ips") && (name.hasPrefix("miri-engine") || name.hasPrefix("Miri"))
            }
            .sorted { lhs, rhs in
                let lhsValues = try? lhs.resourceValues(forKeys: [.contentModificationDateKey])
                let rhsValues = try? rhs.resourceValues(forKeys: [.contentModificationDateKey])
                return (lhsValues?.contentModificationDate ?? .distantPast)
                    > (rhsValues?.contentModificationDate ?? .distantPast)
            }
        var summaries: [CrashReportSummary] = []
        for url in matching.prefix(limit) {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size > 0, size <= 262_144, let data = try? Data(contentsOf: url) else { continue }
            if let summary = parse(ipsData: data, fileName: url.lastPathComponent) {
                summaries.append(summary)
            }
        }
        return summaries
    }
}

/// Summary of slow-tick warnings extracted from `engine.log` (`paneru::perf`).
public struct EngineHealthSummary: Equatable, Sendable {
    public let slowTickCount: Int
    public let maxTickMs: Int

    public init(slowTickCount: Int, maxTickMs: Int) {
        self.slowTickCount = slowTickCount
        self.maxTickMs = maxTickMs
    }

    public static func extract(fromLog log: String) -> EngineHealthSummary? {
        var count = 0
        var maxMs = 0
        for line in log.split(separator: "\n") where line.contains("paneru::perf") {
            if let match = line.firstMatch(of: /tick_ms=(\d+)/), let ms = Int(match.1) {
                count += 1
                if ms > maxMs { maxMs = ms }
            }
        }
        return count > 0 ? EngineHealthSummary(slowTickCount: count, maxTickMs: maxMs) : nil
    }
}

/// The facts a diagnostics report contains. It never holds window titles, document paths, or raw configuration.
public struct DiagnosticsReport: Sendable {
    public struct Display: Sendable {
        public let width: Int
        public let height: Int
        public let scale: Double
        public let x: Int
        public let y: Int
        public let isMain: Bool

        public init(width: Int, height: Int, scale: Double, x: Int, y: Int, isMain: Bool) {
            (self.width, self.height, self.scale, self.x, self.y, self.isMain) = (width, height, scale, x, y, isMain)
        }
    }

    let appVersion: String
    let engineRevision: String
    let macOSVersion: String
    let architecture: String
    let displays: [Display]
    let engineState: EngineState
    let setupChecks: [SetupCheck]
    let configurationIssue: ConfigurationIssue?
    let log: String
    let crashSummaries: [CrashReportSummary]

    public init(
        appVersion: String, engineRevision: String, macOSVersion: String, architecture: String, displays: [Display],
        engineState: EngineState, setupChecks: [SetupCheck], configurationIssue: ConfigurationIssue?, log: String,
        crashSummaries: [CrashReportSummary] = []
    ) {
        self.appVersion = appVersion
        self.engineRevision = engineRevision
        self.macOSVersion = macOSVersion
        self.architecture = architecture
        self.displays = displays
        self.engineState = engineState
        self.setupChecks = setupChecks
        self.configurationIssue = configurationIssue
        self.log = log
        self.crashSummaries = crashSummaries
    }

    /// Markdown for a GitHub issue, in the language that `bundle` picks for the Mac.
    /// Everything that could carry personal text goes through the redactor.
    public func rendered(with redactor: Redactor, bundle: Bundle = .main) -> String {
        var lines = [
            String(localized: "## Miri diagnostics", bundle: bundle), "",
            String(localized: "- Miri: \(appVersion)", bundle: bundle),
            String(localized: "- Engine: \(engineRevision)", bundle: bundle),
            String(localized: "- macOS: \(macOSVersion) (\(architecture))", bundle: bundle),
            String(localized: "- Engine status: \(Self.describe(engineState, bundle: bundle))", bundle: bundle),
            String(
                localized:
                    "- Configuration: \(configurationIssue.map { redactor.redact($0.description) } ?? String(localized: "valid", bundle: bundle))",
                bundle: bundle),
            "", String(localized: "### Displays", bundle: bundle), "",
        ]
        for (index, display) in displays.enumerated() {
            // Plain digits, without the grouping separators of a localized number, so reports compare across languages.
            let (number, width, height) = (String(index + 1), String(display.width), String(display.height))
            let (scale, x, y) = (display.scale.formatted(), String(display.x), String(display.y))
            lines.append(
                display.isMain
                    ? String(
                        localized:
                            "- Display \(number) (main): \(width) x \(height) points at \(scale)x, origin (\(x), \(y))",
                        bundle: bundle)
                    : String(
                        localized: "- Display \(number): \(width) x \(height) points at \(scale)x, origin (\(x), \(y))",
                        bundle: bundle)
            )
        }
        lines += ["", String(localized: "### Setup checks", bundle: bundle), ""]
        for check in setupChecks { lines.append("- \(check.title): \(Self.describe(check.status, bundle: bundle))") }
        if let health = EngineHealthSummary.extract(fromLog: log) {
            // Not interface text: technical diagnostics metric summary.
            lines.append("- slow_ticks: \(health.slowTickCount) (max_tick_ms=\(health.maxTickMs))")
        }
        if !crashSummaries.isEmpty {
            // Not interface text: technical crash-report heading and stack summary for issue reports.
            lines += ["", "### Crash reports (local, redacted)", ""]
            for crash in crashSummaries {
                let frames = crash.topFrames.isEmpty ? "none" : crash.topFrames.joined(separator: " -> ")
                lines.append(
                    redactor.redact("- \(crash.timestamp) \(crash.appName) (\(crash.exception)): \(frames)"))
            }
        }
        lines += [
            "", String(localized: "### Engine log (redacted)", bundle: bundle), "", "```",
            redactor.redact(log).trimmingCharacters(in: .newlines), "```",
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    private static func describe(_ state: EngineState, bundle: Bundle) -> String {
        switch state {
        case .stopped: String(localized: "stopped", bundle: bundle)
        case .running: String(localized: "running", bundle: bundle)
        case .restarting(let crashes): String(localized: "restarting after \(crashes) crashes", bundle: bundle)
        case .failed(let reason): String(localized: "failed: \(reason)", bundle: bundle)
        }
    }

    private static func describe(_ status: SetupStatus, bundle: Bundle) -> String {
        switch status {
        case .passed: String(localized: "passed", bundle: bundle)
        case .problem(let message): String(localized: "problem: \(message)", bundle: bundle)
        case .notChecked: String(localized: "not checked", bundle: bundle)
        case .unableToVerify: String(localized: "unable to verify", bundle: bundle)
        }
    }
}
