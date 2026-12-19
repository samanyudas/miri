import AppKit
import MiriCore
import SwiftUI

struct MenuContent: View {
    let model: AppModel
    let presenter: WindowPresenter

    var body: some View {
        if model.isLicenseBlockingStart {
            Text(model.statusText)
            Divider()
            Button("Activate Miri…") { presenter.show(.licenseGate) }
            Divider()
            Button("Quit Miri") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        } else {
            Text(model.statusText)
            if let issue = model.configurationIssue {
                Text(issue.menuSummary)
                    .help(issue.description)
            }
            Divider()
            switch model.engineState {
            case .running, .restarting:
                Button("Restart Engine") { model.restart() }
                    .disabled(!model.engineState.isRunning)
                Button("Stop Window Management") { model.stop() }
                // When the engine exits, it moves each window it arranged back to its frame from before it started.
                Text("Windows open before Miri started go back to where they were.")
            case .failed:
                Button("Restart Engine") { model.restart() }
                Button("Show Logs in Finder") { model.showLogsInFinder() }
            case .stopped where !model.startBlockers.isEmpty:
                Button(setupCheckerTitle) { presenter.showSettings(.setup) }
                Button(AppModel.cancelAutomaticStartTitle) { model.stop() }
                Text(AppModel.startsWhenReadySentence)
            case .stopped:
                Button("Start Window Management") { model.start() }
            }
            Divider()
            Button("Find a Window…") { presenter.windowPicker.show() }
                .disabled(!model.engineState.isRunning)
            Button("Settings…") { presenter.show(.settings) }
                .keyboardShortcut(",")
            if model.updater.supportsSparkle {
                Button("Check for Updates…") { model.updater.checkForUpdates() }
                    .disabled(!model.updater.canCheckForUpdates)
            }
            if model.startBlockers.isEmpty {
                Button(setupCheckerTitle) { presenter.showSettings(.setup) }
            }
            Button("Copy Diagnostics…") { presenter.show(.diagnostics) }
            Button("Send Feedback…") { NSWorkspace.shared.open(Feedback.email) }
            Divider()
            Button("Quit Miri") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
    }

    /// Names how many setup checks to review, with the same count as the Setup badge in Settings.
    private var setupCheckerTitle: String {
        let count = model.setupReviewCount
        return count == 0
            ? String(localized: "Setup Checker…") : String(localized: "Setup Checker… (\(count) to review)")
    }
}
