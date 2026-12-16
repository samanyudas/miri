import CryptoKit
import Foundation
import IOKit

/// Basic client-side validation for Miri license keys before pasting or hitting Kelviq.
public enum MiriLicenseKey {
    public static let requiredPrefix = "MIR"

    public static func normalized(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func hasValidPrefix(_ raw: String) -> Bool {
        normalized(raw).uppercased().hasPrefix(requiredPrefix)
    }
}

/// Target Kelviq API environment. Defaults to `.sandbox` unless `KELVIQ_ENV=production`.
public enum KelviqEnvironment: String, Codable, Equatable, Sendable {
    case sandbox
    case production

    private static func staticURL(_ raw: StaticString) -> URL {
        guard let url = URL(string: "\(raw)") else { preconditionFailure("Invalid static URL: \(raw)") }
        return url
    }

    public var apiBaseURL: URL {
        switch self {
        case .sandbox: Self.staticURL("https://sandboxapi.kelviq.com/api/v1")
        case .production: Self.staticURL("https://api.kelviq.com/api/v1")
        }
    }

    public var checkoutBaseURL: URL {
        switch self {
        case .sandbox: Self.staticURL("https://www.kelviq.com/sandbox/buy")
        case .production: Self.staticURL("https://www.kelviq.com/buy")
        }
    }

    public static func fromEnvironment(
        _ environment: [String: String] = ProcessInfo.processInfo.environment,
        fallback: String? = nil
    ) -> KelviqEnvironment {
        let raw = environment["KELVIQ_ENV"] ?? fallback
        if raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "production" {
            return .production
        }
        return .sandbox
    }
}

/// Published Miri lifetime license plans in Kelviq.
public enum MiriLicensePlan: String, CaseIterable, Codable, Equatable, Sendable {
    case oneMac = "miri-1-mac"
    case threeMacs = "miri-3-macs"
    case fiveMacs = "miri-5-macs"
    case twentyMacs = "miri-20-macs"

    public var usdPriceLabel: String {
        switch self {
        case .oneMac: "$13.99"
        case .threeMacs: "$24.99"
        case .fiveMacs: "$39.99"
        case .twentyMacs: "$139.99"
        }
    }
}

public enum KelviqCheckoutLinks {
    public static let sandboxProductID = "f7100fa2-a623-4e3e-a38d-4ba29e9ba11a"
    public static let productionProductID = "6c422dee-3d58-4055-bed4-bd5f48bc4f12"

    public static func checkoutURL(
        for plan: MiriLicensePlan,
        environment: KelviqEnvironment,
        productID: String? = nil
    ) -> URL? {
        let defaultID = environment == .production ? productionProductID : sandboxProductID
        let resolvedID = productID.flatMap { $0.isEmpty ? nil : $0 } ?? defaultID
        let base = environment.checkoutBaseURL.appending(path: resolvedID).appending(path: "")
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        // Passing only the selected plan hides the redundant plan picker and empty billing-period header.
        components.queryItems = [
            URLQueryItem(name: "enabled", value: plan.rawValue),
            URLQueryItem(name: "plan_identifier", value: plan.rawValue),
            URLQueryItem(name: "charge_period", value: "ONE_TIME"),
            URLQueryItem(name: "discounts_enabled", value: "false"),
        ]
        return components.url
    }
}

/// Reads this Mac's stable hardware UUID so copied license records cannot be reused on another Mac.
public enum DeviceIdentity {
    public static func hardwareUUID() -> String {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return "unknown-device" }
        defer { IOObjectRelease(service) }
        if let value = IORegistryEntryCreateCFProperty(service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String,
            !value.isEmpty
        {
            return value
        }
        return "unknown-device"
    }
}

public protocol LicenseStorage: Sendable {
    func load() -> StoredLicense?
    func save(_ license: StoredLicense?) throws
}

/// Stores the activated license in an AES-GCM sealed file bound to this Mac's hardware UUID (zero Keychain prompts).
public struct EncryptedFileLicenseStorage: LicenseStorage {
    public let fileURL: URL
    public let hardwareUUID: String
    public let salt: String

    public init(
        fileURL: URL,
        hardwareUUID: String,
        salt: String = LicenseConfiguration.defaultBundleIdentifier
    ) {
        self.fileURL = fileURL
        self.hardwareUUID = hardwareUUID
        self.salt = salt
    }

    private var symmetricKey: SymmetricKey {
        let material = Data("\(salt)|\(hardwareUUID)|miri-license-v1".utf8)  // Not interface text
        return SymmetricKey(data: SHA256.hash(data: material))
    }

