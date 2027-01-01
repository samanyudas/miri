import AppKit
import MiriCore
import Observation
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

/// Observable read-only UI state rendered by dock SwiftUI views, decoupled from `MiriDockController`.
@Observable final class MiriDockState {
    var snapshot = MiriDockSnapshot.empty
    var placement: MiriDockPlacement = .bottom
    var isDraggingDock = false
    var isPointerInsideDock = false
    var isPointerInsidePicker = false
    var dimInactive = false
    var highlightedPocket: MiriDockPlacement?
    var openPickerColumn: MiriDockColumn?
    var pressedColumnIndex: UInt32?
    /// The number of the desktop pill under a pressed mouse button.
    var pressedDesktop: UInt32?
    var shouldAnimate = false
    var maxStripSpan: CGFloat = 1100

    var isDockActive: Bool {
        isPointerInsideDock || isPointerInsidePicker || openPickerColumn != nil || isDraggingDock
    }

    /// Live orientation preview during magnetic edge-drags: pre-morphs horizontal <-> vertical inside an edge zone.
    var effectivePlacement: MiriDockPlacement {
        (isDraggingDock && shouldAnimate) ? (highlightedPocket ?? placement) : placement
    }
}

/// Callbacks from dock SwiftUI views back into `MiriDockController`.
struct MiriDockActions {
    let iconForBundle: (String) -> NSImage
    let activateColumn: (MiriDockColumn) -> Void
    let focusWindow: (Int32) -> Void
    let goToDesktop: (VirtualDesktop) -> Void
    let onContentSizeChange: () -> Void
    let setPointerInsideDock: (Bool) -> Void
    let setPointerInsidePicker: (Bool) -> Void
    let setDockScrollClipFrame: (CGRect?) -> Void
    let setSlotHitFrame: (CGRect, UInt32) -> Void
    let clearStaleSlotHitFrames: (Set<UInt32>) -> Void
    let setDesktopHitFrame: (CGRect, UInt32) -> Void
    let setHoveredColumn: (MiriDockColumn) -> Void
    let clearHoveredColumn: (UInt32) -> Void
    let setPickerScrollClipFrame: (CGRect?) -> Void
    let setPickerRowHitFrame: (CGRect, Int32) -> Void
}

extension MiriDockPlacement {
    fileprivate var popoverAnchor: UnitPoint {
        switch self {
        case .bottom: .bottom
        case .topLeft: .top
        case .left: .leading
        case .right: .trailing
        }
    }
}

