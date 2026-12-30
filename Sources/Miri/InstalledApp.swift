import AppKit

/// An app shown in the shortcut exceptions and window rules pickers.
/// Resolved metadata and icons are cached in memory on the main actor so SwiftUI `body` evaluations
/// do not hit `NSWorkspace`, `Bundle`, or disk synchronously on every redraw.
struct InstalledApp: Identifiable, Hashable {
    let bundleID: String
    let name: String
    let path: String?

    var id: String { bundleID }

    var icon: NSImage? {
        guard let path else { return nil }
        if let cached = Self.iconCache[path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        Self.iconCache[path] = image
        return image
    }

    private static var resolvedCache: [String: InstalledApp] = [:]
    private static var iconCache: [String: NSImage] = [:]

    static func resolve(bundleID: String) -> InstalledApp {
        guard !bundleID.isEmpty else {
            return InstalledApp(bundleID: "", name: "", path: nil)
        }
        if let cached = resolvedCache[bundleID] {
            return cached
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let name = displayName(for: url) ?? bundleID
            let resolved = InstalledApp(bundleID: bundleID, name: name, path: url.path)
            resolvedCache[bundleID] = resolved
            return resolved
        }
        if let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID }) {
            let path = running.bundleURL?.path
            let name = running.localizedName ?? bundleID
            let resolved = InstalledApp(bundleID: bundleID, name: name, path: path)
            resolvedCache[bundleID] = resolved
            return resolved
        }
        // Do not cache missing apps so newly installed or launched apps resolve without restarting Miri.
        return InstalledApp(bundleID: bundleID, name: bundleID, path: nil)
    }

    static func loadAllInstalled() async -> [InstalledApp]? {
        guard !Task.isCancelled else { return nil }
        let ownBundleID = Bundle.main.bundleIdentifier
        var byID: [String: InstalledApp] = [:]

        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bundleID = app.bundleIdentifier, bundleID != ownBundleID else { continue }
            let path = app.bundleURL?.path
            let name = app.localizedName ?? app.bundleURL.flatMap(Self.displayName(for:)) ?? bundleID
            byID[bundleID] = InstalledApp(bundleID: bundleID, name: name, path: path)
        }

        guard let scanned = await scanApplicationBundles(ownBundleID: ownBundleID, existingIDs: Set(byID.keys)),
            !Task.isCancelled
        else { return nil }
        for entry in scanned where byID[entry.bundleID] == nil {
            byID[entry.bundleID] = InstalledApp(bundleID: entry.bundleID, name: entry.name, path: entry.path)
        }
        for (bundleID, app) in byID {
            resolvedCache[bundleID] = app
        }
        return byID.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    @concurrent
    private static func scanApplicationBundles(
        ownBundleID: String?, existingIDs: Set<String>
    ) async -> [(bundleID: String, name: String, path: String)]? {
        let roots = [
            URL(fileURLWithPath: "/Applications"),  // Not interface text
            URL(fileURLWithPath: "/System/Applications"),  // Not interface text
            URL(fileURLWithPath: "/System/Applications/Utilities"),  // Not interface text
            FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications"),  // Not interface text
        ]
        var seen = existingIDs
        var results: [(bundleID: String, name: String, path: String)] = []
        for root in roots {
            guard !Task.isCancelled else { return nil }
            guard
                let items = try? FileManager.default.contentsOfDirectory(
                    at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            else { continue }
            for url in items where url.pathExtension == "app" {
                guard !Task.isCancelled else { return nil }
                guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier,
                    bundleID != ownBundleID, seen.insert(bundleID).inserted
                else { continue }
                let name = displayName(for: url) ?? bundleID
                results.append((bundleID: bundleID, name: name, path: url.path))
            }
        }
        return Task.isCancelled ? nil : results
    }

    nonisolated private static func displayName(for url: URL) -> String? {
        if let bundle = Bundle(url: url) {
            for dictionary in [bundle.localizedInfoDictionary, bundle.infoDictionary] {
                if let display = dictionary?["CFBundleDisplayName"] as? String, !display.isEmpty {
                    return display
                }
                if let name = dictionary?["CFBundleName"] as? String, !name.isEmpty {
                    return name
                }
            }
        }
        let stem = url.deletingPathExtension().lastPathComponent
        return stem.isEmpty ? nil : stem
    }
}
