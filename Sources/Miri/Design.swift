import AppKit
import MiriCore
import SwiftUI

/// The colors of the Paper design for the Settings window, each with a light and a dark value.
enum Palette {
    static let accent = dynamic(0x4F6BF5, 0x6A84FF)
    /// Text and icons in the accent color on a light surface, such as the selected sidebar row.
    static let accentText = dynamic(0x3048C8, 0xAFC0FF)
    static let accentTint = dynamic(0x4F6BF5, 0x6A84FF, lightAlpha: 0.11, darkAlpha: 0.2)
    /// The fill behind white text, such as a prominent button. Darker than `accent` so the text reaches 4.5:1.
    static let accentFill = dynamic(0x4B65E8, 0x465DCC)

    static let primaryText = dynamic(0x1D1D1F, 0xF2F2F5)
    static let secondaryText = dynamic(0x6E6E73, 0xA1A1A8, contrast: (0x48484D, 0xC7C7CE))
    static let tertiaryText = dynamic(0x6E6E73, 0x8E8E96, contrast: (0x48484D, 0xB4B4BC))

    static let sidebar = dynamic(0xF4F4F6, 0x252528)
    /// The fill of a button on the sidebar, lighter than the sidebar so the button stands out.
    static let sidebarButton = dynamic(0xFFFFFF, 0x3A3A3D)
    static let sidebarButtonPressed = dynamic(0xE8E8EC, 0x48484C)
    static let sidebarBorder = dynamic(0xE3E3E7, 0x38383B, contrast: (0xA8A8AF, 0x6A6A70))
    static let content = dynamic(0xFFFFFF, 0x1E1E20)
    static let group = dynamic(0xFFFFFF, 0x2A2A2D)
    static let groupRing = dynamic(0xE5E5EA, 0x3A3A3E, contrast: (0xA8A8AF, 0x6A6A70))
    /// The border of a text field, stronger than a group ring so the field reads as a place to type.
    static let fieldRing = dynamic(0xC4C4CA, 0x56565C, contrast: (0x8E8E95, 0x86868C))
    static let divider = dynamic(0xEFEFF2, 0x353538, contrast: (0xC4C4CA, 0x58585E))
    static let chip = dynamic(0xF2F2F5, 0x3A3A3D)
    /// The fill of a neutral notice. Darker than `chip` in dark mode so secondary text on it reaches 4.5:1.
    static let neutralTint = dynamic(0xF2F2F5, 0x333336)
    static let track = dynamic(0xEEEEF1, 0x3A3A3D, contrast: (0xDADADF, 0x4A4A4E))
    static let segment = dynamic(0xFFFFFF, 0x636366)
    static let iconTile = dynamic(0x8E8E93, 0x5A5A5F)

    static let heroTint = dynamic(0xF3F6FE, 0x232A45)
    static let heroTile = dynamic(0xDFE5F4, 0x3A4260)
    static let heroTileBorder = dynamic(0xE3E8F4, 0x47507A)

    static let green = dynamic(0x1F9D55, 0x32C46E)
    /// Green text, such as the On label. Darker than `green` in light mode so small text reaches 4.5:1.
    static let greenText = dynamic(0x16763F, 0x32C46E)
    static let orange = dynamic(0xC2410C, 0xF0743A)
    static let red = dynamic(0xD92D20, 0xFF6B60)
    static let gray = dynamic(0x8E8E93, 0x8E8E96)
    /// A glyph drawn on a status color: white on the deep light colors, near black on the bright dark ones.
    static let onStatus = dynamic(0xFFFFFF, 0x1D1D1F)
    /// The count badge behind white text, deep enough for 4.5:1 in both appearances.
    static let badge = Color(nsColor: NSColor(rgb: 0xC2410C, alpha: 1))

    static let warningTint = dynamic(0xFFF7ED, 0x3B2A1C)
    static let warningBorder = dynamic(0xF6DCC3, 0x5A3E26)
    static let warningText = dynamic(0x7C2D12, 0xFFB98F)
    static let errorTint = dynamic(0xFFF1F1, 0x3E2024)
    static let errorBorder = dynamic(0xF6CFCF, 0x5E2C31)
    static let errorText = dynamic(0x7F1D1D, 0xFFB4AE)

    static let logBackground = dynamic(0x1D1D1F, 0x141416)
    static let logText = dynamic(0xE5E5EA, 0xD5D5DA)

