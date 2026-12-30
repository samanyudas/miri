import Foundation
import Testing

@testable import MiriCore

@Test func environmentDefaultsToSandboxUnlessProduction() {
    #expect(KelviqEnvironment.fromEnvironment([:]) == .sandbox)
    #expect(KelviqEnvironment.fromEnvironment(["KELVIQ_ENV": "sandbox"]) == .sandbox)
    #expect(KelviqEnvironment.fromEnvironment(["KELVIQ_ENV": "production"]) == .production)
    #expect(KelviqEnvironment.fromEnvironment([:], fallback: "production") == .production)
}

@Test func checkoutLinkRoutesEnvironmentProductOverrideAndPlanQuery() throws {
    let orderPattern = /^ord-[0-9a-f]{32}$/

    let sandbox = try #require(
        KelviqCheckoutLinks.checkoutURL(for: .threeMacs, environment: .sandbox, preferredLanguages: ["en-US"]))
    let sandboxComponents = try #require(URLComponents(url: sandbox, resolvingAgainstBaseURL: false))
    #expect(sandboxComponents.path.hasPrefix("/sandbox/buy/"))
    #expect(sandboxComponents.queryItems?.contains(URLQueryItem(name: "enabled", value: "miri-3-macs")) == true)
    #expect(sandboxComponents.queryItems?.contains(URLQueryItem(name: "plan_identifier", value: "miri-3-macs")) == true)
    #expect(sandboxComponents.queryItems?.contains(URLQueryItem(name: "charge_period", value: "ONE_TIME")) == true)
    #expect(sandboxComponents.queryItems?.contains(URLQueryItem(name: "discounts_enabled", value: "false")) == true)
    #expect(sandboxComponents.queryItems?.contains(where: { $0.name == "from" }) == false)

    let sandboxOrderID = try #require(sandboxComponents.queryItems?.first(where: { $0.name == "customer_id" })?.value)
    #expect(sandboxOrderID.wholeMatch(of: orderPattern) != nil)
    let sandboxSuccess = try #require(sandboxComponents.queryItems?.first(where: { $0.name == "success_url" })?.value)
    #expect(sandboxSuccess == "https://miriwm.app/thanks/#order=\(sandboxOrderID)&from=app")

    let production = try #require(
        KelviqCheckoutLinks.checkoutURL(
            for: .oneMac,
            environment: .production,
            orderID: "ord-0123456789abcdef0123456789abcdef",
            preferredLanguages: ["ja-JP"]
        ))
    let prodComponents = try #require(URLComponents(url: production, resolvingAgainstBaseURL: false))
    #expect(prodComponents.path.hasPrefix("/buy/"))
    #expect(prodComponents.queryItems?.contains(URLQueryItem(name: "plan_identifier", value: "miri-1-mac")) == true)
    #expect(
        prodComponents.queryItems?.contains(
            URLQueryItem(name: "customer_id", value: "ord-0123456789abcdef0123456789abcdef")) == true)
    #expect(
        prodComponents.queryItems?.contains(
            URLQueryItem(
                name: "success_url",
                value: "https://miriwm.app/ja/thanks/#order=ord-0123456789abcdef0123456789abcdef&from=app"
            )) == true)
    #expect(production.absoluteString.contains("%23order%3Dord-0123456789abcdef0123456789abcdef%26from%3Dapp"))

    let override = try #require(
        KelviqCheckoutLinks.checkoutURL(for: .fiveMacs, environment: .sandbox, productID: "custom-product-id"))
    #expect(override.path().contains("/sandbox/buy/custom-product-id/"))

    let emptyFallback = try #require(
        KelviqCheckoutLinks.checkoutURL(for: .twentyMacs, environment: .production, productID: "", orderID: "   "))
    #expect(emptyFallback.path() == production.path())
    let fallbackComponents = try #require(URLComponents(url: emptyFallback, resolvingAgainstBaseURL: false))
    let fallbackOrderID = try #require(fallbackComponents.queryItems?.first(where: { $0.name == "customer_id" })?.value)
    #expect(fallbackOrderID.wholeMatch(of: orderPattern) != nil)
}

@Test func makeOrderIDProducesDistinctPortalCompatibleTokens() {
    let orderPattern = /^ord-[0-9a-f]{32}$/
    let first = KelviqCheckoutLinks.makeOrderID()
    let second = KelviqCheckoutLinks.makeOrderID()
    #expect(first.wholeMatch(of: orderPattern) != nil)
    #expect(second.wholeMatch(of: orderPattern) != nil)
    #expect(first != second)
}

