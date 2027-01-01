import Foundation
import Testing

@testable import MiriCore

/// Compiles `Localization/Localizable.xcstrings` once per test process and parses its JSON catalog.
final class CompiledLocalizationCatalog: @unchecked Sendable {
    static let shared = CompiledLocalizationCatalog()

    let directory: URL
    let bundle: Bundle
    private let strings: [String: [String: String]]

    private init() {
        let repoRoot = URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let catalog = repoRoot.appending(path: "Localization/Localizable.xcstrings")
        let dir = FileManager.default.temporaryDirectory
            .appending(path: "miri-compiled-catalog-\(ProcessInfo.processInfo.processIdentifier)")
        try? FileManager.default.removeItem(at: dir)
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let compile = Process()
        compile.executableURL = URL(filePath: "/usr/bin/xcrun")
        compile.arguments = ["xcstringstool", "compile", catalog.path, "--output-directory", dir.path]
        try! compile.run()
        compile.waitUntilExit()
        precondition(compile.terminationStatus == 0, "xcstringstool compile failed with \(compile.terminationStatus)")

        self.directory = dir
        self.bundle = Bundle(url: dir)!
        atexit {
            try? FileManager.default.removeItem(at: CompiledLocalizationCatalog.shared.directory)
        }

        let data = try! Data(contentsOf: catalog)
        let root = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        let rawStrings = root["strings"] as! [String: Any]
        var parsed: [String: [String: String]] = [:]
        for (key, value) in rawStrings {
            guard let entry = value as? [String: Any],
                let localizations = entry["localizations"] as? [String: Any]
            else { continue }
            var byLang: [String: String] = [:]
            for (lang, locValue) in localizations {
                if let loc = locValue as? [String: Any],
                    let unit = loc["stringUnit"] as? [String: Any],
                    let text = unit["value"] as? String
                {
                    byLang[lang] = text
                }
            }
            parsed[key] = byLang
        }
        self.strings = parsed
    }

    func bundle(for language: String) throws -> Bundle {
        try #require(Bundle(url: directory.appending(path: "\(language).lproj")))
    }

    func translation(_ key: String, language: String) throws -> String {
        try #require(strings[key]?[language])
    }

    func translations(for key: String) -> [(language: String, value: String)] {
        (strings[key] ?? [:]).sorted { $0.key < $1.key }.map { (language: $0.key, value: $0.value) }
    }
}

extension SetupObservation {
    static func ready(
        accessibilityTrusted: Bool = true,
        spansDisplays: Bool? = false,
        stageManager: Bool? = false,
        threeFingerSwipe: Int? = 0,
        fourFingerSwipe: Int? = 0,
        threeFingerDrag: Bool? = false,
        edgeTiling: Bool? = false,
        menuBarTiling: Bool? = false,
        optionDragTiling: Bool? = false,
        hasTrackpad: Bool = true,
        runningBundleIdentifiers: Set<String> = ["com.apple.finder"],
        runningProcessNames: Set<String> = ["Finder"],
        macOSMajorVersion: Int = 27,
        macOSMinorVersion: Int = 0,
        threeFingerVerticalSwipe: Int? = 0,
        fourFingerVerticalSwipe: Int? = 0
    ) -> SetupObservation {
        SetupObservation(
            accessibilityTrusted: accessibilityTrusted,
            spansDisplays: spansDisplays,
            stageManager: stageManager,
            threeFingerSwipe: threeFingerSwipe,
            fourFingerSwipe: fourFingerSwipe,
            threeFingerDrag: threeFingerDrag,
            edgeTiling: edgeTiling,
            menuBarTiling: menuBarTiling,
            optionDragTiling: optionDragTiling,
            hasTrackpad: hasTrackpad,
            runningBundleIdentifiers: runningBundleIdentifiers,
            runningProcessNames: runningProcessNames,
            macOSMajorVersion: macOSMajorVersion,
            macOSMinorVersion: macOSMinorVersion,
            threeFingerVerticalSwipe: threeFingerVerticalSwipe,
            fourFingerVerticalSwipe: fourFingerVerticalSwipe)
    }
}