/// GPU-composited `CALayer` pill driven by native `CASpringAnimation` so the viewport lens and focus rail
/// animate at 120 FPS in `WindowServer` with zero SwiftUI CPU frames between focus or scroll updates.
final class DockAnimatedPillHostView: NSView {
    let pillLayer = CALayer()
    private var lastRect: CGRect?
    private var currentFillColor: NSColor = .clear
    private var currentFillAlpha: CGFloat = 1
    private var currentStrokeColor: NSColor?
    private var currentStrokeAlpha: CGFloat = 1
    private var currentStrokeWidth: CGFloat = 0

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        pillLayer.cornerCurve = .continuous
        pillLayer.isHidden = true
        layer?.addSublayer(pillLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        var fillCG: CGColor?
        var strokeCG: CGColor?
        // Resolve `.withAlphaComponent(...)` inside the active appearance block because calling it earlier on a
        // dynamic catalog color such as `NSColor.labelColor` freezes it to a static RGB color.
        effectiveAppearance.performAsCurrentDrawingAppearance {
            fillCG = currentFillColor.withAlphaComponent(currentFillAlpha).cgColor
            strokeCG = currentStrokeColor?.withAlphaComponent(currentStrokeAlpha).cgColor
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pillLayer.backgroundColor = fillCG
        pillLayer.borderColor = strokeCG
        pillLayer.borderWidth = currentStrokeColor == nil ? 0 : currentStrokeWidth
        CATransaction.commit()
    }

    func update(
        rect: CGRect?,
        cornerRadius: CGFloat,
        fillColor: NSColor,
        fillAlpha: CGFloat,
        strokeColor: NSColor?,
        strokeAlpha: CGFloat,
        strokeWidth: CGFloat,
        shouldAnimate: Bool,
        springDuration: Double
    ) {
        currentFillColor = fillColor
        currentFillAlpha = fillAlpha
        currentStrokeColor = strokeColor
        currentStrokeAlpha = strokeAlpha
        currentStrokeWidth = strokeWidth

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        applyColors()

        guard let rect, rect.width > 0, rect.height > 0 else {
            pillLayer.removeAllAnimations()
            pillLayer.isHidden = true
            lastRect = nil
            return
        }

        pillLayer.cornerRadius = min(cornerRadius, min(rect.width, rect.height) / 2)
        let targetBounds = CGRect(origin: .zero, size: rect.size)
        let targetPosition = CGPoint(x: rect.midX, y: rect.midY)

        if let previous = lastRect, previous != rect, shouldAnimate, !pillLayer.isHidden {
            let fromBounds = pillLayer.presentation()?.bounds ?? pillLayer.bounds
            let fromPosition = pillLayer.presentation()?.position ?? pillLayer.position
            if fromPosition != targetPosition {
                let anim = CASpringAnimation(perceptualDuration: springDuration, bounce: 0)
                anim.keyPath = "position"
                anim.fromValue = NSValue(point: fromPosition)
                anim.toValue = NSValue(point: targetPosition)
                anim.duration = anim.settlingDuration
                pillLayer.add(anim, forKey: "position")
            } else {
                pillLayer.removeAnimation(forKey: "position")
            }
            if fromBounds.size != targetBounds.size {
                let anim = CASpringAnimation(perceptualDuration: springDuration, bounce: 0)
                anim.keyPath = "bounds"
                anim.fromValue = NSValue(rect: fromBounds)
                anim.toValue = NSValue(rect: targetBounds)
                anim.duration = anim.settlingDuration
                pillLayer.add(anim, forKey: "bounds")
            } else {
                pillLayer.removeAnimation(forKey: "bounds")
            }
        } else if !shouldAnimate || lastRect == nil {
            pillLayer.removeAllAnimations()
        }

        pillLayer.bounds = targetBounds
        pillLayer.position = targetPosition
        pillLayer.isHidden = false
        lastRect = rect
    }
}

private struct DockAnimatedPillView: NSViewRepresentable {
    let rect: CGRect?
    let cornerRadius: CGFloat
    let fillColor: NSColor
    let fillAlpha: CGFloat
    let strokeColor: NSColor?
    let strokeAlpha: CGFloat
    let strokeWidth: CGFloat
    let shouldAnimate: Bool
    let springDuration: Double
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> DockAnimatedPillHostView {
        DockAnimatedPillHostView(frame: .zero)
    }

    func updateNSView(_ nsView: DockAnimatedPillHostView, context: Context) {
        _ = colorScheme
        nsView.update(
            rect: rect,
            cornerRadius: cornerRadius,
            fillColor: fillColor,
            fillAlpha: fillAlpha,
            strokeColor: strokeColor,
            strokeAlpha: strokeAlpha,
            strokeWidth: strokeWidth,
            shouldAnimate: shouldAnimate,
            springDuration: springDuration)
    }
}

struct MiriDockView: View {
    fileprivate static let slotCornerRadius: CGFloat = 10
    private static let chromePadding: CGFloat = 8
    private static let dockCornerRadius: CGFloat = slotCornerRadius + chromePadding
    private static let dockCrossPadding: CGFloat = 10

    let state: MiriDockState
    let actions: MiriDockActions
    @State private var slotFrames: [Int: CGRect] = [:]
    @State private var isHoveringHandle = false

    private var activePlacement: MiriDockPlacement { state.effectivePlacement }
    private var isVertical: Bool { activePlacement.isVertical }

