import AppKit
import MiriCore
import SwiftUI

struct LicenseSettings: View {
    let license: LicenseManager
    let deepLink: LicenseDeepLinkHandler
    @State private var confirmDeactivate = false

    private var macName: String { Host.current().localizedName ?? String(localized: "This Mac") }

    var body: some View {
        SettingsPage(title: String(localized: "License")) {
            LicenseStatusBanners(license: license, deepLink: deepLink)
            if let stored = license.storedLicense {
                hero(for: stored)
                SettingsSection(String(localized: "Details")) {
                    SettingsRow(
                        title: String(localized: "License key"),
                        detail: stored.maskedKey,
                        monospacedDetail: true
                    ) {
                        TransientActionButton(
                            title: String(localized: "Copy"),
                            confirmedTitle: String(localized: "Copied"),
                            duration: .seconds(1.6)
                        ) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(stored.licenseKey, forType: .string)
                        }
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
                    SettingsRow(title: macName) {
                        Button("Deactivate…") { confirmDeactivate = true }
                            .disabled(license.isBusy)
                            .help(
                                String(
                                    localized:
                                        "Stops Miri on this Mac and frees this seat for another Mac."
                                )
                            )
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
                        "Window management stops on this Mac until you activate a license again, and this seat becomes available on another Mac."
                )
            )
        }
    }

    private func hero(for stored: StoredLicense) -> some View {
        // A developer build that skips the license check can show a license whose check has lapsed.
        let isActive = license.accessState.isAllowedToRun
        let email = stored.customerEmail.flatMap { $0.isEmpty ? nil : $0 }
        let usage = seatUsage(for: stored)
        let detail = isActive ? usage : String(localized: "License check required")
        let secondary = isActive ? email : (usage ?? email)
        return HeroCard(
            title: stored.planName ?? String(localized: "Miri License"),
            detail: detail,
            secondaryDetail: secondary,
            tint: isActive ? Palette.heroTint : Palette.warningTint
        ) {
            if stored.environment == .sandbox {
                SandboxPill()
            }
        } illustration: {
            SeatStripPicture(used: stored.activationUsage ?? 1, limit: stored.activationLimit ?? 1)
        }
    }

    private func seatUsage(for stored: StoredLicense) -> String? {
        guard let usage = stored.activationUsage, let limit = stored.activationLimit else { return nil }
        return String(AttributedString(localized: "\(usage) of ^[\(limit) Mac](inflect: true)").characters)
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