    public func load() -> StoredLicense? {
        guard let sealedData = try? Data(contentsOf: fileURL),
            let box = try? AES.GCM.SealedBox(combined: sealedData),
            let plaintext = try? AES.GCM.open(box, using: symmetricKey)
        else { return nil }
        return try? JSONDecoder().decode(StoredLicense.self, from: plaintext)
    }

    public func save(_ license: StoredLicense?) throws {
        let fm = FileManager.default
        guard let license else {
            do {
                try fm.removeItem(at: fileURL)
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                return
            } catch let error as NSError where error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) {
                return
            }
            return
        }
        let plaintext = try JSONEncoder().encode(license)
        guard let sealed = try AES.GCM.seal(plaintext, using: symmetricKey).combined else {
            throw CocoaError(.fileWriteUnknown)
        }
        let directory = fileURL.deletingLastPathComponent()
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        try sealed.write(to: fileURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}

public protocol KelviqHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionKelviqTransport: KelviqHTTPTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw KelviqLicenseError.invalidResponse
        }
        return (data, http)
    }
}

public enum KelviqLicenseError: Error, LocalizedError, Equatable, Sendable {
    case missingAPIKey
    case emptyLicenseKey
    case invalidResponse
    case rejected(statusCode: Int, message: String)
    case network(String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            String(localized: "Kelviq client API key is not configured.")
        case .emptyLicenseKey:
            String(localized: "Enter a license key first.")
        case .invalidResponse:
            String(localized: "Kelviq returned an unexpected response.")
        case .rejected(_, let message):
            message
        case .network(let message):
            String(localized: "Could not reach Kelviq: \(message)")
        }
    }
}

public struct KelviqLicenseDetails: Codable, Equatable, Sendable {
    public struct PlanInfo: Codable, Equatable, Sendable {
        public let identifier: String
        public let name: String

        public init(identifier: String, name: String) {
            self.identifier = identifier
            self.name = name
        }
    }

    public struct CustomerInfo: Codable, Equatable, Sendable {
        public let customerId: String?
        public let name: String?
        public let email: String?

        public init(customerId: String? = nil, name: String? = nil, email: String? = nil) {
            self.customerId = customerId
            self.name = name
            self.email = email
        }
    }

    public let id: String
    public let licenseKey: String
    public let activatedOn: String?
    public let expiresOn: String?
    public let activationUsage: Int?
    public let activationLimit: Int?
    public let enabled: Bool
    public let customer: CustomerInfo?
    public let plan: PlanInfo?

    public init(
        id: String,
        licenseKey: String,
        activatedOn: String? = nil,
        expiresOn: String? = nil,
        activationUsage: Int? = nil,
        activationLimit: Int? = nil,
        enabled: Bool = true,
        customer: CustomerInfo? = nil,
        plan: PlanInfo? = nil
    ) {
        self.id = id
        self.licenseKey = licenseKey
        self.activatedOn = activatedOn
        self.expiresOn = expiresOn
        self.activationUsage = activationUsage
        self.activationLimit = activationLimit
        self.enabled = enabled
        self.customer = customer
        self.plan = plan
    }
}

public struct KelviqActivationResponse: Codable, Equatable, Sendable {
    public let instanceId: String
    public let activatedAt: String
    public let expiresOn: String?
    public let license: KelviqLicenseDetails
}

public struct KelviqValidationResponse: Codable, Equatable, Sendable {
    public let valid: Bool
    public let code: String
    public let detail: String?
    public let license: KelviqLicenseDetails?
}

public struct KelviqDeactivationResponse: Codable, Equatable, Sendable {
    public let message: String?
    public let deactivatedAt: String?
}

/// Activated license record persisted locally and bound to this Mac's hardware UUID.
public struct StoredLicense: Codable, Equatable, Sendable {
    public static let offlineLeaseDuration: TimeInterval = 14 * 86_400
    public static let refreshInterval: TimeInterval = 12 * 3_600
    public static let maxClockSkew: TimeInterval = 3_600

    public let licenseKey: String
    public let instanceId: String
    public let hardwareUUID: String
    public let planIdentifier: String?
    public let planName: String?
    public let customerEmail: String?
    public let activationUsage: Int?
    public let activationLimit: Int?
    public let activatedAt: String
    public let expiresOn: String?
    public let lastValidatedAt: Date
    public let environment: KelviqEnvironment