@MainActor final class FakeEngine: EngineProcess {
    let pid: Int32
    let onExit: @MainActor (Int32) -> Void
    var interrupts = 0
    var hiddenWindowRequests = 0
    var kills = 0
    /// When true, the fake exits as soon as it is interrupted, like an engine whose cleanup finishes.
    var exitsOnInterrupt = true

    init(pid: Int32, onExit: @escaping @MainActor (Int32) -> Void) {
        self.pid = pid
        self.onExit = onExit
    }

    func interrupt() {
        interrupts += 1
        if exitsOnInterrupt { onExit(0) }
    }

    func returnHiddenWindows() { hiddenWindowRequests += 1 }

    func kill() {
        kills += 1
        onExit(9)
    }

    func crash() { onExit(6) }
}

@MainActor final class FakeLauncher: EngineLauncher {
    var engines: [FakeEngine] = []
    var failure: Error?

    func launch(onExit: @escaping @MainActor (Int32) -> Void) throws -> any EngineProcess {
        if let failure { throw failure }
        let engine = FakeEngine(pid: Int32(100 + engines.count), onExit: onExit)
        engines.append(engine)
        return engine
    }
}

struct TestStorageError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

final class TempDirectory {
    let url: URL

    init(prefix: String = "miri-test", create: Bool = true) throws {
        url = FileManager.default.temporaryDirectory
            .appending(path: "\(prefix)-\(UUID().uuidString)")
        if create {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    func child(_ path: String) -> URL {
        url.appending(path: path)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Deterministic PRNG so every property and wire test failure is reproducible by seed.
struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    init(state: UInt64) {
        self.state = state
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func bool() -> Bool { next() & 1 == 1 }
    mutating func nextBool() -> Bool { bool() }
    mutating func nextInt(_ upperBound: Int) -> Int { Int(next() % UInt64(upperBound)) }

    mutating func int(in range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound) &+ 1
        return range.lowerBound + Int(next() % span)
    }

    mutating func double(in range: ClosedRange<Double>) -> Double {
        let unit = Double(next() >> 11) / Double(1 << 53)
        return range.lowerBound + unit * (range.upperBound - range.lowerBound)
    }

    mutating func pick<T>(_ items: [T]) -> T {
        items[Int(next() % UInt64(items.count))]
    }

    mutating func string(alphabet: [Character], length: ClosedRange<Int>) -> String {
        let count = int(in: length)
        var result = ""
        result.reserveCapacity(count)
        for _ in 0..<count {
            result.append(pick(alphabet))
        }
        return result
    }
}

final class FakeMonotonicClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = ContinuousClock.now

    func now() -> ContinuousClock.Instant { lock.withLock { current } }
    func advance(by duration: Duration) { lock.withLock { current = current.advanced(by: duration) } }
}

final class RequestGate: @unchecked Sendable {
    var onStarted: (() -> Void)?
    var continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>?
}

final class InMemoryLicenseStorage: LicenseStorage, @unchecked Sendable {
    var stored: StoredLicense?
    var saveError: Error?
    var deleteError: Error?
    var saveCount = 0

    init(stored: StoredLicense? = nil) {
        self.stored = stored
    }

    func load() -> StoredLicense? { stored }

    func save(_ license: StoredLicense?) throws {
        if let license {
            saveCount += 1
            if let saveError { throw saveError }
            stored = license
        } else {
            if let deleteError { throw deleteError }
            stored = nil
        }
    }
}

@MainActor final class InMemoryRevokedStore: RevokedLicenseStore {
    var revokedID: String?

    init(revokedID: String? = nil) {
        self.revokedID = revokedID
    }

    func loadRevokedInstanceID() -> String? { revokedID }
    func saveRevokedInstanceID(_ instanceID: String?) { revokedID = instanceID }
}

final class FakeClock: @unchecked Sendable {
    var current: Date

    init(_ start: Date = Date(timeIntervalSince1970: 1_750_000_000)) {
        current = start
    }

    func advance(by interval: TimeInterval) {
        current = current.addingTimeInterval(interval)
    }
}

@MainActor final class FakeTimerHandle: LicenseTimerHandle {
    let interval: TimeInterval
    private let handler: @MainActor () -> Void
    private(set) var invalidated = false

    init(interval: TimeInterval, handler: @escaping @MainActor () -> Void) {
        self.interval = interval
        self.handler = handler
    }

    func invalidate() {
        invalidated = true
    }

    func fire() {
        guard !invalidated else { return }
        invalidated = true
        handler()
    }
}

@MainActor final class FakeTimerScheduler {
    private(set) var handles: [FakeTimerHandle] = []

    var activeHandle: FakeTimerHandle? { handles.last(where: { !$0.invalidated }) }

    func schedule(interval: TimeInterval, handler: @escaping @MainActor () -> Void) -> any LicenseTimerHandle {
        let handle = FakeTimerHandle(interval: interval, handler: handler)
        handles.append(handle)
        return handle
    }
}

final class ScriptedTransport: KelviqHTTPTransport, @unchecked Sendable {
    var requests: [URLRequest] = []
    private var handler: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    init(handler: @escaping @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)) {
        self.handler = handler
    }

    func setHandler(_ handler: @escaping @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)) {
        self.handler = handler
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        return try await handler(request)
    }
}

