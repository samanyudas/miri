import CoreGraphics
import MiriCore
import Testing

@Suite("SettingsGuide")
struct SettingsGuideTests {
    @Test func `accessibility content adapts pane name and drag support across macOS tiers`() {
        let legacy = SettingsGuideContent.make(for: .accessibility, macOSMajorVersion: 26, macOSMinorVersion: 4)
        #expect(legacy.title == "Accessibility")
        #expect(legacy.dragTileSupported)
        #expect(legacy.instruction.contains("Drag Miri"))
        #expect(!SettingsGuideContent.requiresAccessibilitySystemPrompt(macOSMajorVersion: 15, macOSMinorVersion: 0))
        #expect(!SettingsGuideContent.requiresAccessibilitySystemPrompt(macOSMajorVersion: 26, macOSMinorVersion: 4))

        let renamed = SettingsGuideContent.make(for: .accessibility, macOSMajorVersion: 27, macOSMinorVersion: 2)
        #expect(renamed.title == "Device Control and Data Access")
        #expect(renamed.dragTileSupported)
        #expect(renamed.instruction.contains("Drag Miri"))
        #expect(!SettingsGuideContent.requiresAccessibilitySystemPrompt(macOSMajorVersion: 27, macOSMinorVersion: 0))
        #expect(!SettingsGuideContent.requiresAccessibilitySystemPrompt(macOSMajorVersion: 27, macOSMinorVersion: 2))

        let protected = SettingsGuideContent.make(for: .accessibility, macOSMajorVersion: 27, macOSMinorVersion: 3)
        #expect(protected.title == "System & App Protection Override")
        #expect(!protected.dragTileSupported)
        #expect(!protected.instruction.contains("Drag"))
        #expect(protected.instruction.contains("Privacy & Security notification"))
        #expect(SettingsGuideContent.requiresAccessibilitySystemPrompt(macOSMajorVersion: 27, macOSMinorVersion: 3))
        #expect(SettingsGuideContent.requiresAccessibilitySystemPrompt(macOSMajorVersion: 28, macOSMinorVersion: 0))
    }

    @Test func `login items content matches enable and disable intent`() {
        let enable = SettingsGuideContent.make(
            for: .loginItems(enable: true), macOSMajorVersion: 27, macOSMinorVersion: 3)
        #expect(enable.title == "Login Items & Extensions")
        #expect(enable.instruction.contains("Allow Miri"))
        #expect(!enable.dragTileSupported)

        let disable = SettingsGuideContent.make(
            for: .loginItems(enable: false), macOSMajorVersion: 27, macOSMinorVersion: 3)
        #expect(disable.title == "Login Items & Extensions")
        #expect(disable.instruction.contains("Remove or turn off Miri"))
        #expect(!disable.dragTileSupported)
    }

    @Test func `setup check target preserves exact conflict detail including Three Finger Drag`() {
        let obs = SetupObservation(
            accessibilityTrusted: true, spansDisplays: false, stageManager: false, threeFingerSwipe: 0,
            fourFingerSwipe: 0, threeFingerDrag: true, edgeTiling: false, menuBarTiling: false,
            optionDragTiling: false, runningBundleIdentifiers: [], runningProcessNames: [],
            macOSMajorVersion: 27, macOSMinorVersion: 3)
        let checks = SetupChecker.evaluate(obs)
        let threeFinger = checks.first { $0.id == .threeFingerGesture }!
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

        // Room above Settings -> place above.
        let centered = CGRect(x: 360, y: 120, width: 720, height: 600)
        let above = SettingsGuidePlacement.origin(settings: centered, visible: visible, panel: panel)
        #expect(above.y == centered.maxY + 10)
        #expect(above.x == centered.midX - panel.width / 2)

        // Tight at top, room below -> place below.
        let high = CGRect(x: 360, y: 200, width: 720, height: 640)
        let below = SettingsGuidePlacement.origin(settings: high, visible: visible, panel: panel)
        #expect(below.y == high.minY - panel.height - 10)

        // Tall Settings filling screen -> fall back to top of visible screen, never bottom.
        let tall = CGRect(x: 360, y: 20, width: 720, height: 830)
        let fallback = SettingsGuidePlacement.origin(settings: tall, visible: visible, panel: panel)
        #expect(fallback.y == visible.maxY - panel.height - 12)
        #expect(fallback.y > tall.minY + 120)

        // Drag-tile guide (macOS <= 27.2) prefers below Settings for a shorter drag into the list.
        let dragBelow = SettingsGuidePlacement.origin(
            settings: centered, visible: visible, panel: panel, preferBottom: true)
        #expect(dragBelow.y == centered.minY - panel.height - 10)
    }

    @Test func `window analysis hides guide for sheets, security prompts, and front XPC sheets`() {
        let mainFrame = CGRect(x: 300, y: 100, width: 720, height: 620)
        let sheetFrame = CGRect(x: 430, y: 200, width: 460, height: 360)
        let main = GuideWindowSnapshot(
            pid: 500, layer: 0, alpha: 1, frame: mainFrame, ownerName: "System Settings", isSettingsOwner: true)

        // Settings alone -> visible, not blocked.
        let alone = SettingsGuidePlacement.analyzeWindows([main], ownPID: 999, modalLayer: 8)
        #expect(alone.settingsFrame == mainFrame)
        #expect(!alone.hasBlockingSheetOrPrompt)

        // Attached Settings sheet -> blocked.
        let sheet = GuideWindowSnapshot(
            pid: 500, layer: 0, alpha: 1, frame: sheetFrame, ownerName: "System Settings", isSettingsOwner: true)
        #expect(
            SettingsGuidePlacement.analyzeWindows([sheet, main], ownPID: 999, modalLayer: 8).hasBlockingSheetOrPrompt)

        // SecurityAgent prompt -> blocked.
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
