import Foundation

/// What the setup checker observed. `nil` means the value could not be read.
public struct SetupObservation: Equatable, Sendable {
    public var accessibilityTrusted: Bool
    /// `com.apple.spaces` `spans-displays`. `true` means **Displays have separate Spaces** is off.
    public var spansDisplays: Bool?
    /// `com.apple.WindowManager` `GloballyEnabled`.
    public var stageManager: Bool?
    /// `TrackpadThreeFingerHorizSwipeGesture`: 0 off, 1 swipe between pages, 2 swipe between full-screen apps.
    public var threeFingerSwipe: Int?
    /// `TrackpadFourFingerHorizSwipeGesture`: 0 off, 2 swipe between full-screen apps.
    public var fourFingerSwipe: Int?
    public var threeFingerDrag: Bool?
    /// `TrackpadThreeFingerVertSwipeGesture`: 0 off, 2 Mission Control and App Exposé.
    public var threeFingerVerticalSwipe: Int?
    /// `TrackpadFourFingerVertSwipeGesture`: 0 off, 2 Mission Control and App Exposé.
    public var fourFingerVerticalSwipe: Int?
    /// `com.apple.WindowManager` `EnableTilingByEdgeDrag`: **Drag windows to left or right edge of screen to tile**.
    public var edgeTiling: Bool?
    /// `com.apple.WindowManager` `EnableTopTilingByEdgeDrag`: **Drag windows to menu bar to fill screen**.
    public var menuBarTiling: Bool?
    /// `com.apple.WindowManager` `EnableTilingOptionAccelerator`: **Hold ⌥ key while dragging windows to tile**.
    public var optionDragTiling: Bool?
    public var hasTrackpad: Bool
    public var runningBundleIdentifiers: Set<String>
    public var runningProcessNames: Set<String>
    /// The macOS version, such as 15.0 or 27.3. System Settings names the Accessibility pane differently by version.
    public var macOSMajorVersion: Int
    public var macOSMinorVersion: Int

    public init(
        accessibilityTrusted: Bool, spansDisplays: Bool?, stageManager: Bool?, threeFingerSwipe: Int?,
        fourFingerSwipe: Int?, threeFingerDrag: Bool?, edgeTiling: Bool?, menuBarTiling: Bool?,
        optionDragTiling: Bool?, hasTrackpad: Bool, runningBundleIdentifiers: Set<String>,
        runningProcessNames: Set<String>, macOSMajorVersion: Int, macOSMinorVersion: Int = 0,
        threeFingerVerticalSwipe: Int? = nil, fourFingerVerticalSwipe: Int? = nil
    ) {
        self.accessibilityTrusted = accessibilityTrusted
        self.spansDisplays = spansDisplays
        self.stageManager = stageManager
        self.threeFingerSwipe = threeFingerSwipe
        self.fourFingerSwipe = fourFingerSwipe
        self.threeFingerDrag = threeFingerDrag
        self.threeFingerVerticalSwipe = threeFingerVerticalSwipe
        self.fourFingerVerticalSwipe = fourFingerVerticalSwipe
        self.edgeTiling = edgeTiling
        self.menuBarTiling = menuBarTiling
        self.optionDragTiling = optionDragTiling
        self.hasTrackpad = hasTrackpad
        self.runningBundleIdentifiers = runningBundleIdentifiers
        self.runningProcessNames = runningProcessNames
        self.macOSMajorVersion = macOSMajorVersion
        self.macOSMinorVersion = macOSMinorVersion
    }
}

public enum SetupStatus: Equatable, Sendable {
    case passed
    /// A problem the user can fix. The text says what to change.
    case problem(String)
    /// Miri could not inspect the setting. The text gives manual instructions.
    case notChecked(String)
    /// Gesture conflict detection was unavailable. Miri offers a gesture test instead.
    case unableToVerify(String)
}