func httpResponse(for request: URLRequest, status: Int, json: String) -> (Data, HTTPURLResponse) {
    let response = HTTPURLResponse(
        url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
    return (Data(json.utf8), response)
}

func activationJSON(
    key: String = "MIR-TEST-1111-2222",
    instanceId: String = "inst-1",
    usage: Int = 1,
    limit: Int = 3
) -> String {
    """
    {
      "instanceId": "\(instanceId)",
      "activatedAt": "2026-12-09T07:00:00Z",
      "expiresOn": null,
      "license": {
        "id": "lic-1",
        "licenseKey": "\(key)",
        "activationUsage": \(usage),
        "activationLimit": \(limit),
        "enabled": true,
        "customer": { "email": "buyer@example.com" },
        "plan": { "identifier": "miri-3-macs", "name": "3 Macs License" }
      }
    }
    """
}

func validationValidJSON(
    key: String = "MIR-TEST-1111-2222",
    usage: Int = 2,
    limit: Int = 3,
    detail: String = "Valid"
) -> String {
    """
    {
      "valid": true,
      "code": "VALID",
      "detail": "\(detail)",
      "license": {
        "id": "lic-1",
        "licenseKey": "\(key)",
        "activationUsage": \(usage),
        "activationLimit": \(limit),
        "enabled": true,
        "customer": { "email": "buyer@example.com" },
        "plan": { "identifier": "miri-3-macs", "name": "3 Macs License" }
      }
    }
    """
}

func makeStoredLicense(
    key: String = "MIR-TEST-1111-2222",
    instanceId: String = "inst-1",
    hardwareUUID: String = "MAC-A",
    lastValidatedAt: Date = Date(timeIntervalSince1970: 1_750_000_000),
    environment: KelviqEnvironment = .sandbox
) -> StoredLicense {
    StoredLicense(
        licenseKey: key,
        instanceId: instanceId,
        hardwareUUID: hardwareUUID,
        planIdentifier: "miri-3-macs",
        planName: "3 Macs License",
        customerEmail: "buyer@example.com",
        activationUsage: 1,
        activationLimit: 3,
        activatedAt: "2026-12-09T07:00:00Z",
        expiresOn: nil,
        lastValidatedAt: lastValidatedAt,
        environment: environment
    )
}

@MainActor
func makeManager(
    configuration: LicenseConfiguration = LicenseConfiguration(
        environment: .sandbox,
        clientAPIKey: "client-key",
        productID: nil,
        enforcementActive: true
    ),
    storage: InMemoryLicenseStorage = InMemoryLicenseStorage(),
    revokedStore: InMemoryRevokedStore = InMemoryRevokedStore(),
    hardwareUUID: String = "MAC-A",
    transport: ScriptedTransport,
    clock: FakeClock = FakeClock(),
    notificationCenter: NotificationCenter = NotificationCenter(),
    timers: FakeTimerScheduler = FakeTimerScheduler()
) -> LicenseManager {
    LicenseManager(
        configuration: configuration,
        storage: storage,
        revokedStore: revokedStore,
        hardwareUUID: hardwareUUID,
        transport: transport,
        now: { clock.current },
        appVersion: "1.2.3",
        osVersion: "macOS 27",
        instanceName: { "Test Mac" },
        notificationCenter: notificationCenter,
        scheduleTimer: { interval, handler in timers.schedule(interval: interval, handler: handler) }
    )
}
