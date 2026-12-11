import AppKit
import MiriCore
import SwiftUI

/// Dedicated activation window shown before granting access to Miri when no valid license is active.
struct LicenseGateView: View {
    let model: AppModel
    @State private var keyInput = ""
    @State private var pasteError: String?
    @State private var keyFieldFocused = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isDark: Bool { colorScheme == .dark }
    private var trimmedKey: String { MiriLicenseKey.normalized(keyInput) }
    private var hasInvalidTypedPrefix: Bool {
        trimmedKey.count >= MiriLicenseKey.requiredPrefix.count && !MiriLicenseKey.hasValidPrefix(trimmedKey)
    }
    private var canActivate: Bool {
        !model.licenseBusy && MiriLicenseKey.hasValidPrefix(trimmedKey)
    }
    private var inlineValidationMessage: String? {
        if let pasteError { return pasteError }
        if hasInvalidTypedPrefix {
            return String(localized: "License keys start with MIR.")
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top bar sits beside the transparent macOS traffic lights.
            HStack {
                Spacer()
                if model.kelviqEnvironment == .sandbox {
                    Text("SANDBOX")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(isDark ? Color(hex: 0xFFB340) : Color(hex: 0xB25E00))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            (isDark ? Color(hex: 0xFF9F0A).opacity(0.16) : Color(hex: 0xFF9500).opacity(0.12)),
                            in: Capsule()
                        )
                }
            }
            .frame(height: 36)
            .padding(.horizontal, 16)
            .padding(.top, 6)

            VStack(spacing: 20) {
                // Centered hero icon + optical typography
                VStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 64, height: 64)
                        .accessibilityHidden(true)

                    VStack(spacing: 4) {
                        Text(headerTitle)
                            .font(.system(size: 21, weight: .bold))
                            .tracking(-0.5)
                            .foregroundStyle(Palette.primaryText)
                            .multilineTextAlignment(.center)
                        if let headerSubtitle {
                            Text(headerSubtitle)
                                .font(.system(size: 13))
                                .foregroundStyle(Palette.secondaryText)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                if let notice = model.licenseNotice {
                    Banner(kind: notice.kind, title: notice.title, detail: notice.detail) {
                        if model.licenseCleanupPending {
                            Button("Try Again") {
                                model.retryLicenseCleanup()
                            }
                        }
                    }
                } else if model.licenseCleanupPending {
                    Banner(
                        kind: .warning,
                        title: String(localized: "License is no longer valid"),
                        detail: String(localized: "Deactivation failed")
                    ) {
                        Button("Try Again") {
                            model.retryLicenseCleanup()
                        }
                    }
                }

                // Primary action group
                if case .leaseExpired(let license) = model.licenseAccessState {
                    leaseExpiredSection(for: license)
                } else {
                    activationForm
                }

                Divider()
                    .opacity(0.5)

                // Compact 2x2 lifetime tier grid
                VStack(alignment: .leading, spacing: 10) {
                    Text(String(localized: "Buy a lifetime license"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Palette.secondaryText)

                    Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                        GridRow {
                            TierCardButton(
                                name: String(localized: "1 Mac"), price: MiriLicensePlan.oneMac.usdPriceLabel,
                                badge: nil, isDark: isDark, reduceMotion: reduceMotion
                            ) { openCheckout(.oneMac) }
                            TierCardButton(
                                name: String(localized: "3 Macs"), price: MiriLicensePlan.threeMacs.usdPriceLabel,
                                badge: String(localized: "Price of 2"),
                                isDark: isDark, reduceMotion: reduceMotion
                            ) { openCheckout(.threeMacs) }
                        }
                        GridRow {
                            TierCardButton(
                                name: String(localized: "5 Macs"), price: MiriLicensePlan.fiveMacs.usdPriceLabel,
                                badge: nil, isDark: isDark, reduceMotion: reduceMotion
                            ) { openCheckout(.fiveMacs) }
                            TierCardButton(
                                name: String(localized: "20 Macs"), price: MiriLicensePlan.twentyMacs.usdPriceLabel,
                                badge: nil, isDark: isDark, reduceMotion: reduceMotion
                            ) { openCheckout(.twentyMacs) }
                        }
                    }
                }

                // Footer: clickable support email + quiet Quit action
                HStack {
                    HStack(spacing: 4) {
                        Text(String(localized: "Need help?"))
                            .foregroundStyle(Palette.tertiaryText)
                        HoverLinkButton(
                            title: "support@miriwm.app",  // Not interface text
                            color: Palette.secondaryText
                        ) {
                            NSWorkspace.shared.open(Feedback.licenseHelp)
                        }
                    }
                    .font(.system(size: 11.5))

                    Spacer()

                    HoverLinkButton(
                        title: String(localized: "Quit Miri"), color: Palette.secondaryText, weight: .medium
                    ) {
                        NSApp.terminate(nil)
                    }
                    .font(.system(size: 11.5))
                }
                .padding(.top, 2)
            }
            .padding(.top, 4)
            .padding(.horizontal, 28)
            .padding(.bottom, 22)
        }
        .frame(width: 420)
        .background(isDark ? Color(hex: 0x161618) : Color.white)
        .onAppear { keyFieldFocused = true }
    }

