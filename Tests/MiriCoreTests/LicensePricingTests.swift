import Foundation
import Testing

@testable import MiriCore

@MainActor private final class InMemoryLicensePricingCache: LicensePricingCache {
    var stored: CachedLicensePricing?
    var saveCount = 0

    init(stored: CachedLicensePricing? = nil) {
        self.stored = stored
    }

    func load() -> CachedLicensePricing? { stored }

    func save(_ pricing: CachedLicensePricing) {
        saveCount += 1
        stored = pricing
    }
}

private func productOfferingJSON(
    currencyCode: String = "AED",
    planCurrency: String? = "AED",
    oneMac: String = "49.99",
    threeMacs: String = "89.99",
    fiveMacs: String = "139.99",
    twentyMacs: String = "499.99",
    includeExtraAndDisabled: Bool = false
) -> String {
    let currencyField = planCurrency.map { #""currency":"\#($0)","# } ?? ""
    var plans = [
        """
        {"identifier":"miri-1-mac","enabled":true,"price":{\(currencyField)"enabled":true,"charges":[{"chargePeriod":"ONE_TIME","priceData":{"amount":\(oneMac)}}]}}
        """,
        """
        {"identifier":"miri-20-macs","enabled":true,"price":{\(currencyField)"enabled":true,"charges":[{"chargePeriod":"ONE_TIME","priceData":{"amount":\(twentyMacs)}}]}}
        """,
        """
        {"identifier":"miri-3-macs","enabled":true,"price":{\(currencyField)"enabled":true,"charges":[{"chargePeriod":"ONE_TIME","priceData":{"amount":\(threeMacs)}}]}}
        """,
        """
        {"identifier":"miri-5-macs","enabled":true,"price":{\(currencyField)"enabled":true,"charges":[{"chargePeriod":"ONE_TIME","priceData":{"amount":\(fiveMacs)}}]}}
        """,
    ]
    if includeExtraAndDisabled {
        plans.insert(
            """
            {"identifier":"miri-1-mac","enabled":false,"price":{\(currencyField)"enabled":true,"charges":[{"chargePeriod":"ONE_TIME","priceData":{"amount":999.99}}]}}
            """,
            at: 0
        )
        plans.append(
            """
            {"identifier":"miri-enterprise","enabled":true,"price":{\(currencyField)"enabled":true,"charges":[{"chargePeriod":"ONE_TIME","priceData":{"amount":9999}}]}}
            """
        )
    }
    return """
        {"currencyCode":"\(currencyCode)","plans":[\(plans.joined(separator: ","))]}
        """
}

private func makePricingSnapshot(
    environment: KelviqEnvironment = .sandbox,
    productID: String = KelviqCheckoutLinks.sandboxProductID,
    currency: String = "EUR",
    prices: [String: Decimal] = [
        MiriLicensePlan.oneMac.rawValue: Decimal(string: "12.99")!,
        MiriLicensePlan.threeMacs.rawValue: Decimal(string: "22.99")!,
        MiriLicensePlan.fiveMacs.rawValue: Decimal(string: "36.99")!,
        MiriLicensePlan.twentyMacs.rawValue: Decimal(string: "129.99")!,
    ],
    fetchedAt: Date = Date(timeIntervalSince1970: 1_750_000_000)
) -> CachedLicensePricing {
    CachedLicensePricing(
        environment: environment,
        productID: productID,
        currency: currency,
        prices: prices,
        fetchedAt: fetchedAt
    )
}

@Test func offeringURLRoutesEnvironmentAndProductOverride() throws {
    let sandbox = KelviqProductOfferingClient.offeringURL(environment: .sandbox)
    let sandboxComponents = try #require(URLComponents(url: sandbox, resolvingAgainstBaseURL: false))
    #expect(sandboxComponents.host == "sandboxapi.kelviq.com")
    #expect(sandboxComponents.path == "/api/v1/monetization/product-offering/\(KelviqCheckoutLinks.sandboxProductID)/")
    #expect(
        sandboxComponents.queryItems?.contains(URLQueryItem(name: "billing_periods_enabled", value: "ONE_TIME"))
            == true
    )

    let production = KelviqProductOfferingClient.offeringURL(environment: .production)
    let prodComponents = try #require(URLComponents(url: production, resolvingAgainstBaseURL: false))
    #expect(prodComponents.host == "api.kelviq.com")
    #expect(
        prodComponents.path == "/api/v1/monetization/product-offering/\(KelviqCheckoutLinks.productionProductID)/"
    )

    let override = KelviqProductOfferingClient.offeringURL(environment: .sandbox, productID: "custom-product-id")
    #expect(override.path().contains("/monetization/product-offering/custom-product-id/"))

    let blankOverride = KelviqProductOfferingClient.offeringURL(environment: .production, productID: "   ")
    #expect(blankOverride == production)
}

