import CoreGraphics
import Foundation

/// Which System Settings action Miri is guiding the user through.
public enum SettingsGuideTarget: Equatable, Sendable {
    case accessibility
    case screenRecording
    case loginItems(enable: Bool)
    case setupCheck(title: String, detail: String)

    public init?(check: SetupCheck) {
        if check.id == .accessibility {
            self = .accessibility
            return
        }
        guard check.settingsURL != nil else { return nil }
        let detail: String
        switch check.status {
        case .passed:
            return nil
        case .problem(let text), .notChecked(let text), .unableToVerify(let text):
            detail = text
        }
        self = .setupCheck(title: check.title, detail: detail)
    }
}

/// Content rendered inside the floating System Settings guide panel.
public struct SettingsGuideContent: Equatable, Sendable {
    public let target: SettingsGuideTarget
    public let title: String
    public let instruction: String
    /// Whether System Settings accepts dragging Miri's app tile into its permission list.
    /// macOS 27.3's System & App Protection Override rejects dragged tiles.
    public let dragTileSupported: Bool

    /// Whether macOS requires the system Accessibility prompt (`AXTrustedCheckOptionPrompt`)
    /// to register the app instead of accepting drag-and-drop in System Settings.
    /// True only on macOS 27.3+ (System & App Protection Override); on earlier macOS versions,
    /// firing that prompt opens a duplicate system dialog and pre-inserts Miri as off, which blocks drag-and-drop.
    public static func requiresAccessibilitySystemPrompt(
        macOSMajorVersion: Int, macOSMinorVersion: Int
    ) -> Bool {
        macOSMajorVersion > 27 || (macOSMajorVersion == 27 && macOSMinorVersion >= 3)
    }

    public static func make(
        for target: SettingsGuideTarget, macOSMajorVersion: Int, macOSMinorVersion: Int
    ) -> SettingsGuideContent {
        let isProtected273 = requiresAccessibilitySystemPrompt(
            macOSMajorVersion: macOSMajorVersion, macOSMinorVersion: macOSMinorVersion)
        switch target {
        case .accessibility:
            if isProtected273 {
                return SettingsGuideContent(
                    target: target,
                    title: String(localized: "System & App Protection Override"),
                    instruction: String(
                        localized:
                            "Click the Privacy & Security notification, or add Miri in System & App Protection Override."
                    ),
                    dragTileSupported: false)
            }
            let pane =
                macOSMajorVersion >= 27
                ? String(localized: "Device Control and Data Access")
                : String(localized: "Accessibility")
            return SettingsGuideContent(
                target: target,
                title: pane,
                instruction: String(localized: "Drag Miri into the \(pane) list, or switch it on."),
                dragTileSupported: true)
        case .screenRecording:
            return SettingsGuideContent(
                target: target,
                title: String(localized: "Screen & System Audio Recording"),
                instruction: String(
                    localized: "Turn on Miri in Screen & System Audio Recording, then return to Miri."),
                dragTileSupported: false)
        case .loginItems(let enable):
            return SettingsGuideContent(
                target: target,
                title: String(localized: "Login Items & Extensions"),
                instruction: enable
                    ? String(localized: "Allow Miri under Open at Login or Allow in the Background.")
                    : String(localized: "Remove or turn off Miri under Open at Login or Allow in the Background."),
                dragTileSupported: false)
        case .setupCheck(let title, let detail):
            return SettingsGuideContent(
                target: target,
                title: title,
                instruction: detail,
                dragTileSupported: false)
        }
    }
}

/// One on-screen window entry from `CGWindowListCopyWindowInfo`, normalized to AppKit (bottom-left) coordinates.
public struct GuideWindowSnapshot: Equatable, Sendable {
    public let pid: Int32
    public let layer: Int32
    public let alpha: Double
    public let frame: CGRect
    public let ownerName: String
    public let isSettingsOwner: Bool

    public init(
        pid: Int32, layer: Int32, alpha: Double, frame: CGRect, ownerName: String, isSettingsOwner: Bool
    ) {
        self.pid = pid
        self.layer = layer
        self.alpha = alpha
        self.frame = frame
        self.ownerName = ownerName
        self.isSettingsOwner = isSettingsOwner
    }
}

/// Result of inspecting on-screen windows for System Settings and blocking system sheets or prompts.
public struct GuideWindowAnalysis: Equatable, Sendable {
    public let settingsFrame: CGRect?
    public let hasBlockingSheetOrPrompt: Bool

