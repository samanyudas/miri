import Foundation
import Synchronization
import Testing

@testable import MiriCore

@Test func deepLinkParserValidatesSchemeHostAndMIRPrefix() throws {
    #expect(
        MiriDeepLink.parse(try #require(URL(string: "miri://activate?key=MIR-8952F8E2-FB32-4FC3")))
            == .activate(key: "MIR-8952F8E2-FB32-4FC3")
    )
    #expect(
        MiriDeepLink.parse(try #require(URL(string: "MIRI://ACTIVATE/?utm_source=email&KEY=%20mir-lower-1234%20")))
            == .activate(key: "mir-lower-1234")
    )
    #expect(
        MiriDeepLink.parse(try #require(URL(string: "miri://activate?key=LIC-1234-5678")))
            == .invalidActivationKey
    )
    #expect(
        MiriDeepLink.parse(try #require(URL(string: "miri://activate?key=")))
            == .invalidActivationKey
    )
    #expect(
        MiriDeepLink.parse(try #require(URL(string: "miri://activate")))
            == .invalidActivationKey
    )
    #expect(
        MiriDeepLink.parse(try #require(URL(string: "miri://activate/extra?key=MIR-1234")))
            == .unsupported
    )
    #expect(
        MiriDeepLink.parse(try #require(URL(string: "miri://settings")))
            == .unsupported
    )
    #expect(
        MiriDeepLink.parse(try #require(URL(string: "https://miriwm.app/activate?key=MIR-1234")))
            == .unsupported
    )
}

@Test func deepLinkDecisionCoversUnlicensedActiveExpiredAndInvalidStates() {
    let active = makeStoredLicense(key: "MIR-AAAA-1111-2222")
    let expired = makeStoredLicense(
        key: "MIR-AAAA-1111-2222",
        lastValidatedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )

    #expect(
        LicenseDeepLinkAction.decide(
            for: .activate(key: "MIR-NEW-9999"),
            accessState: .unlicensed,
            cleanupPending: false,
            isBlockingStart: true
        ) == .activateInGate(key: "MIR-NEW-9999")
    )

    // Same key while actively licensed: confirm already active without re-activating.
    #expect(
        LicenseDeepLinkAction.decide(
            for: .activate(key: "  mir-aaaa-1111-2222  "),
            accessState: .licensed(active),
            cleanupPending: false,
            isBlockingStart: false
        ) == .alreadyActive(maskedKey: active.maskedKey)
    )

    // Different key while actively licensed: ask for 1-click confirmation in Settings > License.
    #expect(
        LicenseDeepLinkAction.decide(
            for: .activate(key: "MIR-BBBB-3333-4444"),
            accessState: .licensed(active),
            cleanupPending: false,
            isBlockingStart: false
        )
            == .confirmReplace(
                currentMaskedKey: "MIR-...2222",
                newKey: "MIR-BBBB-3333-4444",
                newMaskedKey: "MIR-...4444",
                showInSettings: true
            )
    )

    // Same key with expired offline lease: verify existing activation instead of burning a second seat.
    #expect(
        LicenseDeepLinkAction.decide(
            for: .activate(key: "MIR-AAAA-1111-2222"),
            accessState: .leaseExpired(expired),
            cleanupPending: false,
            isBlockingStart: true
        ) == .verifyExpiredLease
    )

    // Different key with expired offline lease: ask for 1-click confirmation inside License Gate.
    #expect(
        LicenseDeepLinkAction.decide(
            for: .activate(key: "MIR-BBBB-3333-4444"),
            accessState: .leaseExpired(expired),
            cleanupPending: false,
            isBlockingStart: true
        )
            == .confirmReplace(
                currentMaskedKey: "MIR-...2222",
                newKey: "MIR-BBBB-3333-4444",
                newMaskedKey: "MIR-...4444",
                showInSettings: false
            )
    )

    // Invalid key shows in Settings when actively licensed, and in License Gate when blocked.
    #expect(
        LicenseDeepLinkAction.decide(
            for: .invalidActivationKey,
            accessState: .licensed(active),
            cleanupPending: false,
            isBlockingStart: false
        ) == .showInvalidKey(showInSettings: true)
    )
    #expect(
        LicenseDeepLinkAction.decide(
            for: .invalidActivationKey,
            accessState: .unlicensed,
            cleanupPending: false,
            isBlockingStart: true
        ) == .showInvalidKey(showInSettings: false)
    )
}