    private func updateDragCursor(dragging: Bool, hoveringHandle: Bool) {
        if dragging {
            NSCursor.closedHand.set()
        } else if hoveringHandle {
            NSCursor.openHand.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    var body: some View {
        let outer = MiriDockGeometry.outerEdgePadding
        let inner = MiriDockGeometry.innerEdgePadding
        dockChrome
            .padding(.top, activePlacement == .topLeft ? outer : inner)
            .padding(.bottom, activePlacement == .bottom ? outer : inner)
            .padding(.leading, activePlacement == .left ? outer : inner)
            .padding(.trailing, activePlacement == .right ? outer : inner)
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { _ in
                actions.onContentSizeChange()
            }
            .onHover { actions.setPointerInsideDock($0) }
            .onChange(of: state.isDraggingDock) { _, dragging in
                updateDragCursor(dragging: dragging, hoveringHandle: isHoveringHandle)
            }
    }

    private var dockChrome: some View {
        let layout = isVertical ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        let estimatedSlotSpan = MiriDockGeometry.estimatedStripSpan(
            columns: state.snapshot.columns, placement: activePlacement)
        let maxStripSpan = max(
            240, state.maxStripSpan - MiriDockGeometry.desktopsSpan(count: state.snapshot.desktops.count))
        let needsScroll = estimatedSlotSpan > maxStripSpan
        return layout {
            dragHandle
            if !state.snapshot.desktops.isEmpty {
                desktopPills
                if !state.snapshot.columns.isEmpty { desktopDivider }
            }
            if !state.snapshot.columns.isEmpty {
                if needsScroll {
                    ScrollViewReader { proxy in
                        ScrollView(isVertical ? .vertical : .horizontal, showsIndicators: false) {
                            slotsContainer
                        }
                        .frame(
                            maxWidth: isVertical ? nil : maxStripSpan,
                            maxHeight: isVertical ? maxStripSpan : nil
                        )
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .global)
                        } action: { rect in
                            actions.setDockScrollClipFrame(rect)
                        }
                        .onAppear {
                            if let focusedCol = state.snapshot.columns.first(where: \.isFocused) {
                                proxy.scrollTo(focusedCol.id, anchor: .center)
                            }
                        }
                        .onChange(of: state.snapshot.focusedWindowId) { _, _ in
                            if let focusedCol = state.snapshot.columns.first(where: \.isFocused) {
                                if state.shouldAnimate {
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
                        .onAppear { actions.setDockScrollClipFrame(nil) }
                }
            }
        }
        .padding(.horizontal, isVertical ? Self.chromePadding : Self.dockCrossPadding)
        .padding(.vertical, isVertical ? Self.dockCrossPadding : Self.chromePadding)
        .background(
            DockVisualEffect()
                .clipShape(RoundedRectangle(cornerRadius: Self.dockCornerRadius, style: .continuous))
                .shadow(color: Color.black.opacity(0.14), radius: 2, x: 0, y: 1)
                .shadow(
                    color: Color.black.opacity(
                        state.isDraggingDock ? 0.34 : (state.isPointerInsideDock ? 0.26 : 0.20)),
                    radius: state.isDraggingDock ? 18 : (state.isPointerInsideDock ? 15 : 13),
                    x: 0,
                    y: state.isDraggingDock ? 8 : 5
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: Self.dockCornerRadius, style: .continuous)
                .strokeBorder(
                    state.isDraggingDock
                        ? Color.white.opacity(0.75)
                        : (state.isPointerInsideDock ? Color.primary.opacity(0.24) : Color.primary.opacity(0.14)),
                    lineWidth: state.isDraggingDock ? 1.5 : 0.75)
        )
        .scaleEffect(state.isDraggingDock && state.shouldAnimate ? 0.96 : 1.0)
        .opacity(state.dimInactive && !state.isDockActive ? 0.68 : 1.0)
        .animation(
            state.shouldAnimate ? DockMotion.easeOut() : nil,
            value: state.dimInactive && !state.isDockActive
        )
        .animation(
            state.shouldAnimate ? DockMotion.easeOut() : nil,
            value: state.isPointerInsideDock
        )
        .animation(
            state.shouldAnimate ? DockMotion.spring() : nil,
            value: state.isDraggingDock
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Miri Dock"))
    }

    private var desktopPills: some View {
        let layout =
            isVertical
            ? AnyLayout(VStackLayout(spacing: MiriDockGeometry.desktopPillSpacing))
            : AnyLayout(HStackLayout(spacing: MiriDockGeometry.desktopPillSpacing))
        return layout {
            ForEach(state.snapshot.desktops) { desktop in
                DockDesktopPillView(
                    desktop: desktop,
                    isPressed: state.pressedDesktop == desktop.number,
                    shouldAnimate: state.shouldAnimate,
                    actions: actions)
            }
        }
        // As thick as the column slots, so the dock keeps its size on an empty desktop.
        .frame(
            minWidth: isVertical ? MiriDockGeometry.iconSize + MiriDockGeometry.slotHorizontalPadding * 2 : nil,
            minHeight: isVertical ? nil : MiriDockGeometry.iconSize + MiriDockGeometry.slotVerticalPadding * 2)
    }

    private var desktopDivider: some View {
        Capsule(style: .continuous)
            .fill(Color.primary.opacity(0.16))
            .frame(width: isVertical ? 20 : 1, height: isVertical ? 1 : 20)
            .padding(isVertical ? .vertical : .horizontal, 2)
            .accessibilityHidden(true)
    }

    private var dragHandle: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(
                    state.isDraggingDock
                        ? Color.accentColor.opacity(0.16)
                        : (isHoveringHandle ? Color.primary.opacity(0.08) : Color.clear)
                )
            Capsule(style: .continuous)
                .fill(
                    state.isDraggingDock
                        ? Color.accentColor
                        : Color.primary.opacity(
                            isHoveringHandle ? 0.52 : (state.isPointerInsideDock ? 0.38 : 0.24))
                )
                .frame(width: isVertical ? 18 : 3.5, height: isVertical ? 3.5 : 18)
        }
        .frame(width: isVertical ? 30 : 10, height: isVertical ? 10 : 30)
        .contentShape(Rectangle())
        .onHover { hovering in
            isHoveringHandle = hovering
            updateDragCursor(dragging: state.isDraggingDock, hoveringHandle: hovering)
        }
        .accessibilityLabel(String(localized: "Drag to reposition Miri Dock"))
    }

    private var liquidViewportLensRect: CGRect? {
        guard let visibleRange = state.snapshot.visibleColumnRange,
            let first = slotFrames[visibleRange.lowerBound],
            let last = slotFrames[visibleRange.upperBound]
        else { return nil }
        return first.union(last)
    }

    private var focusedSlotRect: CGRect? {
        guard let index = state.snapshot.columns.firstIndex(where: \.isFocused),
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

    private var focusRailRect: CGRect? {
        guard let rect = focusedSlotRect else { return nil }
        let offset = focusRailOffset(for: rect)
        return CGRect(
            x: offset.width,
            y: offset.height,
            width: isVertical ? 3 : 18,
            height: isVertical ? 18 : 3)
    }

    private var slotsContainer: some View {
        let columns = state.snapshot.columns
        let visibleRange = state.snapshot.visibleColumnRange
        let spacing = MiriDockGeometry.slotSpacing
        let pressedColumnIndex = state.pressedColumnIndex
        let shouldAnimate = state.shouldAnimate
        let effectivePlacement = activePlacement
        let layout =
            isVertical
            ? AnyLayout(VStackLayout(spacing: spacing))
            : AnyLayout(HStackLayout(spacing: spacing))

        return layout {
            ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
                let inLens = visibleRange?.contains(index) ?? false
                DockColumnSlotView(
                    columnIndex: index,
                    column: column,
                    inViewportLens: inLens,
                    isPressed: pressedColumnIndex == column.columnIndex,
                    shouldAnimate: shouldAnimate,
                    effectivePlacement: effectivePlacement,
                    actions: actions
                )
                .equatable()
                .id(column.id)
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .named("dockSlots"))
                } action: { rect in
                    if slotFrames[index] != rect {
                        slotFrames[index] = rect
                    }
                }
            }
        }
        .background {
            DockAnimatedPillView(
                rect: liquidViewportLensRect,
                cornerRadius: Self.slotCornerRadius,
                fillColor: .labelColor,
                fillAlpha: 0.095,
                strokeColor: .labelColor,
                strokeAlpha: 0.22,
                strokeWidth: 1.0,
                shouldAnimate: shouldAnimate,
                springDuration: DockMotion.lensDuration
            )
            .allowsHitTesting(false)
        }
        .overlay {
            DockAnimatedPillView(
                rect: focusRailRect,
                cornerRadius: 1.5,
                fillColor: .controlAccentColor,
                fillAlpha: 1.0,
                strokeColor: nil,
                strokeAlpha: 0,
                strokeWidth: 0,
                shouldAnimate: shouldAnimate,
                springDuration: DockMotion.settleDuration
            )
            .allowsHitTesting(false)
        }
        .coordinateSpace(name: "dockSlots")
        .onChange(of: columns.map(\.id)) { _, newIDs in
            slotFrames = slotFrames.filter { $0.key < newIDs.count }
            actions.clearStaleSlotHitFrames(Set(newIDs))
        }
        .onChange(of: isVertical) {
            slotFrames.removeAll()
            actions.clearStaleSlotHitFrames([])
        }
    }
}

private struct DockDesktopPillView: View {
    let desktop: VirtualDesktop
    let isPressed: Bool
    let shouldAnimate: Bool
    let actions: MiriDockActions
    @State private var isHovered = false

