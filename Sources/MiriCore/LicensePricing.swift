import Foundation
import Observation

/// Last successful localized pricing snapshot returned by Kelviq for one environment and product.
public struct CachedLicensePricing: Codable, Equatable, Sendable {
    public let environment: KelviqEnvironment
    public let productID: String
    public let currency: String
    public let prices: [String: Decimal]
    public let fetchedAt: Date

    public init(
        environment: KelviqEnvironment,
        productID: String,
        currency: String,
        prices: [String: Decimal],
        fetchedAt: Date
    ) {
        self.environment = environment
        self.productID = productID
        self.currency = currency
        self.prices = prices
        self.fetchedAt = fetchedAt
    }

    public func amount(for plan: MiriLicensePlan) -> Decimal? {
        prices[plan.rawValue]
    }

    public var isComplete: Bool {
        guard Self.isValidCurrencyCode(currency) else { return false }
        for plan in MiriLicensePlan.allCases {
            guard let amount = prices[plan.rawValue], !amount.isNaN, amount > 0 else {
                return false
            }
        }
        return true
    }

    public static func isValidCurrencyCode(_ code: String) -> Bool {
        code.count == 3 && code.unicodeScalars.allSatisfy { $0.value >= 65 && $0.value <= 90 }
    }

    /// Formats a localized currency amount using the active locale, omitting `.00` on whole amounts.
    public static func formatPrice(
        _ amount: Decimal,
        currencyCode: String,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        var input = amount
        var rounded = Decimal()
        NSDecimalRound(&rounded, &input, 0, .plain)
        let style = Decimal.FormatStyle.Currency(code: currencyCode, locale: locale)
        if amount == rounded {
            return amount.formatted(style.precision(.fractionLength(0)))
        }
        return amount.formatted(style)
    }
}

@MainActor public protocol LicensePricingCache {
    func load() -> CachedLicensePricing?
    func save(_ pricing: CachedLicensePricing)
}

@MainActor public struct UserDefaultsLicensePricingCache: LicensePricingCache {
    public static let defaultKey = "cachedLicensePricing"

    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = Self.defaultKey) {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> CachedLicensePricing? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(CachedLicensePricing.self, from: data)
    }

    public func save(_ pricing: CachedLicensePricing) {
        guard let data = try? JSONEncoder().encode(pricing) else { return }
        defaults.set(data, forKey: key)
    }
}

enum LicensePricingFetchError: Error, Equatable {
    case missingAPIKey
    case network
    case rejected(statusCode: Int)
    case invalidResponse
}

enum KelviqProductOfferingClient {
    static let requestTimeout: TimeInterval = 10

    static func resolvedProductID(for environment: KelviqEnvironment, override productID: String?) -> String {
        let defaultID =
            environment == .production
            ? KelviqCheckoutLinks.productionProductID
            : KelviqCheckoutLinks.sandboxProductID
        let trimmed = productID?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.flatMap { $0.isEmpty ? nil : $0 } ?? defaultID
    }

