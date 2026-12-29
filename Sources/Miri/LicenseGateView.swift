import AppKit
import MiriCore
import SwiftUI

struct LicenseGateView: View {
    let license: LicenseManager
    let pricing: LicensePricingStore
    let deepLink: LicenseDeepLinkHandler
    @State private var keyInput = ""
    @State private var pasteError: String?
    @State private var keyFieldFocused = false
    @State private var confirmLeaseDeactivate = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.presenter) private var presenter

    private var displayedNotice: LicenseNotice? { deepLink.notice ?? license.notice }

    private var trimmedKey: String { MiriLicenseKey.normalized(keyInput) }
    private var hasInvalidTypedPrefix: Bool {
        trimmedKey.count >= MiriLicenseKey.requiredPrefix.count && !MiriLicenseKey.hasValidPrefix(trimmedKey)
    }
    private var canActivate: Bool {
        !license.isBusy && MiriLicenseKey.hasValidPrefix(trimmedKey)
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
                if license.environment == .sandbox {
                    SandboxPill()
                }
            }
            .frame(height: 36)
            .padding(.horizontal, 16)
            .padding(.top, 6)

            VStack(spacing: 20) {
                VStack(spacing: 10) {
                    MiriAppIcon(size: 64)

                    Text(headerTitle)
                        .font(.pageTitle)
                        .foregroundStyle(Palette.primaryText)
                        .multilineTextAlignment(.center)
                }

                if let replacement = deepLink.pendingReplacement {
                    LicenseReplacementBanner(
                        replacement: replacement,
                        isBusy: license.isBusy,
                        onConfirm: {
                            deepLink.confirmReplacement(
                                license: license,
                                onActivationSucceeded: { presenter?.presentAfterDeepLinkActivation() }
                            )
                        },
                        onCancel: { deepLink.cancelReplacement() }
                    )
                }

                if let notice = displayedNotice {
                    Banner(kind: notice.severity.noticeKind, title: notice.title, detail: notice.detail) {
                        if license.cleanupPending && deepLink.notice == nil {
                            Button("Try Again") {
                                license.retryCleanup()
                            }
                        }
                    }
                } else if license.cleanupPending {
                    Banner(
                        kind: .warning,
                        title: String(localized: "Could not clear saved license"),
                        detail: String(
                            localized:
                                "Miri could not remove the old license file from this Mac. Try again to enter a new key."
                        )
                    ) {
                        Button("Try Again") {
                            license.retryCleanup()
                        }
                    }
                }

                if case .leaseExpired(let expiredLicense) = license.accessState {
                    leaseExpiredSection(for: expiredLicense)
                } else {
                    activationForm
                }

                Rectangle()
                    .fill(Palette.divider)
                    .frame(height: 1)

                VStack(alignment: .leading, spacing: 10) {
                    Text(String(localized: "Buy a lifetime license"))
                        .font(.detail.weight(.medium))
                        .foregroundStyle(Palette.secondaryText)

                    Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                        GridRow {
                            tierCard(for: .oneMac, name: String(localized: "1 Mac"))
                            tierCard(
                                for: .threeMacs,
                                name: String(localized: "3 Macs"),
                                badge: String(localized: "Most popular")
                            )
                        }
                        GridRow {
                            tierCard(for: .fiveMacs, name: String(localized: "5 Macs"))
                            tierCard(for: .twentyMacs, name: String(localized: "20 Macs"))
                        }
                    }

                    if pricing.isOffline {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: "wifi.slash")
                                .font(.small)
                                .foregroundStyle(Palette.tertiaryText)
                                .accessibilityHidden(true)
                            Text(String(localized: "Offline. Connect to the internet to open checkout and activate."))
                                .font(.small)
                                .foregroundStyle(Palette.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityIdentifier("miri.license.offline_note")
                    }
                }

                HStack {
                    SupportHelpFooter(linkColor: Palette.secondaryText, spacing: 4, font: .small)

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
        .onAppear {
            keyFieldFocused = true
            applyPrefilledKey()
        }
        .onChange(of: deepLink.prefillVersion) { _, _ in
            applyPrefilledKey()
        }
        .onChange(of: license.storedLicense) { _, stored in
            if stored != nil { keyInput = "" }
        }
        .onChange(of: license.notice) { _, newValue in
            if newValue != nil { deepLink.clearNotice() }
        }
        .onChange(of: license.accessState) { _, newState in
            if case .leaseExpired = newState { return }
            confirmLeaseDeactivate = false
        }
        .alert(leaseDeactivateAlertTitle, isPresented: $confirmLeaseDeactivate) {
            Button(String(localized: "Deactivate"), role: .destructive) {
                deepLink.clearNotice()
                deepLink.cancelReplacement()
                Task { await license.deactivate() }
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text(
                String(
                    localized:
                        "Requires an internet connection. This frees the seat on this Mac so you can enter another license key."
                )
            )
        }
    }

    private var leaseDeactivateAlertTitle: String {
        if case .leaseExpired(let expired) = license.accessState {
            return String(localized: "Deactivate \(expired.maskedKey) on this Mac?")
        }
        return String(localized: "Deactivate Miri on this Mac?")
    }

    private func primaryButton(
        title: String, busyTitle: String, enabled: Bool, dimWhenDisabled: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if license.isBusy {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                }
                Text(license.isBusy ? busyTitle : title)
                    .font(.rowTitle.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(
                Palette.accentFill.opacity(dimWhenDisabled && !enabled ? 0.45 : 1.0),
                in: .rect(cornerRadius: 10)
            )
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(PressScaleButtonStyle(reduceMotion: reduceMotion))
        .disabled(!enabled)
    }

    private var activationForm: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                LicenseKeyTextField(
                    text: $keyInput,
                    isFocused: $keyFieldFocused,
                    placeholder: "MIR-XXXX-XXXX-XXXX",  // Not interface text
                    isDisabled: license.isBusy,
                    onPaste: { pasteFromClipboard() },
                    onSubmit: { submitKey() },
                    onEdit: {
                        pasteError = nil
                        deepLink.clearNotice()
                    }
                )

                Button("Paste") {
                    pasteFromClipboard()
                }
                .buttonStyle(InlinePasteButtonStyle(reduceMotion: reduceMotion))
                .disabled(license.isBusy)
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

            primaryButton(
                title: String(localized: "Activate"),
                busyTitle: String(localized: "Activating…"),
                enabled: canActivate,
                dimWhenDisabled: true
            ) {
                submitKey()
            }
            .accessibilityIdentifier("miri.license.activate")
        }
    }

    private func leaseExpiredSection(for expiredLicense: StoredLicense) -> some View {
        VStack(spacing: 12) {
            Text(
                String(
                    localized:
                        "Key \(expiredLicense.maskedKey) has not been verified online in over 14 days. Connect to the internet and verify to resume."
                )
            )
            .font(.detail)
            .foregroundStyle(Palette.secondaryText)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)

            primaryButton(
                title: String(localized: "Verify Now"),
                busyTitle: String(localized: "Verifying…"),
                enabled: !license.isBusy
            ) {
                deepLink.clearNotice()
                Task { await license.validate() }
            }

            HoverLinkButton(
                title: String(localized: "Deactivate this key to use another…"), color: Palette.secondaryText
            ) {
                confirmLeaseDeactivate = true
            }
            .font(.detail)
            .disabled(license.isBusy)
            .accessibilityIdentifier("miri.license.deactivate_expired")
        }
    }

    private var headerTitle: String {
        if case .leaseExpired = license.accessState {
            return String(localized: "Verify your Miri license")
        }
        return String(localized: "Activate Miri")
    }

    private func tierCard(for plan: MiriLicensePlan, name: String, badge: String? = nil) -> some View {
        TierCardButton(
            name: name,
            price: pricing.priceLabel(for: plan),
            badge: badge
        ) {
            openCheckout(plan)
        }
        .accessibilityIdentifier("miri.license.tier.\(plan.rawValue)")
    }

    private func openCheckout(_ plan: MiriLicensePlan) {
        if let url = license.checkoutURL(for: plan) {
            NSWorkspace.shared.open(url)
        }
    }

    private func applyPrefilledKey() {
        guard let prefilled = deepLink.consumePrefilledKey() else { return }
        pasteError = nil
        keyInput = prefilled
    }

    private func pasteFromClipboard() {
        deepLink.clearNotice()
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
        guard MiriLicenseKey.hasValidPrefix(submitted), !license.isBusy else { return }
        pasteError = nil
        deepLink.clearNotice()
        deepLink.cancelReplacement()
        Task {
            await license.activate(key: submitted)
            if license.storedLicense != nil { keyInput = "" }
        }
    }
}