    /// Only an empty desktop has no fill, so its number stays as readable as the others.
    private var fill: Color {
        if desktop.isInView { return Palette.accentFill }
        return Color.primary.opacity(isHovered ? 0.09 : (desktop.isEmpty ? 0 : 0.05))
    }

    var body: some View {
        Button {
            actions.goToDesktop(desktop)
        } label: {
            Text(verbatim: String(desktop.number))
                .font(.system(size: 12, weight: desktop.isInView ? .semibold : .medium))
                .monospacedDigit()
                .foregroundStyle(desktop.isInView ? .white : Palette.primaryText)
                .padding(.horizontal, 4)
                .frame(minWidth: MiriDockGeometry.desktopPillSize, minHeight: MiriDockGeometry.desktopPillSize)
                .background(fill, in: .rect(cornerRadius: 7, style: .continuous))
                .scaleEffect(isPressed && shouldAnimate ? 0.94 : 1)
                .animation(shouldAnimate ? DockMotion.easeOut(DockMotion.pressDuration) : nil, value: isPressed)
                .animation(shouldAnimate ? DockMotion.easeOut() : nil, value: isHovered)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { rect in
            actions.setDesktopHitFrame(rect, desktop.number)
        }
        .onHover { isHovered = $0 }
        .accessibilityLabel(desktop.name)
        .accessibilityAddTraits(desktop.isInView ? .isSelected : [])
        .accessibilityIdentifier("miri.dock.desktop.\(desktop.number)")
    }
}

private struct DockColumnSlotView: View, Equatable {
    let columnIndex: Int
    let column: MiriDockColumn
    let inViewportLens: Bool
    let isPressed: Bool
    let shouldAnimate: Bool
    let effectivePlacement: MiriDockPlacement
    let actions: MiriDockActions
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.columnIndex == rhs.columnIndex
            && lhs.column == rhs.column
            && lhs.inViewportLens == rhs.inViewportLens
            && lhs.isPressed == rhs.isPressed
            && lhs.shouldAnimate == rhs.shouldAnimate
            && lhs.effectivePlacement == rhs.effectivePlacement
    }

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
        if isHovered { return 1.0 }
        switch column.visibility {
        case .visible: return 1.0
        case .partial: return 0.78
        case .offScreenLeft, .offScreenRight: return 0.22
        }
    }