    static func offeringURL(environment: KelviqEnvironment, productID: String? = nil) -> URL {
        let resolvedID = resolvedProductID(for: environment, override: productID)
        let base = environment.apiBaseURL
            .appending(path: "monetization/product-offering")
            .appending(path: resolvedID)
            .appending(path: "")
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            return base
        }
        components.queryItems = [
            URLQueryItem(name: "billing_periods_enabled", value: "ONE_TIME")
        ]
        return components.url ?? base
    }

    static func fetch(
        environment: KelviqEnvironment,
        productID: String?,
        clientAPIKey: String,
        transport: any KelviqHTTPTransport,
        now: @Sendable () -> Date
    ) async throws -> CachedLicensePricing {
        let key = clientAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw LicensePricingFetchError.missingAPIKey }
        let resolvedID = resolvedProductID(for: environment, override: productID)
        let url = offeringURL(environment: environment, productID: resolvedID)
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = requestTimeout
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")  // Not interface text
        request.setValue("application/json", forHTTPHeaderField: "Accept")  // Not interface text

        let data: Data
        let http: HTTPURLResponse
        do {
            (data, http) = try await transport.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw LicensePricingFetchError.network
        }

        guard (200..<300).contains(http.statusCode) else {
            throw LicensePricingFetchError.rejected(statusCode: http.statusCode)
        }
        return try parseOffering(
            data: data,
            environment: environment,
            productID: resolvedID,
            fetchedAt: now()
        )
    }

    static func parseOffering(
        data: Data,
        environment: KelviqEnvironment,
        productID: String,
        fetchedAt: Date
    ) throws -> CachedLicensePricing {
        let decoded: OfferingResponse
        do {
            decoded = try JSONDecoder().decode(OfferingResponse.self, from: data)
        } catch {
            throw LicensePricingFetchError.invalidResponse
        }

        let topCurrency = normalizedCurrencyCode(decoded.currencyCode)
        var resolvedCurrency: String?
        var prices: [String: Decimal] = [:]

        for plan in decoded.plans {
            guard plan.enabled != false, plan.price?.enabled != false else { continue }
            guard let miriPlan = MiriLicensePlan(rawValue: plan.identifier) else { continue }
            guard prices[miriPlan.rawValue] == nil else { continue }
            guard
                let charge = plan.price?.charges?.first(where: {
                    $0.chargePeriod?.uppercased() == "ONE_TIME"
                }),
                let amount = charge.priceData?.amount,
                !amount.isNaN,
                amount > 0
            else {
                continue
            }
            guard let planCurrency = normalizedCurrencyCode(plan.price?.currency) ?? topCurrency else {
                continue
            }
            if let existing = resolvedCurrency, existing != planCurrency {
                throw LicensePricingFetchError.invalidResponse
            }
            resolvedCurrency = planCurrency
            prices[miriPlan.rawValue] = amount
        }

        guard let currency = resolvedCurrency else {
            throw LicensePricingFetchError.invalidResponse
        }
        let snapshot = CachedLicensePricing(
            environment: environment,
            productID: productID,
            currency: currency,
            prices: prices,
            fetchedAt: fetchedAt
        )
        guard snapshot.isComplete else {
            throw LicensePricingFetchError.invalidResponse
        }
        return snapshot
    }

    private static func normalizedCurrencyCode(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
            CachedLicensePricing.isValidCurrencyCode(trimmed)
        else { return nil }
        return trimmed
    }

    private struct OfferingResponse: Decodable {
        struct Plan: Decodable {
            struct Price: Decodable {
                struct Charge: Decodable {
                    struct PriceData: Decodable {
                        let amount: Decimal?
                    }

                    let chargePeriod: String?
                    let priceData: PriceData?
                }

                let currency: String?
                let enabled: Bool?
                let charges: [Charge]?
            }

            let identifier: String
            let enabled: Bool?
            let price: Price?
        }

        let currencyCode: String?
        let plans: [Plan]
    }
}

public enum LicensePricingStatus: Equatable, Sendable {
    case initial
    case live
    case offline
}

@MainActor private final class PricingRetryTimer: LicenseTimerHandle {
    private var timer: Timer?

