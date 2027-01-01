import CoreGraphics
import Foundation

/// Projection of the active monitor's scrolling strip for the Miri dock.
public struct MiriDockSnapshot: Equatable, Sendable {
    public let displayId: UInt32?
    public let nativeWorkspaceId: UInt64?
    public let focusedWindowId: Int32?
    public let columns: [MiriDockColumn]
    /// Contiguous index range inside `columns` covered by the visible viewport lens.
    public let visibleColumnRange: ClosedRange<Int>?
    /// Horizontal origin of the strip's leading column, used to detect mid-swipe scrolling without flashing on title changes.
    public let leadingFrameX: Int?
    /// The desktops to offer as pills, or empty when the display has one.
    public let desktops: [VirtualDesktop]

    public init(
        displayId: UInt32?, nativeWorkspaceId: UInt64?, focusedWindowId: Int32?,
        columns: [MiriDockColumn], visibleColumnRange: ClosedRange<Int>?, leadingFrameX: Int? = nil,
        desktops: [VirtualDesktop] = []
    ) {
        self.displayId = displayId
        self.nativeWorkspaceId = nativeWorkspaceId
        self.focusedWindowId = focusedWindowId
        self.columns = columns
        self.visibleColumnRange = visibleColumnRange
        self.leadingFrameX = leadingFrameX
        self.desktops = desktops
    }

    public static let empty = MiriDockSnapshot(
        displayId: nil, nativeWorkspaceId: nil, focusedWindowId: nil, columns: [], visibleColumnRange: nil,
        leadingFrameX: nil)

    /// Whether the dock has something to show. An empty desktop still shows the pills that lead away from it.
    public var hasContent: Bool { !columns.isEmpty || !desktops.isEmpty }

    /// Whether transitioning from `previous` represents real strip movement (trackpad swipe, viewport scroll,
    /// column reorder, or desktop/workspace/display switch) that should reveal the contextual peek dock, rather than
    /// a bare keyboard focus tap or title edit.
    public func shouldRevealPeek(from previous: MiriDockSnapshot) -> Bool {
        if previous.nativeWorkspaceId != nil, hasContent,
            desktops.first(where: \.isInView)?.number != previous.desktops.first(where: \.isInView)?.number
        {
            return true
        }
        guard !previous.columns.isEmpty, !columns.isEmpty else { return false }
        if visibleColumnRange != previous.visibleColumnRange { return true }
        if displayId != previous.displayId || nativeWorkspaceId != previous.nativeWorkspaceId { return true }
        if columns.map(\.columnIndex) != previous.columns.map(\.columnIndex) { return true }
        if columns.map({ $0.allWindows.map(\.id) }) != previous.columns.map({ $0.allWindows.map(\.id) }) {
            return true
        }
        if let currentX = leadingFrameX, let previousX = previous.leadingFrameX, abs(currentX - previousX) > 2 {
            return true
        }
        return false
    }

    /// Whether this snapshot renders identically to `other` in the dock UI.
    /// `leadingFrameX` only detects mid-swipe movement for contextual peek and is never rendered by the dock view.
    public func hasSameVisualState(as other: MiriDockSnapshot) -> Bool {
        displayId == other.displayId
            && nativeWorkspaceId == other.nativeWorkspaceId
            && focusedWindowId == other.focusedWindowId
            && visibleColumnRange == other.visibleColumnRange
            && columns == other.columns
            && desktops == other.desktops
    }

    /// Returns a copy with only the focused window updated, for 0 ms keyboard focus highlights.
    public func updatingFocus(windowId: Int32?) -> MiriDockSnapshot {
        guard windowId != focusedWindowId else { return self }
        let updated = columns.map { column in
            let containsTarget =
                windowId.map { id in
                    column.allWindows.contains(where: { $0.id == id })
                } ?? false
            let groups = column.appGroups.map { group in
                let windows = group.windows.map { window in
                    let isFocused = window.id == windowId
                    let isColumnActive = containsTarget ? isFocused : window.isColumnActive
                    return MiriDockWindow(
                        id: window.id, bundleId: window.bundleId, appName: window.appName, title: window.title,
                        row: window.row, isFocused: isFocused, isColumnActive: isColumnActive)
                }
                return MiriDockAppGroup(
                    id: group.id, bundleId: group.bundleId, appName: group.appName, windows: windows,
                    isFocused: windows.contains(where: \.isFocused))
            }
            return MiriDockColumn(
                columnIndex: column.columnIndex, appGroups: groups,
                isFocused: groups.contains(where: \.isFocused), visibility: column.visibility)
        }
        return MiriDockSnapshot(
            displayId: displayId, nativeWorkspaceId: nativeWorkspaceId, focusedWindowId: windowId,
            columns: updated, visibleColumnRange: visibleColumnRange, leadingFrameX: leadingFrameX,
            desktops: desktops)
    }