@Test func parseOfferingDecodesAllTiersInAnyOrderAndSkipsDisabledOrUnknown() throws {
    let fetchedAt = Date(timeIntervalSince1970: 1_760_000_000)
    let json = productOfferingJSON(
        currencyCode: "AED",
        planCurrency: "AED",
        oneMac: "49.99",
        threeMacs: "89.99",
        fiveMacs: "139.99",
        twentyMacs: "499",
        includeExtraAndDisabled: true
    )
    let snapshot = try KelviqProductOfferingClient.parseOffering(
        data: Data(json.utf8),
        environment: .sandbox,
        productID: KelviqCheckoutLinks.sandboxProductID,
        fetchedAt: fetchedAt
    )

    #expect(snapshot.environment == .sandbox)
    #expect(snapshot.currency == "AED")
    #expect(snapshot.fetchedAt == fetchedAt)
    #expect(snapshot.isComplete)
    #expect(snapshot.amount(for: .oneMac) == Decimal(string: "49.99"))
    #expect(snapshot.amount(for: .threeMacs) == Decimal(string: "89.99"))
    #expect(snapshot.amount(for: .fiveMacs) == Decimal(string: "139.99"))
    #expect(snapshot.amount(for: .twentyMacs) == Decimal(499))

    // Falls back to top-level currencyCode when plan.price.currency is omitted.
    let topLevelOnly = productOfferingJSON(currencyCode: "eur", planCurrency: nil)
    let eurSnapshot = try KelviqProductOfferingClient.parseOffering(
        data: Data(topLevelOnly.utf8),
        environment: .production,
        productID: KelviqCheckoutLinks.productionProductID,
        fetchedAt: fetchedAt
    )
    #expect(eurSnapshot.currency == "EUR")
}

@Test func parseOfferingRejectsIncompleteMixedCurrencyOrNonPositivePrices() {
    let fetchedAt = Date(timeIntervalSince1970: 1_760_000_000)

    let incomplete =
        #"{"currencyCode":"EUR","plans":[{"identifier":"miri-1-mac","price":{"currency":"EUR","charges":[{"chargePeriod":"ONE_TIME","priceData":{"amount":12.99}}]}}]}"#
    #expect(throws: LicensePricingFetchError.invalidResponse) {
        _ = try KelviqProductOfferingClient.parseOffering(
            data: Data(incomplete.utf8), environment: .sandbox, productID: "p", fetchedAt: fetchedAt)
    }

    let mixedCurrency = """
        {"currencyCode":"EUR","plans":[
            {"identifier":"miri-1-mac","price":{"currency":"EUR","charges":[{"chargePeriod":"ONE_TIME","priceData":{"amount":12.99}}]}},
            {"identifier":"miri-3-macs","price":{"currency":"USD","charges":[{"chargePeriod":"ONE_TIME","priceData":{"amount":24.99}}]}},
            {"identifier":"miri-5-macs","price":{"currency":"EUR","charges":[{"chargePeriod":"ONE_TIME","priceData":{"amount":36.99}}]}},
            {"identifier":"miri-20-macs","price":{"currency":"EUR","charges":[{"chargePeriod":"ONE_TIME","priceData":{"amount":129.99}}]}}
        ]}
        """
    #expect(throws: LicensePricingFetchError.invalidResponse) {
        _ = try KelviqProductOfferingClient.parseOffering(
            data: Data(mixedCurrency.utf8), environment: .sandbox, productID: "p", fetchedAt: fetchedAt)
    }

    let zeroPrice = productOfferingJSON(oneMac: "0")
    #expect(throws: LicensePricingFetchError.invalidResponse) {
        _ = try KelviqProductOfferingClient.parseOffering(
            data: Data(zeroPrice.utf8), environment: .sandbox, productID: "p", fetchedAt: fetchedAt)
    }

    let invalidCurrency = productOfferingJSON(currencyCode: "US", planCurrency: "US")
    #expect(throws: LicensePricingFetchError.invalidResponse) {
        _ = try KelviqProductOfferingClient.parseOffering(
            data: Data(invalidCurrency.utf8), environment: .sandbox, productID: "p", fetchedAt: fetchedAt)
    }
}