    init(interval: TimeInterval, handler: @escaping @MainActor () -> Void) {
        let timer = Timer(timeInterval: interval, repeats: false) { _ in
            MainActor.assumeIsolated { handler() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func invalidate() {
        timer?.invalidate()
        timer = nil
    }
}

/// Fetches and caches localized Kelviq pricing for the license sheet with bundled USD fallback.
@MainActor @Observable public final class LicensePricingStore {
    public static let offlineRetryInterval: TimeInterval = 5

    public let configuration: LicenseConfiguration
    public private(set) var cachedPricing: CachedLicensePricing?
    public private(set) var status: LicensePricingStatus = .initial

    @ObservationIgnored private let cache: any LicensePricingCache
    @ObservationIgnored private let transport: any KelviqHTTPTransport
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let locale: @Sendable () -> Locale
    @ObservationIgnored private let scheduleTimer:
        @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> any LicenseTimerHandle
    @ObservationIgnored private var inFlightTask: Task<Void, Never>?
    @ObservationIgnored private var retryTimer: (any LicenseTimerHandle)?
    @ObservationIgnored private var refreshGeneration = 0

    public convenience init(
        configuration: LicenseConfiguration,
        cache: any LicensePricingCache = UserDefaultsLicensePricingCache()
    ) {
        self.init(
            configuration: configuration,
            cache: cache,
            transport: URLSessionKelviqTransport(),
            now: Date.init,
            locale: { Locale.autoupdatingCurrent },
            scheduleTimer: nil
        )
    }

    init(
        configuration: LicenseConfiguration,
        cache: any LicensePricingCache,
        transport: any KelviqHTTPTransport,
        now: @escaping @Sendable () -> Date = Date.init,
        locale: @escaping @Sendable () -> Locale = { Locale.autoupdatingCurrent },
        scheduleTimer: (@MainActor (TimeInterval, @escaping @MainActor () -> Void) -> any LicenseTimerHandle)? = nil
    ) {
        self.configuration = configuration
        self.cache = cache
        self.transport = transport
        self.now = now
        self.locale = locale
        self.scheduleTimer =
            scheduleTimer ?? { interval, handler in
                PricingRetryTimer(interval: interval, handler: handler)
            }

        let resolvedProductID = KelviqProductOfferingClient.resolvedProductID(
            for: configuration.environment,
            override: configuration.productID
        )
        if let loaded = cache.load(),
            loaded.environment == configuration.environment,
            loaded.productID == resolvedProductID,
            loaded.isComplete
        {
            self.cachedPricing = loaded
        } else {
            self.cachedPricing = nil
        }
    }

    isolated deinit {
        cancel()
    }

    public var isOffline: Bool { status == .offline }

    var inFlightRefreshTask: Task<Void, Never>? { inFlightTask }

    public func priceLabel(for plan: MiriLicensePlan) -> String {
        if let cached = cachedPricing, let amount = cached.amount(for: plan) {
            return CachedLicensePricing.formatPrice(
                amount,
                currencyCode: cached.currency,
                locale: locale()
            )
        }
        return plan.usdPriceLabel
    }

    @discardableResult
    public func refresh() -> Task<Void, Never>? {
        if let existing = inFlightTask {
            return existing
        }
        guard let apiKey = configuration.clientAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines),
            !apiKey.isEmpty
        else {
            return nil
        }
        refreshGeneration &+= 1
        let generation = refreshGeneration
        retryTimer?.invalidate()
        retryTimer = nil
        let environment = configuration.environment
        let productID = configuration.productID
        let transport = self.transport
        let now = self.now
        let task = Task<Void, Never> { @MainActor [weak self] in
            defer {
                if let self, self.refreshGeneration == generation {
                    self.inFlightTask = nil
                }
            }
            do {
                let fetched = try await KelviqProductOfferingClient.fetch(
                    environment: environment,
                    productID: productID,
                    clientAPIKey: apiKey,
                    transport: transport,
                    now: now
                )
                guard let self, !Task.isCancelled, self.refreshGeneration == generation else { return }
                self.cachedPricing = fetched
                self.cache.save(fetched)
                self.status = .live
            } catch is CancellationError {
                return
            } catch LicensePricingFetchError.network {
                guard let self, !Task.isCancelled, self.refreshGeneration == generation else { return }
                self.status = .offline
                self.scheduleOfflineRetry(generation: generation)
            } catch {
                guard let self, !Task.isCancelled, self.refreshGeneration == generation else { return }
                // The server responded with an HTTP or parse error, so do not leave a stale offline note.
                if self.status == .offline {
                    self.status = .initial
                }
            }
        }
        inFlightTask = task
        return task
    }

    public func cancel() {
        refreshGeneration &+= 1
        retryTimer?.invalidate()
        retryTimer = nil
        inFlightTask?.cancel()
        inFlightTask = nil
    }

    private func scheduleOfflineRetry(generation: Int) {
        retryTimer?.invalidate()
        retryTimer = scheduleTimer(Self.offlineRetryInterval) { [weak self] in
            guard let self, self.refreshGeneration == generation, self.isOffline else { return }
            self.retryTimer = nil
            self.refresh()
        }
    }
}