    private func hoverLiftOffset(isHovered: Bool) -> CGSize {
        guard isHovered && shouldAnimate else { return .zero }
        switch effectivePlacement {
        case .bottom: return CGSize(width: 0, height: -2.5)
        case .topLeft: return CGSize(width: 0, height: 2.5)
        case .left: return CGSize(width: 2.5, height: 0)
        case .right: return CGSize(width: -2.5, height: 0)
        }
    }

    private var activeGroupId: String? {
        if let activeId = column.activeWindow?.id,
            let match = column.appGroups.first(where: { $0.windows.contains(where: { $0.id == activeId }) })
        {
            return match.id
        }
        return column.appGroups.first(where: \.isFocused)?.id ?? column.appGroups.first?.id
    }

    var body: some View {
        let hoverScale: CGFloat = isHovered && shouldAnimate ? 1.09 : 1.0
        let tileScale: CGFloat = isPressed && shouldAnimate ? 0.96 : hoverScale

        Button {
            actions.activateColumn(column)
        } label: {
            slotIconStack
                .scaleEffect(tileScale)
                .offset(hoverLiftOffset(isHovered: isHovered && !isPressed))
                .animation(
                    shouldAnimate ? DockMotion.easeOut(DockMotion.pressDuration) : nil,
                    value: isPressed
                )
                .animation(
                    shouldAnimate ? DockMotion.easeOut() : nil,
                    value: isHovered
                )
                // Full-slot Fitts's Law hit target across the entire column button.
                .padding(.horizontal, MiriDockGeometry.slotHorizontalPadding)
                .padding(.vertical, MiriDockGeometry.slotVerticalPadding)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: MiriDockView.slotCornerRadius, style: .continuous)
                .fill(
                    column.isFocused
                        ? focusedSurfaceFill
                        : (isHovered ? Color.primary.opacity(0.08) : Color.clear)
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
        .saturation(column.visibility.isOffScreen && !isHovered ? 0.25 : 1.0)
        .animation(
            shouldAnimate ? DockMotion.easeOut() : nil,
            value: isHovered
        )
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { rect in
            actions.setSlotHitFrame(rect, column.columnIndex)
        }
        .onHover { hovering in
            isHovered = hovering
            if hovering {
                actions.setHoveredColumn(column)
            } else {
                actions.clearHoveredColumn(column.columnIndex)
            }
        }
        // The slot keeps its hover when a window joins or leaves the column, so choose again between tooltip and picker.
        .onChange(of: Set(column.allWindows.map(\.id))) {
            if isHovered { actions.setHoveredColumn(column) }
        }
        .help(slotHelpText)
        .accessibilityLabel(slotAccessibilityLabel)
        .accessibilityIdentifier("miri.dock.slot.\(columnIndex)")
    }

    @ViewBuilder
    private var slotIconStack: some View {
        let groups = column.appGroups
        if groups.count > 1 {
            let overlap = MiriDockGeometry.mixedAppIconSpacing(groupCount: groups.count)
            let frontGroupId = activeGroupId
            let frontIndex = groups.firstIndex(where: { $0.id == frontGroupId }) ?? 0
            HStack(spacing: overlap) {
                ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                    let isFront = group.id == frontGroupId
                    let isRecessed = column.isFocused && !isFront
                    let isPromoted = column.isFocused && isFront
                    iconTile(
                        for: group.bundleId,
                        recessed: isRecessed,
                        promoted: isPromoted,
                        castShadow: isFront || index > 0
                    )
                    // Icons go further back away from the active one, so an edge of each stays in view.
                    .zIndex(-Double(abs(index - frontIndex)))
                }
            }
            .animation(
                shouldAnimate ? DockMotion.easeOut(DockMotion.quickDuration) : nil,
                value: frontGroupId
            )
            .animation(
                shouldAnimate ? DockMotion.easeOut(DockMotion.quickDuration) : nil,
                value: column.isFocused
            )
        } else if let group = groups.first, group.count > 1 {
            let cardCount = min(group.count, 3)
            HStack(spacing: MiriDockGeometry.sameAppIconSpacing) {
                ForEach(0..<cardCount, id: \.self) { idx in
                    let isFront = idx == cardCount - 1
                    iconTile(
                        for: group.bundleId,
                        recessed: !isFront,
                        promoted: false,
                        castShadow: isFront || idx > 0
                    )
                    .zIndex(Double(idx))
                }
            }
        } else if let group = groups.first {
            iconTile(for: group.bundleId, recessed: false, promoted: false, castShadow: false)
        }
    }