@Test func formatPriceAdaptsToLocaleAndOmitsWholeFractions() {
    let enUS = Locale(identifier: "en_US")
    #expect(CachedLicensePricing.formatPrice(Decimal(string: "13.99")!, currencyCode: "USD", locale: enUS) == "$13.99")
    #expect(CachedLicensePricing.formatPrice(Decimal(string: "12.5")!, currencyCode: "USD", locale: enUS) == "$12.50")
    #expect(
        CachedLicensePricing.formatPrice(Decimal(string: "49.99")!, currencyCode: "AED", locale: enUS)
            == "AED\u{00A0}49.99"
    )
    #expect(CachedLicensePricing.formatPrice(Decimal(499), currencyCode: "AED", locale: enUS) == "AED\u{00A0}499")

    let enIN = Locale(identifier: "en_IN")
    #expect(CachedLicensePricing.formatPrice(Decimal(1299), currencyCode: "INR", locale: enIN) == "₹1,299")

    let jaJP = Locale(identifier: "ja_JP")
    #expect(CachedLicensePricing.formatPrice(Decimal(2200), currencyCode: "JPY", locale: jaJP) == "¥2,200")

    let deDE = Locale(identifier: "de_DE")
    #expect(
        CachedLicensePricing.formatPrice(Decimal(string: "12.99")!, currencyCode: "EUR", locale: deDE)
            == "12,99\u{00A0}€"
    )
}

@MainActor @Test func storeStartsWithBundledUSDFallbackThenUpdatesAndCachesOnLiveFetch() async throws {
    let clock = FakeClock()
    let cache = InMemoryLicensePricingCache()
    let transport = ScriptedTransport { request in
        httpResponse(for: request, status: 200, json: productOfferingJSON(twentyMacs: "499"))
    }
    let config = LicenseConfiguration(
        environment: .sandbox,
        clientAPIKey: "client-key",
        productID: nil,
        enforcementActive: true
    )
    let store = LicensePricingStore(
        configuration: config,
        cache: cache,
        transport: transport,
        now: { clock.current },
        locale: { Locale(identifier: "en_US") }
    )

    // Layer 1: bundled USD defaults render immediately before any network fetch.
    #expect(store.status == .initial)
    #expect(store.isOffline == false)
    #expect(store.cachedPricing == nil)
    #expect(store.priceLabel(for: .oneMac) == "$13.99")
    #expect(store.priceLabel(for: .threeMacs) == "$24.99")
    #expect(store.priceLabel(for: .fiveMacs) == "$39.99")
    #expect(store.priceLabel(for: .twentyMacs) == "$139.99")

    let task = try #require(store.refresh())
    await task.value

    #expect(transport.requests.count == 1)
    let request = try #require(transport.requests.first)
    #expect(request.httpMethod == "GET")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer client-key")
    #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
    #expect(request.url?.host == "sandboxapi.kelviq.com")

    #expect(store.status == .live)
    #expect(store.isOffline == false)
    #expect(store.cachedPricing?.currency == "AED")
    #expect(store.priceLabel(for: .oneMac) == "AED\u{00A0}49.99")
    #expect(store.priceLabel(for: .threeMacs) == "AED\u{00A0}89.99")
    #expect(store.priceLabel(for: .fiveMacs) == "AED\u{00A0}139.99")
    #expect(store.priceLabel(for: .twentyMacs) == "AED\u{00A0}499")

    #expect(cache.saveCount == 1)
    #expect(cache.stored?.currency == "AED")
    #expect(cache.stored?.fetchedAt == clock.current)
    #expect(cache.stored?.amount(for: .oneMac) == Decimal(string: "49.99"))
}

