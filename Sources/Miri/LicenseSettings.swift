import AppKit
import MiriCore
import SwiftUI

private let licenseSupportEmail = "support@miriwm.app"  // Not interface text

/// Dedicated activation window shown before granting access to Miri when no valid license is active.
struct LicenseGateView: View {
    let model: AppModel
    @State private var keyInput = ""
    @State private var pasteError: String?
    @State private var keyFieldFocused = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
    private var fieldBorderColor: Color {
        if inlineValidationMessage != nil { return Palette.red }
        return keyFieldFocused ? Palette.accent : Palette.fieldRing
    }
    private var fieldBorderWidth: CGFloat {
        (keyFieldFocused || inlineValidationMessage != nil) ? 1.5 : 1
    }

    var body: some View {
        VStack(spacing: 0) {
            // Top bar sits beside the transparent macOS traffic lights.
            HStack {
                Spacer()
                if model.kelviqEnvironment == .sandbox {
                    SandboxPill()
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
                            .font(.pageTitle)
                            .foregroundStyle(Palette.primaryText)
                            .multilineTextAlignment(.center)
                        if let headerSubtitle {
                            Text(headerSubtitle)
                                .font(.rowTitle)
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

                Rectangle()
                    .fill(Palette.divider)
                    .frame(height: 1)

                // Compact 2x2 lifetime tier grid
                VStack(alignment: .leading, spacing: 10) {
                    Text(String(localized: "Buy a lifetime license"))
                        .font(.detail.weight(.medium))
                        .foregroundStyle(Palette.secondaryText)

                    Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                        GridRow {
                            TierCardButton(
                                name: String(localized: "1 Mac"), price: MiriLicensePlan.oneMac.usdPriceLabel,
                                badge: nil
                            ) { openCheckout(.oneMac) }
                            TierCardButton(
                                name: String(localized: "3 Macs"), price: MiriLicensePlan.threeMacs.usdPriceLabel,
                                badge: String(localized: "Price of 2")
                            ) { openCheckout(.threeMacs) }
                        }
                        GridRow {
                            TierCardButton(
                                name: String(localized: "5 Macs"), price: MiriLicensePlan.fiveMacs.usdPriceLabel,
                                badge: nil
                            ) { openCheckout(.fiveMacs) }
                            TierCardButton(
                                name: String(localized: "20 Macs"), price: MiriLicensePlan.twentyMacs.usdPriceLabel,
                                badge: nil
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
                            title: licenseSupportEmail,
                            color: Palette.secondaryText
                        ) {
                            NSWorkspace.shared.open(Feedback.licenseHelp)
                        }
                    }
                    .font(.small)

                    Spacer()

                    HoverLinkButton(
                        title: String(localized: "Quit Miri"), color: Palette.secondaryText, weight: .medium
                    ) {
                        NSApp.terminate(nil)
                    }
                    .font(.small)
                }
                .padding(.top, 2)
            }
            .padding(.top, 4)
            .padding(.horizontal, 28)
            .padding(.bottom, 22)
        }
        .frame(width: 420)
        .background(Palette.content)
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
                .buttonStyle(InlinePasteButtonStyle(reduceMotion: reduceMotion))
                .disabled(model.licenseBusy)
            }
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .frame(height: 42)
            .background(Palette.group, in: .rect(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(fieldBorderColor, lineWidth: fieldBorderWidth)
            )
            .shadow(
                color: keyFieldFocused && inlineValidationMessage == nil ? Palette.accent.opacity(0.18) : .clear,
                radius: 5,
                y: 0
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: keyFieldFocused)

            if let inlineValidationMessage {
                Text(inlineValidationMessage)
                    .font(.detail)
                    .foregroundStyle(Palette.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 2)
                    .fixedSize(horizontal: false, vertical: true)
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
                        .font(.rowTitle.weight(.semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(
                    Palette.accentFill.opacity(canActivate ? 1.0 : 0.45),
                    in: .rect(cornerRadius: 10)
                )
                .contentShape(.rect(cornerRadius: 10))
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
            .font(.detail)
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
                        .font(.rowTitle.weight(.semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(Palette.accentFill, in: .rect(cornerRadius: 10))
                .contentShape(.rect(cornerRadius: 10))
            }
            .buttonStyle(PressScaleButtonStyle(reduceMotion: reduceMotion))
            .disabled(model.licenseBusy)

            HoverLinkButton(title: String(localized: "Use a different license key"), color: Palette.secondaryText) {
                Task { await model.deactivateLicense() }
            }
            .font(.detail)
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
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(name)
                        .font(.detail.weight(.semibold))
                        .foregroundStyle(Palette.primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 4)
                    if let badge {
                        Text(badge)
                            .font(.small.weight(.semibold))
                            .foregroundStyle(Palette.accentText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Palette.accentTint, in: .capsule)
                    }
                }
                Text(price)
                    .font(.heroTitle.monospacedDigit())
                    .foregroundStyle(Palette.primaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(hovered ? Palette.heroTint : Palette.group, in: .rect(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(cardBorder, lineWidth: hovered ? 1.5 : 1)
            )
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(PressScaleButtonStyle(reduceMotion: reduceMotion))
        .onHover { hovered = $0 }
        .pointerStyle(.link)
    }

    private var cardBorder: Color {
        if hovered { return Palette.accent }
        return badge != nil ? Palette.accent.opacity(0.55) : Palette.groupRing
    }
}

private struct HoverLinkButton: View {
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

private struct InlinePasteButtonStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.detail.weight(.medium))
            .foregroundStyle(Palette.primaryText)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(
                configuration.isPressed ? Palette.sidebarButtonPressed : Palette.chip,
                in: .rect(cornerRadius: 6)
            )
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.groupRing, lineWidth: 1))
            .contentShape(.rect(cornerRadius: 6))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

private struct LicenseRowButtonStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                configuration.isPressed ? Palette.sidebarButtonPressed : Palette.sidebarButton,
                in: .rect(cornerRadius: 7)
            )
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.groupRing, lineWidth: 1))
            .contentShape(.rect(cornerRadius: 7))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: configuration.isPressed)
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

/// Post-activation license view inside Settings -> License.
struct LicenseSettings: View {
    let model: AppModel
    @State private var copiedKey = false
    @State private var resetCopiedKey: Task<Void, Never>?
    @State private var confirmDeactivate = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var macName: String { Host.current().localizedName ?? String(localized: "This Mac") }

