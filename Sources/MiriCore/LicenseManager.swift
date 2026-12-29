import Foundation
import Observation

public enum LicenseGateState: Equatable, Sendable {
    case allowed
    case blocked
}

public struct LicenseNotice: Equatable, Sendable {
    public enum Severity: Equatable, Sendable {
        case success
        case info
        case warning
        case error
    }

    public let severity: Severity
    public let title: String
    public let detail: String

    public init(severity: Severity, title: String, detail: String) {
        self.severity = severity
        self.title = title
        self.detail = detail
    }
}

public struct LicenseConfiguration: Equatable, Sendable {
    public let environment: KelviqEnvironment
    public let clientAPIKey: String?
    public let productID: String?
    public let enforcementActive: Bool

    public init(
        environment: KelviqEnvironment,
        clientAPIKey: String?,
        productID: String?,
        enforcementActive: Bool
    ) {
        self.environment = environment
        self.clientAPIKey = clientAPIKey
        self.productID = productID
        self.enforcementActive = enforcementActive
    }

    public static func resolve(
        bundleIdentifier: String?,
        infoDictionary: [String: Any],
        processEnvironment: [String: String] = ProcessInfo.processInfo.environment
    ) -> LicenseConfiguration {
        let identifier = bundleIdentifier ?? AppIdentity.releaseBundleID
        let isDeveloperBuild = identifier == AppIdentity.developerBundleID
        let plistEnvironment = infoDictionary["KelviqEnvironment"] as? String
        let environment: KelviqEnvironment
        let clientAPIKey: String?
        let productID: String?
        if isDeveloperBuild {
            environment = KelviqEnvironment.fromEnvironment(processEnvironment, fallback: plistEnvironment)
            clientAPIKey =
                processEnvironment["KELVIQ_CLIENT_API_KEY"]
                ?? (infoDictionary["KelviqClientAPIKey"] as? String)
            productID =
                processEnvironment["KELVIQ_PRODUCT_ID"]
                ?? (infoDictionary["KelviqProductID"] as? String)
        } else {
            environment = KelviqEnvironment.fromEnvironment(
                [:], fallback: plistEnvironment ?? KelviqEnvironment.production.rawValue)
            clientAPIKey = infoDictionary["KelviqClientAPIKey"] as? String
            productID = infoDictionary["KelviqProductID"] as? String
        }
        let skipLicense = isDeveloperBuild && processEnvironment["MIRI_SKIP_LICENSE"] == "1"
        let isDevWithoutKey = isDeveloperBuild && (clientAPIKey?.isEmpty ?? true)
        let enforcementActive = !skipLicense && !isDevWithoutKey
        return LicenseConfiguration(
            environment: environment,
            clientAPIKey: clientAPIKey,
            productID: productID,
            enforcementActive: enforcementActive
        )
    }
}

@MainActor public protocol RevokedLicenseStore {
    func loadRevokedInstanceID() -> String?
    func saveRevokedInstanceID(_ instanceID: String?)
}

@MainActor public struct UserDefaultsRevokedLicenseStore: RevokedLicenseStore {
    public static let defaultKey = "revokedLicenseInstanceID"