    private func iconTile(for bundleId: String, recessed: Bool, promoted: Bool, castShadow: Bool) -> some View {
        Image(nsImage: actions.iconForBundle(bundleId))
            .resizable()
            .interpolation(.high)
            .frame(width: MiriDockGeometry.iconSize, height: MiriDockGeometry.iconSize)
            .scaleEffect(recessed ? 0.94 : 1.0)
            .opacity(recessed ? 0.82 : 1.0)
            .offset(y: promoted && shouldAnimate ? -1.5 : 0)
            .shadow(
                color: castShadow ? Color.black.opacity(0.28) : .clear,
                radius: castShadow ? 3 : 0,
                x: castShadow ? -1.5 : 0,
                y: castShadow ? 1 : 0
            )
    }

    private var slotAccessibilityLabel: String {
        let windows = column.orderedWindows
        if windows.count <= 1 {
            return windows.first?.appName ?? ""
        }
        if column.isMixedApps {
            let names = column.appGroups.map(\.appName).filter { !$0.isEmpty }.formatted(.list(type: .and))
            return names.isEmpty
                ? String(localized: "\(windows.count) windows")
                : String(localized: "\(names), \(windows.count) windows")
        }
        let appName = column.appGroups.first?.appName ?? ""
        return String(localized: "\(appName), \(windows.count) windows")
    }