    private var activationForm: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                LicenseKeyTextField(
                    text: $keyInput,
                    isFocused: $keyFieldFocused,
                    placeholder: "MIR-XXXX-XXXX-XXXX",  // Not interface text
                    isDisabled: model.licenseBusy,
                    onPaste: { pasteFromClipboard() },
                    onSubmit: { submitKey() },
                    onEdit: { pasteError = nil }
                )

                Button("Paste") {
                    pasteFromClipboard()
                }
                .buttonStyle(InlinePasteButtonStyle(isDark: isDark, reduceMotion: reduceMotion))
                .disabled(model.licenseBusy)
            }
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .frame(height: 42)
            .background(
                isDark ? Color(hex: 0x1E1E21) : Color(hex: 0xF7F7F8),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        inlineValidationMessage != nil
                            ? (isDark ? Color(hex: 0xFF6961) : Color(hex: 0xD70015))
                            : keyFieldFocused
                                ? Color(hex: 0x2F7BF6)
                                : (isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.10)),
                        lineWidth: (keyFieldFocused || inlineValidationMessage != nil) ? 1.5 : 1
                    )
            )
            .shadow(color: keyFieldFocused ? Color(hex: 0x2F7BF6).opacity(0.20) : .clear, radius: 5, y: 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: keyFieldFocused)

            if let inlineValidationMessage {
                Text(inlineValidationMessage)
                    .font(.system(size: 11.5))
                    .foregroundStyle(isDark ? Color(hex: 0xFF6961) : Color(hex: 0xD70015))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 2)
            }

            Button {
                submitKey()
            } label: {
                HStack(spacing: 8) {
                    if model.licenseBusy {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    }
                    Text(model.licenseBusy ? String(localized: "Activating…") : String(localized: "Activate"))
                        .font(.system(size: 13.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(
                    (isDark ? Color(hex: 0x2F7BF6) : Color(hex: 0x111111))
                        .opacity(canActivate ? 1.0 : 0.42),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
            }
            .buttonStyle(PressScaleButtonStyle(reduceMotion: reduceMotion))
            .disabled(!canActivate)
        }
    }

    private func leaseExpiredSection(for license: StoredLicense) -> some View {
        VStack(spacing: 12) {
            Text(
                String(
                    localized:
                        "Key \(license.maskedKey) hasn't been verified online in over 14 days. Connect to the internet and verify to resume."
                )
            )
            .font(.system(size: 12.5))
            .foregroundStyle(Palette.secondaryText)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)

            Button {
                Task { await model.validateLicense() }
            } label: {
                HStack(spacing: 8) {
                    if model.licenseBusy {
                        ProgressView().controlSize(.small).tint(.white)
                    }
                    Text(model.licenseBusy ? String(localized: "Verifying…") : String(localized: "Verify Now"))
                        .font(.system(size: 13.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(
                    (isDark ? Color(hex: 0x2F7BF6) : Color(hex: 0x111111)),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
            }
            .buttonStyle(PressScaleButtonStyle(reduceMotion: reduceMotion))
            .disabled(model.licenseBusy)

            HoverLinkButton(title: String(localized: "Use a different license key"), color: Palette.secondaryText) {
                Task { await model.deactivateLicense() }
            }
            .font(.system(size: 12))
            .disabled(model.licenseBusy)
        }
    }

    private var headerTitle: String {
        if case .leaseExpired = model.licenseAccessState {
            return String(localized: "Verify your Miri license")
        }
        return String(localized: "Activate Miri")
    }

    private var headerSubtitle: String? {
        if case .leaseExpired = model.licenseAccessState {
            return String(localized: "Reconnect to the internet to verify your license.")
        }
        return nil
    }

    private func openCheckout(_ plan: MiriLicensePlan) {
        if let url = model.checkoutURL(for: plan) {
            NSWorkspace.shared.open(url)
        }
    }

    private func pasteFromClipboard() {
        guard let raw = NSPasteboard.general.string(forType: .string) else {
            pasteError = String(localized: "Clipboard does not contain a Miri license key.")
            return
        }
        let cleaned = MiriLicenseKey.normalized(raw)
        guard MiriLicenseKey.hasValidPrefix(cleaned) else {
            pasteError = String(localized: "License keys start with MIR. Copy the key from your receipt email.")
            return
        }
        pasteError = nil
        keyInput = cleaned
    }

    private func submitKey() {
        let submitted = trimmedKey
        guard MiriLicenseKey.hasValidPrefix(submitted), !model.licenseBusy else { return }
        pasteError = nil
        Task {
            await model.activateLicense(key: submitted)
            if model.storedLicense != nil { keyInput = "" }
        }
    }
}

/// AppKit-backed license field that intercepts Cmd-V before insertion so invalid pastes never enter the field.
private struct LicenseKeyTextField: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let placeholder: String
    let isDisabled: Bool
    let onPaste: () -> Void
    let onSubmit: () -> Void
    let onEdit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeNSView(context: Context) -> PasteInterceptingTextField {
        let field = PasteInterceptingTextField()
        let customCell = PasteInterceptingCell()
        customCell.onPaste = { context.coordinator.parent.onPaste() }
        field.cell = customCell
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        field.textColor = .labelColor
        field.placeholderString = placeholder
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingHead
        field.delegate = context.coordinator
        field.onPaste = { context.coordinator.parent.onPaste() }
        field.onFocusChange = { focused in
            DispatchQueue.main.async { context.coordinator.parent.isFocused = focused }
        }
        return field
    }

    func updateNSView(_ field: PasteInterceptingTextField, context: Context) {
        context.coordinator.parent = self
        field.isEnabled = !isDisabled
        if field.stringValue != text {
            field.stringValue = text
        }
        if isFocused, let window = field.window, window.firstResponder !== field.currentEditor() {
            window.makeFirstResponder(field)
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: LicenseKeyTextField
        init(parent: LicenseKeyTextField) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
            parent.onEdit()
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            parent.isFocused = true
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            parent.isFocused = false
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            return false
        }
    }

    final class PasteInterceptingTextField: NSTextField {
        var onPaste: (() -> Void)?
        var onFocusChange: ((Bool) -> Void)?

        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            if accepted { onFocusChange?(true) }
            return accepted
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "v" {
                onPaste?()
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
    }

    final class PasteInterceptingCell: NSTextFieldCell {
        var onPaste: (() -> Void)?
        private lazy var customEditor: PasteInterceptingTextView = {
            let editor = PasteInterceptingTextView()
            editor.isFieldEditor = true
            editor.onPaste = { [weak self] in self?.onPaste?() }
            return editor
        }()

        override func fieldEditor(for controlView: NSView) -> NSTextView? {
            customEditor.onPaste = { [weak self] in self?.onPaste?() }
            return customEditor
        }
    }

    final class PasteInterceptingTextView: NSTextView {
        var onPaste: (() -> Void)?

        override func paste(_ sender: Any?) {
            onPaste?()
        }

        override func pasteAsPlainText(_ sender: Any?) {
            onPaste?()
        }
    }
}

private struct TierCardButton: View {
    let name: String
    let price: String
    let badge: String?
    let isDark: Bool
    let reduceMotion: Bool
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Palette.primaryText)
                    Spacer(minLength: 4)
                    if let badge {
                        Text(badge)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(isDark ? Color(hex: 0x6BA5FF) : Color(hex: 0x1D68E6))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Color(hex: 0x2F7BF6).opacity(isDark ? 0.18 : 0.12),
                                in: Capsule()
                            )
                    }
                }
                Text(price)
                    .font(.system(size: 16, weight: .bold).monospacedDigit())
                    .tracking(-0.3)
                    .foregroundStyle(Palette.primaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                cardFill,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(cardBorder, lineWidth: 1)
            )
        }
        .buttonStyle(PressScaleButtonStyle(reduceMotion: reduceMotion))
        .onHover { over in
            hovered = over
            if over { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
    }

    private var cardFill: Color {
        if hovered {
            return isDark ? Color(hex: 0x242428) : Color(hex: 0xEFEFF1)
        }
        return isDark ? Color(hex: 0x1C1C1F) : Color(hex: 0xF7F7F8)
    }

    private var cardBorder: Color {
        if hovered {
            return Color(hex: 0x2F7BF6).opacity(0.65)
        }
        if badge != nil {
            return Color(hex: 0x2F7BF6).opacity(isDark ? 0.45 : 0.40)
        }
        return isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)
    }
}