    private let key: String
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard, key: String = Self.defaultKey) {
        self.defaults = defaults
        self.key = key
    }

    public func loadRevokedInstanceID() -> String? {
        defaults.string(forKey: key)
    }

    public func saveRevokedInstanceID(_ instanceID: String?) {
        if let instanceID {
            defaults.set(instanceID, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}

@MainActor protocol LicenseTimerHandle: AnyObject {
    func invalidate()
}

@MainActor private final class RunLoopLicenseTimer: LicenseTimerHandle {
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

/// Manages local license storage, Kelviq activation/validation/deactivation, 14-day offline leases, and gate transitions.
@MainActor @Observable public final class LicenseManager {
    public let configuration: LicenseConfiguration
    public private(set) var storedLicense: StoredLicense?
    public private(set) var isBusy = false
    public private(set) var cleanupPending = false
    public private(set) var notice: LicenseNotice?
    public private(set) var gateState: LicenseGateState
    @ObservationIgnored public var onGateChange: ((LicenseGateState) -> Void)?

    @ObservationIgnored private let storage: any LicenseStorage
    @ObservationIgnored private let revokedStore: any RevokedLicenseStore
    @ObservationIgnored private let hardwareUUID: String
    @ObservationIgnored private let transport: any KelviqHTTPTransport
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let appVersion: String
    @ObservationIgnored private let osVersion: String
    @ObservationIgnored private let instanceName: @Sendable () -> String
    @ObservationIgnored private let notificationCenter: NotificationCenter
    @ObservationIgnored private let scheduleTimer:
        @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> any LicenseTimerHandle

    @ObservationIgnored private var revokedInstanceID: String?
    @ObservationIgnored private var pendingUnsavedLicenses: [String: StoredLicense] = [:]
    @ObservationIgnored private var leaseTimer: (any LicenseTimerHandle)?
    @ObservationIgnored private var clockObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var backgroundValidationTask: Task<Void, Never>?
    @ObservationIgnored private var backgroundValidationGeneration: Int?
    @ObservationIgnored private var operationGeneration = 0

    public convenience init(
        configuration: LicenseConfiguration,
        storage: any LicenseStorage,
        revokedStore: any RevokedLicenseStore = UserDefaultsRevokedLicenseStore(),
        hardwareUUID: String = DeviceIdentity.hardwareUUID(),
        appVersion: String
    ) {
        self.init(
            configuration: configuration,
            storage: storage,
            revokedStore: revokedStore,
            hardwareUUID: hardwareUUID,
            transport: URLSessionKelviqTransport(),
            now: Date.init,
            appVersion: appVersion,
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            // Not interface text
            instanceName: { Host.current().localizedName ?? "Mac" },
            notificationCenter: .default,
            scheduleTimer: nil)
    }

    init(
        configuration: LicenseConfiguration,
        storage: any LicenseStorage,
        revokedStore: any RevokedLicenseStore = UserDefaultsRevokedLicenseStore(),
        hardwareUUID: String = DeviceIdentity.hardwareUUID(),
        transport: any KelviqHTTPTransport = URLSessionKelviqTransport(),
        now: @escaping @Sendable () -> Date = Date.init,
        appVersion: String,
        osVersion: String = ProcessInfo.processInfo.operatingSystemVersionString,
        // Not interface text
        instanceName: @escaping @Sendable () -> String = { Host.current().localizedName ?? "Mac" },
        notificationCenter: NotificationCenter = .default,
        scheduleTimer: (@MainActor (TimeInterval, @escaping @MainActor () -> Void) -> any LicenseTimerHandle)? = nil
    ) {
        self.configuration = configuration
        self.storage = storage
        self.revokedStore = revokedStore
        self.hardwareUUID = hardwareUUID
        self.transport = transport
        self.now = now
        self.appVersion = appVersion
        self.osVersion = osVersion
        self.instanceName = instanceName
        self.notificationCenter = notificationCenter
        self.scheduleTimer =
            scheduleTimer ?? { interval, handler in
                RunLoopLicenseTimer(interval: interval, handler: handler)
            }

        let loadedLicense = storage.load()
        let savedRevokedID = revokedStore.loadRevokedInstanceID()
        let resolvedLicense: StoredLicense?
        let resolvedRevokedID: String?
        let resolvedCleanupPending: Bool
        if let savedRevokedID, loadedLicense == nil || loadedLicense?.instanceId == savedRevokedID {
            if (try? storage.save(nil)) != nil {
                resolvedLicense = nil
                resolvedRevokedID = nil
                resolvedCleanupPending = false
                revokedStore.saveRevokedInstanceID(nil)
            } else {
                resolvedLicense = loadedLicense
                resolvedRevokedID = savedRevokedID
                resolvedCleanupPending = true
            }
        } else {
            resolvedLicense = loadedLicense
            resolvedRevokedID = nil
            resolvedCleanupPending = false
            if savedRevokedID != nil {
                revokedStore.saveRevokedInstanceID(nil)
            }
        }
        storedLicense = resolvedLicense
        revokedInstanceID = resolvedRevokedID
        cleanupPending = resolvedCleanupPending
        let initialAccess = LicenseAccessState.evaluate(
            license: resolvedLicense,
            currentHardwareUUID: hardwareUUID,
            expectedEnvironment: configuration.environment,
            now: now()
        )
        gateState =
            Self.computeIsBlockingStart(
                enforcementActive: configuration.enforcementActive,
                cleanupPending: resolvedCleanupPending,
                storedLicense: resolvedLicense,
                revokedInstanceID: resolvedRevokedID,
                accessState: initialAccess
            ) ? .blocked : .allowed
    }

    isolated deinit {
        stopMonitoring()
    }

    public var environment: KelviqEnvironment { configuration.environment }

    public var accessState: LicenseAccessState {
        // Touch `gateState` so SwiftUI observers re-evaluate after wall-clock lease reconciliation.
        _ = gateState
        return evaluateAccessState()
    }

    public var isBlockingStart: Bool {
        _ = gateState
        return evaluateBlockingStart()
    }

    public func checkoutURL(for plan: MiriLicensePlan) -> URL? {
        KelviqCheckoutLinks.checkoutURL(
            for: plan,
            environment: configuration.environment,
            productID: configuration.productID
        )
    }

    @discardableResult
    public func startMonitoring() -> Task<Void, Never>? {
        if configuration.enforcementActive {
            if clockObserver == nil {
                clockObserver = notificationCenter.addObserver(
                    forName: .NSSystemClockDidChange, object: nil, queue: .main
                ) { [weak self] _ in
                    MainActor.assumeIsolated { _ = self?.checkLease() }
                }
            }
            scheduleNextCheck()
        }
        if let current = storedLicense,
            !cleanupPending,
            current.instanceId != revokedInstanceID,
            current.environment == configuration.environment,
            hasClientAPIKey
        {
            return launchBackgroundValidation()
        }
        return nil
    }

    public func stopMonitoring() {
        leaseTimer?.invalidate()
        leaseTimer = nil
        backgroundValidationTask?.cancel()
        backgroundValidationTask = nil
        if let clockObserver {
            notificationCenter.removeObserver(clockObserver)
            self.clockObserver = nil
        }
    }

    @discardableResult
    public func checkLease() -> Task<Void, Never>? {
        guard configuration.enforcementActive else { return nil }
        if evaluateBlockingStart() {
            reconcileGate()
            return nil
        }
        reconcileGate()
        var refreshTask: Task<Void, Never>?
        if let current = storedLicense,
            current.environment == configuration.environment,
            hasClientAPIKey,
            !isBusy,
            backgroundValidationGeneration != operationGeneration,
            now().timeIntervalSince(current.lastValidatedAt) >= StoredLicense.refreshInterval
        {
            refreshTask = launchBackgroundValidation()
        }
        scheduleNextCheck()
        return refreshTask
    }

    /// Reconciles `gateState` against live clock/license state and notifies `onGateChange` only on transitions.
    @discardableResult
    public func reconcileGate() -> Bool {
        let next: LicenseGateState = evaluateBlockingStart() ? .blocked : .allowed
        if next == .blocked {
            leaseTimer?.invalidate()
            leaseTimer = nil
        }
        guard next != gateState else { return false }
        gateState = next
        onGateChange?(next)
        return true
    }

    public func activate(key: String) async {
        guard !isBusy else { return }
        operationGeneration += 1
        isBusy = true
        notice = nil
        defer { isBusy = false }
        let normalizedKey = MiriLicenseKey.normalized(key).uppercased()
        let pendingKey = "\(configuration.environment.rawValue)|\(normalizedKey)"  // Not interface text
        do {
            let saved: StoredLicense
            if let pending = pendingUnsavedLicenses[pendingKey] {
                saved = pending
            } else {
                let client = try makeClient()
                let response = try await client.activate(
                    licenseKey: key,
                    instanceName: instanceName(),
                    metadata: [
                        "app": "Miri",  // Not interface text
                        "version": appVersion,
                        "os": osVersion,
                    ]
                )
                saved = StoredLicense(
                    activation: response,
                    hardwareUUID: hardwareUUID,
                    environment: configuration.environment,
                    validatedAt: now()
                )
                pendingUnsavedLicenses[pendingKey] = saved
            }
            try saveStoredLicense(saved)
            pendingUnsavedLicenses.removeValue(forKey: pendingKey)
            revokedInstanceID = nil
            revokedStore.saveRevokedInstanceID(nil)
            cleanupPending = false
            notice = nil
            reconcileGate()
            scheduleNextCheck()
        } catch let error as KelviqLicenseError {
            notice = Self.activationErrorNotice(for: error)
        } catch {
            notice = LicenseNotice(
                severity: .error,
                title: String(localized: "Could not activate license"),
                detail: error.localizedDescription
            )
        }
    }

    public func validate(silentOnNetworkError: Bool = false) async {
        guard let current = storedLicense,
            !cleanupPending,
            current.instanceId != revokedInstanceID,
            current.environment == configuration.environment
        else { return }
        if silentOnNetworkError {
            guard !isBusy, backgroundValidationGeneration != operationGeneration else { return }
            backgroundValidationGeneration = operationGeneration
        } else {
            guard !isBusy else { return }
            operationGeneration += 1
            isBusy = true
            notice = nil
        }
        let generation = operationGeneration
        defer {
            if silentOnNetworkError {
                if backgroundValidationGeneration == generation {
                    backgroundValidationGeneration = nil
                }
            } else {
                isBusy = false
            }
        }
        do {
            let client = try makeClient()
            let result = try await client.validate(licenseKey: current.licenseKey, instanceId: current.instanceId)
            guard !Task.isCancelled, generation == operationGeneration, storedLicense?.instanceId == current.instanceId
            else { return }
            if result.valid {
                let updated = current.refreshed(
                    with: result.license,
                    hardwareUUID: hardwareUUID,
                    validatedAt: now()
                )
                try saveStoredLicense(updated)
                if !silentOnNetworkError {
                    notice = LicenseNotice(
                        severity: .success,
                        title: String(localized: "License verified"),
                        detail: result.detail ?? String(localized: "Your license is active on this Mac.")
                    )
                }
                reconcileGate()
                scheduleNextCheck()
            } else {
                markRevokedAndClearLocal(instanceId: current.instanceId)
                notice = LicenseNotice(
                    severity: .warning,
                    title: String(localized: "License is no longer valid"),
                    detail: result.detail
                        ?? String(localized: "Enter another license key or contact support (code: \(result.code)).")
                )
                reconcileGate()
                scheduleNextCheck()
            }
        } catch let error as KelviqLicenseError {
            guard !Task.isCancelled, generation == operationGeneration, storedLicense?.instanceId == current.instanceId
            else { return }
            if case .network = error, silentOnNetworkError { return }
            notice = LicenseNotice(
                severity: .warning,
                title: String(localized: "Could not verify license"),
                detail: error.localizedDescription
            )
        } catch {
            guard !Task.isCancelled, generation == operationGeneration, storedLicense?.instanceId == current.instanceId
            else { return }
            notice = LicenseNotice(
                severity: .warning,
                title: String(localized: "Could not verify license"),
                detail: error.localizedDescription
            )
        }
    }

    public func deactivate() async {
        guard !isBusy, let current = storedLicense else { return }
        operationGeneration += 1
        isBusy = true
        notice = nil
        defer { isBusy = false }
        do {
            let client = try makeClient()
            _ = try await client.deactivate(licenseKey: current.licenseKey, instanceId: current.instanceId)
            if let cleanupError = markRevokedAndClearLocal(instanceId: current.instanceId) {
                throw cleanupError
            }
            notice = LicenseNotice(
                severity: .info,
                title: String(localized: "License deactivated on this Mac"),
                detail: String(localized: "This activation slot is now free to use on another Mac.")
            )
            reconcileGate()
            scheduleNextCheck()
        } catch {
            notice = LicenseNotice(
                severity: .error,
                title: String(localized: "Deactivation failed"),
                detail: error.localizedDescription
            )
            reconcileGate()
            scheduleNextCheck()
        }
    }

    public func retryCleanup() {
        guard !isBusy else { return }
        operationGeneration += 1
        do {
            try saveStoredLicense(nil)
            revokedInstanceID = nil
            revokedStore.saveRevokedInstanceID(nil)
            cleanupPending = false
            notice = nil
            reconcileGate()
            scheduleNextCheck()
        } catch {
            notice = LicenseNotice(
                severity: .error,
                title: String(localized: "Could not clear saved license"),
                detail: String(
                    localized: "Miri could not remove the old license file from this Mac. \(error.localizedDescription)"
                )
            )
        }
    }

    private var hasClientAPIKey: Bool {
        !(configuration.clientAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    private func makeClient() throws -> KelviqLicenseClient {
        guard let apiKey = configuration.clientAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines),
            !apiKey.isEmpty
        else {
            throw KelviqLicenseError.missingAPIKey
        }
        return KelviqLicenseClient(
            environment: configuration.environment,
            clientAPIKey: apiKey,
            transport: transport
        )
    }

    private func evaluateAccessState() -> LicenseAccessState {
        LicenseAccessState.evaluate(
            license: storedLicense,
            currentHardwareUUID: hardwareUUID,
            expectedEnvironment: configuration.environment,
            now: now()
        )
    }

    private func evaluateBlockingStart() -> Bool {
        Self.computeIsBlockingStart(
            enforcementActive: configuration.enforcementActive,
            cleanupPending: cleanupPending,
            storedLicense: storedLicense,
            revokedInstanceID: revokedInstanceID,
            accessState: evaluateAccessState()
        )
    }

    private static func computeIsBlockingStart(
        enforcementActive: Bool,
        cleanupPending: Bool,
        storedLicense: StoredLicense?,
        revokedInstanceID: String?,
        accessState: LicenseAccessState
    ) -> Bool {
        let isRevoked = storedLicense != nil && storedLicense?.instanceId == revokedInstanceID
        return enforcementActive && (cleanupPending || isRevoked || !accessState.isAllowedToRun)
    }

    private func launchBackgroundValidation() -> Task<Void, Never> {
        let task = Task<Void, Never> { [weak self] in
            await self?.validate(silentOnNetworkError: true)
        }
        backgroundValidationTask = task
        return task
    }

    private func scheduleNextCheck() {
        leaseTimer?.invalidate()
        leaseTimer = nil
        guard configuration.enforcementActive,
            let current = storedLicense,
            current.environment == configuration.environment,
            !evaluateBlockingStart()
        else { return }
        let currentTime = now()
        let deadline = current.leaseDeadline()
        let nextRefresh = current.nextRefreshDate()
        let maxRetry = currentTime.addingTimeInterval(StoredLicense.refreshInterval)
        let nextAttempt = currentTime >= nextRefresh ? maxRetry : min(nextRefresh, maxRetry)
        let target = min(deadline, nextAttempt)
        let interval = max(1, target.timeIntervalSince(currentTime))
        leaseTimer = scheduleTimer(interval) { [weak self] in
            _ = self?.checkLease()
        }
    }

    @discardableResult
    private func markRevokedAndClearLocal(instanceId: String) -> Error? {
        revokedInstanceID = instanceId
        revokedStore.saveRevokedInstanceID(instanceId)
        do {
            try saveStoredLicense(nil)
            revokedInstanceID = nil
            revokedStore.saveRevokedInstanceID(nil)
            cleanupPending = false
            return nil
        } catch {
            cleanupPending = true
            return error
        }
    }

    private func saveStoredLicense(_ license: StoredLicense?) throws {
        try storage.save(license)
        storedLicense = license
    }

    private static func activationErrorNotice(for error: KelviqLicenseError) -> LicenseNotice {
        switch error {
        case .rejected(let statusCode, let message):
            if message.localizedCaseInsensitiveContains("limit") {
                return LicenseNotice(
                    severity: .error,
                    title: String(localized: "Activation limit reached"),
                    detail: String(localized: "Deactivate Miri on another Mac, then try again.")
                )
            }
            if statusCode == 404 || message.localizedCaseInsensitiveContains("not found") {  // Not interface text
                return LicenseNotice(
                    severity: .error,
                    title: String(localized: "License key not found"),
                    detail: String(localized: "Check the key and try again.")
                )
            }
            return LicenseNotice(
                severity: .error,
                title: String(localized: "Could not activate license"),
                detail: message
            )
        case .network:
            return LicenseNotice(
                severity: .error,
                title: String(localized: "Could not reach the license server"),
                detail: String(localized: "Check your internet connection and try again.")
            )
        default:
            return LicenseNotice(
                severity: .error,
                title: String(localized: "Could not activate license"),
                detail: error.localizedDescription
            )
        }
    }
}