/// 1-click confirmation banner shown when a `miri://activate` link carries a different key than the stored license.
struct LicenseReplacementBanner: View {
    let replacement: PendingLicenseReplacement
    let isBusy: Bool
    let onConfirm: () -> Void
    let onCancel: () -> Void

    var body: some View {
        Banner(
            kind: .info,
            title: String(localized: "Replace license key?"),
            detail: String(
                localized:
                    "Activate \(replacement.newMaskedKey) on this Mac and deactivate \(replacement.currentMaskedKey)."
            )
        ) {
            Button(isBusy ? String(localized: "Activating…") : String(localized: "Replace License")) {
                onConfirm()
            }
            .prominentButton()
            .disabled(isBusy)
            .accessibilityIdentifier("miri.license.confirm_replace")

            Button(String(localized: "Cancel")) {
                onCancel()
            }
            .disabled(isBusy)
            .accessibilityIdentifier("miri.license.cancel_replace")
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
        field.setAccessibilityIdentifier("miri.license.key_field")
        field.delegate = context.coordinator
        field.onPaste = { context.coordinator.parent.onPaste() }
        field.onFocus = {
            DispatchQueue.main.async { context.coordinator.parent.isFocused = true }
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
        var onFocus: (() -> Void)?

        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            if accepted { onFocus?() }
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
            customEditor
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
                    .minimumScaleFactor(0.7)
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