public struct SetupCheck: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable, CaseIterable {
        case accessibility, separateSpaces, competingManagers, snappingApps, stageManager, macOSTiling
        case fourFingerGesture, threeFingerGesture, overviewGesture
    }

    public let id: Kind
    public let title: String
    public let status: SetupStatus
    /// When the check has a problem, management cannot start.
    public let blocksStart: Bool
    public let settingsURL: URL?
    /// The System Settings page named in the button tooltip when it differs from `title`,
    /// such as the macOS-version-specific Accessibility pane.
    public let settingsTargetName: String?

    public init(
        id: Kind, title: String, status: SetupStatus, blocksStart: Bool, settingsURL: URL?,
        settingsTargetName: String? = nil
    ) {
        self.id = id
        self.title = title
        self.status = status
        self.blocksStart = blocksStart
        self.settingsURL = settingsURL
        self.settingsTargetName = settingsTargetName
    }

    public var isBlocking: Bool {
        if case .problem = status { blocksStart } else { false }
    }

    /// A gesture check only looks for conflicts; a gesture test turns the swipe on, so it never says Passed.
    public var isGestureCheck: Bool {
        id == .fourFingerGesture || id == .threeFingerGesture || id == .overviewGesture
    }

    public var settingsButtonTitle: String? {
        guard let settingsURL else { return nil }
        return settingsURL == SetupChecker.trackpadURL
            ? String(localized: "Open Trackpad Settings")
            : String(localized: "Open System Settings")
    }

    public var settingsButtonHelp: String? {
        guard settingsURL != nil else { return nil }
        let target = settingsTargetName ?? title
        return String(localized: "Open the System Settings page for \(target)")
    }
}

/// The Privacy & Security pane holding the Accessibility permission for a macOS version.
/// macOS 27.0-27.2 renamed it to Device Control and Data Access; macOS 27.3+ renamed it to
/// System & App Protection Override and requires `AXTrustedCheckOptionPrompt` instead of drag-and-drop.
public struct AccessibilityPane: Equatable, Sendable {
    public let name: String
    public let requiresSystemPrompt: Bool
    public var dragTileSupported: Bool { !requiresSystemPrompt }

    public init(macOSMajorVersion: Int, macOSMinorVersion: Int) {
        if macOSMajorVersion > 27 || (macOSMajorVersion == 27 && macOSMinorVersion >= 3) {
            name = String(localized: "System & App Protection Override")
            requiresSystemPrompt = true
        } else if macOSMajorVersion >= 27 {
            name = String(localized: "Device Control and Data Access")
            requiresSystemPrompt = false
        } else {
            name = String(localized: "Accessibility")
            requiresSystemPrompt = false
        }
    }
}

public enum SetupChecker {
    /// Known window managers that fight Miri for window positions, by bundle identifier and by process name.
    // Not interface text: app names stay as the apps spell them.
    static let competingManagers: [(name: String, bundleIdentifiers: Set<String>, processNames: Set<String>)] = [
        ("Paneru", ["com.github.karinushka.paneru", "com.github.karinushka.paneru.launcher"], ["paneru"]),
        ("ChainYourMac", ["com.ahmedgagan.paneru"], ["ChainYourMac", "PaneruHelper"]),
        ("AeroSpace", ["bobko.aerospace"], ["AeroSpace"]),
        ("Amethyst", ["com.amethyst.Amethyst"], ["Amethyst"]),
        ("yabai", [], ["yabai"]),
    ]

    /// Flat set of competing window manager bundle identifiers for O(1) launch-notification filtering.
    public static let competingBundleIdentifiers: Set<String> = competingManagers.reduce(into: []) {
        $0.formUnion($1.bundleIdentifiers)
    }

    /// Flat set of competing window manager process names for allocation-free periodic process checks
    /// (covering CLI tools and `LSUIElement` menu-bar apps that do not emit `didLaunchApplicationNotification`).
    public static let competingProcessNames: Set<String> = competingManagers.reduce(into: []) {
        $0.formUnion($1.processNames)
    }

