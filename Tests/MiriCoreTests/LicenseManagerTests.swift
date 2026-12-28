import Foundation
import Testing

@testable import MiriCore

@Test func configurationResolutionSeparatesDeveloperAndReleaseBuilds() {
    let devSkipped = LicenseConfiguration.resolve(
        bundleIdentifier: AppIdentity.developerBundleID,
        infoDictionary: ["KelviqClientAPIKey": "plist-key"],
        processEnvironment: ["MIRI_SKIP_LICENSE": "1", "KELVIQ_ENV": "production"]
    )
    #expect(devSkipped.environment == .production)
    #expect(devSkipped.clientAPIKey == "plist-key")
    #expect(devSkipped.enforcementActive == false)

    let devWithoutKey = LicenseConfiguration.resolve(
        bundleIdentifier: AppIdentity.developerBundleID,
        infoDictionary: [:],
        processEnvironment: [:]
    )
    #expect(devWithoutKey.environment == .sandbox)
    #expect(devWithoutKey.enforcementActive == false)

    let devWithEnvKey = LicenseConfiguration.resolve(
        bundleIdentifier: AppIdentity.developerBundleID,
        infoDictionary: [:],
        processEnvironment: ["KELVIQ_CLIENT_API_KEY": "env-key", "KELVIQ_PRODUCT_ID": "env-prod"]
    )
    #expect(devWithEnvKey.clientAPIKey == "env-key")
    #expect(devWithEnvKey.productID == "env-prod")
    #expect(devWithEnvKey.enforcementActive == true)

    // Release builds ignore process environment overrides and default to production.
    let release = LicenseConfiguration.resolve(
        bundleIdentifier: AppIdentity.releaseBundleID,
        infoDictionary: ["KelviqClientAPIKey": "prod-key", "KelviqProductID": "prod-id"],
        processEnvironment: [
            "MIRI_SKIP_LICENSE": "1",
            "KELVIQ_ENV": "sandbox",
            "KELVIQ_CLIENT_API_KEY": "spoofed",
        ]
    )
    #expect(release.environment == .production)
    #expect(release.clientAPIKey == "prod-key")
    #expect(release.productID == "prod-id")
    #expect(release.enforcementActive == true)
}

@MainActor @Test func checkoutURLGeneratesFreshOrderTokenPerClick() throws {
    let manager = makeManager(
        transport: ScriptedTransport { request in
            httpResponse(for: request, status: 500, json: "{}")
        })
    let first = try #require(manager.checkoutURL(for: .oneMac))
    let second = try #require(manager.checkoutURL(for: .oneMac))

    let firstItems = try #require(URLComponents(url: first, resolvingAgainstBaseURL: false)?.queryItems)
    let secondItems = try #require(URLComponents(url: second, resolvingAgainstBaseURL: false)?.queryItems)

    let firstOrder = try #require(firstItems.first(where: { $0.name == "customer_id" })?.value)
    let secondOrder = try #require(secondItems.first(where: { $0.name == "customer_id" })?.value)
    let firstSuccess = try #require(firstItems.first(where: { $0.name == "success_url" })?.value)
    let secondSuccess = try #require(secondItems.first(where: { $0.name == "success_url" })?.value)

    #expect(firstOrder != secondOrder)
    #expect(firstSuccess.hasSuffix("/thanks/#order=\(firstOrder)&from=app"))
    #expect(secondSuccess.hasSuffix("/thanks/#order=\(secondOrder)&from=app"))
}

