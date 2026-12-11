import Foundation
import MiriCore
import Testing

struct AppUpdatesTests {
    @Test func developerBuildIsAlwaysDeveloperChannel() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let caskroom = temp.appendingPathComponent("Caskroom/miri", isDirectory: true)
        try FileManager.default.createDirectory(
            at: caskroom.appendingPathComponent(".metadata", isDirectory: true),
            withIntermediateDirectories: true)

        let channel = AppInstallChannel.detect(
            bundleIdentifier: "io.github.samanyudas.miri.dev",
            bundleURL: temp.appendingPathComponent("Applications/Miri.app"),
            caskroomRoots: [caskroom],
            applicationsPath: temp.appendingPathComponent("Applications/Miri.app").path)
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
            caskroomRoots: [temp.appendingPathComponent("Caskroom/miri", isDirectory: true)],
            applicationsPath: appURL.path)
        #expect(channel == .direct)
    }

    @Test func homebrewDetectedWhenInstalledInApplicationsWithCaskroomMetadata() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let caskroom = temp.appendingPathComponent("Caskroom/miri", isDirectory: true)
        try FileManager.default.createDirectory(
            at: caskroom.appendingPathComponent(".metadata/1.0.0", isDirectory: true),
            withIntermediateDirectories: true)
        let appURL = temp.appendingPathComponent("Applications/Miri.app")

        let channel = AppInstallChannel.detect(
            bundleIdentifier: "io.github.samanyudas.miri",
            bundleURL: appURL,
            caskroomRoots: [caskroom],
            applicationsPath: appURL.path)
        #expect(channel == .homebrew(upgradeCommand: AppInstallChannel.defaultHomebrewUpgradeCommand))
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
            caskroomRoots: [caskroom],
            applicationsPath: temp.appendingPathComponent("Applications/Miri.app").path)
        #expect(channel == .homebrew(upgradeCommand: AppInstallChannel.defaultHomebrewUpgradeCommand))
    }

    @Test func bundleOutsideApplicationsStaysDirectEvenWhenCaskroomExists() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }

        let caskroom = temp.appendingPathComponent("Caskroom/miri", isDirectory: true)
        try FileManager.default.createDirectory(
            at: caskroom.appendingPathComponent(".metadata", isDirectory: true),
            withIntermediateDirectories: true)
        let downloadsAppURL = temp.appendingPathComponent("Downloads/Miri.app")

        let channel = AppInstallChannel.detect(
            bundleIdentifier: "io.github.samanyudas.miri",
            bundleURL: downloadsAppURL,
            caskroomRoots: [caskroom],
            applicationsPath: temp.appendingPathComponent("Applications/Miri.app").path)
        #expect(channel == .direct)
    }
}