@MainActor @Test func storeShowsCachedLocalPricesInstantlyAndMarksOfflineOnNetworkFailure() async throws {
    let clock = FakeClock()
    let cached = makePricingSnapshot(environment: .production, productID: KelviqCheckoutLinks.productionProductID)
    let cache = InMemoryLicensePricingCache(stored: cached)
    let transport = ScriptedTransport { _ in throw URLError(.notConnectedToInternet) }
    let config = LicenseConfiguration(
        environment: .production,
        clientAPIKey: "prod-client-key",
        productID: nil,
        enforcementActive: true
    )
    // The real timer could retry between two steps of this test on a busy Mac.
    let timers = FakeTimerScheduler()
    let store = LicensePricingStore(
        configuration: config,
        cache: cache,
        transport: transport,
        now: { clock.current },
        locale: { Locale(identifier: "de_DE") },
        scheduleTimer: { interval, handler in timers.schedule(interval: interval, handler: handler) }
    )

    // Layer 2: cached local currency renders immediately on launch.
    #expect(store.status == .initial)
    #expect(store.isOffline == false)
    #expect(store.priceLabel(for: .oneMac) == "12,99\u{00A0}€")
    #expect(store.priceLabel(for: .twentyMacs) == "129,99\u{00A0}€")

    // Layer 3: network failure keeps cached prices and raises offline state.
    let offlineTask = try #require(store.refresh())
    await offlineTask.value

    #expect(store.status == .offline)
    #expect(store.isOffline == true)
    #expect(store.priceLabel(for: .oneMac) == "12,99\u{00A0}€")
    #expect(cache.saveCount == 0)

    // Network recovery updates prices and clears offline indicator.
    transport.setHandler { request in
        httpResponse(
            for: request, status: 200,
            json: productOfferingJSON(
                currencyCode: "EUR", planCurrency: "EUR",
                oneMac: "14.99", threeMacs: "24.99", fiveMacs: "39.99", twentyMacs: "139.99"
            )
        )
    }
    clock.advance(by: 120)
    let onlineTask = try #require(store.refresh())
    await onlineTask.value

    #expect(store.status == .live)
    #expect(store.isOffline == false)
    #expect(store.priceLabel(for: .oneMac) == "14,99\u{00A0}€")
    #expect(cache.saveCount == 1)
    #expect(cache.stored?.fetchedAt == clock.current)
}

@MainActor @Test func storeOfflineWithEmptyCacheKeepsUSDFallbackAndShowsOffline() async throws {
    let cache = InMemoryLicensePricingCache()
    let transport = ScriptedTransport { _ in throw URLError(.timedOut) }
    let config = LicenseConfiguration(
        environment: .sandbox,
        clientAPIKey: "client-key",
        productID: nil,
        enforcementActive: true
    )
    let store = LicensePricingStore(
        configuration: config,
        cache: cache,
        transport: transport,
        locale: { Locale(identifier: "en_US") }
    )

    let task = try #require(store.refresh())
    await task.value

    #expect(store.isOffline == true)
    #expect(store.priceLabel(for: .oneMac) == "$13.99")
    #expect(store.priceLabel(for: .threeMacs) == "$24.99")
    #expect(store.priceLabel(for: .fiveMacs) == "$39.99")
    #expect(store.priceLabel(for: .twentyMacs) == "$139.99")
}