    /// Apps that move a window when you use one of their window actions, by bundle identifier. Each identifier comes
    /// from the app's signed bundle.
    // Not interface text: app names stay as the apps spell them.
    static let snappingApps: [(name: String, bundleIdentifiers: Set<String>)] = [
        ("Rectangle", ["com.knollsoft.Rectangle"]),
        ("Loop", ["com.MrKai77.Loop"]),
        ("Magnet", ["com.crowdcafe.windowmagnet"]),
    ]

    static let accessibilityURL = AppIdentity.staticURL(
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")
    public static let screenRecordingURL = AppIdentity.staticURL(
        "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    static let desktopURL = AppIdentity.staticURL("x-apple.systempreferences:com.apple.Desktop-Settings.extension")
    static let trackpadURL = AppIdentity.staticURL(
        "x-apple.systempreferences:com.apple.Trackpad-Settings.extension")
    static let pointerControlURL = AppIdentity.staticURL(
        "x-apple.systempreferences:com.apple.Accessibility-Settings.extension")

    public static func evaluate(_ observation: SetupObservation) -> [SetupCheck] {
        let accessibilityPane = AccessibilityPane(
            macOSMajorVersion: observation.macOSMajorVersion,
            macOSMinorVersion: observation.macOSMinorVersion)
        return [
            SetupCheck(
                id: .accessibility, title: String(localized: "Accessibility permission"),
                status: observation.accessibilityTrusted
                    ? .passed
                    : .problem(
                        String(
                            localized:
                                "Turn on Miri in System Settings > Privacy & Security > \(accessibilityPane.name). Miri needs this Accessibility permission to move windows."
                        )
                    ),
                blocksStart: true, settingsURL: accessibilityURL,
                settingsTargetName: accessibilityPane.name),
            SetupCheck(
                id: .separateSpaces, title: String(localized: "Displays have separate Spaces"),
                status: spacesStatus(observation),
                blocksStart: true, settingsURL: desktopURL),
            SetupCheck(
                id: .competingManagers, title: String(localized: "Other window managers"),
                status: competingStatus(observation), blocksStart: true, settingsURL: nil),
            SetupCheck(
                id: .snappingApps, title: String(localized: "Window-snapping apps"),
                status: snappingStatus(observation), blocksStart: false, settingsURL: nil),
            SetupCheck(
                id: .stageManager, title: String(localized: "Stage Manager"),
                status: stageManagerStatus(observation),
                blocksStart: false, settingsURL: desktopURL),
            SetupCheck(
                id: .macOSTiling, title: String(localized: "macOS window tiling"),
                status: tilingStatus(observation),
                blocksStart: false, settingsURL: desktopURL),
        ] + evaluateGestures(GestureSettingsSnapshot(observation))
    }

    public static func evaluateGestures(_ snapshot: GestureSettingsSnapshot) -> [SetupCheck] {
        [
            SetupCheck(
                id: .fourFingerGesture, title: String(localized: "Four-finger strip swipe"),
                status: fourFingerStatus(snapshot),
                blocksStart: false, settingsURL: trackpadURL),
            SetupCheck(
                id: .threeFingerGesture, title: String(localized: "Three-finger strip swipe"),
                status: threeFingerStatus(snapshot), blocksStart: false,
                settingsURL: snapshot.threeFingerDrag == true ? pointerControlURL : trackpadURL),
        ]
    }

    /// Whether macOS or the strip swipe also acts on the swipe that opens the window overview.
    public static func overviewGestureCheck(
        fingers: GestureFingers, stripGesture: StripGesture, snapshot: GestureSettingsSnapshot
    ) -> SetupCheck {
        let status: SetupStatus =
            if stripGesture.fingers == fingers {
                .problem(sharedSwipeText(fingers))
            } else if fingers == .three && snapshot.threeFingerDrag == true {
                .problem(threeFingerDragText)
            } else {
                switch (fingers, snapshot.threeFingerVerticalSwipe, snapshot.fourFingerVerticalSwipe) {
                // macOS keeps the four-finger value at 2 while Mission Control uses three fingers, as it does for
                // the swipes between full-screen apps.
                case (.three, 0?, _) where snapshot.threeFingerDrag == false: .passed
                case (.four, _, 0?), (.four, 2?, 2?): .passed
                case (.three, let value?, _) where value != 0: .problem(missionControlText(fingers))
                case (.four, _?, _?): .problem(missionControlText(fingers))
                default: .notChecked(missionControlInstructions(fingers))
                }
            }
        let usesPointerControl = fingers == .three && stripGesture != .three && snapshot.threeFingerDrag == true
        return SetupCheck(
            id: .overviewGesture, title: String(localized: "Window overview swipe"), status: status,
            blocksStart: false,
            settingsURL: stripGesture.fingers == fingers ? nil : usesPointerControl ? pointerControlURL : trackpadURL)
    }

    // Each finger count is a whole sentence, so a translation never shows an English number word.
    private static func sharedSwipeText(_ fingers: GestureFingers) -> String {
        switch fingers {
        case .three:
            String(
                localized:
                    "Three-finger swipes already move the strip, so they do not open the overview. Use four fingers for one of them."
            )
        case .four:
            String(
                localized:
                    "Four-finger swipes already move the strip, so they do not open the overview. Use three fingers for one of them."
            )
        }
    }

    private static func missionControlText(_ fingers: GestureFingers) -> String {
        switch fingers {
        case .three:
            String(
                localized:
                    "Three-finger swipes up and down also open Mission Control or App Exposé. Change them in System Settings > Trackpad > More Gestures."
            )
        case .four:
            String(
                localized:
                    "Four-finger swipes up and down also open Mission Control or App Exposé. Change them in System Settings > Trackpad > More Gestures."
            )
        }
    }

    private static func missionControlInstructions(_ fingers: GestureFingers) -> String {
        switch fingers {
        case .three:
            String(
                localized:
                    "Open System Settings > Trackpad > More Gestures and make sure Mission Control and App Exposé do not use three fingers."
            )
        case .four:
            String(
                localized:
                    "Open System Settings > Trackpad > More Gestures and make sure Mission Control and App Exposé do not use four fingers."
            )
        }
    }

    private static var threeFingerDragText: String {
        String(
            localized:
                "Three Finger Drag is on. Turn it off in System Settings > Accessibility > Pointer Control > Trackpad Options, or use four fingers."
        )
    }

    /// Filters evaluated setup checks to the strip gesture the user selected when a trackpad is connected,
    /// so an unused finger count or a Mac without a trackpad does not leave a permanent warning or Setup badge.
    public static func visibleChecks(
        _ checks: [SetupCheck], stripGesture: StripGesture, hasTrackpad: Bool
    ) -> [SetupCheck] {
        checks.filter { check in
            switch check.id {
            case .fourFingerGesture: hasTrackpad && stripGesture == .four
            case .threeFingerGesture: hasTrackpad && stripGesture == .three
            default: true
            }
        }
    }

    /// Recommends four-finger strip swipes on first launch only when a trackpad is connected and no swipe is chosen.
    public static func recommendedStripGesture(current: StripGesture, hasTrackpad: Bool) -> StripGesture {
        guard hasTrackpad, current == .off else { return current }
        return .four
    }

    public static func runningCompetingManagers(
        runningBundleIdentifiers: Set<String>,
        runningProcessNames: Set<String>
    ) -> [String] {
        competingManagers.filter {
            !$0.bundleIdentifiers.isDisjoint(with: runningBundleIdentifiers)
                || !$0.processNames.isDisjoint(with: runningProcessNames)
        }.map(\.name)
    }

    public static func hasCompetingManager(
        runningBundleIdentifiers: Set<String>,
        runningProcessNames: Set<String>
    ) -> Bool {
        !runningCompetingManagers(
            runningBundleIdentifiers: runningBundleIdentifiers,
            runningProcessNames: runningProcessNames
        ).isEmpty
    }

    private static func runningCompetitors(_ observation: SetupObservation) -> [String] {
        runningCompetingManagers(
            runningBundleIdentifiers: observation.runningBundleIdentifiers,
            runningProcessNames: observation.runningProcessNames)
    }

    private static func competingStatus(_ observation: SetupObservation) -> SetupStatus {
        let running = runningCompetitors(observation)
        guard !running.isEmpty else { return .passed }
        let names = ListFormatter.localizedString(byJoining: running)
        return .problem(
            String(localized: "Quit \(names) before starting Miri. Miri leaves \(names)'s configuration untouched."))
    }

    private static func snappingStatus(_ observation: SetupObservation) -> SetupStatus {
        let running = snappingApps.filter {
            !$0.bundleIdentifiers.isDisjoint(with: observation.runningBundleIdentifiers)
        }
        guard !running.isEmpty else { return .passed }
        let names = ListFormatter.localizedString(byJoining: running.map(\.name))
        return .problem(
            String(
                localized:
                    "\(names) can move a window that Miri arranges, and the window's column can then change place in the strip. Quit \(names) while Miri manages windows."
            )
        )
    }

    private static func spacesStatus(_ observation: SetupObservation) -> SetupStatus {
        switch observation.spansDisplays {
        case false?: .passed
        case true?:
            .problem(
                String(
                    localized:
                        "Turn on Displays have separate Spaces in System Settings > Desktop & Dock > Mission Control, then log out and back in."
                )
            )
        case nil:
            .notChecked(
                String(
                    localized:
                        "Open System Settings > Desktop & Dock > Mission Control and make sure Displays have separate Spaces is on."
                )
            )
        }
    }

    private static func stageManagerStatus(_ observation: SetupObservation) -> SetupStatus {
        switch observation.stageManager {
        case false?: .passed
        case true?:
            .problem(
                String(localized: "Turn off Stage Manager in System Settings > Desktop & Dock. It rearranges windows."))
        case nil:
            .notChecked(String(localized: "Open System Settings > Desktop & Dock and make sure Stage Manager is off."))
        }
    }

    private static func tilingStatus(_ observation: SetupObservation) -> SetupStatus {
        let options = [
            (observation.edgeTiling, String(localized: "Drag windows to left or right edge of screen to tile")),
            (observation.menuBarTiling, String(localized: "Drag windows to menu bar to fill screen")),
            (observation.optionDragTiling, String(localized: "Hold ⌥ key while dragging windows to tile")),
        ]
        let on = options.filter { $0.0 == true }.map(\.1)
        let unread = options.filter { $0.0 == nil }.map(\.1)
        if !on.isEmpty {
            return .problem(
                String(
                    localized:
                        "Turn off \(ListFormatter.localizedString(byJoining: on)) in System Settings > Desktop & Dock > Windows. macOS tiling moves windows that Miri arranges, including windows you drag."
                )
            )
        }
        if !unread.isEmpty {
            return .notChecked(
                String(
                    localized:
                        "Open System Settings > Desktop & Dock > Windows and make sure \(ListFormatter.localizedString(byJoining: unread)) is off."
                )
            )
        }
        return .passed
    }

    private static func fourFingerStatus(_ snapshot: GestureSettingsSnapshot) -> SetupStatus {
        // macOS keeps the four-finger value at 2 while full-screen swiping uses three fingers, so 2 is a conflict
        // only when the three-finger swipe is not the one switching full-screen apps.
        switch (snapshot.fourFingerSwipe, snapshot.threeFingerSwipe) {
        case (0?, _), (2?, 2?): .passed
        case (2?, _?):
            .problem(
                String(
                    localized:
                        "Four-finger swipes switch full-screen apps. Set Swipe between full-screen applications to three fingers in System Settings > Trackpad > More Gestures, which keeps swiping between desktops. Turning it off also stops swiping between desktops."
                )
            )
        default:
            .unableToVerify(
                String(
                    localized:
                        "Miri could not read the macOS four-finger swipe settings. Use Test Gesture on the Gestures page to check the swipe."
                )
            )
        }
    }

    private static func threeFingerStatus(_ snapshot: GestureSettingsSnapshot) -> SetupStatus {
        if snapshot.threeFingerDrag == true {
            return .problem(threeFingerDragText)
        }
        switch snapshot.threeFingerSwipe {
        case 0? where snapshot.threeFingerDrag == false: return .passed
        case 1?:
            return .problem(
                String(
                    localized:
                        "Three-finger swipes navigate between pages. Set Swipe between pages to two fingers in System Settings > Trackpad > More Gestures."
                )
            )
        case 2?:
            return .problem(
                String(
                    localized:
                        "Three-finger swipes switch full-screen apps. Set Swipe between full-screen applications to four fingers in System Settings > Trackpad > More Gestures."
                )
            )
        default:
            // Each finger count is a whole sentence, so a translation never shows an English number word.
            return .unableToVerify(
                String(
                    localized:
                        "Miri could not read the macOS three-finger swipe settings. Use Test Gesture on the Gestures page to check the swipe."
                )
            )
        }
    }
}

extension GestureFingers {
    /// The setup check that reports macOS gestures clashing with this finger count.
    public var setupCheck: SetupCheck.Kind {
        switch self {
        case .three: .threeFingerGesture
        case .four: .fourFingerGesture
        }
    }
}

extension GestureSettingsSnapshot {
    public init(_ observation: SetupObservation) {
        self.init(
            threeFingerSwipe: observation.threeFingerSwipe, fourFingerSwipe: observation.fourFingerSwipe,
            threeFingerDrag: observation.threeFingerDrag,
            threeFingerVerticalSwipe: observation.threeFingerVerticalSwipe,
            fourFingerVerticalSwipe: observation.fourFingerVerticalSwipe)
    }
}

extension GestureState {
    /// `conflict` is the setup check status for the selected finger count.
    public static func evaluate(
        preference: StripGesture, reversed: Bool, verification: GestureVerification?,
        environment: GestureEnvironment, conflict: SetupStatus
    ) -> GestureState {
        guard let fingers = preference.fingers else { return .off }
        switch conflict {
        case .problem(let message): return .conflict(message)
        case .passed: return .enabled(verifiedAt: nil)
        case .notChecked, .unableToVerify: break
        }
        guard let verification else { return .needsTest(fingers: fingers, reason: .neverTested) }
        if let reason = verification.retestReason(fingers: fingers, reversed: reversed, environment: environment) {
            return .needsTest(fingers: fingers, reason: reason)
        }
        return .enabled(verifiedAt: verification.date)
    }
}

/// Developer-only conditional seam for unavailable setup inspection (`docs/specs/miri-v1.md`).
/// Active only in `Miri Developer` when launched with `-miriDevSimulateUnreadableSetup YES` in the volatile argument
/// domain so release builds are unaffected and the override can never persist in user defaults.
public enum SetupInspectionOverride {
    static let argumentKey = "miriDevSimulateUnreadableSetup"

    public static func isUnreadableEnabled(bundleIdentifier: String?, argumentDomain: [String: Any]) -> Bool {
        guard bundleIdentifier == AppIdentity.developerBundleID else { return false }
        guard let raw = argumentDomain[argumentKey] else { return false }
        if let flag = raw as? Bool { return flag }
        if let number = raw as? NSNumber { return number.boolValue }
        if let text = raw as? String {
            return ["1", "true", "yes"].contains(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }
        return false
    }

    public static func applyingUnreadable(_ snapshot: GestureSettingsSnapshot) -> GestureSettingsSnapshot {
        GestureSettingsSnapshot(threeFingerSwipe: nil, fourFingerSwipe: nil, threeFingerDrag: nil)
    }

    public static func applyingUnreadable(_ observation: SetupObservation) -> SetupObservation {
        var copy = observation
        copy.spansDisplays = nil
        copy.stageManager = nil
        copy.threeFingerSwipe = nil
        copy.fourFingerSwipe = nil
        copy.threeFingerDrag = nil
        copy.threeFingerVerticalSwipe = nil
        copy.fourFingerVerticalSwipe = nil
        copy.edgeTiling = nil
        copy.menuBarTiling = nil
        copy.optionDragTiling = nil
        return copy
    }
}
