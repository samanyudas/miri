import AppKit
import MiriCore
import Observation
import SwiftUI

@Observable final class CheatSheetViewState {
    var layout: CheatSheetLayout
    var mode: CheatSheetPresentationMode
    var shouldAnimate: Bool
    var maxWidth: CGFloat?
    var maxHeight: CGFloat?

    init(
        layout: CheatSheetLayout = .empty,
        mode: CheatSheetPresentationMode = .toggle,
        shouldAnimate: Bool = true,
        maxWidth: CGFloat? = nil,
        maxHeight: CGFloat? = nil
    ) {
        self.layout = layout
        self.mode = mode
        self.shouldAnimate = shouldAnimate
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
    }
}

enum CheatSheetChrome {
    static let cornerRadius: CGFloat = 18
    static let screenMargin: CGFloat = 24
    static let fadeDuration: TimeInterval = 0.14
}

struct CheatSheetView: View {
    let state: CheatSheetViewState
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var surfaceBorderColor: Color {
        if reduceTransparency || contrast == .increased {
            return Palette.fieldRing
        }
        return colorScheme == .dark ? Color.white.opacity(0.15) : Palette.groupRing
    }

    private var surfaceBorderWidth: CGFloat {
        (reduceTransparency || contrast == .increased) ? 1.5 : 0.75
    }