    /// Target window ID when stepping `step` columns (`-1` left/up, `+1` right/down) from the focused column.
    func adjacentColumnWindowId(step: Int) -> Int32? {
        guard step != 0, !columns.isEmpty else { return nil }
        let currentIndex = columns.firstIndex(where: \.isFocused) ?? visibleColumnRange?.lowerBound ?? 0
        let nextIndex = min(max(0, currentIndex + step), columns.count - 1)
        guard nextIndex != currentIndex else { return nil }
        return columns[nextIndex].activeWindow?.id
    }

    /// Target window ID when stepping `step` rows (`-1` up, `+1` down) inside the focused stacked column.
    func adjacentStackWindowId(step: Int) -> Int32? {
        guard step != 0, let focusedColumn = columns.first(where: \.isFocused) else { return nil }
        let windows = focusedColumn.orderedWindows
        guard windows.count > 1 else { return nil }
        let currentIndex = windows.firstIndex(where: \.isFocused) ?? 0
        let nextIndex = min(max(0, currentIndex + step), windows.count - 1)
        guard nextIndex != currentIndex else { return nil }
        return windows[nextIndex].id
    }

    /// Target window ID for a debounced scroll step: horizontal scrolls columns, vertical scrolls the focused stack
    /// and falls back to columns when the stack has no adjacent row in that direction.
    public func scrollTargetWindowId(for scrollStep: MiriDockScrollStep) -> Int32? {
        switch scrollStep.axis {
        case .horizontal:
            adjacentColumnWindowId(step: scrollStep.step)
        case .vertical:
            adjacentStackWindowId(step: scrollStep.step) ?? adjacentColumnWindowId(step: scrollStep.step)
        }
    }

    /// Returns a copy containing only windows in `allowedWindowIds`, plus descriptions of any excluded windows.
    public func filtering(allowedWindowIds: Set<Int32>) -> (snapshot: MiriDockSnapshot, excludedWindows: [String]) {
        var excluded: [String] = []
        var filteredColumns: [MiriDockColumn] = []
        for column in columns {
            var keptGroups: [MiriDockAppGroup] = []
            for group in column.appGroups {
                var keptWindows: [MiriDockWindow] = []
                for window in group.windows {
                    if allowedWindowIds.contains(window.id) {
                        keptWindows.append(window)
                    } else {
                        let label = window.appName.isEmpty ? window.bundleId : window.appName
                        // Not interface text
                        excluded.append("\(label.isEmpty ? "unknown" : label) (window \(window.id))")
                    }
                }
                if !keptWindows.isEmpty {
                    keptGroups.append(
                        MiriDockAppGroup(
                            id: group.id, bundleId: group.bundleId, appName: group.appName, windows: keptWindows,
                            isFocused: keptWindows.contains(where: \.isFocused)))
                }
            }
            if !keptGroups.isEmpty {
                filteredColumns.append(
                    MiriDockColumn(
                        columnIndex: column.columnIndex, appGroups: keptGroups,
                        isFocused: keptGroups.contains(where: \.isFocused), visibility: column.visibility))
            }
        }
        let visibleIndices = filteredColumns.indices.filter { !filteredColumns[$0].visibility.isOffScreen }
        let nextVisibleRange: ClosedRange<Int>? =
            if let first = visibleIndices.first, let last = visibleIndices.last {
                first...last
            } else {
                nil
            }
        let nextFocused = focusedWindowId.flatMap { allowedWindowIds.contains($0) ? $0 : nil }
        let snapshot = MiriDockSnapshot(
            displayId: displayId, nativeWorkspaceId: nativeWorkspaceId, focusedWindowId: nextFocused,
            columns: filteredColumns, visibleColumnRange: nextVisibleRange, leadingFrameX: leadingFrameX,
            desktops: desktops)
        return (snapshot, excluded)
    }

    /// Selects the active or shown workspace that `project` renders into the dock.
    private static func projectedWorkspace(in state: EngineQueryState) -> EngineQueryState.Workspace? {
        state.virtualWorkspaces.first(where: \.active)
            ?? state.virtualWorkspaces.first(where: {
                state.active.nativeWorkspaceId != nil
                    && $0.nativeWorkspaceId == state.active.nativeWorkspaceId
                    && $0.shown
            })
    }

    /// Descriptions of any non-allowlisted tiled windows on the projected dock strip.
    public static func foreignWindowDescriptions(
        in state: EngineQueryState, excludingBundle bundleId: String?, allowedWindowIds: Set<Int32>
    ) -> [String] {
        guard let workspace = projectedWorkspace(in: state) else { return [] }
        return workspace.windows.compactMap { window in
            guard window.column != nil && !window.floating && window.bundleId != bundleId else { return nil }
            guard !allowedWindowIds.contains(window.windowId) else { return nil }
            let label = window.appName.isEmpty ? window.bundleId : window.appName
            // Not interface text
            return "\(label.isEmpty ? "unknown" : label) (window \(window.windowId))"
        }
    }

