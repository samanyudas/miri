import AppKit
import MiriCore
import Testing

@testable import Miri

/// The panels are built but never shown, so the tests do not touch the desktop.
@Suite struct FloatingPanelSizeTests {
    @Test(arguments: [
        ConflictBannerNotice.externalWindowConflict,
        .competingManager(names: "ChainYourMac"),
        .competingManager(names: "ChainYourMac, Rectangle, Magnet, yabai, and AeroSpace"),
    ])
    func bannerPanelHoldsTheWholeBanner(notice: ConflictBannerNotice) throws {
        let panel = ConflictBannerController.makePanel(notice, onAction: {}, onDismiss: {})
        try expectPanelHoldsContent(panel, width: 440)
    }

    @Test(arguments: [(nil, 440), (URL(filePath: "/Applications/Miri.app"), 496)] as [(URL?, CGFloat)])
    func guidePanelHoldsTheWholeGuide(bundleURL: URL?, width: CGFloat) throws {
        let content = SettingsGuideContent.make(for: .accessibility, macOSMajorVersion: 27, macOSMinorVersion: 0)
        let panel = SettingsGuideController.makePanel(content: content, bundleURL: bundleURL, onDismiss: {})
        try expectPanelHoldsContent(panel, width: width)
    }

    private func expectPanelHoldsContent(_ panel: FloatingHUDPanel, width: CGFloat) throws {
        let content = try #require(panel.contentView)
        #expect(panel.frame.width == width)
        #expect(content.fittingSize.height > 0)
        #expect(panel.frame.height >= content.fittingSize.height)
    }
}