@MainActor @Test func activationUnblocksGateSavesLicenseAndArmsRefreshTimer() async throws {
    let clock = FakeClock()
    let storage = InMemoryLicenseStorage()
    let timers = FakeTimerScheduler()
    let transport = ScriptedTransport { request in
        httpResponse(for: request, status: 201, json: activationJSON())
    }
    let manager = makeManager(storage: storage, transport: transport, clock: clock, timers: timers)
    var transitions: [LicenseGateState] = []
    manager.onGateChange = { transitions.append($0) }

    #expect(manager.gateState == .blocked)
    #expect(manager.isBlockingStart == true)

    await manager.activate(key: "  MIR-TEST-1111-2222  ")

    #expect(manager.gateState == .allowed)
    #expect(manager.isBlockingStart == false)
    #expect(transitions == [.allowed])
    #expect(manager.notice == nil)
    #expect(manager.storedLicense?.instanceId == "inst-1")
    #expect(manager.storedLicense?.customerEmail == "buyer@example.com")
    #expect(storage.stored == manager.storedLicense)
    #expect(timers.activeHandle?.interval == StoredLicense.refreshInterval)

    let body = try #require(transport.requests.first?.httpBody)
    let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    let metadata = try #require(json["metadata"] as? [String: String])
    #expect(json["instanceName"] as? String == "Test Mac")
    #expect(metadata == ["app": "Miri", "version": "1.2.3", "os": "macOS 27"])
}

