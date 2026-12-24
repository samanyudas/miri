import Foundation
import Observation

/// Parsed `miri://` deep links handled by Miri.
public enum MiriDeepLink: Equatable, Sendable {
    /// `miri://activate?key=MIR...` with a trimmed key that satisfies `MiriLicenseKey.hasValidPrefix`.
    case activate(key: String)
    /// `miri://activate` with a missing, empty, or non-`MIR` key.
    case invalidActivationKey
    /// A URL with another scheme or an unrecognized `miri://` route.
    case unsupported

    public static let scheme = "miri"  // Not interface text
    public static let activateHost = "activate"  // Not interface text

    public static func parse(_ url: URL) -> MiriDeepLink {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            components.scheme?.lowercased() == scheme
        else {
            return .unsupported
        }
        guard components.host?.lowercased() == activateHost,
            components.path.isEmpty || components.path == "/"
        else {
            return .unsupported
        }
        let rawKey = components.queryItems?.first(where: { $0.name.lowercased() == "key" })?.value
        guard let rawKey else {
            return .invalidActivationKey
        }
        let normalized = MiriLicenseKey.normalized(rawKey)
        guard !normalized.isEmpty, MiriLicenseKey.hasValidPrefix(normalized) else {
            return .invalidActivationKey
        }
        return .activate(key: normalized)
    }

    /// Formats a license key as `MIR-...1234` for UI display, matching `StoredLicense.maskedKey`.
    public static func maskedKey(_ raw: String) -> String {
        let trimmed = MiriLicenseKey.normalized(raw)
        guard trimmed.count > 8 else { return trimmed }
        return "\(trimmed.prefix(4))...\(trimmed.suffix(4))"
    }
}

/// Pure routing decision for an incoming `miri://` deep link given the current license state.
public enum LicenseDeepLinkAction: Equatable, Sendable {
    /// Ignore an unrecognized URL without disturbing the user.
    case ignore
    /// Bring Miri forward and show an invalid-key error without modifying the stored license.
    case showInvalidKey(showInSettings: Bool)
    /// Open the license gate, pre-fill `key`, and trigger activation automatically.
    case activateInGate(key: String)
    /// Already actively licensed with the same key; show Settings > License with confirmation feedback.
    case alreadyActive(maskedKey: String)
    /// Stored license matches the key, but its offline lease expired; re-verify it in the license gate.
    case verifyExpiredLease
    /// Already activated with a different key; ask for 1-click confirmation before replacing.
    case confirmReplace(
        currentMaskedKey: String,
        newKey: String,
        newMaskedKey: String,
        showInSettings: Bool
    )

    public static func decide(
        for link: MiriDeepLink,
        accessState: LicenseAccessState,
        cleanupPending: Bool,
        isBlockingStart: Bool
    ) -> LicenseDeepLinkAction {
        let hasActiveInSettings = !isBlockingStart && accessState.isAllowedToRun
        switch link {
        case .unsupported:
            return .ignore
        case .invalidActivationKey:
            return .showInvalidKey(showInSettings: hasActiveInSettings)
        case .activate(let key):
            if cleanupPending {
                return .activateInGate(key: key)
            }
            switch accessState {
            case .unlicensed:
                return .activateInGate(key: key)
            case .licensed(let stored):
                if keysMatch(stored.licenseKey, key) {
                    return .alreadyActive(maskedKey: stored.maskedKey)
                }
                return .confirmReplace(
                    currentMaskedKey: stored.maskedKey,
                    newKey: key,
                    newMaskedKey: MiriDeepLink.maskedKey(key),
                    showInSettings: !isBlockingStart
                )
            case .leaseExpired(let expired):
                if keysMatch(expired.licenseKey, key) {
                    return .verifyExpiredLease
                }
                return .confirmReplace(
                    currentMaskedKey: expired.maskedKey,
                    newKey: key,
                    newMaskedKey: MiriDeepLink.maskedKey(key),
                    showInSettings: !isBlockingStart
                )
            }
        }
    }

    private static func keysMatch(_ lhs: String, _ rhs: String) -> Bool {
        MiriLicenseKey.normalized(lhs).caseInsensitiveCompare(MiriLicenseKey.normalized(rhs)) == .orderedSame
    }
}

/// Pending 1-click confirmation when a `miri://activate` link arrives with a different key than the active license.
public struct PendingLicenseReplacement: Equatable, Sendable {
    public let currentMaskedKey: String
    public let newKey: String
    public let newMaskedKey: String

    public init(currentMaskedKey: String, newKey: String, newMaskedKey: String) {
        self.currentMaskedKey = currentMaskedKey
        self.newKey = newKey
        self.newMaskedKey = newMaskedKey
    }
}

/// Which Miri window should be brought forward for a license deep link.
public enum LicenseDeepLinkSurface: Equatable, Sendable {
    case licenseGate
    case licenseSettings
}

/// Coordinates `miri://activate` deep links with `LicenseManager`, pre-filling the key field,
/// showing feedback notices, and gating license replacement behind a 1-click confirmation.
@MainActor @Observable public final class LicenseDeepLinkHandler {
    public private(set) var prefilledKey: String?
    public private(set) var prefillVersion: Int = 0
    public private(set) var pendingReplacement: PendingLicenseReplacement?
    public private(set) var notice: LicenseNotice?

    @ObservationIgnored private let deactivateSuperseded: @Sendable (StoredLicense, LicenseConfiguration) async -> Void

