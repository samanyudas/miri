import AppKit
import MiriCore
import SwiftUI

struct DiagnosticsSettings: View {
    private struct LogEntry: Equatable {
        let prefix: String?
        let message: String
    }

    let model: AppModel
    @Environment(\.presenter) private var presenter
    @State private var logTail: [LogEntry] = []

    var body: some View {
        SettingsPage(
            title: String(localized: "Diagnostics"),
            subtitle: String(localized: "Engine health and local logs.")
        ) {
            if case .failed(let reason) = model.engineState {
                Banner(kind: .error, title: model.statusText, detail: reason) {
                    Button("Restart Engine") { model.restart() }
                        .prominentButton()
                }
            }
            engineFacts
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(title: String(localized: "Engine log")) {
                    Button("Show Logs in Finder") { model.showLogsInFinder() }
                        .controlSize(.small)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        if logTail.isEmpty { Text("The log is empty.") }
                        ForEach(logTail.indices, id: \.self) { index in logLine(logTail[index]) }
                    }
                    .font(.monoSmall)
                    .foregroundStyle(Palette.logText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                }
                .defaultScrollAnchor(.bottom)
                .accessibilityLabel("Engine log")
                .frame(height: 200)
                .background(Palette.logBackground, in: .rect(cornerRadius: 10))
                // The log box is dark in both appearances, so its scroll bar is too.
                .environment(\.colorScheme, .dark)
            }
            // When a translation makes the row too long, the note moves under the buttons instead of cutting them off.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    logButtons
                    privacyNote
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) { logButtons }
                    privacyNote
                }
            }
            SettingsSection(String(localized: "Feedback")) {
                SettingsRow(
                    title: String(localized: "Send feedback"),
                    detail: String(localized: "Opens your email app addressed to support@miriwm.app.")
                ) {
                    Button("Send Feedback…") { NSWorkspace.shared.open(Feedback.email) }
                        // A long translated title stays whole, and the row's text wraps instead.
                        .fixedSize()
                }
            }
        }
        // The log keeps growing while the engine runs, so the page reads it again every second while it shows.
        .task {
            while !Task.isCancelled {
                readLog()
                // Poll: refresh the tail of engine.log while the Diagnostics page is open.
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    @ViewBuilder private var logButtons: some View {
        // A failed engine has Restart Engine in the banner above.
        switch model.engineState {
        // A healthy engine needs no next step, so Restart Engine is a plain button here.
        case .running, .restarting:
            Button("Restart Engine") { model.restart() }
                .disabled(!model.engineState.isRunning)
                .fixedSize()
        case .failed, .stopped: EmptyView()
        }
        Button("Copy Diagnostics…") { presenter?.show(.diagnostics) }.fixedSize()
    }

    private var privacyNote: some View {
        Text("Logs stay on this Mac. Miri sends no telemetry.")
            .font(.detail)
            .foregroundStyle(Palette.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var engineFacts: some View {
        HStack(spacing: 0) {
            fact(String(localized: "Engine"), value: engineWord, dot: model.stateColor)
            Rectangle().fill(Palette.divider).frame(width: 1)
            fact(
                String(localized: "Process"), value: processText, dot: nil,
                muted: !model.engineState.isRunning)
            Rectangle().fill(Palette.divider).frame(width: 1)
            fact(String(localized: "Displays"), value: "\(model.screenNames.count)", dot: nil)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(Palette.group, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.groupRing, lineWidth: 1))
    }

    /// One fact. A missing value, such as no engine process, is drawn quieter than real data.
    private func fact(_ title: String, value: String, dot: Color?, muted: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.detail)
                .foregroundStyle(Palette.secondaryText)
            HStack(spacing: 7) {
                if let dot { Circle().fill(dot).frame(width: 8, height: 8) }
                Text(value)
                    .font(.heroTitle)
                    .foregroundStyle(muted ? Palette.secondaryText : Palette.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var engineWord: String {
        switch model.engineState {
        case .running: String(localized: "Running")
        case .restarting: String(localized: "Restarting")
        case .failed: String(localized: "Failed")
        case .stopped:
            model.startBlockers.isEmpty ? String(localized: "Stopped") : String(localized: "Waiting for setup")
        }
    }

    private var processText: String {
        switch model.engineState {
        case .running(let pid): String(localized: "pid \(String(pid))")
        case .restarting, .failed, .stopped: String(localized: "None")
        }
    }

    /// One log line. A wrapped message stays indented under its own text, so it never reads as a new entry.
    @ViewBuilder private func logLine(_ entry: LogEntry) -> some View {
        if let prefix = entry.prefix {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(prefix).fixedSize()
                Text(entry.message).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        } else {
            Text(entry.message).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func readLog() {
        // Only a changed log replaces the text, so a selection in it survives the refresh.
        let lines = model.log.tail(maximum: 6_000)
            .split(separator: "\n", omittingEmptySubsequences: true)
            .suffix(40)
            .map { Self.parseLogEntry(String($0)) }
        if Array(lines) != logTail { logTail = Array(lines) }
    }

    /// Keeps the local time, level, and message of an engine log line, and drops the date and the Rust source location.
    /// For example `2026-11-07T09:49:05.422397Z  INFO paneru::ecs: src/ecs.rs:17: Message` becomes
    /// `20:19:05  INFO  Message` in Melbourne. A line in another shape stays as it is.
    private static func parseLogEntry(_ line: String) -> LogEntry {
        guard
            let match = line.wholeMatch(
                of: /(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})\S*\s+(\w+)\s+\S+?:\s+(?:\S+\.rs:\d+:\s+)?(.*)/),
            let date = try? Date(String(match.1) + "Z", strategy: .iso8601)
        else { return LogEntry(prefix: nil, message: line) }
        let time = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
        let level = String(match.2).padding(toLength: 5, withPad: " ", startingAt: 0)
        return LogEntry(prefix: "\(time)  \(level) ", message: String(match.3))
    }
}

struct DiagnosticsView: View {
    let model: AppModel
    @State private var report = ""
    @State private var loading = false
    @State private var copied = false
    @State private var refreshID = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Review the report before you copy it")
                    .font(.heroTitle)
                    .foregroundStyle(Palette.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Text("Miri removes window titles, document paths, user names, and the configuration file.")
                    .font(.detail)
                    .foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                Text(report)
                    .font(.mono)
                    .foregroundStyle(Palette.primaryText)
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
            .overlay {
                if loading && report.isEmpty {
                    ProgressView()
                }
            }
            .background(Palette.group, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.groupRing, lineWidth: 1))
            ButtonRow(spacing: 10) {
                Button("Refresh") { refreshID += 1 }
                    .disabled(loading)
            } content: {
                copyButtons
            }
        }
        .padding(.horizontal, 32)
        .padding(.top, 44)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .background(Palette.content)
        .task(id: refreshID) {
            loading = true
            copied = false
            let text = await model.diagnostics()
            guard !Task.isCancelled else { return }
            report = text
            loading = false
        }
    }

    private var actionsDisabled: Bool { loading || report.isEmpty }

    @ViewBuilder private var copyButtons: some View {
        if copied {
            Label("Copied", systemImage: "checkmark")
                .font(.detail)
                .foregroundStyle(Palette.secondaryText)
        }
        // The person pastes the report into the email, so Miri sends nothing itself.
        Button("Copy and Open Bug Report…") {
            copy()
            NSWorkspace.shared.open(Feedback.bugReport)
        }
        .disabled(actionsDisabled)
        .fixedSize()
        Button("Copy to Clipboard") { copy() }
            .prominentButton()
            .keyboardShortcut(.defaultAction)
            .disabled(actionsDisabled)
            .fixedSize()
    }

    private func copy() {
        guard !report.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
        copied = true
        AccessibilityNotification.Announcement(String(localized: "Copied to the clipboard")).post()
    }
}
