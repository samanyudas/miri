import AppKit
import MiriCore
import QuartzCore
import SwiftUI

enum DockMotion {
    static let tooltipEnterDuration: Double = 0.12
    static let pickerExitDuration: Double = 0.11
    static let pressDuration: Double = 0.15
    static let reducedFadeDuration: Double = 0.15
    static let quickDuration: Double = 0.16
    static let dockExitDuration: Double = 0.17
    static let visibilityDuration: Double = 0.18
    static let settleDuration: Double = 0.24
    static let lensDuration: Double = 0.28

    static var caEaseOut: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.23, 1.0, 0.32, 1.0)
    }

    static func easeOut(_ duration: Double = quickDuration) -> Animation {
        .timingCurve(0.23, 1, 0.32, 1, duration: duration)
    }

    static func spring(_ duration: Double = settleDuration) -> Animation {
        .spring(duration: duration, bounce: 0)
    }
}

struct MiriDockView: View {
    fileprivate static let slotCornerRadius: CGFloat = 10
    private static let chromePadding: CGFloat = 8
    private static let dockCornerRadius: CGFloat = slotCornerRadius + chromePadding
    private static let dockCrossPadding: CGFloat = 10

    let controller: MiriDockController
    @State private var slotFrames: [Int: CGRect] = [:]
    @State private var isHoveringHandle = false

    private var activePlacement: MiriDockPlacement { controller.effectivePlacement }
    private var isVertical: Bool { activePlacement.isVertical }

    var body: some View {
        dockChrome
            .padding(.top, activePlacement == .topLeft ? 4 : 16)
            .padding(.bottom, activePlacement == .bottom ? 4 : 16)
            .padding(.leading, activePlacement == .left ? 4 : 16)
            .padding(.trailing, activePlacement == .right ? 4 : 16)
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { _ in
                controller.handleContentSizeChange()
            }
            .onHover { controller.setPointerInsideDock($0) }
            .onChange(of: controller.isDraggingDock) { _, dragging in
                if dragging {
                    NSCursor.closedHand.set()
                } else if isHoveringHandle {
                    NSCursor.openHand.set()
                } else {
                    NSCursor.arrow.set()
                }
            }
    }