    /// Projects decoded engine state into the active monitor's dock columns.
    /// `displayBounds`, when provided in the engine's global coordinate space (top-left origin), distinguishes
    /// partly visible columns clipped by the display edge from fully visible columns.
    /// When `allowedWindowIds` is provided (developer-build verification capture guard), only those window IDs
    /// may enter the rendered dock snapshot.
    public static func project(
        state: EngineQueryState, excludingBundle bundleId: String?, displayBounds: CGRect? = nil,
        allowedWindowIds: Set<Int32>? = nil
    ) -> MiriDockSnapshot {
        guard let workspace = projectedWorkspace(in: state) else {
            return MiriDockSnapshot(
                displayId: state.active.displayId, nativeWorkspaceId: state.active.nativeWorkspaceId,
                focusedWindowId: state.active.focusedWindowId, columns: [], visibleColumnRange: nil)
        }

        let tiled = workspace.windows.filter { window in
            window.column != nil && !window.floating && !window.minimized && window.bundleId != bundleId
                && (allowedWindowIds?.contains(window.windowId) ?? true)
        }
        guard !tiled.isEmpty else {
            return MiriDockSnapshot(
                displayId: state.active.displayId, nativeWorkspaceId: workspace.nativeWorkspaceId,
                focusedWindowId: state.active.focusedWindowId, columns: [], visibleColumnRange: nil,
                desktops: state.desktopsToShow)
        }

        let groupedByColumn = Dictionary(grouping: tiled) { $0.column ?? 0 }
        let sortedColumnKeys = groupedByColumn.keys.sorted()

        struct PreliminaryColumn {
            let columnIndex: UInt32
            let appGroups: [MiriDockAppGroup]
            let isFocused: Bool
            let anyVisible: Bool
            let anyClipped: Bool
        }

        let focusedId = state.active.focusedWindowId
        let preliminary: [PreliminaryColumn] = sortedColumnKeys.map { columnIndex in
            let sortedWindows = (groupedByColumn[columnIndex] ?? []).sorted { lhs, rhs in
                let lhsRow = lhs.row ?? 0
                let rhsRow = rhs.row ?? 0
                if lhsRow != rhsRow { return lhsRow < rhsRow }
                return lhs.windowId < rhs.windowId
            }

            var groupOrder: [String] = []
            var groupWindows: [String: [MiriDockWindow]] = [:]
            var groupAppName: [String: String] = [:]

            for rawWindow in sortedWindows {
                let key = rawWindow.bundleId.isEmpty ? rawWindow.appName : rawWindow.bundleId
                if groupWindows[key] == nil {
                    groupOrder.append(key)
                    groupAppName[key] = rawWindow.appName
                }
                let isFocused = rawWindow.focused || (focusedId != nil && rawWindow.windowId == focusedId)
                let isColumnActive = isFocused || (rawWindow.columnActive ?? false)
                let entry = MiriDockWindow(
                    id: rawWindow.windowId, bundleId: rawWindow.bundleId, appName: rawWindow.appName,
                    title: rawWindow.title, row: Int(rawWindow.row ?? 0), isFocused: isFocused,
                    isColumnActive: isColumnActive)
                groupWindows[key, default: []].append(entry)
            }

            let appGroups = groupOrder.map { key -> MiriDockAppGroup in
                let windows = groupWindows[key] ?? []
                return MiriDockAppGroup(
                    id: "\(columnIndex):\(key)", bundleId: windows.first?.bundleId ?? "",
                    appName: groupAppName[key] ?? "", windows: windows,
                    isFocused: windows.contains(where: \.isFocused))
            }

            let anyVisible = sortedWindows.contains { window in
                guard window.visible else { return false }
                guard let bounds = displayBounds, let frame = window.frame else { return true }
                let rect = CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
                let overlap = rect.intersection(bounds)
                // Paneru parks off-screen windows at the display edge with a small sliver (~5-15 pt) while keeping
                // `visible = true`; require > 24 pt of horizontal overlap before treating a column as on-screen.
                return !overlap.isNull && overlap.width > 24
            }
            let anyClipped: Bool =
                if let bounds = displayBounds, anyVisible {
                    sortedWindows.contains { window in
                        guard window.visible, let frame = window.frame else { return false }
                        let rect = CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
                        let overlap = rect.intersection(bounds)
                        guard !overlap.isNull && overlap.width > 24 else { return false }
                        // A tolerance of 2 pt avoids rounding noise from screen padding.
                        return rect.minX < bounds.minX - 2 || rect.maxX > bounds.maxX + 2
                    }
                } else {
                    false
                }

            return PreliminaryColumn(
                columnIndex: columnIndex, appGroups: appGroups,
                isFocused: appGroups.contains(where: \.isFocused), anyVisible: anyVisible, anyClipped: anyClipped)
        }

        let visibleIndices = preliminary.indices.filter { preliminary[$0].anyVisible }
        let visibleRange: ClosedRange<Int>? =
            if let first = visibleIndices.first, let last = visibleIndices.last {
                first...last
            } else {
                nil
            }
        let anchorIndex = visibleRange?.lowerBound ?? preliminary.firstIndex(where: \.isFocused) ?? 0

        let columns: [MiriDockColumn] = preliminary.enumerated().map { index, item in
            let visibility: MiriDockColumnVisibility =
                if item.anyVisible {
                    item.anyClipped ? .partial : .visible
                } else if let range = visibleRange {
                    index < range.lowerBound ? .offScreenLeft : .offScreenRight
                } else {
                    index < anchorIndex ? .offScreenLeft : .offScreenRight
                }
            return MiriDockColumn(
                columnIndex: item.columnIndex, appGroups: item.appGroups, isFocused: item.isFocused,
                visibility: visibility)
        }

        // Anchor on the first visible column rather than column 0 so mid-strip swipes still report X movement
        // even when column 0 is parked at the display edge sliver.
        let anchorColumn = visibleIndices.first.map { sortedColumnKeys[$0] } ?? sortedColumnKeys.first
        let leadingFrameX = anchorColumn.flatMap { column in
            groupedByColumn[column]?.compactMap(\.frame?.x).min()
        }

        return MiriDockSnapshot(
            displayId: state.active.displayId, nativeWorkspaceId: workspace.nativeWorkspaceId,
            focusedWindowId: state.active.focusedWindowId, columns: columns, visibleColumnRange: visibleRange,
            leadingFrameX: leadingFrameX, desktops: state.desktopsToShow)
    }
}

