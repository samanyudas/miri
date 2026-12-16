import Foundation
import MiriCore
import Testing

struct AppUpdatesTests {
    @Test func developerBuildIsAlwaysDeveloperChannel() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let caskroom = temp.appendingPathComponent("Caskroom/miri", isDirectory: true)
        let versionDir = caskroom.appendingPathComponent("1.0.0", isDirectory: true)
        try FileManager.default.createDirectory(at: versionDir, withIntermediateDirectories: true)
        let appURL = temp.appendingPathComponent("Applications/Miri.app")
        try FileManager.default.createSymbolicLink(
            at: versionDir.appendingPathComponent("Miri.app"),
            withDestinationURL: appURL)

        let channel = AppInstallChannel.detect(
            bundleIdentifier: "io.github.samanyudas.miri.dev",
            bundleURL: appURL,
            caskroomRoots: [caskroom])
        #expect(channel == .developer)
    }

    @Test func directInstallWhenNoHomebrewCaskroomExists() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let appURL = temp.appendingPathComponent("Applications/Miri.app")
        let channel = AppInstallChannel.detect(
            bundleIdentifier: "io.github.samanyudas.miri",
            bundleURL: appURL,
            caskroomRoots: [temp.appendingPathComponent("Caskroom/miri", isDirectory: true)])
        #expect(channel == .direct)
    }

    @Test func homebrewDetectedWhenStagedSymlinkMatchesBundlePath() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let caskroom = temp.appendingPathComponent("Caskroom/miri", isDirectory: true)
        let versionDir = caskroom.appendingPathComponent("1.0.0", isDirectory: true)
        try FileManager.default.createDirectory(at: versionDir, withIntermediateDirectories: true)
        let customAppDir = temp.appendingPathComponent("UserApplications", isDirectory: true)
        try FileManager.default.createDirectory(at: customAppDir, withIntermediateDirectories: true)
        let appURL = customAppDir.appendingPathComponent("Miri.app", isDirectory: true)
        try FileManager.default.createDirectory(at: appURL, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: versionDir.appendingPathComponent("Miri.app"),
            withDestinationURL: appURL)

        let channel = AppInstallChannel.detect(
            bundleIdentifier: "io.github.samanyudas.miri",
            bundleURL: appURL,
            caskroomRoots: [caskroom])
        #expect(channel == .homebrew(upgradeCommand: AppInstallChannel.defaultHomebrewUpgradeCommand))
    }

    @Test func separateDirectCopyStaysDirectWhenHomebrewUsesDifferentAppdir() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let caskroom = temp.appendingPathComponent("Caskroom/miri", isDirectory: true)
        let versionDir = caskroom.appendingPathComponent("1.0.0", isDirectory: true)
        try FileManager.default.createDirectory(at: versionDir, withIntermediateDirectories: true)
        let homebrewApp = temp.appendingPathComponent("UserApplications/Miri.app", isDirectory: true)
        try FileManager.default.createDirectory(at: homebrewApp, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: versionDir.appendingPathComponent("Miri.app"),
            withDestinationURL: homebrewApp)

        let directApp = temp.appendingPathComponent("Applications/Miri.app", isDirectory: true)
        try FileManager.default.createDirectory(at: directApp, withIntermediateDirectories: true)

        let channel = AppInstallChannel.detect(
            bundleIdentifier: "io.github.samanyudas.miri",
            bundleURL: directApp,
            caskroomRoots: [caskroom])
        #expect(channel == .direct)
    }

    @Test func homebrewDetectedWhenBundleRunsFromInsideCaskroom() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let caskroom = temp.appendingPathComponent("Caskroom/miri", isDirectory: true)
        let appURL = caskroom.appendingPathComponent("1.0.0/Miri.app")

        let channel = AppInstallChannel.detect(
            bundleIdentifier: "io.github.samanyudas.miri",
            bundleURL: appURL,
            caskroomRoots: [caskroom])
        #expect(channel == .homebrew(upgradeCommand: AppInstallChannel.defaultHomebrewUpgradeCommand))
    }

    @Test func sparkleWindowPolicyElevatesSparkleControllersAndModalAlertsOnly() {
        let floating = 3
        let normal = 0
        let statusBar = 25

        // Sparkle's SUUpdateAlert / SUStatusController at normal level should be elevated to floating.
        #expect(
            UpdateWindowPolicy.shouldElevateWindow(
                isVisible: true, isOwnedBySparkleBundle: true, isActiveModalAlert: false,
                isAttachedSheet: false, isMiriWindow: false,
                currentLevel: normal, floatingLevel: floating))

        // Sparkle's active modal NSAlert ("You're up to date!" / update error) should be elevated.
        #expect(
            UpdateWindowPolicy.shouldElevateWindow(
                isVisible: true, isOwnedBySparkleBundle: false, isActiveModalAlert: true,
                isAttachedSheet: false, isMiriWindow: false,
                currentLevel: normal, floatingLevel: floating))

        // Hidden or already-closed windows are never elevated or brought back on screen.
        #expect(
            !UpdateWindowPolicy.shouldElevateWindow(
                isVisible: false, isOwnedBySparkleBundle: true, isActiveModalAlert: true,
                isAttachedSheet: false, isMiriWindow: false,
                currentLevel: normal, floatingLevel: floating))

        // Unrelated normal windows outside a Sparkle modal session stay untouched.
        #expect(
            !UpdateWindowPolicy.shouldElevateWindow(
                isVisible: true, isOwnedBySparkleBundle: false, isActiveModalAlert: false,
                isAttachedSheet: false, isMiriWindow: false,
                currentLevel: normal, floatingLevel: floating))

        // Already-floating Sparkle windows and status-bar windows stay untouched (idempotent).
        #expect(
            !UpdateWindowPolicy.shouldElevateWindow(
                isVisible: true, isOwnedBySparkleBundle: true, isActiveModalAlert: true,
                isAttachedSheet: false, isMiriWindow: false,
                currentLevel: floating, floatingLevel: floating))
        #expect(
            !UpdateWindowPolicy.shouldElevateWindow(
                isVisible: true, isOwnedBySparkleBundle: false, isActiveModalAlert: true,
                isAttachedSheet: false, isMiriWindow: false,
                currentLevel: statusBar, floatingLevel: floating))

        // Attached sheets and Miri's own windows are never re-leveled.
        #expect(
            !UpdateWindowPolicy.shouldElevateWindow(
                isVisible: true, isOwnedBySparkleBundle: true, isActiveModalAlert: true,
                isAttachedSheet: true, isMiriWindow: false,
                currentLevel: normal, floatingLevel: floating))
        #expect(
            !UpdateWindowPolicy.shouldElevateWindow(
                isVisible: true, isOwnedBySparkleBundle: false, isActiveModalAlert: true,
                isAttachedSheet: false, isMiriWindow: true,
                currentLevel: normal, floatingLevel: floating))
    }
}