    var body: some View {
        SettingsPage(
            title: String(localized: "License"),
            subtitle: ""
        ) {
            if model.storedLicense?.environment == .sandbox || model.kelviqEnvironment == .sandbox {
                SandboxPill()
                    .padding(.top, 4)
            }
        } content: {
            if let notice = model.licenseNotice {
                Banner(kind: notice.kind, title: notice.title, detail: notice.detail) {}
            }
            if let license = model.storedLicense {
                VStack(alignment: .leading, spacing: 16) {
                    heroCard(for: license)
                    detailsGroup(for: license)
                    deactivateGroup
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
        .onDisappear {
            resetCopiedKey?.cancel()
            resetCopiedKey = nil
        }
    }

    private func heroCard(for license: StoredLicense) -> some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(Palette.accentTint)
                    .frame(width: 40, height: 40)
                Image(systemName: "checkmark.seal")
                    .font(.sidebarName)
                    .foregroundStyle(Palette.accentText)
            }
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(license.planName ?? String(localized: "Miri License"))
                    .font(.heroTitle)
                    .foregroundStyle(Palette.primaryText)
                if let email = license.customerEmail, !email.isEmpty {
                    Text(email)
                        .font(.detail)
                        .foregroundStyle(Palette.secondaryText)
                }
            }

            Spacer(minLength: 12)

            if let seatLabel = seatUsageLabel(for: license) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(Palette.green)
                        .frame(width: 6, height: 6)
                    Text(seatLabel)
                        .font(.small.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Palette.greenText)
                }
                .padding(.leading, 9)
                .padding(.trailing, 11)
                .padding(.vertical, 5)
                .background(Palette.green.opacity(0.12), in: .capsule)
                .overlay(Capsule().strokeBorder(Palette.green.opacity(0.28), lineWidth: 1))
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background(Palette.heroTint, in: .rect(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Palette.heroTileBorder, lineWidth: 1)
        )
    }

