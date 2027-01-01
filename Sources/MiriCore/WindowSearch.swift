import Foundation

public struct WindowSearch: Sendable {
    /// Names the strip that holds a window.
    public struct Strip: Hashable, Sendable {
        let space: UInt64
        let number: UInt32
    }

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
        public let frame: EngineQueryState.Frame?
        public let displayId: UInt32?
        public let strip: Strip
        /// The desktop that holds the window, or `nil` when its display has one desktop.
        public let desktop: VirtualDesktop?

        public var id: Int32 { windowId }

        public var isOnAnotherDesktop: Bool { desktop?.isInView == false }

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
        let strip: Strip
        let column: UInt32
    }

    private let windows: [Window]
    /// The names of all desktops, also of those without a window.
    private let desktopNames: [String]

    public var totalCount: Int { windows.count }

    public init(state: EngineQueryState, excludingBundle bundleId: String?) {
        var seen: Set<Int32> = []
        var entries: [(workspace: EngineQueryState.Workspace, window: EngineQueryState.Window)] = []
        var columnCounts: [ColumnKey: Int] = [:]
        var desktops: [Strip: VirtualDesktop] = [:]

        for workspace in state.virtualWorkspaces {
            let strip = Strip(space: workspace.nativeWorkspaceId, number: workspace.number)
            desktops[strip] = state.desktopsToShow(inSpace: strip.space).first { $0.number == strip.number }
            for window in workspace.windows {
                guard window.column != nil || window.floating || window.minimized,
                    window.bundleId != bundleId,
                    seen.insert(window.id).inserted
                else { continue }
                entries.append((workspace, window))
                if let col = window.column, !window.floating, !window.minimized {
                    columnCounts[ColumnKey(strip: strip, column: col), default: 0] += 1
                }
            }
        }

        desktopNames = Set(desktops.values.map(\.name)).sorted()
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
                let strip = Strip(space: entry.workspace.nativeWorkspaceId, number: entry.workspace.number)
                let isFloating = window.floating
                let isMinimized = window.minimized
                let colZero = (isFloating || isMinimized) ? nil : window.column
                let count: Int
                if let colZero {
                    count = columnCounts[ColumnKey(strip: strip, column: colZero)] ?? 1
                } else {
                    count = 0
                }
                let stackRow: Int? =
                    if count > 1, let rowZero = window.row {
                        Int(rowZero) + 1
                    } else {
                        nil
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
                    frame: window.frame,
                    displayId: window.displayId,
                    strip: strip,
                    desktop: desktops[strip])
            }
    }

    /// A query with the whole name of a desktop finds only the windows of that desktop, ranked by the other words.
    /// Without this rule, the number in the name also matches a title such as "Budget 2026" on another desktop.
    public func matching(_ query: String) -> [Window] {
        var words = Self.words(of: query)
        for name in desktopNames {
            guard let range = words.firstRange(of: Self.words(of: name)) else { continue }
            words.removeSubrange(range)
            return Self.rank(windows.filter { $0.desktop?.name == name }, query: words.joined(separator: " "))
        }
        return Self.rank(windows, query: query)
    }

    private static func words(of text: String) -> [String] {
        FuzzyTextSearch.PreparedQuery(text)?.tokens ?? []
    }

    private static func rank(_ windows: [Window], query: String) -> [Window] {
        FuzzyTextSearch.rank(windows, query: query) { window in
            let fields = [window.title, window.appName, "\(window.appName) \(window.title)"]
            guard let desktop = window.desktop?.name else { return fields }
            return fields + [desktop, "\(window.appName) \(window.title) \(desktop)"]
        }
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