public enum MiriDockColumnVisibility: Equatable, Sendable {
    case visible
    case partial
    case offScreenLeft
    case offScreenRight

    public var isOffScreen: Bool { self == .offScreenLeft || self == .offScreenRight }
}

public struct MiriDockColumn: Equatable, Identifiable, Sendable {
    public let columnIndex: UInt32
    public let appGroups: [MiriDockAppGroup]
    public let isFocused: Bool
    public let visibility: MiriDockColumnVisibility

    public var id: UInt32 { columnIndex }

    public var allWindows: [MiriDockWindow] { appGroups.flatMap(\.windows) }

    /// All windows in this column ordered top to bottom in engine stack order.
    public var orderedWindows: [MiriDockWindow] {
        allWindows.sorted { lhs, rhs in
            if lhs.row != rhs.row { return lhs.row < rhs.row }
            return lhs.id < rhs.id
        }
    }

    /// Whether this column holds a multi-window stack (same app or mixed apps).
    public var isStack: Bool { allWindows.count > 1 }

    /// Whether this column contains windows from more than one distinct app.
    public var isMixedApps: Bool { appGroups.count > 1 }

    /// Active window for this column according to Paneru's focus history: the globally focused
    /// window if present, else the column's last-focused member, else the top window in stack order.
    public var activeWindow: MiriDockWindow? {
        let windows = orderedWindows
        return windows.first(where: \.isFocused) ?? windows.first(where: \.isColumnActive) ?? windows.first
    }
}

public struct MiriDockAppGroup: Equatable, Identifiable, Sendable {
    public let id: String
    public let bundleId: String
    public let appName: String
    public let windows: [MiriDockWindow]
    public let isFocused: Bool

    public var count: Int { windows.count }
}

public struct MiriDockWindow: Equatable, Identifiable, Sendable {
    public let id: Int32
    public let bundleId: String
    public let appName: String
    public let title: String
    public let row: Int
    public let isFocused: Bool
    public let isColumnActive: Bool

    public init(
        id: Int32, bundleId: String, appName: String, title: String, row: Int, isFocused: Bool,
        isColumnActive: Bool = false
    ) {
        self.id = id
        self.bundleId = bundleId
        self.appName = appName
        self.title = title
        self.row = row
        self.isFocused = isFocused
        self.isColumnActive = isColumnActive
    }
}

/// Decision for clicking a column slot in the Miri dock.
public enum MiriDockSlotClickAction: Equatable, Sendable {
    /// Focus a specific window ID (single-window column or unfocused stacked column).
    case focusWindow(Int32)
    /// Open the unified Column Stack Picker for this already-focused stacked column.
    case openPicker(UInt32)
    /// Close the currently open Column Stack Picker (repeat click while picker is open).
    case closePicker
    /// Column has no windows.
    case none

    /// Resolves what clicking `column` does under the unified Column Stack Picker rules.
    public static func resolve(
        for column: MiriDockColumn,
        openPickerColumnIndex: UInt32?
    ) -> Self {
        guard let active = column.activeWindow else { return .none }
        if !column.isStack || !column.isFocused {
            return .focusWindow(active.id)
        }
        if openPickerColumnIndex == column.columnIndex {
            return .closePicker
        }
        return .openPicker(column.columnIndex)
    }
}

/// Formatted picker row for the unified Column Stack Picker, preserving distinguishable
/// titles across both same-app and mixed-app stacks.
public struct MiriDockPickerItem: Equatable, Identifiable, Sendable {
    public let id: Int32
    public let bundleId: String
    public let appName: String
    public let displayTitle: String
    public let fullTitle: String
    public let secondaryLabel: String?
    public let isFocused: Bool

