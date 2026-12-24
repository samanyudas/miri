import AppKit
import MiriCore
import SwiftUI

struct LicenseSettings: View {
    let license: LicenseManager
    let deepLink: LicenseDeepLinkHandler
    @State private var copiedKey = false
    @State private var resetCopiedKey: Task<Void, Never>?
    @State private var confirmDeactivate = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.presenter) private var presenter

    private var displayedNotice: LicenseNotice? { deepLink.notice ?? license.notice }

    private var macName: String { Host.current().localizedName ?? String(localized: "This Mac") }

    var body: some View {
        SettingsPage(title: String(localized: "License")) {
            if license.storedLicense?.environment == .sandbox || license.environment == .sandbox {
                SandboxPill()
                    .padding(.top, 4)
            }
        } content: {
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
            }
            if let stored = license.storedLicense {
                VStack(alignment: .leading, spacing: 16) {
                    heroCard(for: stored)
                    detailsGroup(for: stored)
                    deactivateGroup
                    SupportHelpFooter(linkColor: Palette.accentText, linkWeight: .medium, spacing: 5, font: .detail)
                        .padding(.top, 6)
                }
                .alert(String(localized: "Deactivate Miri on this Mac?"), isPresented: $confirmDeactivate) {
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
                                "Window management pauses until you activate again. Your license becomes available on another Mac."
                        )
                    )
                }
            } else if !license.configuration.enforcementActive {
                Banner(
                    kind: .info,
                    title: String(localized: "Development mode (license check bypassed)"),
                    detail: String(
                        localized:
                            "No license key is stored. Build with .env.local present and without MIRI_SKIP_LICENSE=1 to test the activation gate."
                    )
                )
            }
        }
        .onDisappear {
            resetCopiedKey?.cancel()
            resetCopiedKey = nil
            copiedKey = false
        }
        .onChange(of: license.notice) { _, newValue in
            if newValue != nil { deepLink.clearNotice() }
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

    private func detailsGroup(for stored: StoredLicense) -> some View {
        SettingsGroup {
            SettingsRow(
                title: String(localized: "License key"),
                detail: stored.maskedKey,
                monospacedDetail: true
            ) {
                Button {
                    copyLicenseKey(stored.licenseKey)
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
                        "Verified \(stored.lastValidatedAt.formatted(date: .abbreviated, time: .shortened))"
                )
            ) {
                Button {
                    deepLink.clearNotice()
                    Task { await license.validate() }
                } label: {
                    HStack(spacing: 5) {
                        if license.isBusy {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.small.weight(.medium))
                                .foregroundStyle(Palette.secondaryText)
                        }
                        Text(license.isBusy ? String(localized: "Verifying…") : String(localized: "Verify"))
                            .font(.detail.weight(.medium))
                            .foregroundStyle(Palette.primaryText)
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 12)
                    .frame(height: 28)
                }
                .buttonStyle(LicenseRowButtonStyle(reduceMotion: reduceMotion))
                .disabled(license.isBusy)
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
                .disabled(license.isBusy)
            }
        }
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
            // Timer: reset the transient "Copied" license key confirmation label.
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            copiedKey = false
            resetCopiedKey = nil
        }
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