    private var dockChrome: some View {
        let layout = isVertical ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        let estimatedSlotSpan = CGFloat(controller.snapshot.columns.count) * 46
        let needsScroll = estimatedSlotSpan > controller.maxStripSpan
        return layout {
            dragHandle
            if needsScroll {
                ScrollViewReader { proxy in
                    ScrollView(isVertical ? .vertical : .horizontal, showsIndicators: false) {
                        slotsContainer
                    }
                    .frame(
                        maxWidth: isVertical ? nil : controller.maxStripSpan,
                        maxHeight: isVertical ? controller.maxStripSpan : nil
                    )
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .global)
                    } action: { rect in
                        controller.setDockScrollClipFrame(rect)
                    }
                    .onChange(of: controller.snapshot.focusedWindowId) { _, _ in
                        if let focusedCol = controller.snapshot.columns.first(where: \.isFocused) {
                            if controller.shouldAnimate {
                                withAnimation(DockMotion.easeOut(DockMotion.visibilityDuration)) {
                                    proxy.scrollTo(focusedCol.id, anchor: .center)
                                }
                            } else {
                                proxy.scrollTo(focusedCol.id, anchor: .center)
                            }
                        }
                    }
                }
            } else {
                slotsContainer
                    .onAppear { controller.setDockScrollClipFrame(nil) }
            }
        }
        .padding(.horizontal, isVertical ? Self.chromePadding : Self.dockCrossPadding)
        .padding(.vertical, isVertical ? Self.dockCrossPadding : Self.chromePadding)
        .background(
            DockVisualEffect()
                .clipShape(RoundedRectangle(cornerRadius: Self.dockCornerRadius, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Self.dockCornerRadius, style: .continuous)
                .strokeBorder(
                    controller.isDraggingDock
                        ? Color.white.opacity(0.75)
                        : (controller.isPointerInsideDock ? Color.primary.opacity(0.24) : Color.primary.opacity(0.14)),
                    lineWidth: controller.isDraggingDock ? 1.5 : 0.75)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 2, x: 0, y: 1)
        .shadow(
            color: Color.black.opacity(
                controller.isDraggingDock ? 0.34 : (controller.isPointerInsideDock ? 0.26 : 0.20)),
            radius: controller.isDraggingDock ? 18 : (controller.isPointerInsideDock ? 15 : 13),
            x: 0, y: controller.isDraggingDock ? 8 : 5
        )
        .scaleEffect(controller.isDraggingDock && controller.shouldAnimate ? 0.96 : 1.0)
        .opacity(controller.dimInactive && !controller.isDockActive ? 0.68 : 1.0)
        .animation(
            controller.shouldAnimate ? DockMotion.easeOut() : nil,
            value: controller.dimInactive && !controller.isDockActive
        )
        .animation(
            controller.shouldAnimate ? DockMotion.easeOut() : nil,
            value: controller.isPointerInsideDock
        )
        .animation(
            controller.shouldAnimate ? DockMotion.spring() : nil,
            value: controller.isDraggingDock
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Miri Dock"))
    }

    private var dragHandle: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(
                    controller.isDraggingDock
                        ? Color.accentColor.opacity(0.16)
                        : (isHoveringHandle ? Color.primary.opacity(0.08) : Color.clear)
                )
            Capsule(style: .continuous)
                .fill(
                    controller.isDraggingDock
                        ? Color.accentColor
                        : Color.primary.opacity(
                            isHoveringHandle ? 0.52 : (controller.isPointerInsideDock ? 0.38 : 0.24))
                )
                .frame(width: isVertical ? 18 : 3.5, height: isVertical ? 3.5 : 18)
        }
        .frame(width: isVertical ? 30 : 10, height: isVertical ? 10 : 30)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHoveringHandle = hovering
            if controller.isDraggingDock {
                NSCursor.closedHand.set()
            } else if hovering {
                NSCursor.openHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .accessibilityLabel(String(localized: "Drag to reposition Miri Dock"))
    }

    private var liquidViewportLensRect: CGRect? {
        guard let visibleRange = controller.snapshot.visibleColumnRange,
            let first = slotFrames[visibleRange.lowerBound],
            let last = slotFrames[visibleRange.upperBound]
        else { return nil }
        return first.union(last)
    }

    private var focusedSlotRect: CGRect? {
        guard let index = controller.snapshot.columns.firstIndex(where: \.isFocused),
            let rect = slotFrames[index],
            rect.width > 0, rect.height > 0
        else { return nil }
        return rect
    }

    private func focusRailOffset(for rect: CGRect) -> CGSize {
        switch activePlacement {
        case .bottom:
            CGSize(width: rect.midX - 9, height: rect.maxY + 2.5)
        case .topLeft:
            CGSize(width: rect.midX - 9, height: rect.minY - 5.5)
        case .left:
            CGSize(width: rect.minX - 5.5, height: rect.midY - 9)
        case .right:
            CGSize(width: rect.maxX + 2.5, height: rect.midY - 9)
        }
    }

    private var slotsContainer: some View {
        let columns = controller.snapshot.columns
        let visibleRange = controller.snapshot.visibleColumnRange
        let layout = isVertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))

        return ZStack(alignment: .topLeading) {
            if let lensRect = liquidViewportLensRect, lensRect.width > 0, lensRect.height > 0 {
                RoundedRectangle(cornerRadius: Self.slotCornerRadius, style: .continuous)
                    .fill(Color.primary.opacity(0.095))
                    .overlay(
                        RoundedRectangle(cornerRadius: Self.slotCornerRadius, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.22), lineWidth: 1.0)
                    )
                    .frame(width: lensRect.width, height: lensRect.height)
                    .offset(x: lensRect.minX, y: lensRect.minY)
                    .allowsHitTesting(false)
                    .animation(
                        controller.shouldAnimate ? DockMotion.spring(DockMotion.lensDuration) : nil,
                        value: lensRect)
            }
            layout {
                ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
                    let inLens = visibleRange?.contains(index) ?? false
                    DockColumnSlotView(
                        column: column, inViewportLens: inLens, controller: controller
                    )
                    .id(column.id)
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .named("dockSlots"))
                    } action: { rect in
                        slotFrames[index] = rect
                    }
                }
            }
            if let focusedRect = focusedSlotRect {
                let offset = focusRailOffset(for: focusedRect)
                Capsule(style: .continuous)
                    .fill(Color.accentColor)
                    .frame(width: isVertical ? 3 : 18, height: isVertical ? 18 : 3)
                    .offset(x: offset.width, y: offset.height)
                    .allowsHitTesting(false)
                    .animation(
                        controller.shouldAnimate ? DockMotion.spring() : nil,
                        value: focusedRect)
            }
        }
        .coordinateSpace(name: "dockSlots")
        .onChange(of: columns.count) { _, newCount in
            slotFrames = slotFrames.filter { $0.key < newCount }
            controller.clearStaleSlotHitFrames(validIds: Set(columns.flatMap(\.appGroups).map(\.id)))
        }
        .onChange(of: isVertical) {
            slotFrames.removeAll()
            controller.clearStaleSlotHitFrames(validIds: [])
        }
    }
}