@Test(arguments: [
    (["en-US"], "/thanks/"),
    (["de-DE"], "/thanks/"),
    (["fr-FR", "ja-JP"], "/thanks/"),
    ([], "/thanks/"),
    (["ja-JP"], "/ja/thanks/"),
    (["ja"], "/ja/thanks/"),
    (["ko-KR"], "/ko/thanks/"),
    (["zh-Hans-CN"], "/zh-hans/thanks/"),
    (["zh-CN"], "/zh-hans/thanks/"),
    (["zh-SG"], "/zh-hans/thanks/"),
    (["zh-Hans-HK"], "/zh-hans/thanks/"),
    (["zh"], "/zh-hans/thanks/"),
    (["zh-Hant-TW"], "/zh-hant/thanks/"),
    (["zh-TW"], "/zh-hant/thanks/"),
    (["zh-HK"], "/zh-hant/thanks/"),
    (["zh-MO"], "/zh-hant/thanks/"),
    (["zh_TW"], "/zh-hant/thanks/"),
])
func thanksPathMapsPrimaryPreferredLanguage(languages: [String], expectedPath: String) {
    #expect(KelviqCheckoutLinks.thanksPath(forPreferredLanguages: languages) == expectedPath)
}

@Test func activateDecodesInstanceAndPlan() async throws {
    let transport = ScriptedTransport { request in
        httpResponse(for: request, status: 201, json: activationJSON(key: "LIC-TEST-KEY", instanceId: "inst-123"))
    }

    let client = KelviqLicenseClient(environment: .sandbox, clientAPIKey: "client-test", transport: transport)
    let result = try await client.activate(licenseKey: "  LIC-TEST-KEY  ", instanceName: "Sam's MacBook")

    #expect(result.instanceId == "inst-123")
    #expect(result.license.activationUsage == 1)
    #expect(result.license.activationLimit == 3)
    #expect(result.license.plan?.identifier == "miri-3-macs")
    #expect(transport.requests.first?.url?.absoluteString == "https://sandboxapi.kelviq.com/api/v1/license/activate/")
    #expect(transport.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer client-test")
}

@Test func activateSurfacesLimitReachedError() async {
    let transport = ScriptedTransport { request in
        httpResponse(for: request, status: 403, json: #"{"error":"Activation limit reached (3/3)."}"#)
    }

    let client = KelviqLicenseClient(environment: .sandbox, clientAPIKey: "client-test", transport: transport)
    await #expect(throws: KelviqLicenseError.rejected(statusCode: 403, message: "Activation limit reached (3/3).")) {
        _ = try await client.activate(licenseKey: "LIC-TEST-KEY", instanceName: "Mac 4")
    }
}

@Test func validateHandlesStructured404AsInvalid() async throws {
    let transport = ScriptedTransport { request in
        httpResponse(
            for: request, status: 404,
            json: #"{"valid":false,"code":"INSTANCE_NOT_FOUND","detail":"Instance ID invalid for this license."}"#)
    }

    let client = KelviqLicenseClient(environment: .sandbox, clientAPIKey: "client-test", transport: transport)
    let result = try await client.validate(licenseKey: "LIC-TEST-KEY", instanceId: "inst-gone")

    #expect(result.valid == false)
    #expect(result.code == "INSTANCE_NOT_FOUND")
}

@Test func deactivateHandlesSuccess404AndServerErrors() async throws {
    let transport = ScriptedTransport { request in
        httpResponse(
            for: request, status: 200, json: #"{"message":"Deactivated","deactivatedAt":"2026-12-10T00:00:00Z"}"#)
    }
    let client = KelviqLicenseClient(environment: .sandbox, clientAPIKey: "client-test", transport: transport)

    try await client.deactivate(licenseKey: "MIR-TEST-KEY", instanceId: "inst-1")

    // Already removed on Kelviq: 404 resolves cleanly without throwing.
    transport.setHandler { request in
        httpResponse(for: request, status: 404, json: #"{"detail":"Instance not found."}"#)
    }
    try await client.deactivate(licenseKey: "MIR-TEST-KEY", instanceId: "inst-gone")

    transport.setHandler { request in
        httpResponse(for: request, status: 200, json: "not-json")
    }
    await #expect(throws: KelviqLicenseError.self) {
        try await client.deactivate(licenseKey: "MIR-TEST-KEY", instanceId: "inst-1")
    }

    transport.setHandler { request in
        httpResponse(for: request, status: 500, json: #"{"error":"Server unavailable"}"#)
    }
    await #expect(throws: KelviqLicenseError.rejected(statusCode: 500, message: "Server unavailable")) {
        try await client.deactivate(licenseKey: "MIR-TEST-KEY", instanceId: "inst-1")
    }
}

@Test func licenseEvaluationEnforcesHardwareBindingAndOfflineLease() {
    let validatedAt = Date(timeIntervalSince1970: 1_700_000_000)
    let stored = makeStoredLicense(
        key: "LIC-ABCD-EFGH-1234", hardwareUUID: "MAC-UUID-A", lastValidatedAt: validatedAt, environment: .sandbox)

    #expect(
        LicenseAccessState.evaluate(license: nil, currentHardwareUUID: "MAC-UUID-A", now: validatedAt) == .unlicensed)
    #expect(
        LicenseAccessState.evaluate(license: stored, currentHardwareUUID: "MAC-UUID-B", now: validatedAt) == .unlicensed
    )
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
    let dir = try TempDirectory(prefix: "miri-license-test")
    let fileURL = dir.child("license.dat")
    let stored = makeStoredLicense(
        key: "MIR-ABCD-EFGH-1234", hardwareUUID: "MAC-UUID-A",
        lastValidatedAt: Date(timeIntervalSince1970: 1_796_800_000), environment: .sandbox)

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
