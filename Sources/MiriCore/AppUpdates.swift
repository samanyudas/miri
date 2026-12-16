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

/// Window-level policy keeping Sparkle update windows and alerts above Miri's floating Settings window.
public enum UpdateWindowPolicy {
    /// Whether an app window should be raised to Miri's floating window level so it opens above Miri Settings.
    ///
    /// - Parameters:
    ///   - isVisible: `true` when the window is currently on screen (hidden/closed windows must never be resurrected).
    ///   - isOwnedBySparkleBundle: `true` when the window's controller comes from `Sparkle.framework`
    ///     (`SUUpdateAlert`, `SUStatusController`, `SUUpdatePermissionPrompt`).
    ///   - isActiveModalAlert: `true` when Sparkle is presenting a modal alert (`standardUserDriverWillShowModalAlert`
    ///     through `standardUserDriverDidShowModalAlert`) and this window is `NSApp.modalWindow`.
    ///   - isAttachedSheet: `true` when the window has a `sheetParent` (sheets already track their parent).
    ///   - isMiriWindow: `true` for Miri's own presented windows and panels.
    ///   - currentLevel: The window's current `NSWindow.Level.rawValue`.
    ///   - floatingLevel: `NSWindow.Level.floating.rawValue`.
    public static func shouldElevateWindow(
        isVisible: Bool,
        isOwnedBySparkleBundle: Bool,
        isActiveModalAlert: Bool,
        isAttachedSheet: Bool,
        isMiriWindow: Bool,
        currentLevel: Int,
        floatingLevel: Int
    ) -> Bool {
        guard isVisible, !isAttachedSheet, !isMiriWindow, currentLevel < floatingLevel else {
            return false
        }
        return isOwnedBySparkleBundle || isActiveModalAlert
    }
}
