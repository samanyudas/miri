import Foundation

public struct WindowSearch: Sendable {
    public struct Window: Equatable, Identifiable, Sendable {
        public let windowId: Int32
        public let bundleId: String
        public let appName: String
        public let title: String
        public let focused: Bool
        public let floating: Bool
        public let minimized: Bool
        public let visible: Bool
        /// 1-based column position on its strip, or `nil` when floating or minimized.
        public let column: Int?
        /// 1-based position inside a stacked column when `stackCount > 1`, otherwise `nil`.
        public let stackRow: Int?
        /// Number of windows in this column when tiled, or `0` when floating.
        public let stackCount: Int
        public let isOnActiveSpace: Bool
        public let frame: EngineQueryState.Frame?

        public var id: Int32 { windowId }

        /// True when the window title repeats the app name verbatim, so the UI can omit the duplicate subtitle.
        public var repeatsAppName: Bool {
            !title.isEmpty && title.localizedCaseInsensitiveCompare(appName) == .orderedSame
        }
    }

    public struct AppGroup: Equatable, Identifiable, Sendable {
        public let appName: String
        public let bundleId: String
        public let windows: [Window]

        public var id: String { "\(bundleId)::\(appName)" }
    }

    private struct ColumnKey: Hashable {
        let nativeWorkspaceId: UInt64
        let workspaceNumber: UInt32
        let column: UInt32
    }

    private let windows: [Window]

    public var totalCount: Int { windows.count }

    public init(state: EngineQueryState, excludingBundle bundleId: String?) {
        var seen: Set<Int32> = []
        var entries: [(workspace: EngineQueryState.Workspace, window: EngineQueryState.Window)] = []
        var columnCounts: [ColumnKey: Int] = [:]

        for workspace in state.virtualWorkspaces {
            for window in workspace.windows {
                guard window.column != nil || window.floating || window.minimized,
                    window.bundleId != bundleId,
                    seen.insert(window.id).inserted
                else { continue }
                entries.append((workspace, window))
                if let col = window.column, !window.floating, !window.minimized {
                    let key = ColumnKey(
                        nativeWorkspaceId: workspace.nativeWorkspaceId,
                        workspaceNumber: workspace.number,
                        column: col)
                    columnCounts[key, default: 0] += 1
                }
            }
        }

        let activeSpaceId = state.active.nativeWorkspaceId
        let activeVirtualNumber = state.active.virtualWorkspaceNumber

        windows =
            entries
            .sorted { lhs, rhs in
                if lhs.window.focused != rhs.window.focused { return lhs.window.focused }
                if lhs.window.minimized != rhs.window.minimized { return !lhs.window.minimized }
                let appOrder = lhs.window.appName.localizedStandardCompare(rhs.window.appName)
                if appOrder != .orderedSame { return appOrder == .orderedAscending }
                let lhsTitle = EngineQueryState.normalizedTitle(lhs.window.title)
                let rhsTitle = EngineQueryState.normalizedTitle(rhs.window.title)
                let titleOrder = lhsTitle.localizedStandardCompare(rhsTitle)
                if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
                return lhs.window.id < rhs.window.id
            }
            .map { entry in
                let window = entry.window
                let workspace = entry.workspace
                let isFloating = window.floating
                let isMinimized = window.minimized
                let colZero = (isFloating || isMinimized) ? nil : window.column
                let count: Int
                if let colZero {
                    let key = ColumnKey(
                        nativeWorkspaceId: workspace.nativeWorkspaceId,
                        workspaceNumber: workspace.number,
                        column: colZero)
                    count = columnCounts[key] ?? 1
                } else {
                    count = 0
                }
                let stackRow: Int? =
                    if count > 1, let rowZero = window.row {
                        Int(rowZero) + 1
                    } else {
                        nil
                    }
                let isActiveSpace: Bool =
                    if let activeSpaceId {
                        workspace.nativeWorkspaceId == activeSpaceId
                            && (activeVirtualNumber == nil || workspace.number == activeVirtualNumber)
                    } else {
                        workspace.active || workspace.shown
                    }
                return Window(
                    windowId: window.windowId,
                    bundleId: window.bundleId,
                    appName: window.appName,
                    title: EngineQueryState.normalizedTitle(window.title),
                    focused: window.focused,
                    floating: isFloating,
                    minimized: isMinimized,
                    visible: window.visible,
                    column: colZero.map { Int($0) + 1 },
                    stackRow: stackRow,
                    stackCount: count,
                    isOnActiveSpace: isActiveSpace,
                    frame: window.frame)
            }
    }