    private var dividerColor: Color {
        if contrast == .increased {
            return Palette.fieldRing.opacity(0.65)
        }
        return colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.08)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
            Rectangle()
                .fill(dividerColor)
                .frame(height: 1)
            contentBody
        }
        .frame(maxWidth: state.maxWidth, maxHeight: state.maxHeight, alignment: .topLeading)
        .background(surfaceFill)
        .clipShape(RoundedRectangle(cornerRadius: CheatSheetChrome.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CheatSheetChrome.cornerRadius, style: .continuous)
                .strokeBorder(surfaceBorderColor, lineWidth: surfaceBorderWidth)
        )
    }

    @ViewBuilder private var surfaceFill: some View {
        if reduceTransparency {
            Palette.content
        } else {
            colorScheme == .dark ? Color.white.opacity(0.025) : Color.white.opacity(0.28)
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 8) {
            MiriAppIcon(size: 18)
            Text("Shortcuts")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Palette.primaryText)
                .lineLimit(1)
                .fixedSize()
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 20)

            trailingBadge
        }
        .padding(.horizontal, 20)
        .padding(.top, 13)
        .padding(.bottom, 11)
    }

    @ViewBuilder private var trailingBadge: some View {
        switch state.mode {
        case .hold(let active):
            let emphasized = active.hasExtraModifiers
            HStack(spacing: 4) {
                Text(KeyLayout.isolated(active.label))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(emphasized ? Palette.accentText : Palette.secondaryText)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 24)
            .background(
                emphasized ? Palette.accentTint : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        emphasized ? Palette.accent.opacity(0.55) : dividerColor,
                        lineWidth: emphasized ? 1 : 0.5)
            )
            .environment(\.layoutDirection, .leftToRight)
            .accessibilityLabel(KeyCap.spoken(active.label))
            .animation(state.shouldAnimate ? DockMotion.easeOut(0.12) : nil, value: active)
        case .toggle:
            Button(action: onDismiss) {
                HStack(spacing: 6) {
                    Text(KeyLayout.isolated("⎋"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Palette.primaryText)
                        .padding(.horizontal, 5)
                        .frame(minHeight: 18)
                        .background(
                            reduceTransparency
                                ? Palette.chip : Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.06),
                            in: RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                                .strokeBorder(dividerColor, lineWidth: 0.5)
                        )
                        .accessibilityHidden(true)
                    Text("Press Esc to close")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Palette.secondaryText)
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04),
                    in: Capsule()
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Close shortcut cheat sheet"))
            .accessibilityIdentifier("miri.cheatsheet.close")
        }
    }

    @ViewBuilder private var contentBody: some View {
        if state.layout.isEmpty {
            Text("No active shortcuts")
                .font(.detail)
                .foregroundStyle(Palette.secondaryText)
                .frame(minWidth: 320)
                .padding(.horizontal, 28)
                .padding(.vertical, 32)
        } else if state.maxHeight != nil {
            ScrollView(.vertical) {
                columnsGrid
            }
            .scrollIndicators(.automatic)
        } else {
            columnsGrid
        }
    }

    private var columnsGrid: some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach(Array(state.layout.columns.enumerated()), id: \.element.id) { index, column in
                if index > 0 {
                    Rectangle()
                        .fill(dividerColor)
                        .frame(width: 1)
                        .padding(.vertical, 2)
                }
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(column.sections) { section in
                        sectionView(section)
                    }
                }
                .fixedSize(horizontal: state.maxWidth == nil, vertical: false)
                .frame(maxWidth: state.maxWidth != nil ? .infinity : nil, alignment: .leading)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 16)
    }

    private func sectionView(_ section: CheatSheetSection) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(section.title)
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.66)
                .textCase(.uppercase)
                .foregroundStyle(Palette.secondaryText)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.bottom, 2)
                .accessibilityAddTraits(.isHeader)

            ForEach(section.entries) { entry in
                entryRow(entry)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func entryRow(_ entry: CheatSheetEntry) -> some View {
        let activeFilter: CheatSheetActiveModifiers? =
            switch state.mode {
            case .hold(let active) where active.hasExtraModifiers: active
            case .hold, .toggle: nil
            }
        let isAccented = activeFilter.map { entry.matches(activeHoldModifiers: $0) } ?? false
        let isDimmed = activeFilter != nil && !isAccented

        return HStack(alignment: .center, spacing: 12) {
            Text(entry.title)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Palette.primaryText)
                .lineLimit(1)
                .truncationMode(.tail)
                .fixedSize(horizontal: state.maxWidth == nil, vertical: false)
                .layoutPriority(0)
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                ForEach(Array(entry.chordGroups.enumerated()), id: \.offset) { index, group in
                    if index > 0 {
                        Text(verbatim: "/")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Palette.tertiaryText)
                    }
                    let groupAccented = activeFilter.map { group.modifiers == $0.chordModifiers } ?? false
                    CheatSheetChordBadge(group: group, accented: groupAccented)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .fixedSize()
            .layoutPriority(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            isAccented ? Palette.accentTint.opacity(0.75) : .clear,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .opacity(isDimmed ? 0.36 : 1.0)
        .animation(state.shouldAnimate ? DockMotion.easeOut(0.12) : nil, value: isAccented)
        .animation(state.shouldAnimate ? DockMotion.easeOut(0.12) : nil, value: isDimmed)
        .accessibilityElement(children: .combine)
    }
}

private struct CheatSheetChordBadge: View {
    let group: CheatSheetChordGroup
    let accented: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var fillColor: Color {
        if accented {
            return Palette.accentTint
        }
        if reduceTransparency {
            return Palette.chip
        }
        return colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.055)
    }

    private var borderColor: Color {
        if accented {
            return Palette.accent
        }
        if contrast == .increased {
            return Palette.fieldRing
        }
        return colorScheme == .dark ? Color.white.opacity(0.16) : Palette.groupRing
    }

    var body: some View {
        HStack(spacing: group.keyLabels.count > 1 ? 2.5 : 1.5) {
            if !group.modifierLabel.isEmpty {
                Text(KeyLayout.isolated(group.modifierLabel))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(accented ? Palette.accentText : Palette.secondaryText)
                    .padding(.trailing, group.keyLabels.count > 1 ? 2 : 0)
            }
            ForEach(Array(group.keyLabels.enumerated()), id: \.offset) { index, key in
                if index > 0 {
                    Text(verbatim: "/")
                        .font(.system(size: 9.5, weight: .regular))
                        .foregroundStyle(accented ? Palette.accentText.opacity(0.6) : Palette.tertiaryText)
                }
                Text(KeyLayout.isolated(key))
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(accented ? Palette.accentText : Palette.primaryText)
                    .frame(minWidth: group.keyLabels.count > 1 ? 12 : nil)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 6.5)
        .frame(minWidth: 26, minHeight: 20)
        .background(fillColor, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(borderColor, lineWidth: accented ? 1 : 0.5)
        )
        .accessibilityLabel(spokenLabel)
    }

    private var spokenLabel: String {
        let modSpoken = KeyCap.spoken(group.modifierLabel)
        let keysSpoken = group.keyLabels.map(KeyCap.spoken).joined(separator: ", ")
        return modSpoken.isEmpty ? keysSpoken : "\(modSpoken) \(keysSpoken)"
    }
}