    public static func items(for column: MiriDockColumn, maxTitleLength: Int = 36) -> [MiriDockPickerItem] {
        items(for: column.orderedWindows, maxTitleLength: maxTitleLength)
    }

    public static func items(for windows: [MiriDockWindow], maxTitleLength: Int = 36) -> [MiriDockPickerItem] {
        let untitled = String(localized: "Untitled window")
        let appKeys = windows.map { $0.bundleId.isEmpty ? $0.appName : $0.bundleId }
        let isMixedApps = Set(appKeys).count > 1
        let trimmedTitles = windows.map { EngineQueryState.normalizedTitle($0.title) }
        let displayTitles = trimmedTitles.map { trimmed in
            trimmed.isEmpty ? untitled : middleTruncated(trimmed, limit: maxTitleLength)
        }
        struct CollisionKey: Hashable {
            let appKey: String
            let display: String
        }
        var renderedCounts: [CollisionKey: Int] = [:]
        for (index, display) in displayTitles.enumerated() {
            let key = CollisionKey(appKey: isMixedApps ? appKeys[index] : "", display: display)
            renderedCounts[key, default: 0] += 1
        }
        return windows.enumerated().map { index, window in
            let trimmed = trimmedTitles[index]
            let display = displayTitles[index]
            let isEmpty = trimmed.isEmpty
            let full = isEmpty ? untitled : trimmed
            let collisionKey = CollisionKey(appKey: isMixedApps ? appKeys[index] : "", display: display)
            let needsPosition = isEmpty || (renderedCounts[collisionKey] ?? 0) > 1
            let positionLabel = String(localized: "Window \(index + 1) in stack")
            let secondary: String?
            if isMixedApps {
                let cleanApp = window.appName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanApp.isEmpty && needsPosition {
                    secondary = String(localized: "\(cleanApp) - \(positionLabel)")
                } else if !cleanApp.isEmpty {
                    secondary = cleanApp
                } else if needsPosition {
                    secondary = positionLabel
                } else {
                    secondary = nil
                }
            } else {
                secondary = needsPosition ? positionLabel : nil
            }
            return MiriDockPickerItem(
                id: window.id, bundleId: window.bundleId, appName: window.appName,
                displayTitle: display, fullTitle: full, secondaryLabel: secondary,
                isFocused: window.isFocused)
        }
    }

    /// Truncates long titles in the middle so both the leading context and trailing filename stay visible.
    private static func middleTruncated(_ text: String, limit: Int) -> String {
        guard limit >= 5, text.count > limit else { return text }
        let ellipsis = " … "
        let remaining = limit - ellipsis.count
        guard remaining >= 2 else { return String(text.prefix(limit)) }
        let leadingCount = remaining / 2
        let trailingCount = remaining - leadingCount
        return "\(text.prefix(leadingCount))\(ellipsis)\(text.suffix(trailingCount))"
    }
}

/// Pure geometry for dock anchoring, edge-hover reveal, and magnetic edge-drag pockets (AppKit bottom-left coordinates).
public enum MiriDockGeometry {
    public static let edgeInset: CGFloat = 14
    public static let hoverBandThickness: CGFloat = 14
    public static let dragThreshold: CGFloat = 7
    public static let pocketMagneticRadius: CGFloat = 160
    public static let outerEdgePadding: CGFloat = 4
    public static let innerEdgePadding: CGFloat = 16
    public static let hiddenSlideDistance: CGFloat = 44
    public static let iconSize: CGFloat = 28
    public static let slotHorizontalPadding: CGFloat = 6
    public static let slotVerticalPadding: CGFloat = 5
    public static let slotSpacing: CGFloat = 4
    public static let sameAppIconSpacing: CGFloat = -14
    public static let desktopPillSize: CGFloat = 26
    public static let desktopPillSpacing: CGFloat = 3
    static let magneticEdgeFraction: CGFloat = 0.35

    /// Horizontal overlap spacing between distinct app icons in a mixed-app column slot.
    public static func mixedAppIconSpacing(groupCount: Int) -> CGFloat {
        groupCount <= 3 ? -10 : (groupCount <= 5 ? -14 : -18)
    }

    /// Estimated rendered width of a single column slot including horizontal padding.
    public static func estimatedSlotWidth(for column: MiriDockColumn) -> CGFloat {
        let groups = column.appGroups
        let iconStackWidth: CGFloat
        if groups.count > 1 {
            let spacing = mixedAppIconSpacing(groupCount: groups.count)
            iconStackWidth = iconSize + CGFloat(groups.count - 1) * (iconSize + spacing)
        } else if let group = groups.first, group.count > 1 {
            let cardCount = min(group.count, 3)
            iconStackWidth = iconSize + CGFloat(cardCount - 1) * (iconSize + sameAppIconSpacing)
        } else {
            iconStackWidth = iconSize
        }
        return iconStackWidth + slotHorizontalPadding * 2
    }