@MainActor @Test func deepLinkAutoActivatesUnlicensedAppAndShowsSuccessFeedback() async throws {
    let storage = InMemoryLicenseStorage()
    let transport = ScriptedTransport { request in
        httpResponse(for: request, status: 201, json: activationJSON(key: "MIR-DEEP-1111-2222", instanceId: "inst-dl"))
    }
    let manager = makeManager(storage: storage, transport: transport)
    let handler = LicenseDeepLinkHandler()
    var opened: [LicenseDeepLinkSurface] = []
    var succeededCount = 0

    let url = try #require(URL(string: "miri://activate?key=MIR-DEEP-1111-2222"))
    let task = handler.handle(
        urls: [url],
        license: manager,
        openSurface: { opened.append($0) },
        onActivationSucceeded: { succeededCount += 1 }
    )

    #expect(opened == [.licenseGate])
    #expect(handler.prefillVersion == 1)
    #expect(handler.consumePrefilledKey() == "MIR-DEEP-1111-2222")
    #expect(handler.consumePrefilledKey() == nil)

    await task?.value

    #expect(manager.gateState == .allowed)
    #expect(manager.storedLicense?.licenseKey == "MIR-DEEP-1111-2222")
    #expect(handler.prefilledKey == nil)
    #expect(handler.notice?.severity == .success)
    #expect(handler.notice?.title.isEmpty == false)
    #expect(succeededCount == 1)
}

@MainActor @Test func deepLinkKeepsPrefilledKeyAndSurfacesErrorsWhenActivationFails() async throws {
    let transport = ScriptedTransport { request in
        httpResponse(for: request, status: 403, json: #"{"error":"Activation limit reached (3/3)."}"#)
    }
    let manager = makeManager(transport: transport)
    let handler = LicenseDeepLinkHandler()
    var opened: [LicenseDeepLinkSurface] = []
    var succeededCount = 0

    let url = try #require(URL(string: "miri://activate?key=MIR-FULL-SEATS"))
    let task = handler.handle(
        urls: [url],
        license: manager,
        openSurface: { opened.append($0) },
        onActivationSucceeded: { succeededCount += 1 }
    )
    await task?.value

    #expect(opened == [.licenseGate])
    #expect(manager.gateState == .blocked)
    #expect(handler.prefilledKey == "MIR-FULL-SEATS")
    #expect(handler.notice == nil)
    #expect(manager.notice?.severity == .error)
    #expect(succeededCount == 0)

    // Offline failure also surfaces error and keeps key pre-filled.
    transport.setHandler { _ in throw URLError(.notConnectedToInternet) }
    let offlineURL = try #require(URL(string: "miri://activate?key=MIR-OFFLINE-KEY"))
    let offlineTask = handler.handle(
        urls: [offlineURL],
        license: manager,
        openSurface: { opened.append($0) },
        onActivationSucceeded: { succeededCount += 1 }
    )
    await offlineTask?.value

    #expect(handler.prefilledKey == "MIR-OFFLINE-KEY")
    #expect(manager.notice?.severity == .error)
    #expect(succeededCount == 0)
}

@MainActor @Test func deepLinkRequiresOneClickConfirmationAndFreesOldSeatOnReplacement() async throws {
    let clock = FakeClock()
    let existing = makeStoredLicense(key: "MIR-OLD-1111-2222", instanceId: "inst-old", lastValidatedAt: clock.current)
    let storage = InMemoryLicenseStorage(stored: existing)
    let transport = ScriptedTransport { request in
        httpResponse(for: request, status: 201, json: activationJSON(key: "MIR-NEW-3333-4444", instanceId: "inst-new"))
    }
    let manager = makeManager(storage: storage, transport: transport, clock: clock)
    let deactivated = Mutex<[StoredLicense]>([])
    let handler = LicenseDeepLinkHandler(deactivateSuperseded: { old, _ in
        deactivated.withLock { $0.append(old) }
    })
    var opened: [LicenseDeepLinkSurface] = []
    var succeededCount = 0

    // Same key: no network call, opens Settings > License with already-active feedback.
    let sameURL = try #require(URL(string: "miri://activate?key=MIR-OLD-1111-2222"))
    let sameTask = handler.handle(
        urls: [sameURL],
        license: manager,
        openSurface: { opened.append($0) },
        onActivationSucceeded: { succeededCount += 1 }
    )
    #expect(sameTask == nil)
    #expect(transport.requests.isEmpty)
    #expect(opened == [.licenseSettings])
    #expect(handler.notice?.severity == .success)
    #expect(handler.pendingReplacement == nil)

    // Different key: asks for 1-click confirmation first without hitting Kelviq.
    let newURL = try #require(URL(string: "miri://activate?key=MIR-NEW-3333-4444"))
    let replacePromptTask = handler.handle(
        urls: [newURL],
        license: manager,
        openSurface: { opened.append($0) },
        onActivationSucceeded: { succeededCount += 1 }
    )
    #expect(replacePromptTask == nil)
    #expect(transport.requests.isEmpty)
    #expect(opened == [.licenseSettings, .licenseSettings])
    #expect(
        handler.pendingReplacement
            == PendingLicenseReplacement(
                currentMaskedKey: "MIR-...2222",
                newKey: "MIR-NEW-3333-4444",
                newMaskedKey: "MIR-...4444"
            )
    )

    // 1-click confirm activates the new key, frees the superseded seat, and shows success feedback.
    let confirmTask = handler.confirmReplacement(license: manager) { succeededCount += 1 }
    await confirmTask?.value

    #expect(transport.requests.count == 1)
    #expect(manager.storedLicense?.licenseKey == "MIR-NEW-3333-4444")
    #expect(manager.storedLicense?.instanceId == "inst-new")
    #expect(deactivated.withLock { $0 } == [existing])
    #expect(handler.pendingReplacement == nil)
    #expect(handler.notice?.severity == .success)
    #expect(succeededCount == 1)
}