    public init(
        deactivateSuperseded: (@Sendable (StoredLicense, LicenseConfiguration) async -> Void)? = nil
    ) {
        self.deactivateSuperseded = deactivateSuperseded ?? Self.defaultDeactivateSuperseded
    }

    private static let defaultDeactivateSuperseded: @Sendable (StoredLicense, LicenseConfiguration) async -> Void = {
        previous, configuration in
        guard previous.environment == configuration.environment,
            let apiKey = configuration.clientAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines),
            !apiKey.isEmpty
        else { return }
        let client = KelviqLicenseClient(environment: configuration.environment, clientAPIKey: apiKey)
        do {
            _ = try await client.deactivate(licenseKey: previous.licenseKey, instanceId: previous.instanceId)
        } catch {
            // Best-effort seat cleanup after the replacement license is already saved locally.
        }
    }

    /// Picks the last recognized `miri://` link in a batch so extra or unrecognized URLs never race.
    public static func selectLink(from urls: [URL]) -> MiriDeepLink? {
        for url in urls.reversed() {
            let parsed = MiriDeepLink.parse(url)
            if parsed != .unsupported {
                return parsed
            }
        }
        return nil
    }

    @discardableResult
    public func handle(
        urls: [URL],
        license: LicenseManager,
        openSurface: @escaping @MainActor (LicenseDeepLinkSurface) -> Void,
        onActivationSucceeded: @escaping @MainActor () -> Void
    ) -> Task<Void, Never>? {
        guard let link = Self.selectLink(from: urls) else { return nil }
        return handle(
            link: link,
            license: license,
            openSurface: openSurface,
            onActivationSucceeded: onActivationSucceeded
        )
    }

    @discardableResult
    public func handle(
        link: MiriDeepLink,
        license: LicenseManager,
        openSurface: @escaping @MainActor (LicenseDeepLinkSurface) -> Void,
        onActivationSucceeded: @escaping @MainActor () -> Void
    ) -> Task<Void, Never>? {
        let action = LicenseDeepLinkAction.decide(
            for: link,
            accessState: license.accessState,
            cleanupPending: license.cleanupPending,
            isBlockingStart: license.isBlockingStart
        )
        switch action {
        case .ignore:
            return nil

        case .showInvalidKey(let showInSettings):
            pendingReplacement = nil
            notice = LicenseNotice(
                severity: .error,
                title: String(localized: "Invalid activation link"),
                detail: String(
                    localized: "License keys start with MIR. Check the activation link in your receipt email.")
            )
            openSurface(showInSettings ? .licenseSettings : .licenseGate)
            return nil

        case .alreadyActive(let maskedKey):
            pendingReplacement = nil
            notice = LicenseNotice(
                severity: .success,
                title: String(localized: "License already active"),
                detail: String(localized: "Key \(maskedKey) is already active on this Mac.")
            )
            openSurface(.licenseSettings)
            return nil

        case .confirmReplace(let currentMaskedKey, let newKey, let newMaskedKey, let showInSettings):
            notice = nil
            pendingReplacement = PendingLicenseReplacement(
                currentMaskedKey: currentMaskedKey,
                newKey: newKey,
                newMaskedKey: newMaskedKey
            )
            openSurface(showInSettings ? .licenseSettings : .licenseGate)
            return nil

        case .activateInGate(let key):
            pendingReplacement = nil
            prefilledKey = key
            prefillVersion &+= 1
            openSurface(.licenseGate)
            guard !license.isBusy else { return nil }
            let previousInstanceId = license.storedLicense?.instanceId
            notice = nil
            return Task { @MainActor [weak self] in
                await license.activate(key: key)
                guard let self else { return }
                if license.notice == nil,
                    let updated = license.storedLicense,
                    updated.instanceId != previousInstanceId
                {
                    self.prefilledKey = nil
                    self.notice = LicenseNotice(
                        severity: .success,
                        title: String(localized: "License activated"),
                        detail: String(localized: "Your license is active on this Mac.")
                    )
                    onActivationSucceeded()
                }
            }

        case .verifyExpiredLease:
            pendingReplacement = nil
            openSurface(.licenseGate)
            guard !license.isBusy else { return nil }
            notice = nil
            return Task { @MainActor in
                await license.validate(silentOnNetworkError: false)
                if license.accessState.isAllowedToRun {
                    onActivationSucceeded()
                }
            }
        }
    }

    @discardableResult
    public func confirmReplacement(
        license: LicenseManager,
        onActivationSucceeded: @escaping @MainActor () -> Void
    ) -> Task<Void, Never>? {
        guard let pending = pendingReplacement, !license.isBusy else { return nil }
        let previous = license.storedLicense
        notice = nil
        return Task { @MainActor [weak self] in
            await license.activate(key: pending.newKey)
            guard let self else { return }
            if license.notice == nil,
                let updated = license.storedLicense,
                updated.instanceId != previous?.instanceId
            {
                if self.pendingReplacement == pending {
                    self.pendingReplacement = nil
                }
                self.notice = LicenseNotice(
                    severity: .success,
                    title: String(localized: "License activated"),
                    detail: String(localized: "Your license is active on this Mac.")
                )
                onActivationSucceeded()
                if let previous, previous.instanceId != updated.instanceId {
                    await self.deactivateSuperseded(previous, license.configuration)
                }
            }
        }
    }

    public func consumePrefilledKey() -> String? {
        defer { prefilledKey = nil }
        return prefilledKey
    }

    public func cancelReplacement() {
        pendingReplacement = nil
    }

    public func clearNotice() {
        notice = nil
    }
}
