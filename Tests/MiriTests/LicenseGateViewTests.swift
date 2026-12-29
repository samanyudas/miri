import AppKit
import SwiftUI
import Testing

@testable import Miri
@testable import MiriCore

@MainActor private final class StubPricingCache: LicensePricingCache {
    var stored: CachedLicensePricing?
    init(stored: CachedLicensePricing? = nil) { self.stored = stored }
    func load() -> CachedLicensePricing? { stored }
    func save(_ pricing: CachedLicensePricing) { stored = pricing }
}

private final class StubPricingTransport: KelviqHTTPTransport, @unchecked Sendable {
    let handler: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    init(handler: @escaping @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)) {
        self.handler = handler
    }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await handler(request)
    }
}

private struct StubLicenseStorage: LicenseStorage {
    func load() -> StoredLicense? { nil }
    func save(_ license: StoredLicense?) throws {}
}

@MainActor private struct StubRevokedStore: RevokedLicenseStore {
    func loadRevokedInstanceID() -> String? { nil }
    func saveRevokedInstanceID(_ instanceID: String?) {}
}

@Suite struct LicenseGateViewTests {
    @Test func offlineNoteExpandsPreferredHeightCleanlyWithoutChangingWidth() async throws {
        let config = LicenseConfiguration(
            environment: .sandbox,
            clientAPIKey: "client-key",
            productID: nil,
            enforcementActive: true
        )
        let transport = StubPricingTransport { _ in throw URLError(.notConnectedToInternet) }
        let license = LicenseManager(
            configuration: config,
            storage: StubLicenseStorage(),
            revokedStore: StubRevokedStore(),
            hardwareUUID: "TEST-MAC",
            transport: transport,
            appVersion: "1.0.0"
        )
        let cached = CachedLicensePricing(
            environment: .sandbox,
            productID: KelviqCheckoutLinks.sandboxProductID,
            currency: "VND",
            prices: [
                MiriLicensePlan.oneMac.rawValue: Decimal(365_000),
                MiriLicensePlan.threeMacs.rawValue: Decimal(650_000),
                MiriLicensePlan.fiveMacs.rawValue: Decimal(1_040_000),
                MiriLicensePlan.twentyMacs.rawValue: Decimal(3_650_000),
            ],
            fetchedAt: Date(timeIntervalSince1970: 1_760_000_000)
        )
        let pricing = LicensePricingStore(
            configuration: config,
            cache: StubPricingCache(stored: cached),
            transport: transport,
            locale: { Locale(identifier: "vi_VN") }
        )

        let controller = NSHostingController(
            rootView: LicenseGateView(license: license, pricing: pricing, deepLink: LicenseDeepLinkHandler())
        )
        controller.sizingOptions = [.preferredContentSize]
        // Keep the window unshown while attaching the hosting view so SwiftUI delivers @Observable updates.
        let window = NSWindow(contentViewController: controller)
        controller.view.layoutSubtreeIfNeeded()
        let onlineSize = controller.view.fittingSize

        #expect(onlineSize.width == 420)
        #expect(onlineSize.height > 0)

        let refreshTask = try #require(pricing.refresh())
        await refreshTask.value
        #expect(pricing.isOffline == true)

        // Let the existing hosted view react to @Observable without replacing rootView.
        let deadline = ContinuousClock.now + .seconds(2)
        var offlineSize = onlineSize
        while offlineSize.height <= onlineSize.height && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
            controller.view.layoutSubtreeIfNeeded()
            offlineSize = controller.view.fittingSize
        }

        #expect(offlineSize.width == 420)
        #expect(offlineSize.height > onlineSize.height)
        withExtendedLifetime(window) {}
    }
}