    /// Estimated content span of all column slots along the dock's primary axis, used to enable scrolling before clipping.
    public static func estimatedStripSpan(columns: [MiriDockColumn], placement: MiriDockPlacement) -> CGFloat {
        guard !columns.isEmpty else { return 0 }
        let gaps = CGFloat(columns.count - 1) * slotSpacing
        if placement.isVertical {
            let slotHeight = iconSize + slotVerticalPadding * 2
            return CGFloat(columns.count) * slotHeight + gaps
        }
        return columns.reduce(0) { $0 + estimatedSlotWidth(for: $1) } + gaps
    }

    /// The span that the desktop pills and the divider after them take along the dock's primary axis.
    public static func desktopsSpan(count: Int) -> CGFloat {
        count == 0 ? 0 : CGFloat(count) * (desktopPillSize + desktopPillSpacing) + 16
    }

    private static func normalizedCoordinates(for point: CGPoint, in visibleFrame: CGRect) -> (x: CGFloat, y: CGFloat)?
    {
        guard visibleFrame.width > 0, visibleFrame.height > 0 else { return nil }
        let nx = min(max((point.x - visibleFrame.minX) / visibleFrame.width, 0), 1)
        let ny = min(max((point.y - visibleFrame.minY) / visibleFrame.height, 0), 1)
        return (nx, ny)
    }

    public static func dockFrame(
        size: CGSize, in visibleFrame: CGRect, placement: MiriDockPlacement, inset: CGFloat = edgeInset
    ) -> CGRect {
        let origin: CGPoint =
            switch placement {
            case .bottom:
                CGPoint(x: visibleFrame.midX - size.width / 2, y: visibleFrame.minY + inset)
            case .topLeft:
                CGPoint(x: visibleFrame.minX + inset, y: visibleFrame.maxY - size.height - inset)
            case .left:
                CGPoint(x: visibleFrame.minX + inset, y: visibleFrame.midY - size.height / 2)
            case .right:
                CGPoint(x: visibleFrame.maxX - size.width - inset, y: visibleFrame.midY - size.height / 2)
            }
        return CGRect(origin: origin, size: size)
    }

    /// Offset applied while the dock is hidden before animating in off the docked edge.
    public static func hiddenOffset(
        for placement: MiriDockPlacement, distance: CGFloat = hiddenSlideDistance
    ) -> CGSize {
        switch placement {
        case .bottom: CGSize(width: 0, height: -distance)
        case .topLeft: CGSize(width: 0, height: distance)
        case .left: CGSize(width: -distance, height: 0)
        case .right: CGSize(width: distance, height: 0)
        }
    }

    public static func exceedsDragThreshold(from start: CGPoint, to current: CGPoint) -> Bool {
        hypot(current.x - start.x, current.y - start.y) >= dragThreshold
    }

    /// Whether the pointer is inside the thin edge-hover trigger zone for `placement`.
    /// When `screenFrame` is provided, hovering the physical display edge behind a visible macOS Dock still triggers.
    public static func isPointerInHoverBand(
        _ point: CGPoint, in visibleFrame: CGRect, screenFrame: CGRect? = nil, placement: MiriDockPlacement,
        thickness: CGFloat = hoverBandThickness
    ) -> Bool {
        let outer = (screenFrame ?? visibleFrame).insetBy(dx: -2, dy: -2)
        guard outer.contains(point) else { return false }
        switch placement {
        case .bottom:
            return point.y <= visibleFrame.minY + thickness
        case .topLeft:
            let topBand = point.y >= visibleFrame.maxY - thickness
            let leftSpan = point.x <= visibleFrame.minX + min(visibleFrame.width * 0.45, 480)
            return topBand && leftSpan
        case .left:
            return point.x <= visibleFrame.minX + thickness
        case .right:
            return point.x >= visibleFrame.maxX - thickness
        }
    }

    /// Visual frame of each frosted capsule magnetic drop pocket on the screen overlay.
    public static func pocketFrame(for placement: MiriDockPlacement, in visibleFrame: CGRect) -> CGRect {
        let horizontalSize = CGSize(width: 108, height: 44)
        let verticalSize = CGSize(width: 44, height: 108)
        return switch placement {
        case .topLeft: dockFrame(size: horizontalSize, in: visibleFrame, placement: .topLeft)
        case .bottom: dockFrame(size: horizontalSize, in: visibleFrame, placement: .bottom)
        case .left: dockFrame(size: verticalSize, in: visibleFrame, placement: .left)
        case .right: dockFrame(size: verticalSize, in: visibleFrame, placement: .right)
        }
    }

