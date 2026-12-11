import Foundation
import Testing

@testable import MiriCore

private final class MockKelviqTransport: KelviqHTTPTransport, @unchecked Sendable {
    var recordedRequests: [URLRequest] = []
    var nextStatusCode: Int = 200
    var nextBody: Data = Data()
    var nextError: Error?

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        recordedRequests.append(request)
        if let nextError { throw nextError }
        let response = HTTPURLResponse(
            url: request.url!, statusCode: nextStatusCode, httpVersion: nil, headerFields: nil)!
        return (nextBody, response)
    }
}

@Test func environmentDefaultsToSandboxUnlessProduction() {
    #expect(KelviqEnvironment.fromEnvironment([:]) == .sandbox)
    #expect(KelviqEnvironment.fromEnvironment(["KELVIQ_ENV": "sandbox"]) == .sandbox)
    #expect(KelviqEnvironment.fromEnvironment(["KELVIQ_ENV": "production"]) == .production)
    #expect(KelviqEnvironment.fromEnvironment([:], fallback: "production") == .production)
}

@Test func checkoutLinkBuildsSandboxAndProductionStaticURLs() {
    let sandbox = KelviqCheckoutLinks.checkoutURL(for: .threeMacs, environment: .sandbox)?.absoluteString ?? ""
    #expect(sandbox.contains("https://www.kelviq.com/sandbox/buy/\(KelviqCheckoutLinks.sandboxProductID)/"))
    #expect(sandbox.contains("enabled=miri-3-macs"))
    #expect(sandbox.contains("plan_identifier=miri-3-macs"))
    #expect(sandbox.contains("charge_period=ONE_TIME"))

    let prod = KelviqCheckoutLinks.checkoutURL(for: .oneMac, environment: .production)?.absoluteString ?? ""
    #expect(prod.contains("https://www.kelviq.com/buy/\(KelviqCheckoutLinks.productionProductID)/"))
    #expect(prod.contains("enabled=miri-1-mac"))
}

@Test func activateDecodesInstanceAndPlan() async throws {
    let transport = MockKelviqTransport()
    transport.nextStatusCode = 201
    transport.nextBody = Data(
        """
        {
          "instanceId": "inst-123",
          "activatedAt": "2026-12-09T07:00:00Z",
          "expiresOn": null,
          "license": {
            "id": "lic-1",
            "licenseKey": "LIC-TEST-KEY",
            "activationUsage": 1,
            "activationLimit": 3,
            "enabled": true,
            "plan": { "identifier": "miri-3-macs", "name": "3 Macs License" }
          }
        }
        """.utf8)

    let client = KelviqLicenseClient(environment: .sandbox, clientAPIKey: "client-test", transport: transport)
    let result = try await client.activate(licenseKey: "  LIC-TEST-KEY  ", instanceName: "Sam's MacBook")

    #expect(result.instanceId == "inst-123")
    #expect(result.license.activationUsage == 1)
    #expect(result.license.activationLimit == 3)
    #expect(result.license.plan?.identifier == "miri-3-macs")
    #expect(
        transport.recordedRequests.first?.url?.absoluteString
            == "https://sandboxapi.kelviq.com/api/v1/license/activate/")
    #expect(transport.recordedRequests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer client-test")
}

@Test func activateSurfacesLimitReachedError() async {
    let transport = MockKelviqTransport()
    transport.nextStatusCode = 403
    transport.nextBody = Data(#"{"error":"Activation limit reached (3/3)."}"#.utf8)

    let client = KelviqLicenseClient(environment: .sandbox, clientAPIKey: "client-test", transport: transport)
    await #expect(throws: KelviqLicenseError.rejected(statusCode: 403, message: "Activation limit reached (3/3).")) {
        _ = try await client.activate(licenseKey: "LIC-TEST-KEY", instanceName: "Mac 4")
    }
}

@Test func validateHandlesStructured404AsInvalid() async throws {
    let transport = MockKelviqTransport()
    transport.nextStatusCode = 404
    transport.nextBody = Data(
        """
        {
          "valid": false,
          "code": "INSTANCE_NOT_FOUND",
          "detail": "Instance ID invalid for this license."
        }
        """.utf8)

    let client = KelviqLicenseClient(environment: .sandbox, clientAPIKey: "client-test", transport: transport)
    let result = try await client.validate(licenseKey: "LIC-TEST-KEY", instanceId: "inst-gone")

    #expect(result.valid == false)
    #expect(result.code == "INSTANCE_NOT_FOUND")
}