    private var slotHelpText: String {
        let windows = column.orderedWindows
        if windows.count <= 1, let window = windows.first {
            let cleaned = EngineQueryState.normalizedTitle(window.title)
            return cleaned.isEmpty ? window.appName : "\(window.appName) - \(cleaned)"
        }
        if column.isMixedApps {
            return slotAccessibilityLabel
        }
        let appName = column.appGroups.first?.appName ?? ""
        return String(localized: "\(appName) (\(windows.count) windows)")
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
            .scaleEffect(appeared || !shouldAnimate ? 1.0 : 0.97, anchor: placement.popoverAnchor)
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
    let state: MiriDockState
    let actions: MiriDockActions
    @Environment(\.colorScheme) private var colorScheme
    @State private var appeared = false
    @State private var hoveredWindowId: Int32?

    static let cardWidth: CGFloat = 308
    private static let rowCornerRadius: CGFloat = 8
    private static let rowHorizontalInset: CGFloat = 6
    private static let rowHorizontalPadding: CGFloat = 8
    private static let cardBorderWidth: CGFloat = 0.75
    private static let cardCornerRadius: CGFloat = rowCornerRadius + rowHorizontalInset

    private var surfaceBorderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08)
    }

    var body: some View {
        let column = state.openPickerColumn
        let items = column.map { MiriDockPickerItem.items(for: $0) } ?? []
        let headerTitle = headerTitle(for: column, windowCount: items.count)
        VStack(alignment: .leading, spacing: 2) {
            if !headerTitle.isEmpty {
                Text(headerTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Palette.secondaryText)
                    .lineLimit(1)
                    // A long app name gives way before the window count.
                    .truncationMode(.middle)
                    // Starts where the row icons start.
                    .padding(.horizontal, Self.rowHorizontalInset + Self.rowHorizontalPadding)
                    .padding(.top, 9)
                    .padding(.bottom, 3)
            }
            if items.count > 9 {
                ScrollView(.vertical, showsIndicators: true) {
                    pickerRows(items)
                }
                .frame(height: 340)
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { rect in
                    actions.setPickerScrollClipFrame(rect)
                }
            } else {
                pickerRows(items)
                    .onAppear { actions.setPickerScrollClipFrame(nil) }
            }
        }
        .padding(.top, headerTitle.isEmpty ? 6 : 0)
        .padding(.bottom, 6)
        .frame(width: Self.cardWidth)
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
        .scaleEffect(appeared || !state.shouldAnimate ? 1.0 : 0.95, anchor: state.placement.popoverAnchor)
        .opacity(appeared ? 1.0 : 0.0)
        .onAppear {
            let duration = state.shouldAnimate ? DockMotion.quickDuration : DockMotion.reducedFadeDuration
            withAnimation(DockMotion.easeOut(duration)) {
                appeared = true
            }
        }
        .onHover { actions.setPointerInsidePicker($0) }
    }