@MainActor @Test func storeIgnoresMismatchedCacheAndDoesNotReportOfflineOnServerErrorOrMissingKey() async throws {
    // Sandbox cache is ignored by a production configuration.
    let sandboxCache = InMemoryLicensePricingCache(stored: makePricingSnapshot(environment: .sandbox))
    let transport = ScriptedTransport { request in
        httpResponse(for: request, status: 500, json: #"{"error":"internal"}"#)
    }
    let prodConfig = LicenseConfiguration(
        environment: .production,
        clientAPIKey: "prod-key",
        productID: nil,
        enforcementActive: true
    )
    // The real timer could retry between two steps of this test on a busy Mac.
    let timers = FakeTimerScheduler()
    let prodStore = LicensePricingStore(
        configuration: prodConfig,
        cache: sandboxCache,
        transport: transport,
        locale: { Locale(identifier: "en_US") },
        scheduleTimer: { interval, handler in timers.schedule(interval: interval, handler: handler) }
    )
    #expect(prodStore.cachedPricing == nil)
    #expect(prodStore.priceLabel(for: .oneMac) == "$13.99")

    // HTTP 500 keeps USD fallback without misreporting offline.
    let serverErrorTask = try #require(prodStore.refresh())
    await serverErrorTask.value
    #expect(prodStore.isOffline == false)
    #expect(prodStore.status == .initial)
    #expect(prodStore.priceLabel(for: .oneMac) == "$13.99")

    // Offline followed by HTTP 500 clears the stale offline indicator because the server responded.
    transport.setHandler { _ in throw URLError(.notConnectedToInternet) }
    let offlineTask = try #require(prodStore.refresh())
    await offlineTask.value
    #expect(prodStore.isOffline == true)

    transport.setHandler { request in
        httpResponse(for: request, status: 500, json: #"{"error":"internal"}"#)
    }
    let recoveryErrorTask = try #require(prodStore.refresh())
    await recoveryErrorTask.value
    #expect(prodStore.isOffline == false)
    #expect(prodStore.status == .initial)

    // Missing API key performs no request.
    let noKeyConfig = LicenseConfiguration(
        environment: .sandbox,
        clientAPIKey: nil,
        productID: nil,
        enforcementActive: false
    )
    let noKeyStore = LicensePricingStore(
        configuration: noKeyConfig,
        cache: InMemoryLicensePricingCache(),
        transport: transport
    )
    #expect(noKeyStore.refresh() == nil)
    #expect(transport.requests.count == 3)
}

@MainActor @Test func storeDeduplicatesConcurrentRefreshesAndIgnoresCancellation() async throws {
    let gate = RequestGate()
    let transport = ScriptedTransport { _ in
        try await withCheckedThrowingContinuation { continuation in
            gate.continuation = continuation
            gate.onStarted?()
        }
    }
    let config = LicenseConfiguration(
        environment: .sandbox,
        clientAPIKey: "client-key",
        productID: nil,
        enforcementActive: true
    )
    let store = LicensePricingStore(
        configuration: config,
        cache: InMemoryLicensePricingCache(),
        transport: transport,
        locale: { Locale(identifier: "en_US") }
    )

    var firstTask: Task<Void, Never>?
    await withCheckedContinuation { started in
        gate.onStarted = { started.resume() }
        firstTask = store.refresh()
    }
    let secondTask = store.refresh()
    #expect(transport.requests.count == 1)
    #expect(firstTask == secondTask)

    // Cancelling the in-flight request must not mark the store offline.
    store.cancel()
    gate.continuation?.resume(throwing: URLError(.cancelled))
    await firstTask?.value
    #expect(store.isOffline == false)
    #expect(store.status == .initial)

    // Subsequent refresh succeeds cleanly after cancellation.
    transport.setHandler { request in
        httpResponse(for: request, status: 200, json: productOfferingJSON(twentyMacs: "499"))
    }
    let retryTask = try #require(store.refresh())
    await retryTask.value
    #expect(store.status == .live)
    #expect(store.cachedPricing?.currency == "AED")
}

@MainActor @Test func storeAutomaticallyRetriesWhileOfflineUntilReconnectedAndStopsOnCancel() async throws {
    let cache = InMemoryLicensePricingCache()
    let timers = FakeTimerScheduler()
    let transport = ScriptedTransport { _ in throw URLError(.notConnectedToInternet) }
    let config = LicenseConfiguration(
        environment: .sandbox,
        clientAPIKey: "client-key",
        productID: nil,
        enforcementActive: true
    )
    let store = LicensePricingStore(
        configuration: config,
        cache: cache,
        transport: transport,
        locale: { Locale(identifier: "en_US") },
        scheduleTimer: { interval, handler in timers.schedule(interval: interval, handler: handler) }
    )

    let initialTask = try #require(store.refresh())
    await initialTask.value
    #expect(store.isOffline == true)
    #expect(transport.requests.count == 1)
    let firstTimer = try #require(timers.activeHandle)
    #expect(firstTimer.interval == LicensePricingStore.offlineRetryInterval)

    // Reconnecting without a manual refresh call clears the offline indicator when the retry timer fires.
    transport.setHandler { request in
        httpResponse(for: request, status: 200, json: productOfferingJSON(twentyMacs: "499"))
    }
    firstTimer.fire()
    let retryTask = try #require(store.inFlightRefreshTask)
    await retryTask.value
    #expect(transport.requests.count == 2)
    #expect(store.status == .live)
    #expect(store.isOffline == false)
    #expect(store.priceLabel(for: .oneMac) == "AED\u{00A0}49.99")
    #expect(timers.activeHandle == nil)

    // Going offline again then cancelling invalidates the scheduled retry timer.
    transport.setHandler { _ in throw URLError(.notConnectedToInternet) }
    let secondOffline = try #require(store.refresh())
    await secondOffline.value
    #expect(store.isOffline == true)
    let secondTimer = try #require(timers.activeHandle)
    store.cancel()
    #expect(secondTimer.invalidated == true)
    #expect(timers.activeHandle == nil)
}

@MainActor @Test func userDefaultsCacheRoundTripsPricingSnapshot() {
    let key = "test.cachedLicensePricing.\(UUID().uuidString)"
    let defaults = UserDefaults.standard
    defer { defaults.removeObject(forKey: key) }

    let cache = UserDefaultsLicensePricingCache(defaults: defaults, key: key)
    #expect(cache.load() == nil)

    let snapshot = makePricingSnapshot(
        currency: "JPY",
        prices: [
            MiriLicensePlan.oneMac.rawValue: Decimal(2200),
            MiriLicensePlan.threeMacs.rawValue: Decimal(4000),
            MiriLicensePlan.fiveMacs.rawValue: Decimal(6500),
            MiriLicensePlan.twentyMacs.rawValue: Decimal(22000),
        ])
    cache.save(snapshot)
    #expect(cache.load() == snapshot)
}