@Test func licenseEvaluationEnforcesHardwareBindingAndOfflineLease() {
    let validatedAt = Date(timeIntervalSince1970: 1_700_000_000)
    let stored = StoredLicense(
        licenseKey: "LIC-ABCD-EFGH-1234",
        instanceId: "inst-1",
        hardwareUUID: "MAC-UUID-A",
        planIdentifier: "miri-1-mac",
        planName: "1 Mac License",
        activationUsage: 1,
        activationLimit: 1,
        activatedAt: "2026-12-09T07:00:00Z",
        expiresOn: nil,
        lastValidatedAt: validatedAt,
        environment: .sandbox
    )

    // No license -> unlicensed (no trial)
    #expect(
        LicenseAccessState.evaluate(license: nil, currentHardwareUUID: "MAC-UUID-A", now: validatedAt) == .unlicensed)

    // Copied license from another Mac -> unlicensed
    #expect(
        LicenseAccessState.evaluate(license: stored, currentHardwareUUID: "MAC-UUID-B", now: validatedAt) == .unlicensed
    )

    // Sandbox license in production environment -> unlicensed
    #expect(
        LicenseAccessState.evaluate(
            license: stored, currentHardwareUUID: "MAC-UUID-A", expectedEnvironment: .production, now: validatedAt)
            == .unlicensed
    )

    // Same Mac within 14-day offline lease -> licensed
    let dayTen = validatedAt.addingTimeInterval(10 * 86_400)
    let active = LicenseAccessState.evaluate(
        license: stored, currentHardwareUUID: "MAC-UUID-A", expectedEnvironment: .sandbox, now: dayTen)
    #expect(active == .licensed(stored))
    #expect(active.isAllowedToRun == true)

    // Same Mac after 14 days offline (e.g. blocked by firewall) -> leaseExpired
    let dayFifteen = validatedAt.addingTimeInterval(15 * 86_400)
    let expired = LicenseAccessState.evaluate(license: stored, currentHardwareUUID: "MAC-UUID-A", now: dayFifteen)
    #expect(expired == .leaseExpired(stored))
    #expect(expired.isAllowedToRun == false)
    #expect(stored.maskedKey == "LIC-...1234")
}

@Test func encryptedFileStorageSealsToHardwareUUIDAndRejectsTampering() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "miri-license-test-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let fileURL = dir.appending(path: "license.dat")

    let stored = StoredLicense(
        licenseKey: "MIR-ABCD-EFGH-1234",
        instanceId: "inst-1",
        hardwareUUID: "MAC-UUID-A",
        planIdentifier: "miri-1-mac",
        planName: "1 Mac License",
        customerEmail: "buyer@example.com",
        activationUsage: 1,
        activationLimit: 1,
        activatedAt: "2026-12-09T07:00:00Z",
        expiresOn: nil,
        lastValidatedAt: Date(timeIntervalSince1970: 1_796_800_000),
        environment: .sandbox
    )

    let macA = EncryptedFileLicenseStorage(fileURL: fileURL, hardwareUUID: "MAC-UUID-A")
    try macA.save(stored)
    #expect(macA.load() == stored)

    // Copying license.dat to another Mac fails AES-GCM decryption immediately.
    let macB = EncryptedFileLicenseStorage(fileURL: fileURL, hardwareUUID: "MAC-UUID-B")
    #expect(macB.load() == nil)

    // Flipping a single byte in license.dat invalidates the GCM authentication tag.
    var tampered = try Data(contentsOf: fileURL)
    tampered[tampered.count / 2] ^= 0xFF
    try tampered.write(to: fileURL)
    #expect(macA.load() == nil)

    // Saving nil deletes license.dat cleanly.
    try macA.save(nil)
    #expect(!FileManager.default.fileExists(atPath: fileURL.path))
}

@Test func licenseKeyPrefixValidationRequiresMIR() {
    #expect(MiriLicenseKey.hasValidPrefix("MIR-8952F8E2-FB32-4FC3"))
    #expect(MiriLicenseKey.hasValidPrefix("  mir-lowercase-key \n"))
    #expect(!MiriLicenseKey.hasValidPrefix("LIC-1234-5678"))
    #expect(!MiriLicenseKey.hasValidPrefix("https://miriwm.app"))
    #expect(!MiriLicenseKey.hasValidPrefix("MI"))
    #expect(!MiriLicenseKey.hasValidPrefix(""))
}