private struct DockColumnSlotView: View {
    let column: MiriDockColumn
    let inViewportLens: Bool
    let controller: MiriDockController
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredGroupId: String?

    private var focusedSurfaceFill: Color {
        colorScheme == .dark ? Color.white.opacity(0.18) : Color.white.opacity(0.86)
    }

    private var focusedSurfaceStroke: Color {
        colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.08)
    }

    private var focusedSurfaceShadow: Color {
        colorScheme == .dark ? Color.black.opacity(0.28) : Color.black.opacity(0.12)
    }

    private var slotOpacity: Double {
        if hoveredGroupId != nil { return 1.0 }
        switch column.visibility {
        case .visible: return 1.0
        case .partial: return 0.78
        case .offScreenLeft, .offScreenRight: return 0.22
        }
    }

    private func hoverLiftOffset(isHovered: Bool) -> CGSize {
        guard isHovered && controller.shouldAnimate else { return .zero }
        switch controller.placement {
        case .bottom: return CGSize(width: 0, height: -2.5)
        case .topLeft: return CGSize(width: 0, height: 2.5)
        case .left: return CGSize(width: 2.5, height: 0)
        case .right: return CGSize(width: -2.5, height: 0)
        }
    }

    /// Caps overlapping multi-app icons per column to 3 (always keeping the focused app visible) so vertical docks stay compact.
    private var visibleAppGroups: [MiriDockAppGroup] {
        guard column.appGroups.count > 3 else { return column.appGroups }
        if let focused = column.appGroups.first(where: \.isFocused) {
            let others = column.appGroups.filter { $0.id != focused.id }.prefix(2)
            return Array(others) + [focused]
        }
        return Array(column.appGroups.prefix(3))
    }

    var body: some View {
        let groups = visibleAppGroups
        let isMultiAppStack = groups.count > 1
        HStack(spacing: isMultiAppStack ? -10 : 0) {
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                appGroupButton(group, isMultiAppStack: isMultiAppStack, stackIndex: index)
                    .zIndex(group.isFocused ? 2 : (hoveredGroupId == group.id ? 1.5 : Double(index) * 0.1))
            }
        }
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: MiriDockView.slotCornerRadius, style: .continuous)
                .fill(
                    column.isFocused
                        ? focusedSurfaceFill
                        : (hoveredGroupId != nil ? Color.primary.opacity(0.08) : Color.clear)
                )
                .shadow(
                    color: column.isFocused ? focusedSurfaceShadow : .clear,
                    radius: column.isFocused ? 2 : 0,
                    x: 0,
                    y: column.isFocused ? 1 : 0
                )
                .transaction { $0.animation = nil }
        )
        .overlay(
            RoundedRectangle(cornerRadius: MiriDockView.slotCornerRadius, style: .continuous)
                .strokeBorder(
                    column.isFocused && !inViewportLens ? focusedSurfaceStroke : Color.clear,
                    lineWidth: 0.75
                )
                .transaction { $0.animation = nil }
        )
        .opacity(slotOpacity)
        .saturation(column.visibility.isOffScreen && hoveredGroupId == nil ? 0.25 : 1.0)
        .animation(
            controller.shouldAnimate ? DockMotion.easeOut() : nil,
            value: hoveredGroupId != nil
        )
        .animation(
            controller.shouldAnimate ? DockMotion.easeOut(DockMotion.visibilityDuration) : nil,
            value: column.visibility)
    }

    private func iconTile(for bundleId: String, recessed: Bool, castShadow: Bool) -> some View {
        Image(nsImage: controller.icon(for: bundleId))
            .resizable()
            .interpolation(.high)
            .frame(width: 28, height: 28)
            .scaleEffect(recessed ? 0.94 : 1.0)
            .opacity(recessed ? 0.82 : 1.0)
            .shadow(
                color: castShadow ? Color.black.opacity(0.28) : .clear,
                radius: castShadow ? 3 : 0,
                x: castShadow ? -1.5 : 0,
                y: castShadow ? 1 : 0
            )
    }

    private func displayedStackWindows(for group: MiriDockAppGroup, limit: Int) -> [MiriDockWindow] {
        guard group.windows.count > 1 else { return group.windows }
        if let focused = group.windows.first(where: \.isFocused) {
            let others = group.windows.filter { $0.id != focused.id }.prefix(max(0, limit - 1))
            return Array(others) + [focused]
        }
        return Array(group.windows.prefix(limit))
    }

    @ViewBuilder
    private func appGroupButton(_ group: MiriDockAppGroup, isMultiAppStack: Bool, stackIndex: Int) -> some View {
        let cardLimit = isMultiAppStack ? 2 : 3
        let stackWindows = displayedStackWindows(for: group, limit: cardLimit)
        let isHovered = hoveredGroupId == group.id
        let isPressed = controller.pressedGroupId == group.id
        let isRecessedInMultiApp = isMultiAppStack && column.isFocused && !group.isFocused && !isHovered
        let castsOverlapShadow = isMultiAppStack && (group.isFocused || stackIndex > 0)
        let hoverScale: CGFloat = isHovered && controller.shouldAnimate ? 1.09 : 1.0
        let tileScale: CGFloat = isPressed && controller.shouldAnimate ? 0.96 : hoverScale
        Button {
            controller.activate(group: group)
        } label: {
            Group {
                if stackWindows.count > 1 {
                    // Single unified button over overlapping icon cards so clicks never drop in negative-spacing stacks.
                    HStack(spacing: -14) {
                        ForEach(Array(stackWindows.enumerated()), id: \.element.id) { idx, _ in
                            let isFront = idx == stackWindows.count - 1
                            iconTile(
                                for: group.bundleId,
                                recessed: !isFront || isRecessedInMultiApp,
                                castShadow: isFront || idx > 0
                            )
                            .zIndex(Double(idx))
                        }
                    }
                } else {
                    iconTile(
                        for: group.bundleId,
                        recessed: isRecessedInMultiApp,
                        castShadow: castsOverlapShadow
                    )
                }
            }
            .scaleEffect(tileScale)
            .offset(hoverLiftOffset(isHovered: isHovered && !isPressed))
            .animation(
                controller.shouldAnimate ? DockMotion.easeOut(DockMotion.pressDuration) : nil,
                value: isPressed
            )
            .animation(
                controller.shouldAnimate ? DockMotion.easeOut() : nil,
                value: isHovered
            )
            // Full-height Fitts's Law hit target while preserving tight horizontal icon overlap.
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { rect in
            controller.setSlotHitFrame(rect, for: group.id)
        }
        .onHover { hovering in
            hoveredGroupId = hovering ? group.id : (hoveredGroupId == group.id ? nil : hoveredGroupId)
            if hovering {
                controller.setHoveredSlot(tooltipSummary(for: group), group: group)
            } else {
                controller.setHoveredSlot(nil)
            }
        }
        .help(tooltipSummary(for: group))
        .accessibilityLabel(
            group.count > 1
                ? String(localized: "\(group.appName), \(group.count) windows")
                : group.appName)
    }

    private func tooltipSummary(for group: MiriDockAppGroup) -> String {
        if group.count > 1 {
            return String(localized: "\(group.appName) (\(group.count) windows)")
        }
        let cleaned = group.windows.first.map { MiriDockPickerItem.normalizedTitle($0.title) } ?? ""
        return cleaned.isEmpty ? group.appName : "\(group.appName) - \(cleaned)"
    }
}

