import Foundation

/// Mirrors `SMAppService.Status` so MiriCore can model login-item decisions and notices without ServiceManagement.
public enum LoginItemServiceStatus: Equatable, Sendable, CaseIterable {
    case notRegistered
    case enabled
    case requiresApproval
    case notFound
}

/// What `AppModel` should ask `SMAppService.mainApp` to do when syncing the launch-at-login preference.
public enum LoginItemAction: Equatable, Sendable {
    case none
    case register
    case unregister
}

/// What Settings shows under Launch at login, and which action belongs beside the notice.
public enum LoginItemNotice: Equatable, Sendable {
    case notInApplications(String)
    case needsLoginItems(String)
    case failed(String)

    public var message: String {
        switch self {
        case .notInApplications(let message), .needsLoginItems(let message), .failed(let message):
            message
        }
    }
}

public enum LoginItemPolicy {
    /// Decides whether Miri should register or unregister the login item before reading its current status.
    /// When macOS holds the item in `.requiresApproval`, re-registering fails with `kSMErrorLaunchDeniedByUser`,
    /// so Miri leaves it alone and surfaces the approval notice instead. Turning the preference off still
    /// unregisters `.requiresApproval` so the denied item is removed from Login Items.
    public static func action(
        enabled: Bool, inApplicationsFolder: Bool, status: LoginItemServiceStatus
    ) -> LoginItemAction {
        guard inApplicationsFolder else { return .none }
        if enabled {
            switch status {
            case .notRegistered, .notFound: return .register
            case .enabled, .requiresApproval: return .none
            }
        } else {
            switch status {
            case .enabled, .requiresApproval: return .unregister
            case .notRegistered, .notFound: return .none
            }
        }
    }

    /// Maps the launch-at-login preference, install location, and observed `SMAppService.Status` to the Settings notice.
    public static func notice(
        enabled: Bool, inApplicationsFolder: Bool, status: LoginItemServiceStatus, failure: String? = nil
    ) -> LoginItemNotice? {
        guard inApplicationsFolder else {
            return enabled
                ? .notInApplications(
                    String(localized: "Launch at login takes effect after you move Miri to the Applications folder."))
                : nil
        }
        if enabled {
            switch status {
            case .enabled:
                return nil
            case .requiresApproval:
                return .needsLoginItems(
                    String(
                        localized:
                            "Miri will not start at login until you allow it in System Settings > General > Login Items."
                    ))
            case .notRegistered, .notFound:
                if let failure {
                    return .needsLoginItems(
                        String(
                            localized:
                                "Miri will not start at login. Check Miri in System Settings > General > Login Items. \(failure)"
                        ))
                }
                return .needsLoginItems(
                    String(
                        localized:
                            "Miri will not start at login. Check Miri in System Settings > General > Login Items."))
            }
        } else {
            switch status {
            case .enabled:
                if let failure {
                    return .needsLoginItems(
                        String(
                            localized:
                                "Miri is still set to start at login in System Settings > General > Login Items. \(failure)"
                        ))
                }
                return .needsLoginItems(
                    String(
                        localized: "Miri is still set to start at login in System Settings > General > Login Items."))
            case .requiresApproval, .notRegistered, .notFound:
                if let failure {
                    return .failed(String(localized: "Launch at login could not be changed. \(failure)"))
                }
                return nil
            }
        }
    }
}