    public func matching(_ query: String) -> [Window] {
        FuzzyTextSearch.rank(windows, query: query) { [$0.title, $0.appName, "\($0.appName) \($0.title)"] }
    }

    /// Pre-selects the first non-focused window when the query is empty so pressing Return switches windows instead of
    /// focusing the one already in front.
    public static func defaultSelectionIndex(in results: [Window], query: String) -> Int {
        guard query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            results.count > 1,
            results[0].focused
        else { return 0 }
        return 1
    }

    /// Groups `windows` by app in order of first appearance so search ranking stays intact across groups.
    public static func groupedByApp(_ windows: [Window]) -> [AppGroup] {
        var order: [String] = []
        var buckets: [String: (appName: String, bundleId: String, windows: [Window])] = [:]
        for window in windows {
            let key = "\(window.bundleId)::\(window.appName)"
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = (window.appName, window.bundleId, [window])
            } else {
                buckets[key]?.windows.append(window)
            }
        }
        return order.compactMap { key in
            guard let bucket = buckets[key] else { return nil }
            return AppGroup(appName: bucket.appName, bundleId: bucket.bundleId, windows: bucket.windows)
        }
    }

    /// Returns coalesced character ranges in `text` that match `query` for inline fuzzy-match highlighting.
    public static func highlightRanges(in text: String, for query: String) -> [Range<String.Index>] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !text.isEmpty else { return [] }

        let indices = Array(text.indices)
        let foldedChars: [String] = indices.map { FuzzyTextSearch.normalize(String(text[$0])) }
        let normalizedQuery = FuzzyTextSearch.normalize(trimmed)
        let queryChars = Array(normalizedQuery).map { String($0) }

        if let substringMatch = findSubstringMatch(queryChars, in: foldedChars) {
            return coalesce(substringMatch, in: text, indices: indices)
        }

        let tokens = normalizedQuery.split(whereSeparator: \.isWhitespace).map { Array($0).map(String.init) }
        if tokens.count > 1 {
            var matched: Set<Int> = []
            var allFound = true
            for token in tokens {
                if let tokenIndices = findSubstringMatch(token, in: foldedChars) {
                    matched.formUnion(tokenIndices)
                } else if let sub = findSubsequenceMatch(token, in: foldedChars) {
                    matched.formUnion(sub)
                } else {
                    allFound = false
                    break
                }
            }
            if allFound, !matched.isEmpty {
                return coalesce(matched.sorted(), in: text, indices: indices)
            }
        }

        let compact = queryChars.filter { $0.trimmingCharacters(in: .whitespaces).isEmpty == false }
        if let sub = findSubsequenceMatch(compact, in: foldedChars) {
            return coalesce(sub, in: text, indices: indices)
        }
        return []
    }

    private static func findSubstringMatch(_ needle: [String], in haystack: [String]) -> [Int]? {
        guard !needle.isEmpty, needle.count <= haystack.count else { return nil }
        for start in 0...(haystack.count - needle.count) {
            var ok = true
            for offset in 0..<needle.count where haystack[start + offset] != needle[offset] {
                ok = false
                break
            }
            if ok {
                return Array(start..<(start + needle.count))
            }
        }
        return nil
    }

    private static func findSubsequenceMatch(_ needle: [String], in haystack: [String]) -> [Int]? {
        guard !needle.isEmpty else { return nil }
        var positions: [Int] = []
        positions.reserveCapacity(needle.count)
        var cursor = 0
        for (index, char) in haystack.enumerated() where cursor < needle.count {
            if char == needle[cursor] {
                positions.append(index)
                cursor += 1
            }
        }
        return cursor == needle.count ? positions : nil
    }

    private static func coalesce(
        _ matchedPositions: [Int], in text: String, indices: [String.Index]
    ) -> [Range<String.Index>] {
        guard !matchedPositions.isEmpty else { return [] }
        var ranges: [Range<String.Index>] = []
        var runStart = matchedPositions[0]
        var runEnd = matchedPositions[0]
        for pos in matchedPositions.dropFirst() {
            if pos == runEnd + 1 {
                runEnd = pos
            } else {
                let lower = indices[runStart]
                let upper = text.index(after: indices[runEnd])
                ranges.append(lower..<upper)
                runStart = pos
                runEnd = pos
            }
        }
        let lower = indices[runStart]
        let upper = text.index(after: indices[runEnd])
        ranges.append(lower..<upper)
        return ranges
    }
}