struct MiriDockTooltipView: View {
    let text: String
    let placement: MiriDockPlacement
    let shouldAnimate: Bool
    let animateEntrance: Bool
    @State private var appeared: Bool

    init(text: String, placement: MiriDockPlacement, shouldAnimate: Bool, animateEntrance: Bool) {
        self.text = text
        self.placement = placement
        self.shouldAnimate = shouldAnimate
        self.animateEntrance = animateEntrance
        _appeared = State(initialValue: !animateEntrance)
    }

    private var anchor: UnitPoint {
        switch placement {
        case .bottom: .bottom
        case .topLeft: .top
        case .left: .leading
        case .right: .trailing
        }
    }

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(Palette.primaryText)
            .lineLimit(1)
            .truncationMode(.tail)
            .fixedSize(horizontal: true, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                DockVisualEffect()
                    .clipShape(Capsule(style: .continuous))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(0.14), radius: 5, x: 0, y: 2)
            .padding(6)
            .scaleEffect(appeared || !shouldAnimate ? 1.0 : 0.97, anchor: anchor)
            .opacity(appeared ? 1.0 : 0.0)
            .onAppear {
                guard animateEntrance, !appeared else { return }
                let duration = shouldAnimate ? DockMotion.tooltipEnterDuration : DockMotion.reducedFadeDuration
                withAnimation(DockMotion.easeOut(duration)) {
                    appeared = true
                }
            }
    }
}