    private static func dynamic(
        _ light: UInt32, _ dark: UInt32, lightAlpha: Double = 1, darkAlpha: Double = 1,
        contrast: (light: UInt32, dark: UInt32)? = nil
    ) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let match = appearance.bestMatch(from: [
                    .aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua,
                ])
                let isDark = match == .darkAqua || match == .accessibilityHighContrastDarkAqua
                let isHighContrast =
                    match == .accessibilityHighContrastAqua || match == .accessibilityHighContrastDarkAqua
                let value =
                    switch (isDark, isHighContrast ? contrast : nil) {
                    case (false, let contrast?): contrast.light
                    case (true, let contrast?): contrast.dark
                    case (false, nil): light
                    case (true, nil): dark
                    }
                return NSColor(rgb: value, alpha: isDark ? darkAlpha : lightAlpha)
            })
    }
}

extension NSColor {
    convenience init(rgb: UInt32, alpha: Double = 1) {
        self.init(
            srgbRed: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255, alpha: alpha)
    }
}

/// The type scale. Every text in Miri's windows uses one of these.
/// Each is a macOS text style of the same size, so the text follows the system text size where macOS offers one.
extension Font {
    static let pageTitle = Font.title.bold()
    /// Between the title and title2 styles (19 pt).
    static let heroTitle = Font.system(size: 19, weight: .bold)
    static let rowTitle = Font.body
    static let detail = Font.callout
    static let small = Font.subheadline
    static let sidebarName = Font.title3.bold()
    static let mono = Font.callout.monospaced()
    static let monoSmall = Font.subheadline.monospaced()
}

extension EnvironmentValues {
    /// The height of the window's title bar, which the Settings content runs under.
    @Entry var titleBarHeight: CGFloat = 0
}

struct SettingsPage<Trailing: View, Content: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content
    @Environment(\.titleBarHeight) private var titleBarHeight

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .top, spacing: 16) {
                    Text(title)
                        .font(.pageTitle)
                        .foregroundStyle(Palette.primaryText)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    trailing
                }
                content
            }
            .padding(.horizontal, 40)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollContentBackground(.hidden)
        // The scroll view starts 12 points below the title bar, so content that scrolls up, and a section header
        // that a page pins, stops there instead of under the window buttons.
        .padding(.top, titleBarHeight + 12)
        .background(Palette.content)
    }
}

extension SettingsPage where Trailing == EmptyView {
    init(title: String, @ViewBuilder content: () -> Content) {
        self.init(title: title, trailing: { EmptyView() }, content: content)
    }
}

struct SectionLabel<Accessory: View>: View {
    let title: String
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.detail.weight(.semibold))
                .foregroundStyle(Palette.secondaryText)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            accessory
        }
        .padding(.horizontal, 2)
    }
}

extension SectionLabel where Accessory == EmptyView {
    init(_ title: String) {
        self.init(title: title, accessory: { EmptyView() })
    }
}

struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(title)
            SettingsGroup { content }
        }
    }
}

struct SettingsGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Group(subviews: content) { rows in
            VStack(spacing: 0) {
                ForEach(rows.indices, id: \.self) { index in
                    if index > 0 { Rectangle().fill(Palette.divider).frame(height: 1) }
                    rows[index]
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.group)
        .clipShape(.rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.groupRing, lineWidth: 1))
    }
}

struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String?
    var spokenDetail: String?
    var monospacedTitle = false
    var monospacedDetail = false
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(monospacedTitle ? .mono : .rowTitle)
                    .foregroundStyle(Palette.primaryText)
                if let detail {
                    if let spokenDetail {
                        Text(detail)
                            .font(monospacedDetail ? .mono : .detail)
                            .foregroundStyle(Palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel(spokenDetail)
                    } else {
                        Text(detail)
                            .font(monospacedDetail ? .mono : .detail)
                            .foregroundStyle(Palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
    }
}

struct HeroCard<Illustration: View, TitleBadge: View, Trailing: View>: View {
    var eyebrow: String?
    var eyebrowColor: Color = Palette.secondaryText
    let title: String
    var detail: String?
    var secondaryDetail: String?
    /// The engine or gesture status for `StatusValue`. A card about anything else leaves it out.
    var statusValue: String?
    let tint: Color
    var spacing: CGFloat = 26
    @ViewBuilder var titleBadge: TitleBadge
    @ViewBuilder var illustration: Illustration
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: spacing) {
            illustration
            VStack(alignment: .leading, spacing: eyebrow == nil ? 5 : 4) {
                if let eyebrow, !eyebrow.isEmpty {
                    Text(eyebrow)
                        .eyebrowStyle(color: eyebrowColor)
                }
                HStack(alignment: .center, spacing: 8) {
                    Text(title)
                        .font(.heroTitle)
                        .foregroundStyle(Palette.primaryText)
                        .modifier(StatusValue(value: statusValue))
                    titleBadge
                }
                if (detail != nil && detail?.isEmpty == false)
                    || (secondaryDetail != nil && secondaryDetail?.isEmpty == false)
                {
                    VStack(alignment: .leading, spacing: 2) {
                        if let detail, !detail.isEmpty {
                            Text(detail)
                                .font(.detail)
                                .foregroundStyle(Palette.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let secondaryDetail, !secondaryDetail.isEmpty {
                            Text(secondaryDetail)
                                .font(.detail)
                                .foregroundStyle(Palette.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(20)
        .background(tint, in: .rect(cornerRadius: 10))
    }
}

extension HeroCard where TitleBadge == EmptyView, Trailing == EmptyView {
    init(
        eyebrow: String? = nil, eyebrowColor: Color = Palette.secondaryText, title: String, detail: String? = nil,
        secondaryDetail: String? = nil, statusValue: String? = nil, tint: Color, spacing: CGFloat = 26,
        @ViewBuilder illustration: () -> Illustration
    ) {
        self.init(
            eyebrow: eyebrow, eyebrowColor: eyebrowColor, title: title, detail: detail,
            secondaryDetail: secondaryDetail, statusValue: statusValue, tint: tint, spacing: spacing,
            titleBadge: { EmptyView() }, illustration: illustration, trailing: { EmptyView() })
    }
}

extension HeroCard where TitleBadge == EmptyView {
    init(
        eyebrow: String? = nil, eyebrowColor: Color = Palette.secondaryText, title: String, detail: String? = nil,
        secondaryDetail: String? = nil, statusValue: String? = nil, tint: Color, spacing: CGFloat = 26,
        @ViewBuilder illustration: () -> Illustration, @ViewBuilder trailing: () -> Trailing
    ) {
        self.init(
            eyebrow: eyebrow, eyebrowColor: eyebrowColor, title: title, detail: detail,
            secondaryDetail: secondaryDetail, statusValue: statusValue, tint: tint, spacing: spacing,
            titleBadge: { EmptyView() }, illustration: illustration, trailing: trailing)
    }
}

extension HeroCard where Trailing == EmptyView {
    init(
        eyebrow: String? = nil, eyebrowColor: Color = Palette.secondaryText, title: String, detail: String? = nil,
        secondaryDetail: String? = nil, statusValue: String? = nil, tint: Color, spacing: CGFloat = 26,
        @ViewBuilder titleBadge: () -> TitleBadge, @ViewBuilder illustration: () -> Illustration
    ) {
        self.init(
            eyebrow: eyebrow, eyebrowColor: eyebrowColor, title: title, detail: detail,
            secondaryDetail: secondaryDetail, statusValue: statusValue, tint: tint, spacing: spacing,
            titleBadge: titleBadge, illustration: illustration, trailing: { EmptyView() })
    }
}

/// How serious a notice is, which sets its color and symbol.
enum NoticeKind {
    /// A state the user chose, such as a stop. It needs no attention.
    case neutral
    /// A passed check or a running engine.
    case success
    case info, warning, error

    var color: Color {
        switch self {
        case .neutral: Palette.gray
        case .success: Palette.green
        case .info: Palette.accent
        case .warning: Palette.orange
        case .error: Palette.red
        }
    }

    var tint: Color {
        switch self {
        case .neutral, .success: Palette.neutralTint
        case .info: Palette.heroTint
        case .warning: Palette.warningTint
        case .error: Palette.errorTint
        }
    }

    var border: Color {
        switch self {
        case .neutral, .success: Palette.groupRing
        case .info: Palette.heroTileBorder
        case .warning: Palette.warningBorder
        case .error: Palette.errorBorder
        }
    }

    var text: Color {
        switch self {
        case .neutral, .success, .info: Palette.primaryText
        case .warning: Palette.warningText
        case .error: Palette.errorText
        }
    }

    var symbol: String {
        switch self {
        case .neutral: "pause.fill"
        case .success: "checkmark"
        case .info: "info"
        case .warning: "exclamationmark"
        // A different shape from the warning, so the two never differ by color alone.
        case .error: "xmark"
        }
    }

    /// The word VoiceOver reads before a notice, because the colored glyph is hidden from it.
    var spokenPrefix: String {
        switch self {
        case .neutral, .success: ""
        case .info: String(localized: "Note: ")
        case .warning: String(localized: "Warning: ")
        case .error: String(localized: "Error: ")
        }
    }
}

struct NoticeGlyph: View {
    let kind: NoticeKind
    var size: CGFloat = 16

    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: size * (kind == .neutral ? 0.45 : 0.56), weight: .heavy))
            .foregroundStyle(Palette.onStatus)
            .frame(width: size, height: size)
            .background(kind.color, in: .circle)
            .accessibilityHidden(true)
    }
}

/// A tinted row inside a group that explains why a setting above it is off, with an optional action.
struct NoticeRow<Action: View>: View {
    let kind: NoticeKind
    let text: String
    @ViewBuilder var action: Action

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            NoticeGlyph(kind: kind)
            Text(text)
                .font(.detail)
                .foregroundStyle(kind.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel(kind.spokenPrefix + text)
            // The text wraps, so a long button title is never cut off.
            action.fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(kind.tint)
    }
}

extension NoticeRow where Action == EmptyView {
    init(kind: NoticeKind, text: String) {
        self.init(kind: kind, text: text, action: { EmptyView() })
    }
}

/// A standalone tinted box with a bold line and an explanation, for the state of the whole app.
struct Banner<Actions: View>: View {
    let kind: NoticeKind
    let title: String
    let detail: String
    /// The value VoiceOver and the test tools read for this banner, such as the engine status.
    var accessibilityValue: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                NoticeGlyph(kind: kind, size: 20)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.rowTitle.weight(.medium))
                        .foregroundStyle(Palette.primaryText)
                        .accessibilityLabel(kind.spokenPrefix + title)
                        .modifier(StatusValue(value: accessibilityValue))
                    Text(detail)
                        .font(.detail)
                        .foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Group(subviews: actions) { subviews in
                if !subviews.isEmpty { ButtonRow { subviews } }
            }
        }
        .padding(14)
        .background(kind.tint, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(kind.border, lineWidth: 1))
    }
}

extension Banner where Actions == EmptyView {
    init(kind: NoticeKind, title: String, detail: String) {
        self.init(kind: kind, title: title, detail: detail, actions: { EmptyView() })
    }
}

/// Buttons at the trailing end of a row, with optional leading content. When titles are too long for one row,
/// as in some translations, leading content moves above and trailing buttons stack instead of being cut off.
struct ButtonRow<Leading: View, Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var leading: Leading
    @ViewBuilder var content: Content

    var body: some View {
        Group(subviews: leading) { leadingViews in
            Group(subviews: content) { buttons in
                if leadingViews.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: spacing) {
                            Spacer(minLength: 0)
                            ForEach(buttons) { $0.fixedSize() }
                        }
                        VStack(alignment: .trailing, spacing: spacing) {
                            ForEach(buttons) { $0.fixedSize() }
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: spacing) {
                            ForEach(leadingViews) { $0.fixedSize() }
                            Spacer(minLength: 0)
                            ForEach(buttons) { $0.fixedSize() }
                        }
                        VStack(alignment: .trailing, spacing: spacing) {
                            HStack(spacing: spacing) {
                                ForEach(leadingViews) { $0.fixedSize() }
                                Spacer(minLength: 0)
                            }
                            HStack(spacing: spacing) {
                                ForEach(buttons) { $0.fixedSize() }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        VStack(alignment: .trailing, spacing: spacing) {
                            HStack(spacing: spacing) {
                                ForEach(leadingViews) { $0.fixedSize() }
                                Spacer(minLength: 0)
                            }
                            ForEach(buttons) { $0.fixedSize() }
                        }
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
        }
    }
}

extension ButtonRow where Leading == EmptyView {
    init(spacing: CGFloat = 8, @ViewBuilder content: () -> Content) {
        self.init(spacing: spacing, leading: { EmptyView() }, content: content)
    }
}

/// Text that keeps VoiceOver current inside a control's label, such as a `Stepper` or a `LabeledContent`.
/// On macOS 27, such a control keeps the first accessibility value of its label, so this text restates its string as its value.
/// Use plain `Text` elsewhere: it updates by itself, and a restated value makes VoiceOver read the text twice.
private struct LiveText: View {
    let string: String

    init(_ string: String) {
        self.string = string
    }

    var body: some View {
        Text(string).accessibilityValue(string)
    }
}

/// Marks the text that holds the engine status, so VoiceOver and the `axdo status` test tool can read it.
struct StatusValue: ViewModifier {
    static let identifier = "miri.status"
    let value: String?

    func body(content: Content) -> some View {
        if let value {
            content.accessibilityValue(value).accessibilityIdentifier(Self.identifier)
        } else {
            content
        }
    }
}

/// A switch in the accent color, with its label read by VoiceOver but drawn by the row.
struct RowSwitch: View {
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(label, isOn: $isOn)
            .toggleStyle(.switch)
            .labelsHidden()
            .tint(Palette.accent)
    }
}

struct KeyCap: View {
    let label: String
    var spokenLabel = true
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Text(KeyLayout.isolated(label))
            .font(.detail.weight(.medium))
            .foregroundStyle(Palette.primaryText)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(minWidth: 52, minHeight: 22)
            .accessibilityLabel(spokenLabel ? Self.spoken(label) : label)
            .background(Palette.chip, in: .rect(cornerRadius: 5))
            .overlay {
                if contrast == .increased {
                    RoundedRectangle(cornerRadius: 5).strokeBorder(Palette.groupRing, lineWidth: 1)
                }
            }
    }
}

extension KeyCap {
    /// A shortcut label in words, so VoiceOver does not read modifier and arrow symbols by their glyph names.
    static func spoken(_ label: String) -> String {
        let words: [Character: String] = [
            "⌃": String(localized: "Control"), "⌥": String(localized: "Option"), "⇧": String(localized: "Shift"),
            "⌘": String(localized: "Command"),
            "←": String(localized: "Left Arrow"), "→": String(localized: "Right Arrow"),
            "↑": String(localized: "Up Arrow"), "↓": String(localized: "Down Arrow"),
        ]
        var parts: [String] = []
        var rest = ""
        for character in label {
            if let word = words[character] { parts.append(word) } else { rest.append(character) }
        }
        if !rest.isEmpty { parts.append(rest) }
        return parts.joined(separator: " ")
    }
}

/// A segmented control in the design's colors, which do not follow the system accent color.
/// It is one keyboard stop, the arrow keys move the choice, and VoiceOver reads it as a native segmented control.
struct SegmentedChoice<Value: Hashable>: View {
    struct Option {
        let title: String
        let value: Value
        let id: String?
    }

    let label: String
    @Binding var selection: Value
    let options: [Option]
    let accessibilityID: String?
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selectionPill
    @FocusState private var focused: Bool
    /// Whether the focus came from the keyboard. A window that opens with the focus here shows no ring.
    @State private var showsFocusRing = false

    init(label: String, selection: Binding<Value>, options: [(title: String, value: Value)]) {
        self.label = label
        self._selection = selection
        self.options = options.map { Option(title: $0.title, value: $0.value, id: nil) }
        self.accessibilityID = nil
    }

    init(
        label: String,
        selection: Binding<Value>,
        accessibilityID: String,
        options: [(title: String, value: Value, id: String)]
    ) {
        self.label = label
        self._selection = selection
        self.options = options.map { Option(title: $0.title, value: $0.value, id: $0.id) }
        self.accessibilityID = accessibilityID
    }

    private func optionIdentifier(at index: Int) -> String? {
        guard let prefix = accessibilityID, let optionID = options[index].id else { return nil }
        return "\(prefix).\(optionID)"
    }

    /// Encodes option IDs on the `AXRadioGroup` identifier as `<prefix>:<id0>,<id1>,...` so `axdo` can still resolve
    /// per-segment identifiers reliably across all languages even when AppKit's `NSSegmentedControl` drops per-segment
    /// `AXIdentifier` values on child `AXRadioButton` elements.
    private var groupAccessibilityIdentifier: String? {
        guard let prefix = accessibilityID else { return nil }
        let optionIDs = options.compactMap(\.id)
        guard optionIDs.count == options.count, !optionIDs.isEmpty else { return prefix }
        return "\(prefix):\(optionIDs.joined(separator: ","))"
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let selected = option.value == selection
                Button {
                    select(option.value)
                } label: {
                    Text(option.title)
                        .font(.detail.weight(selected ? .medium : .regular))
                        .foregroundStyle(Palette.primaryText)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .frame(minWidth: 58, minHeight: 22)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(Palette.segment)
                                    .shadow(color: .black.opacity(0.14), radius: 0.75, y: 0.5)
                                    // With Increase Contrast, an outline marks the choice, not only the fill.
                                    .overlay {
                                        if contrast == .increased {
                                            RoundedRectangle(cornerRadius: 6)
                                                .strokeBorder(Palette.primaryText, lineWidth: 1.5)
                                        }
                                    }
                                    // Distinct IDs under Reduce Motion convert the slide into an in-place opacity fade.
                                    .matchedGeometryEffect(
                                        id: reduceMotion ? "selection-\(index)" : "selection",
                                        in: selectionPill
                                    )
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(
                    PressScaleButtonStyle(
                        reduceMotion: reduceMotion,
                        scale: 0.98,
                        animation: .timingCurve(0.23, 1, 0.32, 1, duration: 0.15)
                    )
                )
                .focusable(false)
            }
        }
        .padding(2)
        .background(Palette.track, in: .rect(cornerRadius: 8))
        // A keyboard focus ring in the accent color, drawn by the control so it follows the rounded track.
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Palette.accent.opacity(0.6), lineWidth: 2.5)
                .padding(-3)
                .opacity(focused && showsFocusRing ? 1 : 0)
        }
        .fixedSize()
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onChange(of: focused) { showsFocusRing = focused && NSApp.currentEvent?.type == .keyDown }
        .onMoveCommand { direction in
            showsFocusRing = true
            move(direction)
        }
        .accessibilityRepresentation {
            Picker(label, selection: $selection) {
                ForEach(options.indices, id: \.self) { index in
                    Text(options[index].title)
                        .tag(options[index].value)
                        .optionalAccessibilityIdentifier(optionIdentifier(at: index))
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .optionalAccessibilityIdentifier(groupAccessibilityIdentifier)
        }
    }

    private func select(_ value: Value) {
        guard selection != value else { return }
        let animation: Animation =
            reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.24, bounce: 0)
        withAnimation(animation) {
            selection = value
        }
    }

    private func move(_ direction: MoveCommandDirection) {
        guard let index = options.firstIndex(where: { $0.value == selection }) else { return }
        switch direction {
        case .left where index > 0: select(options[index - 1].value)
        case .right where index < options.count - 1: select(options[index + 1].value)
        default: break
        }
    }
}