    public init(settingsFrame: CGRect?, hasBlockingSheetOrPrompt: Bool) {
        self.settingsFrame = settingsFrame
        self.hasBlockingSheetOrPrompt = hasBlockingSheetOrPrompt
    }
}

public enum SettingsGuidePlacement {
    // Not interface text: macOS system process owner names from CGWindowList.
    public static let systemPromptOwners: Set<String> = [
        "SecurityAgent",
        "CoreServicesUIAgent",
        "LocalAuthenticationUIAgent",
        "UniversalAccessAuthWarn",
        "Open and Save Panel Service",
        "UserNotificationCenter",
    ]

    // Not interface text: macOS desktop chrome owner names from CGWindowList.
    public static let ignoredChromeOwners: Set<String> = [
        "Window Server",
        "Dock",
        "Control Center",
        "Notification Center",
        "SystemUIServer",
        "Spotlight",
    ]

    /// Analyzes on-screen windows in front-to-back order to find System Settings and detect any modal sheet,
    /// security/TCC prompt, or unknown macOS 27.3 XPC sheet overlapping System Settings in front of it.
    public static func analyzeWindows(
        _ windows: [GuideWindowSnapshot], ownPID: Int32, modalLayer: Int32
    ) -> GuideWindowAnalysis {
        var mainSettingsFrame: CGRect?
        var mainSettingsIndex: Int?
        var hasBlocking = false

        for (index, window) in windows.enumerated() {
            guard window.alpha > 0.01, window.frame.width >= 80, window.frame.height >= 40 else { continue }
            guard window.pid != ownPID, !ignoredChromeOwners.contains(window.ownerName) else { continue }

            if systemPromptOwners.contains(window.ownerName) {
                hasBlocking = true
                continue
            }

            if window.isSettingsOwner {
                if window.layer >= modalLayer {
                    hasBlocking = true
                }
                let area = window.frame.width * window.frame.height
                let currentBestArea = mainSettingsFrame.map { $0.width * $0.height } ?? -1
                if area > currentBestArea {
                    mainSettingsFrame = window.frame
                    mainSettingsIndex = index
                }
            }
        }

        if !hasBlocking, let settingsFrame = mainSettingsFrame, let settingsIndex = mainSettingsIndex {
            for window in windows.prefix(settingsIndex) {
                guard window.alpha > 0.01, window.frame.width >= 80, window.frame.height >= 40 else { continue }
                guard window.pid != ownPID, !ignoredChromeOwners.contains(window.ownerName) else { continue }
                if window.isSettingsOwner {
                    if window.layer >= modalLayer || window.frame.intersects(settingsFrame) {
                        hasBlocking = true
                        break
                    }
                    continue
                }
                if window.layer >= 0, window.layer <= modalLayer, window.frame.intersects(settingsFrame) {
                    hasBlocking = true
                    break
                }
            }
        }

        return GuideWindowAnalysis(settingsFrame: mainSettingsFrame, hasBlockingSheetOrPrompt: hasBlocking)
    }

    /// Computes the AppKit origin (bottom-left) for the guide panel.
    /// When `preferBottom` is true (drag-tile guides on macOS 15-27.2), tries below System Settings first for a
    /// shorter drag into the list. Otherwise (macOS 27.3+ and non-drag guides), prefers above System Settings,
    /// then below, then near the top of `visible` so it never covers bottom approval buttons.
    public static func origin(
        settings: CGRect, visible: CGRect, panel: CGSize, preferBottom: Bool = false
    ) -> CGPoint {
        let gap: CGFloat = 10
        let margin: CGFloat = 12

        let minX = visible.minX + margin
        let maxX = max(minX, visible.maxX - panel.width - margin)
        let x = min(max(settings.midX - panel.width / 2, minX), maxX)

        let aboveY = settings.maxY + gap
        let fitsAbove = aboveY + panel.height <= visible.maxY - margin
        let belowY = settings.minY - panel.height - gap
        let fitsBelow = belowY >= visible.minY + margin

        if preferBottom {
            if fitsBelow { return CGPoint(x: x, y: belowY) }
            if fitsAbove { return CGPoint(x: x, y: aboveY) }
            return CGPoint(x: x, y: visible.minY + margin)
        }

        if fitsAbove { return CGPoint(x: x, y: aboveY) }
        if fitsBelow { return CGPoint(x: x, y: belowY) }

        let topFallbackY = max(visible.minY + margin, visible.maxY - panel.height - margin)
        return CGPoint(x: x, y: topFallbackY)
    }
}