@MainActor @Test func activationErrorNoticesMapLimitNotFoundAndNetworkFailures() async {
    let transport = ScriptedTransport { request in
        httpResponse(for: request, status: 403, json: #"{"error":"Activation limit reached (3/3)."}"#)
    }
    let manager = makeManager(transport: transport)
    var transitions: [LicenseGateState] = []
    manager.onGateChange = { transitions.append($0) }

    await manager.activate(key: "MIR-LIMIT")
    let limitTitle = manager.notice?.title
    #expect(manager.notice?.severity == .error)
    #expect(limitTitle?.isEmpty == false)
    #expect(transitions.isEmpty)

    transport.setHandler { request in
        httpResponse(for: request, status: 404, json: #"{"detail":"License key not found"}"#)
    }
    await manager.activate(key: "MIR-MISSING")
    let notFoundTitle = manager.notice?.title
    #expect(manager.notice?.severity == .error)
    #expect(notFoundTitle?.isEmpty == false && notFoundTitle != limitTitle)

    transport.setHandler { _ in throw URLError(.notConnectedToInternet) }
    await manager.activate(key: "MIR-OFFLINE")
    let offlineTitle = manager.notice?.title
    #expect(manager.notice?.severity == .error)
    #expect(offlineTitle?.isEmpty == false && offlineTitle != notFoundTitle)
    #expect(manager.gateState == .blocked)
}

@MainActor @Test func activationPendingCacheAvoidsConsumingSecondSeatAfterSaveFailure() async {
    let storage = InMemoryLicenseStorage()
    storage.saveError = TestStorageError(message: "Disk full")
    let transport = ScriptedTransport { request in
        httpResponse(for: request, status: 201, json: activationJSON())
    }
    let manager = makeManager(storage: storage, transport: transport)
    var transitions: [LicenseGateState] = []
    manager.onGateChange = { transitions.append($0) }

    await manager.activate(key: "MIR-TEST-1111-2222")
    #expect(transport.requests.count == 1)
    #expect(manager.storedLicense == nil)
    #expect(manager.gateState == .blocked)
    #expect(manager.notice?.severity == .error)
    #expect(manager.notice?.title.isEmpty == false)
    #expect(manager.notice?.detail == "Disk full")

    // Retry with different whitespace/casing reuses the cached activation without calling Kelviq again.
    storage.saveError = nil
    await manager.activate(key: "  mir-test-1111-2222 \n")
    #expect(transport.requests.count == 1)
    #expect(manager.storedLicense?.instanceId == "inst-1")
    #expect(manager.gateState == .allowed)
    #expect(transitions == [.allowed])
    #expect(manager.notice == nil)
}

@MainActor @Test func validationValidRefreshesExpiredLeaseAndUnblocksGate() async {
    let clock = FakeClock()
    let expiredLicense = makeStoredLicense(
        lastValidatedAt: clock.current.addingTimeInterval(-StoredLicense.offlineLeaseDuration - 60))
    let storage = InMemoryLicenseStorage(stored: expiredLicense)
    let timers = FakeTimerScheduler()
    let transport = ScriptedTransport { request in
        httpResponse(for: request, status: 200, json: validationValidJSON(usage: 2, detail: "Active"))
    }
    let manager = makeManager(storage: storage, transport: transport, clock: clock, timers: timers)
    var transitions: [LicenseGateState] = []
    manager.onGateChange = { transitions.append($0) }

    #expect(manager.gateState == .blocked)
    #expect(manager.accessState == .leaseExpired(expiredLicense))

    await manager.validate()

    #expect(manager.gateState == .allowed)
    #expect(transitions == [.allowed])
    #expect(manager.storedLicense?.lastValidatedAt == clock.current)
    #expect(manager.storedLicense?.activationUsage == 2)
    #expect(manager.notice?.severity == .success)
    #expect(manager.notice?.title.isEmpty == false)
    #expect(manager.notice?.detail == "Active")
    #expect(timers.activeHandle?.interval == StoredLicense.refreshInterval)
}

@MainActor @Test func validationInvalidRevokesClearsLocalAndBlocksGate() async {
    let clock = FakeClock()
    let storage = InMemoryLicenseStorage(stored: makeStoredLicense(lastValidatedAt: clock.current))
    let revokedStore = InMemoryRevokedStore()
    let timers = FakeTimerScheduler()
    let transport = ScriptedTransport { request in
        httpResponse(
            for: request, status: 404,
            json: #"{"valid":false,"code":"INSTANCE_NOT_FOUND","detail":"Deactivated remotely"}"#)
    }
    let manager = makeManager(
        storage: storage, revokedStore: revokedStore, transport: transport, clock: clock, timers: timers)
    var transitions: [LicenseGateState] = []
    manager.onGateChange = { transitions.append($0) }

    manager.startMonitoring()
    let activeBefore = timers.activeHandle
    #expect(activeBefore != nil)

    await manager.validate()

    #expect(manager.storedLicense == nil)
    #expect(storage.stored == nil)
    #expect(revokedStore.revokedID == nil)
    #expect(manager.cleanupPending == false)
    #expect(manager.gateState == .blocked)
    #expect(transitions == [.blocked])
    #expect(activeBefore?.invalidated == true)
    #expect(timers.activeHandle == nil)
    #expect(manager.notice?.severity == .warning)
    #expect(manager.notice?.title.isEmpty == false)
    #expect(manager.notice?.detail == "Deactivated remotely")
}

@MainActor @Test func validationSilencesNetworkErrorsOnlyWhenSilentAndNeverSwallowsStorageErrors() async {
    let clock = FakeClock()
    let initial = makeStoredLicense(lastValidatedAt: clock.current)
    let storage = InMemoryLicenseStorage(stored: initial)
    let transport = ScriptedTransport { _ in throw URLError(.timedOut) }
    let manager = makeManager(storage: storage, transport: transport, clock: clock)

    await manager.validate(silentOnNetworkError: true)
    #expect(manager.notice == nil)
    #expect(manager.gateState == .allowed)

    await manager.validate(silentOnNetworkError: false)
    #expect(manager.notice?.severity == .warning)
    #expect(manager.notice?.title.isEmpty == false)

    // Regression: silent validation must NOT swallow local storage write failures.
    storage.saveError = TestStorageError(message: "Read-only volume")
    transport.setHandler { request in
        httpResponse(for: request, status: 200, json: validationValidJSON())
    }
    clock.advance(by: 60)
    await manager.validate(silentOnNetworkError: true)
    #expect(manager.notice?.severity == .warning)
    #expect(manager.notice?.title.isEmpty == false)
    #expect(manager.notice?.detail == "Read-only volume")
    #expect(manager.storedLicense == initial)
}

@MainActor @Test func deactivationHandles404AndFailedLocalCleanupAcrossRelaunch() async {
    let clock = FakeClock()
    let stored = makeStoredLicense(instanceId: "inst-404", lastValidatedAt: clock.current)
    let storage = InMemoryLicenseStorage(stored: stored)
    let revokedStore = InMemoryRevokedStore()
    let transport = ScriptedTransport { request in
        httpResponse(for: request, status: 404, json: #"{"detail":"Already deactivated"}"#)
    }
    let manager = makeManager(storage: storage, revokedStore: revokedStore, transport: transport, clock: clock)
    var transitions: [LicenseGateState] = []
    manager.onGateChange = { transitions.append($0) }

    await manager.deactivate()
    #expect(manager.storedLicense == nil)
    #expect(manager.gateState == .blocked)
    #expect(transitions == [.blocked])
    #expect(manager.notice?.severity == .info)
    #expect(manager.notice?.title.isEmpty == false)

    // Storage deletion failure -> cleanupPending persists across relaunch until retryCleanup succeeds.
    let failingStorage = InMemoryLicenseStorage(stored: stored)
    failingStorage.deleteError = TestStorageError(message: "Permission denied")
    let revokedStore2 = InMemoryRevokedStore()
    let transport2 = ScriptedTransport { request in
        httpResponse(for: request, status: 200, json: #"{"message":"OK"}"#)
    }
    let manager2 = makeManager(
        storage: failingStorage, revokedStore: revokedStore2, transport: transport2, clock: clock)
    var transitions2: [LicenseGateState] = []
    manager2.onGateChange = { transitions2.append($0) }

    await manager2.deactivate()
    #expect(manager2.cleanupPending == true)
    #expect(revokedStore2.revokedID == "inst-404")
    #expect(manager2.gateState == .blocked)
    #expect(transitions2 == [.blocked])
    #expect(manager2.notice?.severity == .error)
    #expect(manager2.notice?.title.isEmpty == false)

    // Relaunch while delete still fails: remains blocked and pending cleanup.
    let relaunchedBlocked = makeManager(
        storage: failingStorage, revokedStore: revokedStore2, transport: transport2, clock: clock)
    #expect(relaunchedBlocked.cleanupPending == true)
    #expect(relaunchedBlocked.gateState == .blocked)
    let requestsBefore = transport2.requests.count
    let savesBefore = failingStorage.saveCount
    #expect(relaunchedBlocked.startMonitoring() == nil)
    await relaunchedBlocked.validate(silentOnNetworkError: true)
    await relaunchedBlocked.validate(silentOnNetworkError: false)
    #expect(transport2.requests.count == requestsBefore)
    #expect(failingStorage.saveCount == savesBefore)

    failingStorage.deleteError = nil
    relaunchedBlocked.retryCleanup()
    #expect(relaunchedBlocked.cleanupPending == false)
    #expect(relaunchedBlocked.storedLicense == nil)
    #expect(revokedStore2.revokedID == nil)
    #expect(relaunchedBlocked.notice == nil)
    #expect(relaunchedBlocked.gateState == .blocked)

    // Relaunch with writable storage automatically cleans up a persisted revoked license.
    let autoCleanStorage = InMemoryLicenseStorage(stored: stored)
    let autoCleanRevoked = InMemoryRevokedStore(revokedID: "inst-404")
    let relaunchedClean = makeManager(
        storage: autoCleanStorage, revokedStore: autoCleanRevoked, transport: transport2, clock: clock)
    #expect(relaunchedClean.storedLicense == nil)
    #expect(relaunchedClean.cleanupPending == false)
    #expect(autoCleanRevoked.revokedID == nil)
    #expect(relaunchedClean.gateState == .blocked)
}

@MainActor @Test func offlineLeaseExpiresAtExact14DayDeadlineAndRefreshesAt12Hours() async {
    let clock = FakeClock()
    let stored = makeStoredLicense(lastValidatedAt: clock.current)
    let storage = InMemoryLicenseStorage(stored: stored)
    let timers = FakeTimerScheduler()
    let transport = ScriptedTransport { _ in throw URLError(.notConnectedToInternet) }
    let manager = makeManager(storage: storage, transport: transport, clock: clock, timers: timers)
    var transitions: [LicenseGateState] = []
    manager.onGateChange = { transitions.append($0) }

    let launchTask = manager.startMonitoring()
    await launchTask?.value
    #expect(transport.requests.count == 1)
    #expect(timers.activeHandle?.interval == StoredLicense.refreshInterval)

    // Before 12h: checkLease (e.g. wake) does not hit Kelviq.
    clock.advance(by: 6 * 3_600)
    let earlyTask = manager.checkLease()
    await earlyTask?.value
    #expect(transport.requests.count == 1)
    #expect(manager.gateState == .allowed)

    // At 12h while offline: triggers background refresh (fails silently) and retries every 12h until the 14d deadline.
    clock.advance(by: 6 * 3_600)
    let refreshTask = manager.checkLease()
    await refreshTask?.value
    #expect(transport.requests.count == 2)
    #expect(manager.notice == nil)
    #expect(manager.gateState == .allowed)
    #expect(timers.activeHandle?.interval == StoredLicense.refreshInterval)

    // At 24h while still offline: retries refresh again instead of going silent until day 14.
    clock.advance(by: StoredLicense.refreshInterval)
    let retryTask = manager.checkLease()
    await retryTask?.value
    #expect(transport.requests.count == 3)
    #expect(manager.gateState == .allowed)
    #expect(timers.activeHandle?.interval == StoredLicense.refreshInterval)

    // 6 hours before 14d deadline: timer clamps to exact remaining time to deadline instead of overshooting.
    let sixHours: TimeInterval = 6 * 3_600
    let remainingToSixHoursBeforeDeadline =
        StoredLicense.offlineLeaseDuration - 2 * StoredLicense.refreshInterval - sixHours
    clock.advance(by: remainingToSixHoursBeforeDeadline)
    let finalRetryTask = manager.checkLease()
    await finalRetryTask?.value
    #expect(transport.requests.count == 4)
    #expect(timers.activeHandle?.interval == sixHours)

    // 1 second before 14d deadline: still allowed.
    clock.advance(by: sixHours - 1)
    #expect(manager.isBlockingStart == false)

    // At exact 14d deadline: timer fires and blocks the gate with no +0.05 margin.
    clock.advance(by: 1)
    timers.activeHandle?.fire()
    #expect(manager.gateState == .blocked)
    #expect(manager.isBlockingStart == true)
    #expect(transitions == [.blocked])
    #expect(timers.activeHandle == nil)
}

@MainActor @Test func offlineRefreshBlipRecoversOnNextRetryWhenBackOnline() async {
    let clock = FakeClock()
    let stored = makeStoredLicense(lastValidatedAt: clock.current)
    let storage = InMemoryLicenseStorage(stored: stored)
    let timers = FakeTimerScheduler()
    let transport = ScriptedTransport { _ in throw URLError(.notConnectedToInternet) }
    let manager = makeManager(storage: storage, transport: transport, clock: clock, timers: timers)

    let launchTask = manager.startMonitoring()
    await launchTask?.value
    #expect(timers.activeHandle?.interval == StoredLicense.refreshInterval)

    // Offline at 12h: silent failure, next retry scheduled in 12h.
    clock.advance(by: StoredLicense.refreshInterval)
    let offlineTask = manager.checkLease()
    await offlineTask?.value
    #expect(manager.storedLicense?.lastValidatedAt == stored.lastValidatedAt)
    #expect(timers.activeHandle?.interval == StoredLicense.refreshInterval)

    // Network returns before 24h: the next timer tick refreshes the 14-day lease automatically.
    transport.setHandler { request in
        httpResponse(for: request, status: 200, json: validationValidJSON())
    }
    clock.advance(by: StoredLicense.refreshInterval)
    let recoveryTask = manager.checkLease()
    await recoveryTask?.value
    #expect(manager.storedLicense?.lastValidatedAt == clock.current)
    #expect(manager.gateState == .allowed)
    #expect(timers.activeHandle?.interval == StoredLicense.refreshInterval)
}

@MainActor @Test func retryCleanupIsIgnoredWhileActivationIsInFlight() async {
    let clock = FakeClock()
    let stored = makeStoredLicense(instanceId: "inst-old", lastValidatedAt: clock.current)
    let failingStorage = InMemoryLicenseStorage(stored: stored)
    failingStorage.deleteError = CocoaError(.fileWriteNoPermission)
    let revokedStore = InMemoryRevokedStore(revokedID: "inst-old")

    let gate = RequestGate()
    let transport = ScriptedTransport { request in
        try await withCheckedThrowingContinuation { continuation in
            gate.continuation = continuation
            gate.onStarted?()
        }
    }
    let manager = makeManager(storage: failingStorage, revokedStore: revokedStore, transport: transport, clock: clock)
    #expect(manager.cleanupPending == true)

    var activateTask: Task<Void, Never>?
    await withCheckedContinuation { started in
        gate.onStarted = { started.resume() }
        activateTask = Task { await manager.activate(key: "MIR-NEW-KEY") }
    }

    // Even if storage becomes writable mid-activation, retryCleanup must not run while isBusy is true.
    failingStorage.deleteError = nil
    manager.retryCleanup()
    #expect(manager.cleanupPending == true)
    #expect(manager.isBusy == true)

    let request = transport.requests[0]
    gate.continuation?.resume(
        returning: httpResponse(
            for: request, status: 201, json: activationJSON(key: "MIR-NEW-KEY", instanceId: "inst-new")))
    await activateTask?.value

    #expect(manager.storedLicense?.instanceId == "inst-new")
    #expect(manager.cleanupPending == false)
    #expect(manager.gateState == .allowed)
}

@MainActor @Test func twelveHourRefreshUpdatesLeaseWhenOnline() async {
    let clock = FakeClock()
    let stored = makeStoredLicense(lastValidatedAt: clock.current)
    let storage = InMemoryLicenseStorage(stored: stored)
    let timers = FakeTimerScheduler()
    let transport = ScriptedTransport { request in
        httpResponse(for: request, status: 200, json: validationValidJSON())
    }
    let manager = makeManager(storage: storage, transport: transport, clock: clock, timers: timers)

    clock.advance(by: StoredLicense.refreshInterval)
    let refreshTask = manager.checkLease()
    await refreshTask?.value

    #expect(transport.requests.count == 1)
    #expect(manager.storedLicense?.lastValidatedAt == clock.current)
    #expect(manager.notice == nil)
    #expect(timers.activeHandle?.interval == StoredLicense.refreshInterval)
}

@MainActor @Test func systemClockBackdateAndRestoreReconcilesGateViaNotification() async {
    let clock = FakeClock()
    let stored = makeStoredLicense(lastValidatedAt: clock.current)
    let storage = InMemoryLicenseStorage(stored: stored)
    let center = NotificationCenter()
    let timers = FakeTimerScheduler()
    let transport = ScriptedTransport { _ in throw URLError(.notConnectedToInternet) }
    let manager = makeManager(
        storage: storage, transport: transport, clock: clock, notificationCenter: center, timers: timers)
    var transitions: [LicenseGateState] = []
    manager.onGateChange = { transitions.append($0) }

    let launchTask = manager.startMonitoring()
    await launchTask?.value

    // Backdating the clock by 2 hours expires the lease immediately on NSSystemClockDidChange.
    clock.advance(by: -2 * 3_600)
    center.post(name: .NSSystemClockDidChange, object: nil)
    #expect(manager.gateState == .blocked)
    #expect(transitions == [.blocked])
    #expect(timers.activeHandle == nil)

    // Restoring the clock unblocks the gate and re-arms the lease timer.
    clock.advance(by: 2 * 3_600)
    center.post(name: .NSSystemClockDidChange, object: nil)
    #expect(manager.gateState == .allowed)
    #expect(transitions == [.blocked, .allowed])
    #expect(timers.activeHandle != nil)

    manager.stopMonitoring()
}

@MainActor @Test func staleBackgroundValidationCannotOverwriteDeactivationOrNewActivation() async {
    let clock = FakeClock()
    let stored = makeStoredLicense(instanceId: "inst-old", lastValidatedAt: clock.current)
    let storage = InMemoryLicenseStorage(stored: stored)

    let gate = RequestGate()

    let transport = ScriptedTransport { request in
        if request.url?.absoluteString.hasSuffix("/license/validate/") == true {
            return try await withCheckedThrowingContinuation { continuation in
                gate.continuation = continuation
                gate.onStarted?()
            }
        }
        if request.url?.absoluteString.hasSuffix("/license/deactivate/") == true {
            return httpResponse(for: request, status: 200, json: #"{"message":"Deactivated"}"#)
        }
        return httpResponse(
            for: request, status: 201, json: activationJSON(key: "MIR-NEW-KEY", instanceId: "inst-new"))
    }
    let manager = makeManager(storage: storage, transport: transport, clock: clock)

    // Start a slow background validation, then deactivate before it finishes.
    var firstValidationTask: Task<Void, Never>?
    await withCheckedContinuation { started in
        gate.onStarted = { started.resume() }
        firstValidationTask = Task { await manager.validate(silentOnNetworkError: true) }
    }

    await manager.deactivate()
    let deactivationNotice = manager.notice
    #expect(manager.storedLicense == nil)
    #expect(manager.gateState == .blocked)
    #expect(deactivationNotice?.severity == .info)

    // Resume the stale validation as valid: it must not resurrect the old license or clear the notice.
    let staleRequest = transport.requests.first { $0.url?.absoluteString.hasSuffix("/license/validate/") == true }!
    gate.continuation?.resume(
        returning: httpResponse(for: staleRequest, status: 200, json: validationValidJSON()))
    await firstValidationTask?.value

    #expect(manager.storedLicense == nil)
    #expect(manager.gateState == .blocked)
    #expect(manager.notice == deactivationNotice)

    // Now activate a new license, suspend a background validation for it, then supersede with another activation.
    await manager.activate(key: "MIR-NEW-KEY")
    #expect(manager.storedLicense?.instanceId == "inst-new")
    #expect(manager.gateState == .allowed)

    gate.continuation = nil
    var secondValidationTask: Task<Void, Never>?
    await withCheckedContinuation { started in
        gate.onStarted = { started.resume() }
        secondValidationTask = Task { await manager.validate(silentOnNetworkError: true) }
    }

    transport.setHandler { request in
        httpResponse(for: request, status: 201, json: activationJSON(key: "MIR-NEWER-KEY", instanceId: "inst-newer"))
    }
    await manager.activate(key: "MIR-NEWER-KEY")
    #expect(manager.storedLicense?.instanceId == "inst-newer")

    // Resume the stale validation as invalid: it must not revoke the newer license.
    gate.continuation?.resume(
        returning: httpResponse(
            for: staleRequest, status: 404,
            json: #"{"valid":false,"code":"REVOKED","detail":"Old instance revoked"}"#))
    await secondValidationTask?.value

    #expect(manager.storedLicense?.instanceId == "inst-newer")
    #expect(manager.gateState == .allowed)
    #expect(manager.notice == nil)
}