struct MiriDockStackPickerView: View {
    let controller: MiriDockController
    @Environment(\.colorScheme) private var colorScheme
    @State private var appeared = false
    @State private var hoveredWindowId: Int32?

    private static let rowCornerRadius: CGFloat = 6
    private static let rowHorizontalInset: CGFloat = 6
    private static let cardBorderWidth: CGFloat = 0.75
    private static let cardCornerRadius: CGFloat = ceil(rowCornerRadius + rowHorizontalInset + cardBorderWidth)

    private var surfaceBorderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08)
    }

    private var anchor: UnitPoint {
        switch controller.placement {
        case .bottom: .bottom
        case .topLeft: .top
        case .left: .leading
        case .right: .trailing
        }
    }

    var body: some View {
        let group = controller.openPickerGroup
        let items = group.map { MiriDockPickerItem.items(for: $0.windows) } ?? []
        let headerTitle = (group?.appName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        VStack(alignment: .leading, spacing: 2) {
            if !headerTitle.isEmpty {
                Text(headerTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                    .padding(.bottom, 5)
                Rectangle()
                    .fill(surfaceBorderColor)
                    .frame(height: 0.5)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 2)
            }
            if items.count > 9 {
                ScrollView(.vertical, showsIndicators: true) {
                    pickerRows(items)
                }
                .frame(height: 340)
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { rect in
                    controller.setPickerScrollClipFrame(rect)
                }
            } else {
                pickerRows(items)
                    .onAppear { controller.setPickerScrollClipFrame(nil) }
            }
        }
        .padding(.top, headerTitle.isEmpty ? 6 : 0)
        .padding(.bottom, 6)
        .frame(width: 260)
        .background(
            DockVisualEffect()
                .clipShape(RoundedRectangle(cornerRadius: Self.cardCornerRadius, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Self.cardCornerRadius, style: .continuous)
                .strokeBorder(surfaceBorderColor, lineWidth: Self.cardBorderWidth)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 2, x: 0, y: 1)
        .shadow(color: Color.black.opacity(0.24), radius: 10, x: 0, y: 4)
        // Invisible pointer bridge + shadow clearance so diagonal travel does not dismiss or clip.
        .padding(12)
        .scaleEffect(appeared || !controller.shouldAnimate ? 1.0 : 0.95, anchor: anchor)
        .opacity(appeared ? 1.0 : 0.0)
        .onAppear {
            let duration = controller.shouldAnimate ? DockMotion.quickDuration : DockMotion.reducedFadeDuration
            withAnimation(DockMotion.easeOut(duration)) {
                appeared = true
            }
        }
        .onHover { controller.setPointerInsidePicker($0) }
    }

    private func pickerRows(_ items: [MiriDockPickerItem]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(items) { item in
                let isHovered = hoveredWindowId == item.id
                Button {
                    controller.focusWindow(id: item.id)
                } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Circle()
                            .fill(item.isFocused ? Color.accentColor : Color.clear)
                            .frame(width: 6, height: 6)
                            .padding(.top, 5)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.displayTitle)
                                .font(.callout)
                                .foregroundStyle(Palette.primaryText)
                                .lineLimit(1)
                            if let secondary = item.secondaryLabel {
                                Text(secondary)
                                    .font(.caption)
                                    .foregroundStyle(Palette.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: Self.rowCornerRadius, style: .continuous)
                            .fill(isHovered ? Color.primary.opacity(0.09) : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .padding(.horizontal, Self.rowHorizontalInset)
                .buttonStyle(.plain)
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { rect in
                    controller.setPickerRowHitFrame(rect, for: item.id)
                }
                .onHover { hovering in
                    hoveredWindowId = hovering ? item.id : (hoveredWindowId == item.id ? nil : hoveredWindowId)
                }
                .help(item.fullTitle)
                .accessibilityLabel(
                    item.secondaryLabel.map { "\(item.fullTitle), \($0)" } ?? item.fullTitle)
            }
        }
    }
}

struct MagneticPocketsOverlay: View {
    let controller: MiriDockController
    let visibleFrame: CGRect
    @State private var appeared = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(appeared ? 0.42 : 0)
                .animation(
                    controller.shouldAnimate ? DockMotion.easeOut(DockMotion.visibilityDuration) : nil,
                    value: appeared)
            ForEach(MiriDockPlacement.allCases, id: \.self) { edge in
                let pocket = MiriDockGeometry.pocketFrame(for: edge, in: visibleFrame)
                let isActive = controller.highlightedPocket == edge
                // Convert AppKit bottom-left coordinates into SwiftUI top-left coordinates inside visibleFrame.
                let localX = pocket.minX - visibleFrame.minX
                let localY = visibleFrame.maxY - pocket.maxY
                Capsule(style: .continuous)
                    .fill(isActive ? Color.white.opacity(0.92) : Color.white.opacity(0.24))
                    .background(
                        DockVisualEffect()
                            .clipShape(Capsule(style: .continuous))
                            .opacity(isActive ? 0.35 : 0.75)
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                isActive ? Color.white : Color.white.opacity(0.32),
                                lineWidth: isActive ? 1.5 : 1)
                    )
                    .shadow(
                        color: isActive ? Color.white.opacity(0.38) : Color.black.opacity(0.22),
                        radius: isActive ? 16 : 8, x: 0, y: 2
                    )
                    .frame(width: pocket.width, height: pocket.height)
                    .scaleEffect(
                        !appeared && controller.shouldAnimate
                            ? 0.94 : (isActive && controller.shouldAnimate ? 1.10 : 1.0)
                    )
                    .opacity(appeared || !controller.shouldAnimate ? 1.0 : 0.0)
                    .offset(x: localX, y: localY)
                    .animation(
                        controller.shouldAnimate ? DockMotion.easeOut(DockMotion.visibilityDuration) : nil,
                        value: appeared
                    )
                    .animation(
                        controller.shouldAnimate ? DockMotion.spring() : nil,
                        value: isActive)
            }
        }
        .frame(width: visibleFrame.width, height: visibleFrame.height, alignment: .topLeading)
        .onAppear { appeared = true }
    }
}

private struct DockVisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