@MainActor @Test func deepLinkPreservesExistingLicenseAndRetryPromptWhenReplacementFails() async throws {
    let clock = FakeClock()
    let existing = makeStoredLicense(key: "MIR-OLD-1111-2222", instanceId: "inst-old", lastValidatedAt: clock.current)
    let storage = InMemoryLicenseStorage(stored: existing)
    let transport = ScriptedTransport { request in
        httpResponse(for: request, status: 404, json: #"{"detail":"License key not found"}"#)
    }
    let manager = makeManager(storage: storage, transport: transport, clock: clock)
    let deactivated = Mutex<[StoredLicense]>([])
    let handler = LicenseDeepLinkHandler(deactivateSuperseded: { old, _ in
        deactivated.withLock { $0.append(old) }
    })
    var succeededCount = 0

    let newURL = try #require(URL(string: "miri://activate?key=MIR-BAD-0000"))
    handler.handle(
        urls: [newURL],
        license: manager,
        openSurface: { _ in },
        onActivationSucceeded: { succeededCount += 1 }
    )
    let expectedPending = PendingLicenseReplacement(
        currentMaskedKey: "MIR-...2222",
        newKey: "MIR-BAD-0000",
        newMaskedKey: "MIR-...0000"
    )
    #expect(handler.pendingReplacement == expectedPending)

    let confirmTask = handler.confirmReplacement(license: manager) { succeededCount += 1 }
    await confirmTask?.value

    #expect(manager.storedLicense == existing)
    #expect(manager.gateState == .allowed)
    #expect(deactivated.withLock { $0 }.isEmpty)
    #expect(handler.pendingReplacement == expectedPending)
    #expect(manager.notice?.severity == .error)
    #expect(succeededCount == 0)

    handler.cancelReplacement()
    #expect(handler.pendingReplacement == nil)
}

@MainActor @Test func deepLinkWithExpiredLeaseAndSameKeyVerifiesWithoutConsumingNewSeat() async throws {
    let clock = FakeClock()
    let expired = makeStoredLicense(
        key: "MIR-TEST-1111-2222",
        instanceId: "inst-1",
        lastValidatedAt: clock.current.addingTimeInterval(-StoredLicense.offlineLeaseDuration - 60)
    )
    let storage = InMemoryLicenseStorage(stored: expired)
    let transport = ScriptedTransport { request in
        httpResponse(for: request, status: 200, json: validationValidJSON(key: "MIR-TEST-1111-2222"))
    }
    let manager = makeManager(storage: storage, transport: transport, clock: clock)
    let handler = LicenseDeepLinkHandler()
    var opened: [LicenseDeepLinkSurface] = []
    var succeededCount = 0

    let url = try #require(URL(string: "miri://activate?key=MIR-TEST-1111-2222"))
    let task = handler.handle(
        urls: [url],
        license: manager,
        openSurface: { opened.append($0) },
        onActivationSucceeded: { succeededCount += 1 }
    )
    await task?.value

    #expect(opened == [.licenseGate])
    #expect(transport.requests.first?.url?.absoluteString.hasSuffix("/license/validate/") == true)
    #expect(manager.gateState == .allowed)
    #expect(manager.notice?.severity == .success)
    #expect(succeededCount == 1)
}

@MainActor @Test func deepLinkRejectsInvalidKeyAndIgnoresUnsupportedURLs() async throws {
    let transport = ScriptedTransport { _ in
        Issue.record("Unexpected network request for invalid or unsupported deep link")
        throw URLError(.badURL)
    }
    let manager = makeManager(transport: transport)
    let handler = LicenseDeepLinkHandler()
    var opened: [LicenseDeepLinkSurface] = []

    let unsupported = try #require(URL(string: "miri://unknown?foo=bar"))
    handler.handle(
        urls: [unsupported],
        license: manager,
        openSurface: { opened.append($0) },
        onActivationSucceeded: {}
    )
    #expect(opened.isEmpty)
    #expect(handler.notice == nil)

    let invalid = try #require(URL(string: "miri://activate?key=NOT-MIR-KEY"))
    handler.handle(
        urls: [invalid],
        license: manager,
        openSurface: { opened.append($0) },
        onActivationSucceeded: {}
    )
    #expect(opened == [.licenseGate])
    #expect(handler.prefilledKey == nil)
    #expect(handler.notice?.severity == .error)
    #expect(transport.requests.isEmpty)
}