private struct HoverLinkButton: View {
    let title: String
    let color: Color
    var weight: Font.Weight = .regular
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .fontWeight(weight)
                .foregroundStyle(hovered ? Palette.primaryText : color)
                .underline(hovered)
        }
        .buttonStyle(.plain)
        .onHover { over in
            hovered = over
            if over { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
    }
}

private struct InlinePasteButtonStyle: ButtonStyle {
    let isDark: Bool
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(isDark ? Color(hex: 0xD1D1D6) : Color(hex: 0x3A3A3C))
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(
                (isDark ? Color.white : Color.black)
                    .opacity(configuration.isPressed ? 0.14 : 0.07),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

private struct PressScaleButtonStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

extension Color {
    fileprivate init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }
}

/// Post-activation license view inside Settings -> License.
struct LicenseSettings: View {
    let model: AppModel
    @State private var copiedKey = false
    @State private var confirmDeactivate = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isDark: Bool { colorScheme == .dark }
    private var macName: String { Host.current().localizedName ?? String(localized: "This Mac") }

    var body: some View {
        SettingsPage(
            title: String(localized: "License"),
            subtitle: ""
        ) {
            if model.storedLicense?.environment == .sandbox || model.kelviqEnvironment == .sandbox {
                SandboxPill(isDark: isDark)
                    .padding(.top, 4)
            }
        } content: {
            if let notice = model.licenseNotice {
                Banner(kind: notice.kind, title: notice.title, detail: notice.detail) {}
            }
            if let license = model.storedLicense {
                VStack(alignment: .leading, spacing: 16) {
                    heroCard(for: license)
                    detailsCard(for: license)
                    deactivateCard
                    supportFooter
                        .padding(.top, 6)
                }
                .alert(String(localized: "Deactivate Miri on this Mac?"), isPresented: $confirmDeactivate) {
                    Button(String(localized: "Deactivate"), role: .destructive) {
                        Task { await model.deactivateLicense() }
                    }
                    Button(String(localized: "Cancel"), role: .cancel) {}
                } message: {
                    Text(
                        String(
                            localized:
                                "Window management pauses until you activate again. Your license becomes available on another Mac."
                        )
                    )
                }
            } else {
                Banner(
                    kind: .info,
                    title: String(localized: "Development mode (license check bypassed)"),
                    detail: String(
                        localized:
                            "No license key is stored. Build with .env.local present and without MIRI_SKIP_LICENSE=1 to test the activation gate."
                    )
                ) {}
            }
        }
    }