    public init(
        licenseKey: String,
        instanceId: String,
        hardwareUUID: String,
        planIdentifier: String?,
        planName: String?,
        customerEmail: String? = nil,
        activationUsage: Int?,
        activationLimit: Int?,
        activatedAt: String,
        expiresOn: String?,
        lastValidatedAt: Date,
        environment: KelviqEnvironment
    ) {
        self.licenseKey = licenseKey
        self.instanceId = instanceId
        self.hardwareUUID = hardwareUUID
        self.planIdentifier = planIdentifier
        self.planName = planName
        self.customerEmail = customerEmail
        self.activationUsage = activationUsage
        self.activationLimit = activationLimit
        self.activatedAt = activatedAt
        self.expiresOn = expiresOn
        self.lastValidatedAt = lastValidatedAt
        self.environment = environment
    }

    public init(
        activation: KelviqActivationResponse,
        hardwareUUID: String,
        environment: KelviqEnvironment,
        validatedAt: Date
    ) {
        self.init(
            licenseKey: activation.license.licenseKey,
            instanceId: activation.instanceId,
            hardwareUUID: hardwareUUID,
            details: activation.license,
            fallback: nil,
            activatedAt: activation.activatedAt,
            expiresOn: activation.expiresOn ?? activation.license.expiresOn,
            lastValidatedAt: validatedAt,
            environment: environment
        )
    }

    public func refreshed(
        with details: KelviqLicenseDetails?,
        hardwareUUID: String,
        validatedAt: Date
    ) -> StoredLicense {
        StoredLicense(
            licenseKey: licenseKey,
            instanceId: instanceId,
            hardwareUUID: hardwareUUID,
            details: details,
            fallback: self,
            activatedAt: activatedAt,
            expiresOn: details?.expiresOn ?? expiresOn,
            lastValidatedAt: validatedAt,
            environment: environment
        )
    }

    private init(
        licenseKey: String,
        instanceId: String,
        hardwareUUID: String,
        details: KelviqLicenseDetails?,
        fallback: StoredLicense?,
        activatedAt: String,
        expiresOn: String?,
        lastValidatedAt: Date,
        environment: KelviqEnvironment
    ) {
        self.init(
            licenseKey: licenseKey,
            instanceId: instanceId,
            hardwareUUID: hardwareUUID,
            planIdentifier: details?.plan?.identifier ?? fallback?.planIdentifier,
            planName: details?.plan?.name ?? fallback?.planName,
            customerEmail: details?.customer?.email ?? fallback?.customerEmail,
            activationUsage: details?.activationUsage ?? fallback?.activationUsage,
            activationLimit: details?.activationLimit ?? fallback?.activationLimit,
            activatedAt: activatedAt,
            expiresOn: expiresOn,
            lastValidatedAt: lastValidatedAt,
            environment: environment
        )
    }

    public func leaseDeadline(duration: TimeInterval = Self.offlineLeaseDuration) -> Date {
        lastValidatedAt.addingTimeInterval(duration)
    }

    public func nextRefreshDate(interval: TimeInterval = Self.refreshInterval) -> Date {
        lastValidatedAt.addingTimeInterval(interval)
    }

    public var maskedKey: String {
        let trimmed = licenseKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 8 else { return trimmed }
        return "\(trimmed.prefix(4))...\(trimmed.suffix(4))"
    }
}

/// Paid-only license access state with hardware-UUID binding and a bounded 14-day offline lease.
public enum LicenseAccessState: Equatable, Sendable {
    case licensed(StoredLicense)
    case leaseExpired(StoredLicense)
    case unlicensed

    public var isAllowedToRun: Bool {
        if case .licensed = self { return true }
        return false
    }

    public static func evaluate(
        license: StoredLicense?,
        currentHardwareUUID: String,
        expectedEnvironment: KelviqEnvironment? = nil,
        now: Date = Date(),
        offlineLeaseDuration: TimeInterval = StoredLicense.offlineLeaseDuration
    ) -> LicenseAccessState {
        guard let license else { return .unlicensed }
        if let expectedEnvironment, license.environment != expectedEnvironment {
            return .unlicensed
        }
        guard !currentHardwareUUID.isEmpty, license.hardwareUUID == currentHardwareUUID else {
            return .unlicensed
        }
        let elapsed = now.timeIntervalSince(license.lastValidatedAt)
        // Reject leases at or past 14 days (defeats permanent firewall blocking) or grossly backdated clocks.
        if elapsed >= offlineLeaseDuration || elapsed < -StoredLicense.maxClockSkew {
            return .leaseExpired(license)
        }
        return .licensed(license)
    }
}