    private func detailsGroup(for license: StoredLicense) -> some View {
        SettingsGroup {
            SettingsRow(
                title: String(localized: "License key"),
                detail: license.maskedKey,
                monospacedDetail: true
            ) {
                Button {
                    copyLicenseKey(license.licenseKey)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: copiedKey ? "checkmark" : "doc.on.doc")
                            .font(.small.weight(.medium))
                            .foregroundStyle(copiedKey ? Palette.greenText : Palette.secondaryText)
                        Text(copiedKey ? String(localized: "Copied") : String(localized: "Copy"))
                            .font(.detail.weight(.medium))
                            .foregroundStyle(Palette.primaryText)
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 12)
                    .frame(height: 28)
                }
                .buttonStyle(LicenseRowButtonStyle(reduceMotion: reduceMotion))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: copiedKey)
            }

            SettingsRow(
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
                                .font(.small.weight(.medium))
                                .foregroundStyle(Palette.secondaryText)
                        }
                        Text(model.licenseBusy ? String(localized: "Verifying…") : String(localized: "Verify"))
                            .font(.detail.weight(.medium))
                            .foregroundStyle(Palette.primaryText)
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 12)
                    .frame(height: 28)
                }
                .buttonStyle(LicenseRowButtonStyle(reduceMotion: reduceMotion))
                .disabled(model.licenseBusy)
            }
        }
    }

    private var deactivateGroup: some View {
        SettingsGroup {
            SettingsRow(
                title: String(localized: "Deactivate this Mac"),
                detail: String(localized: "Pauses Miri here and frees the license for another Mac.")
            ) {
                Button {
                    confirmDeactivate = true
                } label: {
                    Text(String(localized: "Deactivate…"))
                        .font(.detail.weight(.medium))
                        .foregroundStyle(Palette.errorText)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(Palette.errorTint, in: .rect(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Palette.errorBorder, lineWidth: 1))
                        .contentShape(.rect(cornerRadius: 7))
                }
                .buttonStyle(PressScaleButtonStyle(reduceMotion: reduceMotion))
                .disabled(model.licenseBusy)
            }
        }
    }

    private var supportFooter: some View {
        HStack(spacing: 5) {
            Text(String(localized: "Need help?"))
                .foregroundStyle(Palette.tertiaryText)
            HoverLinkButton(
                title: licenseSupportEmail,
                color: Palette.accentText,
                weight: .medium
            ) {
                NSWorkspace.shared.open(Feedback.licenseHelp)
            }
        }
        .font(.detail)
    }

    private func seatUsageLabel(for license: StoredLicense) -> AttributedString? {
        guard let usage = license.activationUsage, let limit = license.activationLimit else { return nil }
        return AttributedString(localized: "\(usage) of ^[\(limit) Mac](inflect: true)")
    }

    private func copyLicenseKey(_ key: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(key, forType: .string)
        copiedKey = true
        resetCopiedKey?.cancel()
        resetCopiedKey = Task {
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            copiedKey = false
            resetCopiedKey = nil
        }
    }
}

private struct SandboxPill: View {
    var body: some View {
        Text("SANDBOX")
            .font(.small.weight(.semibold))
            .tracking(0.6)
            .foregroundStyle(Palette.warningText)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Palette.warningTint, in: .capsule)
            .overlay(Capsule().strokeBorder(Palette.warningBorder, lineWidth: 1))
    }
}
