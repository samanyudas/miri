import Foundation

/// App-wide bundle, engine, and support identity shared across MiriCore and Miri.
public enum AppIdentity {
    public static let releaseBundleID = "io.github.samanyudas.miri"
    public static let developerBundleID = "io.github.samanyudas.miri.dev"
    public static let engineExecutableName = "miri-engine"
    public static let supportEmail = "support@miriwm.app"  // Not interface text
    public static let windowAutosavePrefix = "Miri."  // Not interface text

    public static func engineServiceName(for bundleID: String) -> String {
        "\(bundleID).engine"
    }

    static func staticURL(_ raw: StaticString) -> URL {
        guard let url = URL(string: "\(raw)") else {
            preconditionFailure("Invalid static URL: \(raw)")
        }
        return url
    }
}

/// Support email addresses for feedback and bug reports.
/// Each opens the user's own mail app with no diagnostics pre-filled, so opening one sends nothing from the Mac.
public enum Feedback {
    public static let email = AppIdentity.staticURL(
        "mailto:support@miriwm.app?subject=Feedback:%20"  // Not interface text
    )
    public static let bugReport = AppIdentity.staticURL(
        "mailto:support@miriwm.app?subject=Bug%20Report:%20"  // Not interface text
    )
    public static let licenseHelp = AppIdentity.staticURL(
        "mailto:support@miriwm.app?subject=License%20Help:%20"  // Not interface text
    )
}