struct SearchField: View {
    @Binding var text: String
    let prompt: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.secondaryText)
                .accessibilityHidden(true)
            TextField("Search", text: $text, prompt: Text(prompt))
                .labelsHidden()
                .textFieldStyle(.plain)
                .font(.rowTitle)
                .focused($focused)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.tertiaryText)
                }
                .buttonStyle(.borderless)
                .help("Clear search")
                .accessibilityLabel("Clear Search")
            }
        }
        .fieldBox(focused: focused)
    }
}

extension View {
    func eyebrowStyle(color: Color) -> some View {
        font(.small.weight(.semibold))
            .tracking(0.66)
            .textCase(.uppercase)
            .foregroundStyle(color)
    }

    func prominentButton() -> some View {
        buttonStyle(.borderedProminent)
            .tint(Palette.accentFill)
    }

    func fieldBox(focused: Bool) -> some View {
        padding(.horizontal, 8)
            .frame(minHeight: 28)
            .background(Palette.group, in: .rect(cornerRadius: 7))
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(focused ? Palette.accent : Palette.fieldRing, lineWidth: focused ? 2 : 1))
    }

    @ViewBuilder func optionalAccessibilityIdentifier(_ identifier: String?) -> some View {
        if let identifier {
            accessibilityIdentifier(identifier)
        } else {
            self
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = lines(for: subviews, width: proposal.width ?? .infinity)
        let width = lines.map { line in line.map(\.size.width).reduce(0, +) + spacing * CGFloat(line.count - 1) }.max()
        let height = lines.map { $0.map(\.size.height).max() ?? 0 }.reduce(0, +) + spacing * CGFloat(lines.count - 1)
        return CGSize(width: width ?? 0, height: max(height, 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in lines(for: subviews, width: bounds.width) {
            var x = bounds.minX
            let height = line.map(\.size.height).max() ?? 0
            for item in line {
                subviews[item.index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += height + spacing
        }
    }

    private func lines(for subviews: Subviews, width: CGFloat) -> [[(index: Int, size: CGSize)]] {
        var lines: [[(index: Int, size: CGSize)]] = [[]]
        var used: CGFloat = 0
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !lines[lines.count - 1].isEmpty, used + spacing + size.width > width {
                lines.append([])
                used = 0
            }
            used += (lines[lines.count - 1].isEmpty ? 0 : spacing) + size.width
            lines[lines.count - 1].append((index, size))
        }
        return lines
    }
}

func widthPercentText(_ ratio: Double) -> String {
    ratio.formatted(.percent.precision(.fractionLength(0...2)))
}

struct MiriAppIcon: View {
    let size: CGFloat
    var inset: CGFloat = 0

    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .padding(inset)
            .accessibilityHidden(true)
    }
}

struct NumericStepperRow<Value: Strideable>: View {
    let title: String
    let value: Binding<Value>
    let range: ClosedRange<Value>
    let step: Value.Stride
    let formattedValue: String
    let accessibilityID: String?

    init(
        title: String,
        value: Binding<Value>,
        in range: ClosedRange<Value>,
        step: Value.Stride = 1,
        formattedValue: String,
        accessibilityID: String? = nil
    ) {
        self.title = title
        self.value = value
        self.range = range
        self.step = step
        self.formattedValue = formattedValue
        self.accessibilityID = accessibilityID
    }

    var body: some View {
        SettingsRow(title: title) {
            Stepper(value: value, in: range, step: step) {
                LiveText(formattedValue)
                    .font(.rowTitle)
                    .monospacedDigit()
                    .foregroundStyle(Palette.primaryText)
            }
            .accessibilityLabel(title)
            .optionalAccessibilityIdentifier(accessibilityID)
        }
    }
}

struct HoverLinkButton: View {
    let title: String
    let color: Color
    var weight: Font.Weight = .regular
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .fontWeight(weight)
                .foregroundStyle(hovered && isEnabled ? Palette.primaryText : color)
                .underline(hovered && isEnabled)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .pointerStyle(isEnabled ? .link : nil)
    }
}

struct PressScaleButtonStyle: ButtonStyle {
    let reduceMotion: Bool
    var scale: CGFloat = 0.97
    var animation: Animation = .easeOut(duration: 0.16)

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1.0)
            .animation(reduceMotion ? nil : animation, value: configuration.isPressed)
    }
}

