import Foundation

/// A problem that stops Miri from using or changing its configuration file. Miri keeps the last valid settings.
public enum ConfigurationIssue: Error, Equatable, Sendable, CustomStringConvertible {
    case invalidTOML(TOMLError)
    case invalidValue(key: String, message: String)
    case unreadable(String)
    case unwritable(String)
    case notEditable(String)

    public var description: String {
        switch self {
        case .invalidTOML(let error):
            String(localized: "The configuration file is not valid TOML. \(error.description)")
        case .invalidValue(_, let message): message
        case .unreadable(let reason): String(localized: "Miri cannot read the configuration file. \(reason)")
        case .unwritable(let reason): String(localized: "Miri cannot save the configuration file. \(reason)")
        case .notEditable(let reason): reason
        }
    }

    private static let menuSummaryLimit = 80

    /// One line for the menu bar menu, cut to fit with the line number before the message so the cut keeps it.
    public var menuSummary: String {
        let summary =
            switch self {
            case .invalidTOML(let error):
                String(localized: "Configuration error on line \(error.line): \(error.message)")
            default: String(localized: "Configuration error: \(description)")
            }
        guard summary.count > Self.menuSummaryLimit else { return summary }
        return summary.prefix(Self.menuSummaryLimit - 1) + "…"
    }
}
