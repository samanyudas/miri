import AppKit
import MiriCore
import SwiftUI

struct LicenseSettings: View {
    let license: LicenseManager
    let deepLink: LicenseDeepLinkHandler
    @State private var copiedKey = false
    @State private var resetCopiedKey: Task<Void, Never>?
    @State private var confirmDeactivate = false
    @Environment(\.presenter) private var presenter

    private var displayedNotice: LicenseNotice? { deepLink.notice ?? license.notice }

    private var macName: String { Host.current().localizedName ?? String(localized: "This Mac") }

    var body: some View {
        SettingsPage(title: String(localized: "License")) {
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
                hero(for: stored)
                SettingsSection(String(localized: "License")) {
                    SettingsRow(
                        title: String(localized: "License key"),
                        detail: stored.maskedKey,
                        monospacedDetail: true
                    ) {
                        Button(copiedKey ? "Copied" : "Copy") { copyLicenseKey(stored.licenseKey) }
                            .fixedSize()
                    }
                    SettingsRow(
                        title: String(localized: "Last verified"),
                        detail: stored.lastValidatedAt.formatted(date: .abbreviated, time: .shortened)
                    ) {
                        Button(license.isBusy ? "Verifying…" : "Verify") {
                            deepLink.clearNotice()
                            Task { await license.validate() }
                        }
                        .disabled(license.isBusy)
                        .fixedSize()
                    }
                }
                SettingsSection(String(localized: "This Mac")) {
                    SettingsRow(
                        title: macName,
                        detail: String(
                            localized: "Deactivating pauses Miri here and frees the license for another Mac.")
                    ) {
                        Button("Deactivate…") { confirmDeactivate = true }
                            .disabled(license.isBusy)
                            .fixedSize()
                    }
                }
                SupportHelpFooter(linkColor: Palette.accentText, linkWeight: .medium, spacing: 5, font: .detail)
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
        .onDisappear {
            resetCopiedKey?.cancel()
            resetCopiedKey = nil
            copiedKey = false
        }
        .onChange(of: license.notice) { _, newValue in
            if newValue != nil { deepLink.clearNotice() }
        }
    }

    private func hero(for stored: StoredLicense) -> some View {
        // A developer build that skips the license check can show a license whose check has lapsed.
        let isActive = license.accessState.isAllowedToRun
        let status = isActive ? String(localized: "License active") : String(localized: "License check required")
        let sandbox = stored.environment == .sandbox ? String(localized: "SANDBOX") : nil
        return HeroCard(
            eyebrow: [status, sandbox].compactMap(\.self).joined(separator: " · "),
            eyebrowColor: isActive ? Palette.greenText : Palette.orange,
            title: stored.planName ?? String(localized: "Miri License"),
            // Directional isolates keep the email from pulling "Mac" away from its number in a right-to-left language.
            detail: [seatUsage(for: stored), stored.customerEmail].compactMap(\.self).filter { !$0.isEmpty }
                .map { "\u{2068}\($0)\u{2069}" }.joined(separator: " · "),
            tint: isActive ? Palette.heroTint : Palette.warningTint
        ) {
            SeatStripPicture(used: stored.activationUsage ?? 1, limit: stored.activationLimit ?? 1)
        }
    }

    private func seatUsage(for stored: StoredLicense) -> String? {
        guard let usage = stored.activationUsage, let limit = stored.activationLimit else { return nil }
        return String(AttributedString(localized: "\(usage) of ^[\(limit) Mac](inflect: true)").characters)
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

/// A decorative strip with one column per Mac on the license: this Mac, then other Macs in use, then open places.
private struct SeatStripPicture: View {
    let used: Int
    let limit: Int

    /// The largest plan covers 20 Macs, and more columns than that would not fit.
    private var columns: Int { min(max(limit, 1), 20) }

    var body: some View {
        HStack(spacing: columns > 8 ? 2 : 4) {
            ForEach(0..<columns, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2)
                    .fill(color(at: index))
                    .frame(maxWidth: 62)
            }
        }
        .padding(5)
        .frame(width: 200, height: 64, alignment: .leading)
        .background(Palette.group, in: .rect(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.heroTileBorder, lineWidth: 1))
        // A strip starts at the screen's real left, also in Arabic.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    private func color(at index: Int) -> Color {
        if index == 0 { return Palette.accent }
        return index < used ? Palette.accent.opacity(0.45) : Palette.heroTile
    }
}