/// Client for Kelviq's license activation, validation, and deactivation endpoints.
/// Uses a Client API Key, which Kelviq documents as safe for distributed desktop apps.
public struct KelviqLicenseClient: Sendable {
    public let environment: KelviqEnvironment
    public let clientAPIKey: String
    private let transport: any KelviqHTTPTransport

    public init(
        environment: KelviqEnvironment,
        clientAPIKey: String,
        transport: any KelviqHTTPTransport = URLSessionKelviqTransport()
    ) {
        self.environment = environment
        self.clientAPIKey = clientAPIKey
        self.transport = transport
    }

    public func activate(
        licenseKey: String,
        instanceName: String,
        metadata: [String: String] = [:]
    ) async throws -> KelviqActivationResponse {
        let trimmed = licenseKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw KelviqLicenseError.emptyLicenseKey }
        struct Body: Encodable {
            let licenseKey: String
            let instanceName: String
            let metadata: [String: String]
        }
        return try await post(
            path: "license/activate/",
            body: Body(licenseKey: trimmed, instanceName: instanceName, metadata: metadata)
        )
    }

    public func validate(licenseKey: String, instanceId: String) async throws -> KelviqValidationResponse {
        let trimmed = licenseKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw KelviqLicenseError.emptyLicenseKey }
        struct Body: Encodable {
            let licenseKey: String
            let instanceId: String
        }
        let (data, status) = try await postRaw(
            path: "license/validate/",
            body: Body(licenseKey: trimmed, instanceId: instanceId)
        )
        // Kelviq returns 404 with a structured { valid: false, code, detail } payload when a key/instance is invalid.
        if (200..<300).contains(status) || status == 404,
            let decoded = try? JSONDecoder().decode(KelviqValidationResponse.self, from: data)
        {
            return decoded
        }
        if (200..<300).contains(status) {
            throw KelviqLicenseError.invalidResponse
        }
        throw KelviqLicenseError.rejected(
            statusCode: status, message: Self.parseErrorMessage(from: data, status: status))
    }

    public func deactivate(licenseKey: String, instanceId: String) async throws -> KelviqDeactivationResponse {
        let trimmed = licenseKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw KelviqLicenseError.emptyLicenseKey }
        struct Body: Encodable {
            let licenseKey: String
            let instanceId: String
        }
        let (data, status) = try await postRaw(
            path: "license/deactivate/",
            body: Body(licenseKey: trimmed, instanceId: instanceId)
        )
        // Kelviq returns 404 when the instance is already deactivated or removed on the server.
        if status == 404 {
            return (try? JSONDecoder().decode(KelviqDeactivationResponse.self, from: data))
                ?? KelviqDeactivationResponse(message: nil, deactivatedAt: nil)
        }
        guard (200..<300).contains(status) else {
            throw KelviqLicenseError.rejected(
                statusCode: status, message: Self.parseErrorMessage(from: data, status: status))
        }
        do {
            return try JSONDecoder().decode(KelviqDeactivationResponse.self, from: data)
        } catch {
            throw KelviqLicenseError.invalidResponse
        }
    }

    private func post<Body: Encodable, Response: Decodable>(path: String, body: Body) async throws -> Response {
        let (data, status) = try await postRaw(path: path, body: body)
        guard (200..<300).contains(status) else {
            throw KelviqLicenseError.rejected(
                statusCode: status, message: Self.parseErrorMessage(from: data, status: status))
        }
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw KelviqLicenseError.invalidResponse
        }
    }

    private func postRaw<Body: Encodable>(path: String, body: Body) async throws -> (Data, Int) {
        let key = clientAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw KelviqLicenseError.missingAPIKey }
        let url = environment.apiBaseURL.appending(path: path)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")  // Not interface text
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")  // Not interface text
        request.setValue("application/json", forHTTPHeaderField: "Accept")  // Not interface text
        request.httpBody = try JSONEncoder().encode(body)
        do {
            let (data, http) = try await transport.send(request)
            return (data, http.statusCode)
        } catch let error as KelviqLicenseError {
            throw error
        } catch {
            throw KelviqLicenseError.network(error.localizedDescription)
        }
    }

    private static func parseErrorMessage(from data: Data, status: Int) -> String {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = object["error"] as? String, !error.isEmpty { return error }
            if let detail = object["detail"] as? String, !detail.isEmpty { return detail }
            if let message = object["message"] as? String, !message.isEmpty { return message }
            for (_, value) in object {
                if let list = value as? [String], let first = list.first, !first.isEmpty {
                    return first
                }
            }
        }
        return String(localized: "Request failed with status \(status).")
    }
}