    /// The window count, with the app's name when every window belongs to one app.
    private func headerTitle(for column: MiriDockColumn?, windowCount: Int) -> String {
        guard let column, windowCount > 0 else { return "" }
        let appName =
            column.isMixedApps
            ? "" : (column.appGroups.first?.appName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return appName.isEmpty
            ? String(localized: "\(windowCount) windows")
            : String(localized: "\(appName), \(windowCount) windows")
    }

    private func pickerRows(_ items: [MiriDockPickerItem]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.element.id) { rowIndex, item in
                let isHovered = hoveredWindowId == item.id
                Button {
                    actions.focusWindow(item.id)
                } label: {
                    HStack(alignment: .center, spacing: 9) {
                        Image(nsImage: actions.iconForBundle(item.bundleId))
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(item.displayTitle)
                                .font(.body.weight(item.isFocused ? .semibold : .regular))
                                .foregroundStyle(Palette.primaryText)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            if let secondary = item.secondaryLabel {
                                Text(secondary)
                                    .font(.caption)
                                    .foregroundStyle(Palette.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                        if item.isFocused {
                            Text(String(localized: "Active"))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Palette.accentText)
                                .fixedSize()
                        }
                    }
                    .padding(.horizontal, Self.rowHorizontalPadding)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: Self.rowCornerRadius, style: .continuous)
                            .fill(
                                item.isFocused
                                    ? Palette.accentTint : (isHovered ? Color.primary.opacity(0.09) : Color.clear))
                    )
                    .contentShape(Rectangle())
                }
                .padding(.horizontal, Self.rowHorizontalInset)
                .buttonStyle(.plain)
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { rect in
                    actions.setPickerRowHitFrame(rect, item.id)
                }
                .onHover { hovering in
                    hoveredWindowId = hovering ? item.id : (hoveredWindowId == item.id ? nil : hoveredWindowId)
                }
                .help(item.fullTitle)
                .accessibilityLabel(
                    item.secondaryLabel.map { "\(item.fullTitle), \($0)" } ?? item.fullTitle
                )
                .accessibilityAddTraits(item.isFocused ? .isSelected : [])
                .accessibilityIdentifier("miri.dock.picker.row.\(rowIndex)")
            }
        }
    }
}

struct MagneticPocketsOverlay: View {
    let state: MiriDockState
    let visibleFrame: CGRect
    @State private var appeared = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.opacity(appeared ? 0.42 : 0)
                .animation(
                    state.shouldAnimate ? DockMotion.easeOut(DockMotion.visibilityDuration) : nil,
                    value: appeared)
            ForEach(MiriDockPlacement.allCases, id: \.self) { edge in
                let pocket = MiriDockGeometry.pocketFrame(for: edge, in: visibleFrame)
                let isActive = state.highlightedPocket == edge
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
                        !appeared && state.shouldAnimate
                            ? 0.94 : (isActive && state.shouldAnimate ? 1.10 : 1.0)
                    )
                    .opacity(appeared || !state.shouldAnimate ? 1.0 : 0.0)
                    .offset(x: localX, y: localY)
                    .animation(
                        state.shouldAnimate ? DockMotion.easeOut(DockMotion.visibilityDuration) : nil,
                        value: appeared
                    )
                    .animation(
                        state.shouldAnimate ? DockMotion.spring() : nil,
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
