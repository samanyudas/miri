import AppKit
import MiriCore

/// Captures open windows of other apps from the running engine (`query state`) and enriches each with
/// `AXIdentifier` (and falls back to Accessibility directly if the engine is stopped).
enum OpenWindowInspector {
    nonisolated private struct WindowTitleKey: Hashable {
        let bundleID: String
        let title: String
    }

    static func capture(client: EngineClient) async -> [OpenWindowSnapshot] {
        let ownBundleID = Bundle.main.bundleIdentifier
        let apps = AccessibilityWindows.regularApplicationSnapshots()
        return await captureOffMainActor(client: client, ownBundleID: ownBundleID, apps: apps)
    }

    @concurrent
    private static func captureOffMainActor(
        client: EngineClient,
        ownBundleID: String?,
        apps: [AccessibilityWindows.RegularAppSnapshot]
    ) async -> [OpenWindowSnapshot] {
        async let engineWindowsTask: [EngineQueryState.Window]? = {
            guard let state = try? await client.queryState() else { return nil }
            var seen: Set<Int32> = []
            return state.virtualWorkspaces.flatMap(\.windows).filter {
                ($0.column != nil || $0.floating) && !$0.bundleId.isEmpty && $0.bundleId != ownBundleID
                    && seen.insert($0.windowId).inserted
            }
        }()

        let axSnapshots = inspectViaAccessibility(apps: apps)
        let engineWindows = await engineWindowsTask
        guard let engineWindows, !engineWindows.isEmpty else {
            return axSnapshots
        }
        return merge(engineWindows: engineWindows, axSnapshots: axSnapshots)
    }

    nonisolated private static func merge(
        engineWindows: [EngineQueryState.Window],
        axSnapshots: [OpenWindowSnapshot]
    ) -> [OpenWindowSnapshot] {
        let axByID = Dictionary(
            axSnapshots.filter { $0.id != 0 }.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        // Only use (bundleID, title) fallback when that key is unique on BOTH sides and has no conflicting CGWindowID.
        let axGrouped = Dictionary(grouping: axSnapshots) { WindowTitleKey(bundleID: $0.bundleID, title: $0.title) }
        let engineGrouped = Dictionary(grouping: engineWindows) {
            WindowTitleKey(bundleID: $0.bundleId, title: $0.title)
        }
        return engineWindows.map { entry in
            let windowID = UInt32(bitPattern: entry.windowId)
            let key = WindowTitleKey(bundleID: entry.bundleId, title: entry.title)
            let uniqueByTitle: OpenWindowSnapshot? = {
                guard engineGrouped[key]?.count == 1,
                    let matches = axGrouped[key], matches.count == 1,
                    matches[0].id == 0 || matches[0].id == windowID
                else { return nil }
                return matches[0]
            }()
            let ax = axByID[windowID] ?? uniqueByTitle
            return OpenWindowSnapshot(
                id: windowID,
                pid: ax?.pid ?? 0,
                bundleID: entry.bundleId,
                appName: entry.appName,
                title: entry.title,
                role: entry.role ?? ax?.role,
                subrole: entry.subrole ?? ax?.subrole,
                identifier: ax?.identifier,
                isFloating: entry.floating,
                autoFloats: entry.autoFloats ?? ax?.autoFloats ?? false,
                manualOverride: entry.manualOverride)
        }
        .sorted {
            let appOrder = $0.appName.localizedStandardCompare($1.appName)
            if appOrder != .orderedSame { return appOrder == .orderedAscending }
            let titleOrder = $0.title.localizedStandardCompare($1.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            return $0.id < $1.id
        }
    }

    nonisolated private static func inspectViaAccessibility(
        apps: [AccessibilityWindows.RegularAppSnapshot]
    ) -> [OpenWindowSnapshot] {
        guard AccessibilityWindows.isTrusted else { return [] }
        var snapshots: [OpenWindowSnapshot] = []
        for app in apps {
            if Task.isCancelled { return [] }
            for window in AccessibilityWindows.windows(of: app.pid) {
                if Task.isCancelled { return [] }
                guard AccessibilityWindows.attribute(kAXMinimizedAttribute, of: window) as? Bool != true else {
                    continue
                }
                let role = AccessibilityWindows.attribute(kAXRoleAttribute, of: window) as? String
                let subrole = AccessibilityWindows.attribute(kAXSubroleAttribute, of: window) as? String
                let title = (AccessibilityWindows.attribute(kAXTitleAttribute, of: window) as? String) ?? ""
                // Not interface text
                let rawIdentifier = AccessibilityWindows.attribute("AXIdentifier", of: window) as? String
                let identifier = rawIdentifier?.isEmpty == false ? rawIdentifier : nil
                let autoFloats = AccessibilityWindows.isAttributeSettable(kAXSizeAttribute, of: window) == false
                snapshots.append(
                    OpenWindowSnapshot(
                        id: AccessibilityWindows.windowID(of: window),
                        pid: app.pid,
                        bundleID: app.bundleID,
                        appName: app.appName,
                        title: title,
                        role: role,
                        subrole: subrole,
                        identifier: identifier,
                        isFloating: false,
                        autoFloats: autoFloats,
                        hasLivePlacement: false))
            }
        }
        return snapshots
    }
}