    /// Returns the magnetic drop pocket capturing `point`, or `nil` when dropped in the central cancel zone (spring back).
    /// Uses generous screen-proportional edge zones (35% from each edge) so nudging the dock partway toward
    /// bottom, left, right, or top-left snaps cleanly into that edge instead of bouncing back.
    public static func magneticPocket(
        for point: CGPoint, in visibleFrame: CGRect, radius: CGFloat = pocketMagneticRadius
    ) -> MiriDockPlacement? {
        guard let (nx, ny) = normalizedCoordinates(for: point, in: visibleFrame) else { return nil }
        let edgeFraction = magneticEdgeFraction

        var candidates: [(placement: MiriDockPlacement, score: CGFloat)] = []
        if nx <= edgeFraction && ny >= 1 - edgeFraction {
            candidates.append((.topLeft, hypot(nx, 1 - ny)))
        }
        if nx <= edgeFraction && ny < 1 - edgeFraction {
            candidates.append((.left, nx))
        }
        if nx >= 1 - edgeFraction {
            candidates.append((.right, 1 - nx))
        }
        if ny <= edgeFraction {
            candidates.append((.bottom, ny))
        }

        if let best = candidates.min(by: { $0.score < $1.score }) {
            return best.placement
        }

        // Fallback to direct capsule radius for very small displays.
        var bestFallback: (placement: MiriDockPlacement, distance: CGFloat)?
        for placement in MiriDockPlacement.allCases {
            let pocket = pocketFrame(for: placement, in: visibleFrame)
            let dx = max(pocket.minX - point.x, 0, point.x - pocket.maxX)
            let dy = max(pocket.minY - point.y, 0, point.y - pocket.maxY)
            let distance = hypot(dx, dy)
            guard distance <= radius else { continue }
            if bestFallback.map({ distance < $0.distance }) ?? true {
                bestFallback = (placement, distance)
            }
        }
        return bestFallback?.placement
    }

    /// Smoothly blends `point` toward `pocket`'s center (0% at the 35% zone boundary up to `maxPull` at the edge)
    /// so entering a magnetic zone feels like a gentle physical tug with zero sudden jump.
    public static func magneticPullCenter(
        for point: CGPoint, pocket: MiriDockPlacement, in visibleFrame: CGRect, maxPull: CGFloat = 0.18
    ) -> CGPoint {
        guard let (nx, ny) = normalizedCoordinates(for: point, in: visibleFrame) else { return point }
        let edgeFraction = magneticEdgeFraction
        let depth: CGFloat =
            switch pocket {
            case .left: max(0, min(1, (edgeFraction - nx) / edgeFraction))
            case .right: max(0, min(1, (nx - (1 - edgeFraction)) / edgeFraction))
            case .bottom: max(0, min(1, (edgeFraction - ny) / edgeFraction))
            case .topLeft:
                max(0, min(1, min((edgeFraction - nx) / edgeFraction, (ny - (1 - edgeFraction)) / edgeFraction)))
            }
        let eased = depth * depth * (3 - 2 * depth)
        let pull = maxPull * eased
        let target = pocketFrame(for: pocket, in: visibleFrame)
        return CGPoint(
            x: point.x + (target.midX - point.x) * pull,
            y: point.y + (target.midY - point.y) * pull)
    }

    /// Maximum content span for the dock's slot strip (~82% of the active display) before switching to a scroll view.
    public static func maxStripSpan(for visibleFrame: CGRect, placement: MiriDockPlacement) -> CGFloat {
        let span = placement.isVertical ? visibleFrame.height : visibleFrame.width
        return max(240, floor(span * 0.82))
    }

    /// Anchor rectangle along the dock chrome edge aligned with `point` so tooltips and stack pickers never cover icons.
    /// Falls back to a 32x32 box around `point` when the dock panel frame is not yet laid out.
    public static func dockAnchoredRect(
        forPointer point: CGPoint, dockFrame: CGRect?, placement: MiriDockPlacement
    ) -> CGRect {
        guard let dockFrame else {
            return CGRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32)
        }
        let outerPad = outerEdgePadding
        let totalPad = outerEdgePadding + innerEdgePadding
        let height = max(32, dockFrame.height - totalPad)
        let width = max(32, dockFrame.width - totalPad)
        return switch placement {
        case .bottom:
            CGRect(x: point.x - 16, y: dockFrame.minY + outerPad, width: 32, height: height)
        case .topLeft:
            CGRect(x: point.x - 16, y: dockFrame.maxY - outerPad - height, width: 32, height: height)
        case .left:
            CGRect(x: dockFrame.minX + outerPad, y: point.y - 16, width: width, height: 32)
        case .right:
            CGRect(x: dockFrame.maxX - outerPad - width, y: point.y - 16, width: width, height: 32)
        }
    }

    /// Clamped origin for a tooltip or stack picker anchored adjacent to `anchor` on the inward side of `placement`.
    public static func pickerOrigin(
        size: CGSize, anchor: CGRect, placement: MiriDockPlacement, in screenFrame: CGRect
    ) -> CGPoint {
        let gap: CGFloat = 6
        let margin: CGFloat = 8
        var origin: CGPoint =
            switch placement {
            case .bottom:
                CGPoint(x: anchor.midX - size.width / 2, y: anchor.maxY + gap)
            case .topLeft:
                CGPoint(x: anchor.midX - size.width / 2, y: anchor.minY - size.height - gap)
            case .left:
                CGPoint(x: anchor.maxX + gap, y: anchor.midY - size.height / 2)
            case .right:
                CGPoint(x: anchor.minX - size.width - gap, y: anchor.midY - size.height / 2)
            }
        let minX = screenFrame.minX + margin
        let maxX = max(minX, screenFrame.maxX - size.width - margin)
        let minY = screenFrame.minY + margin
        let maxY = max(minY, screenFrame.maxY - size.height - margin)
        origin.x = min(max(origin.x, minX), maxX)
        origin.y = min(max(origin.y, minY), maxY)
        return origin
    }
}

