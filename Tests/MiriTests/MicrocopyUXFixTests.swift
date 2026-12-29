import AppKit
import SwiftUI
import Testing

@testable import Miri
@testable import MiriCore

@Suite struct MicrocopyUXFixTests {
    @Test func initialSetupFooterIsNotProminentWhileStartBlockersExist() {
        #expect(InitialSetupView.footerIsProminent(engineState: .stopped, startBlockersEmpty: false) == false)
        #expect(InitialSetupView.footerIsProminent(engineState: .stopped, startBlockersEmpty: true) == false)
        #expect(InitialSetupView.footerIsProminent(engineState: .failed("error"), startBlockersEmpty: true) == false)
        #expect(InitialSetupView.footerIsProminent(engineState: .running(pid: 42), startBlockersEmpty: true) == true)
        #expect(
            InitialSetupView.footerIsProminent(engineState: .restarting(crashes: 1), startBlockersEmpty: true) == true)
    }

    @Test func pickOpenWindowDisallowsFloatOnceForFloatingStoppedOrUnidentifiedWindows() {
        let tiled = OpenWindowSnapshot(
            id: 101, pid: 1, bundleID: "com.apple.TextEdit", appName: "TextEdit", title: "Notes",
            isFloating: false)
        let floating = OpenWindowSnapshot(
            id: 102, pid: 1, bundleID: "com.apple.calculator", appName: "Calculator", title: "Calculator",
            isFloating: true)
        let zeroID = OpenWindowSnapshot(
            id: 0, pid: 1, bundleID: "com.apple.TextEdit", appName: "TextEdit", title: "Notes",
            isFloating: false)

        #expect(PickOpenWindowSheet.canFloatOnce(tiled, engineIsRunning: true) == true)
        #expect(PickOpenWindowSheet.canFloatOnce(tiled, engineIsRunning: false) == false)
        #expect(PickOpenWindowSheet.canFloatOnce(floating, engineIsRunning: true) == false)
        #expect(PickOpenWindowSheet.canFloatOnce(zeroID, engineIsRunning: true) == false)
    }
}
