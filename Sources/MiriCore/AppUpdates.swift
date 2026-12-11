import Foundation

/// How Miri was installed, which decides whether Sparkle or Homebrew manages updates.
public enum AppInstallChannel: Equatable, Sendable {
    /// Local development build (`io.github.samanyudas.miri.dev`); never self-updates.
    case developer
    /// Installed via Homebrew Cask; updated through `brew upgrade` so Homebrew stays in sync.
    case homebrew(upgradeCommand: String)
    /// Installed directly (for example from the signed DMG); updated through Sparkle.
    case direct

    public static let defaultHomebrewUpgradeCommand = "brew upgrade --cask miri"  // Not interface text
    public static let defaultCaskroomRoots: [URL] = [
        URL(fileURLWithPath: "/opt/homebrew/Caskroom/miri", isDirectory: true),  // Not interface text
        URL(fileURLWithPath: "/usr/local/Caskroom/miri", isDirectory: true),  // Not interface text
    ]
    public static let defaultApplicationsPath = "/Applications/Miri.app"  // Not interface text

    public static func detect(
        bundleIdentifier: String?,
        bundleURL: URL,
        caskroomRoots: [URL] = defaultCaskroomRoots,
        applicationsPath: String = defaultApplicationsPath,
        fileManager: FileManager = .default
    ) -> AppInstallChannel {
        if bundleIdentifier == "io.github.samanyudas.miri.dev" {
            return .developer
        }

        let resolvedBundlePath = bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
        let standardizedBundlePath = bundleURL.standardizedFileURL.path
        let standardizedApplicationsPath = URL(fileURLWithPath: applicationsPath).standardizedFileURL.path

        for root in caskroomRoots {
            let rootPath = root.standardizedFileURL.path
            let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"

            if resolvedBundlePath.hasPrefix(prefix) || standardizedBundlePath.hasPrefix(prefix) {
                return .homebrew(upgradeCommand: defaultHomebrewUpgradeCommand)
            }

            if standardizedBundlePath == standardizedApplicationsPath {
                let metadataPath = root.appendingPathComponent(".metadata", isDirectory: true).path
                var isDirectory: ObjCBool = false
                if fileManager.fileExists(atPath: metadataPath, isDirectory: &isDirectory), isDirectory.boolValue {
                    return .homebrew(upgradeCommand: defaultHomebrewUpgradeCommand)
                }
            }
        }

        return .direct
    }
}
