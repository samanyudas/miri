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

    public static func detect(
        bundleIdentifier: String?,
        bundleURL: URL,
        caskroomRoots: [URL] = defaultCaskroomRoots,
        fileManager: FileManager = .default
    ) -> AppInstallChannel {
        if bundleIdentifier == "io.github.samanyudas.miri.dev" {
            return .developer
        }

        let resolvedBundlePath = bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
        let standardizedBundlePath = bundleURL.standardizedFileURL.path
        let bundleName = bundleURL.lastPathComponent

        for root in caskroomRoots {
            let rootPath = root.standardizedFileURL.path
            let resolvedRootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
            let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            let resolvedPrefix = resolvedRootPath.hasSuffix("/") ? resolvedRootPath : resolvedRootPath + "/"

            if resolvedBundlePath.hasPrefix(resolvedPrefix) || standardizedBundlePath.hasPrefix(prefix) {
                return .homebrew(upgradeCommand: defaultHomebrewUpgradeCommand)
            }

            guard
                let entries = try? fileManager.contentsOfDirectory(
                    at: root,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                )
            else {
                continue
            }

            for versionDir in entries {
                let versionDirURL = URL(fileURLWithPath: versionDir.path, isDirectory: true)
                let stagedApp = versionDirURL.appendingPathComponent(bundleName)
                guard let destination = try? fileManager.destinationOfSymbolicLink(atPath: stagedApp.path) else {
                    continue
                }
                let targetURL = URL(fileURLWithPath: destination, relativeTo: versionDirURL)
                let resolvedTargetPath = targetURL.resolvingSymlinksInPath().standardizedFileURL.path
                if resolvedTargetPath == resolvedBundlePath
                    || targetURL.standardizedFileURL.path == standardizedBundlePath
                {
                    return .homebrew(upgradeCommand: defaultHomebrewUpgradeCommand)
                }
            }
        }

        return .direct
    }
}