    private func heroCard(for license: StoredLicense) -> some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color(hex: 0x2F7BF6).opacity(isDark ? 0.16 : 0.11))
                    .frame(width: 40, height: 40)
                Image(systemName: "checkmark.seal")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isDark ? Color(hex: 0x6BA5FF) : Color(hex: 0x1D68E6))
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(license.planName ?? String(localized: "Miri License"))
                    .font(.system(size: 16.5, weight: .bold))
                    .tracking(-0.3)
                    .foregroundStyle(Palette.primaryText)
                if let email = license.customerEmail, !email.isEmpty {
                    Text(email)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Palette.secondaryText)
                }
            }

            Spacer(minLength: 12)

            if let seatLabel = seatUsageLabel(for: license) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(isDark ? Color(hex: 0x30D158) : Color(hex: 0x1E9E42))
                        .frame(width: 6, height: 6)
                    Text(seatLabel)
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(isDark ? Color(hex: 0x30D158) : Color(hex: 0x1E9E42))
                }
                .padding(.leading, 9)
                .padding(.trailing, 11)
                .padding(.vertical, 5)
                .background(
                    (isDark ? Color(hex: 0x30D158).opacity(0.12) : Color(hex: 0x28CD41).opacity(0.11)),
                    in: Capsule()
                )
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background(
            isDark ? Color(hex: 0x222A3A) : Color(hex: 0xEDF3FF),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    Color(hex: 0x2F7BF6).opacity(isDark ? 0.22 : 0.17),
                    lineWidth: 1
                )
        )
    }

    private func detailsCard(for license: StoredLicense) -> some View {
        VStack(spacing: 0) {
            licenseRow(
                title: String(localized: "License key"),
                detail: license.maskedKey,
                monospacedDetail: true
            ) {
                Button {
                    copyLicenseKey(license.licenseKey)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: copiedKey ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(
                                copiedKey
                                    ? (isDark ? Color(hex: 0x30D158) : Color(hex: 0x1E9E42))
                                    : Palette.secondaryText
                            )
                        Text(copiedKey ? String(localized: "Copied") : String(localized: "Copy"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Palette.primaryText)
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 12)
                    .frame(height: 28)
                    .background(buttonSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(buttonBorder, lineWidth: 1)
                    )
                    .shadow(color: isDark ? .clear : Color.black.opacity(0.04), radius: 1.5, y: 1)
                }
                .buttonStyle(PressScaleButtonStyle(reduceMotion: reduceMotion))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: copiedKey)
            }

            Divider()
                .opacity(isDark ? 0.18 : 0.35)

            licenseRow(
                title: macName,
                detail: String(
                    localized:
                        "Verified \(license.lastValidatedAt.formatted(date: .abbreviated, time: .shortened))"
                )
            ) {
                Button {
                    Task { await model.validateLicense() }
                } label: {
                    HStack(spacing: 5) {
                        if model.licenseBusy {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Palette.secondaryText)
                        }
                        Text(model.licenseBusy ? String(localized: "Verifying…") : String(localized: "Verify"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Palette.primaryText)
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 12)
                    .frame(height: 28)
                    .background(buttonSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(buttonBorder, lineWidth: 1)
                    )
                    .shadow(color: isDark ? .clear : Color.black.opacity(0.04), radius: 1.5, y: 1)
                }
                .buttonStyle(PressScaleButtonStyle(reduceMotion: reduceMotion))
                .disabled(model.licenseBusy)
            }
        }
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 1)
        )
        .shadow(color: isDark ? .clear : Color.black.opacity(0.045), radius: 2.5, y: 1)
    }

    private var deactivateCard: some View {
        licenseRow(
            title: String(localized: "Deactivate this Mac"),
            detail: String(localized: "Pauses Miri here and frees the license for another Mac.")
        ) {
            Button {
                confirmDeactivate = true
            } label: {
                Text(String(localized: "Deactivate…"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isDark ? Color(hex: 0xFF6961) : Color(hex: 0xD70015))
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(
                        (isDark ? Color(hex: 0xFF453A).opacity(0.12) : Color(hex: 0xFF3B30).opacity(0.08)),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(
                                (isDark ? Color(hex: 0xFF453A).opacity(0.26) : Color(hex: 0xFF3B30).opacity(0.22)),
                                lineWidth: 1
                            )
                    )
            }
            .buttonStyle(PressScaleButtonStyle(reduceMotion: reduceMotion))
            .disabled(model.licenseBusy)
        }
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 1)
        )
        .shadow(color: isDark ? .clear : Color.black.opacity(0.045), radius: 2.5, y: 1)
    }

    private var supportFooter: some View {
        HStack(spacing: 5) {
            Text(String(localized: "Need help?"))
                .foregroundStyle(Palette.tertiaryText)
            HoverLinkButton(
                title: "support@miriwm.app",  // Not interface text
                color: isDark ? Color(hex: 0x6BA5FF) : Color(hex: 0x1D68E6),
                weight: .medium
            ) {
                NSWorkspace.shared.open(Feedback.licenseHelp)
            }
        }
        .font(.system(size: 12))
    }

    private func licenseRow<Accessory: View>(
        title: String,
        detail: String,
        monospacedDetail: Bool = false,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.primaryText)
                Text(detail)
                    .font(monospacedDetail ? .system(size: 11.5, design: .monospaced) : .system(size: 12))
                    .foregroundStyle(Palette.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            accessory()
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private var cardSurface: Color {
        isDark ? Color(hex: 0x242427) : Color.white
    }

    private var cardBorder: Color {
        isDark ? Color.white.opacity(0.07) : Color.black.opacity(0.05)
    }

    private var buttonSurface: Color {
        isDark ? Color(hex: 0x323236) : Color.white
    }

    private var buttonBorder: Color {
        isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.08)
    }

    private func seatUsageLabel(for license: StoredLicense) -> AttributedString? {
        guard let usage = license.activationUsage, let limit = license.activationLimit else { return nil }
        return AttributedString(localized: "\(usage) of ^[\(limit) Mac](inflect: true)")
    }

    private func copyLicenseKey(_ key: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(key, forType: .string)
        copiedKey = true
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            copiedKey = false
        }
    }
}

private struct SandboxPill: View {
    let isDark: Bool

    var body: some View {
        Text("SANDBOX")
            .font(.system(size: 9.5, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(isDark ? Color(hex: 0xFFB340) : Color(hex: 0xB25E00))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                (isDark ? Color(hex: 0xFF9F0A).opacity(0.15) : Color(hex: 0xFF9500).opacity(0.12)),
                in: Capsule()
            )
    }
}
