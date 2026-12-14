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

@Test func planUsdPriceLabelsMatchLaunchPricing() {
    #expect(MiriLicensePlan.oneMac.usdPriceLabel == "$13.99")
    #expect(MiriLicensePlan.threeMacs.usdPriceLabel == "$24.99")
    #expect(MiriLicensePlan.fiveMacs.usdPriceLabel == "$39.99")
    #expect(MiriLicensePlan.twentyMacs.usdPriceLabel == "$139.99")
}

@Test func checkoutLinkBuildsSandboxAndProductionStaticURLs() throws {
    let sandbox = try #require(KelviqCheckoutLinks.checkoutURL(for: .threeMacs, environment: .sandbox))
    #expect(
        sandbox.absoluteString
            == "https://www.kelviq.com/sandbox/buy/f7100fa2-a623-4e3e-a38d-4ba29e9ba11a/?enabled=miri-3-macs&plan_identifier=miri-3-macs&charge_period=ONE_TIME&discounts_enabled=false"
    )

    let production = try #require(KelviqCheckoutLinks.checkoutURL(for: .oneMac, environment: .production))
    #expect(
        production.absoluteString
            == "https://www.kelviq.com/buy/6c422dee-3d58-4055-bed4-bd5f48bc4f12/?enabled=miri-1-mac&plan_identifier=miri-1-mac&charge_period=ONE_TIME&discounts_enabled=false"
    )

    let override = try #require(
        KelviqCheckoutLinks.checkoutURL(for: .fiveMacs, environment: .sandbox, productID: "custom-product-id"))
    #expect(
        override.absoluteString
            == "https://www.kelviq.com/sandbox/buy/custom-product-id/?enabled=miri-5-macs&plan_identifier=miri-5-macs&charge_period=ONE_TIME&discounts_enabled=false"
    )

    let emptyFallback = try #require(
        KelviqCheckoutLinks.checkoutURL(for: .twentyMacs, environment: .production, productID: ""))
    #expect(
        emptyFallback.absoluteString
            == "https://www.kelviq.com/buy/6c422dee-3d58-4055-bed4-bd5f48bc4f12/?enabled=miri-20-macs&plan_identifier=miri-20-macs&charge_period=ONE_TIME&discounts_enabled=false"
    )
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

@Test func deactivateHandlesSuccess404AndServerErrors() async throws {
    let transport = MockKelviqTransport()
    let client = KelviqLicenseClient(environment: .sandbox, clientAPIKey: "client-test", transport: transport)

    transport.nextStatusCode = 200
    transport.nextBody = Data(#"{"message":"Deactivated","deactivatedAt":"2026-12-10T00:00:00Z"}"#.utf8)
    let ok = try await client.deactivate(licenseKey: "MIR-TEST-KEY", instanceId: "inst-1")
    #expect(ok.message == "Deactivated")
    #expect(ok.deactivatedAt == "2026-12-10T00:00:00Z")

    // Already removed on Kelviq: 404 resolves cleanly without throwing.
    transport.nextStatusCode = 404
    transport.nextBody = Data(#"{"detail":"Instance not found."}"#.utf8)
    let alreadyGone = try await client.deactivate(licenseKey: "MIR-TEST-KEY", instanceId: "inst-gone")
    #expect(alreadyGone == KelviqDeactivationResponse(message: nil, deactivatedAt: nil))

    transport.nextStatusCode = 500
    transport.nextBody = Data(#"{"error":"Server unavailable"}"#.utf8)
    await #expect(throws: KelviqLicenseError.rejected(statusCode: 500, message: "Server unavailable")) {
        _ = try await client.deactivate(licenseKey: "MIR-TEST-KEY", instanceId: "inst-1")
    }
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

    let dayTen = validatedAt.addingTimeInterval(10 * 86_400)
    let active = LicenseAccessState.evaluate(
        license: stored, currentHardwareUUID: "MAC-UUID-A", expectedEnvironment: .sandbox, now: dayTen)
    #expect(active == .licensed(stored))
    #expect(active.isAllowedToRun == true)

    let oneSecondBeforeDeadline = stored.leaseDeadline().addingTimeInterval(-1)
    #expect(
        LicenseAccessState.evaluate(license: stored, currentHardwareUUID: "MAC-UUID-A", now: oneSecondBeforeDeadline)
            == .licensed(stored)
    )

    // Lease expires at the exact 14-day deadline so timer scheduling needs no margin offset.
    let exactDeadline = stored.leaseDeadline()
    #expect(
        LicenseAccessState.evaluate(license: stored, currentHardwareUUID: "MAC-UUID-A", now: exactDeadline)
            == .leaseExpired(stored)
    )

    let backdatedWithinSkew = validatedAt.addingTimeInterval(-StoredLicense.maxClockSkew)
    #expect(
        LicenseAccessState.evaluate(license: stored, currentHardwareUUID: "MAC-UUID-A", now: backdatedWithinSkew)
            == .licensed(stored)
    )

    let backdatedBeyondSkew = validatedAt.addingTimeInterval(-StoredLicense.maxClockSkew - 1)
    #expect(
        LicenseAccessState.evaluate(license: stored, currentHardwareUUID: "MAC-UUID-A", now: backdatedBeyondSkew)
            == .leaseExpired(stored)
    )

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
