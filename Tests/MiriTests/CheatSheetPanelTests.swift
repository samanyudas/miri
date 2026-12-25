import AppKit
import Testing

@testable import Miri
@testable import MiriCore

/// Panels are constructed and measured off-screen so tests never touch the live desktop.
@Suite struct CheatSheetPanelTests {
    private func defaultLayout() throws -> CheatSheetLayout {
        let us = try #require(KeyLayout(inputSourceID: "com.apple.keylayout.US"))
        let doc = try DefaultBinding.adding(to: try TOMLDocument(""), layout: us)
        return CheatSheetLayout.build(
            shortcuts: Shortcuts(document: doc, layout: us), layout: us, frontmostBundleID: nil)
    }

    @Test(arguments: [
        (CheatSheetPresentationMode.toggle, NSAppearance.Name.aqua),
        (.toggle, .darkAqua),
        (.hold(CheatSheetActiveModifiers(shift: false, command: false)), .aqua),
        (.hold(CheatSheetActiveModifiers(shift: true, command: false)), .darkAqua),
        (.hold(CheatSheetActiveModifiers(shift: true, command: true)), .aqua),
    ])
    func defaultPanelMeasuresComfortablyWithinMacBookAirDisplay(
        mode: CheatSheetPresentationMode, appearanceName: NSAppearance.Name
    ) throws {
        let layout = try defaultLayout()
        let state = CheatSheetViewState(layout: layout, mode: mode, shouldAnimate: false)
        let airFrame = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let (panel, _, hostingView) = CheatSheetController.makePanel(
            state: state, visibleFrame: airFrame, onDismiss: {})
        panel.appearance = NSAppearance(named: appearanceName)

        #expect(panel.canBecomeKey == false)
        #expect(panel.canBecomeMain == false)
        #expect(panel.level == .floating)
        #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
        #expect(panel.title == CheatSheetController.windowTitle)
        #expect(panel.accessibilityIdentifier() == "miri.cheatsheet.panel")

        #expect(panel.frame.width > 600)
        #expect(panel.frame.width <= 1150)
        #expect(panel.frame.height > 300)
        #expect(panel.frame.height <= 600)
        #expect(hostingView.fittingSize.width > 0)
        #expect(hostingView.fittingSize.height > 0)
    }

    @Test func clampsCleanlyToSmallVisibleFramesAndMeasuresEmptyLayout() throws {
        let layout = try defaultLayout()
        let tinyFrame = CGRect(x: 0, y: 0, width: 760, height: 380)
        let state = CheatSheetViewState(layout: layout, mode: .toggle, shouldAnimate: false)
        let (clampedPanel, _, _) = CheatSheetController.makePanel(
            state: state, visibleFrame: tinyFrame, onDismiss: {})
        #expect(clampedPanel.frame.width <= tinyFrame.width - CheatSheetChrome.screenMargin * 2)
        #expect(clampedPanel.frame.height <= tinyFrame.height - CheatSheetChrome.screenMargin * 2)
        #expect(clampedPanel.frame.width > 300)
        #expect(clampedPanel.frame.height > 200)

        let emptyState = CheatSheetViewState(layout: .empty, mode: .toggle, shouldAnimate: false)
        let (emptyPanel, _, _) = CheatSheetController.makePanel(
            state: emptyState, visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875), onDismiss: {})
        #expect(emptyPanel.frame.width >= 320)
        #expect(emptyPanel.frame.height > 80)
    }
}
