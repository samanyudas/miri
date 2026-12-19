import CoreGraphics
import MiriCore
import Testing

@Suite("SettingsGuide")
struct SettingsGuideTests {
    @Test(arguments: [
        (15, 0, "Accessibility", true),
        (26, 4, "Accessibility", true),
        (27, 0, "Device Control and Data Access", true),
        (27, 2, "Device Control and Data Access", true),
        (27, 3, "System & App Protection Override", false),
        (28, 0, "System & App Protection Override", false),
    ])
    func `accessibility content adapts pane name, drag support, and prompt requirement across macOS tiers`(
        major: Int, minor: Int, expectedTitle: String, supportsDrag: Bool
    ) throws {
        let content = SettingsGuideContent.make(
            for: .accessibility, macOSMajorVersion: major, macOSMinorVersion: minor)
        #expect(content.title == expectedTitle)
        #expect(content.instruction.contains(expectedTitle))
        #expect(content.dragTileSupported == supportsDrag)
        #expect(
            AccessibilityPane(macOSMajorVersion: major, macOSMinorVersion: minor).requiresSystemPrompt
                == !supportsDrag)

        let observation = SetupObservation.ready(
            accessibilityTrusted: false, runningBundleIdentifiers: [], runningProcessNames: [],
            macOSMajorVersion: major, macOSMinorVersion: minor)
        let accessibilityCheck = try #require(SetupChecker.evaluate(observation).first { $0.id == .accessibility })
        let target = try #require(SettingsGuideTarget(check: accessibilityCheck))
        #expect(target == .accessibility)
        let fromCheck = SettingsGuideContent.make(for: target, macOSMajorVersion: major, macOSMinorVersion: minor)
        #expect(fromCheck == content)
    }

    @Test func `setup check target handles passed, URL-less, and conflict checks`() {
        let obs = SetupObservation.ready(
            threeFingerDrag: true, runningBundleIdentifiers: [], runningProcessNames: ["paneru"],
            macOSMajorVersion: 27, macOSMinorVersion: 3)
        let checks = Dictionary(uniqueKeysWithValues: SetupChecker.evaluate(obs).map { ($0.id, $0) })

        #expect(SettingsGuideTarget(check: checks[.separateSpaces]!) == nil)
        #expect(SettingsGuideTarget(check: checks[.competingManagers]!) == nil)
        #expect(SettingsGuideTarget(check: checks[.accessibility]!) == .accessibility)

        let threeFinger = checks[.threeFingerGesture]!
        #expect(threeFinger.settingsURL?.absoluteString.contains("Accessibility-Settings") == true)

        let target = SettingsGuideTarget(check: threeFinger)
        #expect(target != nil)
        let content = SettingsGuideContent.make(for: target!, macOSMajorVersion: 27, macOSMinorVersion: 3)
        #expect(content.instruction.contains("Three Finger Drag"))
        #expect(content.instruction.contains("Pointer Control"))
    }

    @Test func `origin prefers above Settings, then below, then top of visible screen`() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let panel = CGSize(width: 480, height: 64)

        let centered = CGRect(x: 360, y: 120, width: 720, height: 600)
        let above = SettingsGuidePlacement.origin(settings: centered, visible: visible, panel: panel)
        #expect(above.y > centered.maxY)
        #expect(above.x == centered.midX - panel.width / 2)
        #expect(visible.contains(CGRect(origin: above, size: panel)))

        let high = CGRect(x: 360, y: 200, width: 720, height: 640)
        let below = SettingsGuidePlacement.origin(settings: high, visible: visible, panel: panel)
        #expect(below.y + panel.height < high.minY)
        #expect(visible.contains(CGRect(origin: below, size: panel)))

        // Tall Settings filling screen -> fall back near top of visible screen, never bottom.
        let tall = CGRect(x: 360, y: 20, width: 720, height: 830)
        let fallback = SettingsGuidePlacement.origin(settings: tall, visible: visible, panel: panel)
        #expect(visible.contains(CGRect(origin: fallback, size: panel)))
        #expect(fallback.y > visible.midY)

        // Drag-tile guide (macOS <= 27.2) prefers below Settings for a shorter drag into the list.
        let dragBelow = SettingsGuidePlacement.origin(
            settings: centered, visible: visible, panel: panel, preferBottom: true)
        #expect(dragBelow.y + panel.height < centered.minY)
        #expect(visible.contains(CGRect(origin: dragBelow, size: panel)))
    }

    @Test func `window analysis hides guide for sheets, security prompts, and front XPC sheets`() {
        let mainFrame = CGRect(x: 300, y: 100, width: 720, height: 620)
        let sheetFrame = CGRect(x: 430, y: 200, width: 460, height: 360)
        let main = GuideWindowSnapshot(
            pid: 500, layer: 0, alpha: 1, frame: mainFrame, ownerName: "System Settings", isSettingsOwner: true)

        let alone = SettingsGuidePlacement.analyzeWindows([main], ownPID: 999, modalLayer: 8)
        #expect(alone.settingsFrame == mainFrame)
        #expect(!alone.hasBlockingSheetOrPrompt)

        let sheet = GuideWindowSnapshot(
            pid: 500, layer: 0, alpha: 1, frame: sheetFrame, ownerName: "System Settings", isSettingsOwner: true)
        #expect(
            SettingsGuidePlacement.analyzeWindows([sheet, main], ownPID: 999, modalLayer: 8).hasBlockingSheetOrPrompt)

        let auth = GuideWindowSnapshot(
            pid: 700, layer: 8, alpha: 1, frame: sheetFrame, ownerName: "SecurityAgent", isSettingsOwner: false)
        #expect(
            SettingsGuidePlacement.analyzeWindows([auth, main], ownPID: 999, modalLayer: 8).hasBlockingSheetOrPrompt)

        // Unknown macOS 27.3 XPC sheet overlapping in front of Settings -> blocked.
        let xpc = GuideWindowSnapshot(
            pid: 801, layer: 0, alpha: 1, frame: sheetFrame, ownerName: "PrivacyPromptXPC", isSettingsOwner: false)
        #expect(
            SettingsGuidePlacement.analyzeWindows([xpc, main], ownPID: 999, modalLayer: 8).hasBlockingSheetOrPrompt)

        // Own panel, background app behind Settings, and other monitor window -> not blocked.
        let own = GuideWindowSnapshot(
            pid: 999, layer: 3, alpha: 1, frame: CGRect(x: 300, y: 730, width: 480, height: 64), ownerName: "Miri",
            isSettingsOwner: false)
        let otherDisplay = GuideWindowSnapshot(
            pid: 802, layer: 0, alpha: 1, frame: CGRect(x: 2000, y: 100, width: 900, height: 700), ownerName: "Safari",
            isSettingsOwner: false)
        let behind = GuideWindowSnapshot(
            pid: 803, layer: 0, alpha: 1, frame: mainFrame, ownerName: "Finder", isSettingsOwner: false)
        // High-layer floating HUDs (e.g. Wispr Flow at layer 1000) must not be mistaken for a modal sheet.
        let highLayerHUD = GuideWindowSnapshot(
            pid: 804, layer: 1000, alpha: 1, frame: CGRect(x: 500, y: 120, width: 120, height: 72),
            ownerName: "Wispr Flow", isSettingsOwner: false)
        // macOS 27 System Settings can keep a small unnamed helper window behind its main window at layer 0.
        let settingsBehindHelper = GuideWindowSnapshot(
            pid: 500, layer: 0, alpha: 1, frame: CGRect(x: 925, y: 80, width: 116, height: 77),
            ownerName: "System Settings", isSettingsOwner: true)
        let benign = SettingsGuidePlacement.analyzeWindows(
            [highLayerHUD, own, otherDisplay, main, behind, settingsBehindHelper], ownPID: 999, modalLayer: 8)
        #expect(benign.settingsFrame == mainFrame)
        #expect(!benign.hasBlockingSheetOrPrompt)
    }
}
