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
        SettingsPage(title: String(localized: "Diagnostics")) {
            if case .failed(let reason) = model.engineState {
                Banner(kind: model.failureKind, title: model.statusText, detail: reason) {
                    Button("Restart Engine") { model.restart() }
                        .prominentButton()
                }
            }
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
                .scrollIndicators(.hidden)
                .defaultScrollAnchor(.bottom)
                .accessibilityLabel("Engine log")
                .frame(height: 280)
                .background(Palette.logBackground, in: .rect(cornerRadius: 10))
                // The log box is dark in both appearances, so its scroll bar is too.
                .environment(\.colorScheme, .dark)
            }
            HStack(spacing: 10) {
                logButtons
            }
            SettingsSection(String(localized: "Feedback")) {
                SettingsRow(title: AppIdentity.supportEmail) {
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
        Button("Review Diagnostics…") { presenter?.show(.diagnostics) }
            .help(String(localized: "Logs stay on this Mac. Miri sends no telemetry."))
            .fixedSize()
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
                Text("Diagnostics report")
                    .font(.heroTitle)
                    .foregroundStyle(Palette.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Text(
                    "Window titles, document paths, user names, and your configuration file are removed. Miri sends nothing automatically."
                )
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
            .scrollIndicators(.hidden)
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
        Button("Copy and Draft Email…") {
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