/// Direction and axis of one debounced scroll-wheel step over the dock.
public struct MiriDockScrollStep: Equatable, Sendable {
    public enum Axis: Equatable, Sendable {
        case horizontal
        case vertical
    }

    public let axis: Axis
    /// `+1` advances forward (natural scroll delta < 0); `-1` moves backward.
    public let step: Int
}

/// Accumulates trackpad and mouse-wheel scroll deltas over the dock into debounced focus steps.
public struct MiriDockScrollStepper: Equatable, Sendable {
    static let preciseThreshold: CGFloat = 22
    static let discreteThreshold: CGFloat = 0.1
    static let debounceInterval: Duration = .milliseconds(120)

    private var accumX: CGFloat = 0
    private var accumY: CGFloat = 0
    private var lastStepTime: ContinuousClock.Instant?

    public init() {}

    public mutating func reset() {
        accumX = 0
        accumY = 0
        lastStepTime = nil
    }

    public mutating func receive(
        deltaX: CGFloat, deltaY: CGFloat, hasPreciseDeltas: Bool, now: ContinuousClock.Instant
    ) -> MiriDockScrollStep? {
        if let last = lastStepTime, now - last < Self.debounceInterval {
            return nil
        }
        let horizontal: Bool
        let delta: CGFloat
        if hasPreciseDeltas {
            accumX += deltaX
            accumY += deltaY
            guard abs(accumX) >= Self.preciseThreshold || abs(accumY) >= Self.preciseThreshold else {
                return nil
            }
            horizontal = abs(accumX) >= abs(accumY)
            delta = horizontal ? accumX : accumY
            accumX = 0
            accumY = 0
        } else {
            horizontal = abs(deltaX) > abs(deltaY)
            delta = horizontal ? deltaX : deltaY
            guard abs(delta) >= Self.discreteThreshold else { return nil }
        }
        lastStepTime = now
        // Natural trackpad scroll: swiping left or up (delta < 0) advances forward (+1).
        return MiriDockScrollStep(axis: horizontal ? .horizontal : .vertical, step: delta < 0 ? 1 : -1)
    }
}

/// Developer-build-only Dock privacy guard used by `verify-miri` during `--dock` capture and recording.
/// When `verify-dock-allowlist.txt` exists in Miri Developer's support directory, only allowlisted window IDs
/// may enter `MiriDockSnapshot`, tooltips, or the Stack Picker; any non-allowlisted window on the active strip
/// writes `verify-dock-tainted.txt` so the capture or recording is discarded.
public struct MiriDockCaptureGuard: Equatable, Sendable {
    public static let allowlistFileName = "verify-dock-allowlist.txt"  // Not interface text
    public static let ackFileName = "verify-dock-ack.txt"  // Not interface text
    public static let taintFileName = "verify-dock-tainted.txt"  // Not interface text
    public static let syncNotificationName = "io.github.samanyudas.miri.dev.verifyDockGuardSync"  // Not interface text

    public let token: String
    public let allowedWindowIds: Set<Int32>

    public static func load(supportDirectory: URL, bundleIdentifier: String?) -> MiriDockCaptureGuard? {
        guard bundleIdentifier == AppIdentity.developerBundleID else { return nil }
        let url = supportDirectory.appending(path: allowlistFileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else {
            return MiriDockCaptureGuard(token: "", allowedWindowIds: [])
        }
        var token = ""
        var ids = Set<Int32>()
        let tokenPrefix = "token="  // Not interface text
        for line in raw.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            if trimmed.hasPrefix(tokenPrefix) {
                token = String(trimmed.dropFirst(tokenPrefix.count))
            } else if let wid = Int32(trimmed) {
                ids.insert(wid)
            } else {
                // Fail closed on corrupt allowlist entries.
                return MiriDockCaptureGuard(token: token, allowedWindowIds: [])
            }
        }
        return MiriDockCaptureGuard(token: token, allowedWindowIds: ids)
    }

    public static func writeAck(token: String, supportDirectory: URL, bundleIdentifier: String?) {
        guard bundleIdentifier == AppIdentity.developerBundleID, !token.isEmpty else { return }
        let url = supportDirectory.appending(path: ackFileName)
        try? Data((token + "\n").utf8).write(to: url, options: .atomic)
    }

    public static func recordTaint(_ reason: String, supportDirectory: URL, bundleIdentifier: String?) {
        guard bundleIdentifier == AppIdentity.developerBundleID else { return }
        let url = supportDirectory.appending(path: taintFileName)
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try? Data((reason + "\n").utf8).write(to: url, options: .atomic)
    }
}