/// Button that swaps to a temporary confirmation label (and optional symbol) for `duration` after firing.
struct TransientActionButton: View {
    let title: String
    let confirmedTitle: String
    var systemImage: String?
    var confirmedSystemImage: String?
    var duration: Duration = .seconds(2)
    let action: () -> Void

    @State private var confirmed = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        let label = confirmed ? confirmedTitle : title
        Group {
            if let symbol = confirmed ? confirmedSystemImage : systemImage {
                Button(label, systemImage: symbol, action: trigger)
            } else {
                Button(label, action: trigger)
            }
        }
        .onDisappear {
            resetTask?.cancel()
            resetTask = nil
            confirmed = false
        }
    }

    private func trigger() {
        action()
        confirmed = true
        resetTask?.cancel()
        resetTask = Task {
            // Timer: restore the button label after its transient confirmation finishes.
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            confirmed = false
            resetTask = nil
        }
    }
}

struct SupportHelpFooter: View {
    var linkColor: Color = Palette.secondaryText
    var linkWeight: Font.Weight = .regular
    var spacing: CGFloat = 4
    var font: Font = .small

    var body: some View {
        HStack(spacing: spacing) {
            Text(String(localized: "Need help?"))
                .foregroundStyle(Palette.tertiaryText)
            HoverLinkButton(
                title: AppIdentity.supportEmail,
                color: linkColor,
                weight: linkWeight
            ) {
                NSWorkspace.shared.open(Feedback.licenseHelp)
            }
        }
        .font(font)
    }
}

struct SandboxPill: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Text("Sandbox")
            .font(.small.weight(.medium))
            .foregroundStyle(Palette.warningText)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Palette.warningTint, in: .capsule)
            .overlay {
                if contrast == .increased {
                    Capsule().strokeBorder(Palette.warningBorder, lineWidth: 1)
                }
            }
    }
}

extension LicenseNotice.Severity {
    var noticeKind: NoticeKind {
        switch self {
        case .success: .success
        case .info: .info
        case .warning: .warning
        case .error: .error
        }
    }
}
