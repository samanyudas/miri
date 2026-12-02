import CoreGraphics
import Foundation
import Testing

@testable import MiriCore

@Suite("Miri dock")
struct MiriDockTests {
    private static let sampleStateJSON = Data(
        """
        {
          "version": 1,
          "timestamp": 100,
          "active": {
            "display_id": 1,
            "native_workspace_id": 10,
            "virtual_workspace_number": 1,
            "focused_window_id": 202,
            "focused_bundle_id": "com.apple.Safari",
            "focused_app_name": "Safari",
            "focused_window_title": "Docs"
          },
          "virtual_workspaces": [
            {
              "number": 1,
              "native_workspace_id": 10,
              "active": true,
              "shown": true,
              "windows": [
                {
                  "window_id": 101,
                  "bundle_id": "com.apple.Terminal",
                  "app_name": "Terminal",
                  "title": "zsh",
                  "focused": false,
                  "floating": false,
                  "display_id": 1,
                  "frame": { "x": -900, "y": 30, "width": 700, "height": 900 },
                  "visible": false,
                  "column": 0,
                  "row": 0
                },
                {
                  "window_id": 201,
                  "bundle_id": "com.apple.Safari",
                  "app_name": "Safari",
                  "title": "GitHub",
                  "focused": false,
                  "floating": false,
                  "display_id": 1,
                  "frame": { "x": 10, "y": 30, "width": 700, "height": 450 },
                  "visible": true,
                  "column": 1,
                  "row": 0
                },
                {
                  "window_id": 202,
                  "bundle_id": "com.apple.Safari",
                  "app_name": "Safari",
                  "title": "Docs",
                  "focused": true,
                  "floating": false,
                  "display_id": 1,
                  "frame": { "x": 10, "y": 480, "width": 700, "height": 450 },
                  "visible": true,
                  "column": 1,
                  "row": 1
                },
                {
                  "window_id": 203,
                  "bundle_id": "com.apple.Terminal",
                  "app_name": "Terminal",
                  "title": "build",
                  "focused": false,
                  "floating": false,
                  "display_id": 1,
                  "frame": { "x": 10, "y": 700, "width": 700, "height": 230 },
                  "visible": true,
                  "column": 1,
                  "row": 2
                },
                {
                  "window_id": 301,
                  "bundle_id": "com.apple.Terminal",
                  "app_name": "Terminal",
                  "title": "logs",
                  "focused": false,
                  "floating": false,
                  "display_id": 1,
                  "frame": { "x": 720, "y": 30, "width": 900, "height": 900 },
                  "visible": true,
                  "column": 2,
                  "row": 0
                },
                {
                  "window_id": 401,
                  "bundle_id": "com.apple.Notes",
                  "app_name": "Notes",
                  "title": "Scratch",
                  "focused": false,
                  "floating": false,
                  "display_id": null,
                  "frame": { "x": 1700, "y": 30, "width": 700, "height": 900 },
                  "visible": false,
                  "column": 3,
                  "row": 0
                },
                {
                  "window_id": 501,
                  "bundle_id": "io.github.samanyudas.miri.dev",
                  "app_name": "Miri Developer",
                  "title": "Miri Settings",
                  "focused": false,
                  "floating": true,
                  "display_id": 1,
                  "frame": { "x": 200, "y": 100, "width": 880, "height": 640 },
                  "visible": true,
                  "column": null,
                  "row": null
                }
              ]
            },
            {
              "number": 1,
              "native_workspace_id": 20,
              "active": false,
              "shown": true,
              "windows": [
                {
                  "window_id": 901,
                  "bundle_id": "com.apple.Finder",
                  "app_name": "Finder",
                  "title": "Downloads",
                  "focused": false,
                  "floating": false,
                  "display_id": 2,
                  "frame": { "x": 0, "y": 0, "width": 800, "height": 600 },
                  "visible": true,
                  "column": 0,
                  "row": 0
                }
              ]
            }
          ]
        }
        """.utf8)

    @Test func projectsActiveStripInOrderWithStacksVisibilityAndExcludedApps() throws {
        let displayBounds = CGRect(x: 0, y: 0, width: 1440, height: 960)
        let snapshot = try MiriDockSnapshot.project(
            json: Self.sampleStateJSON, excludingBundle: "io.github.samanyudas.miri.dev",
            displayBounds: displayBounds)

        #expect(snapshot.displayId == 1)
        #expect(snapshot.focusedWindowId == 202)
        #expect(snapshot.columns.count == 4)
        #expect(snapshot.visibleColumnRange == 1...2)

        // Column 0: off-screen left, single Terminal window
        #expect(snapshot.columns[0].columnIndex == 0)
        #expect(snapshot.columns[0].visibility == .offScreenLeft)
        #expect(snapshot.columns[0].isFocused == false)
        #expect(snapshot.columns[0].appGroups.count == 1)
        #expect(snapshot.columns[0].appGroups[0].appName == "Terminal")

        // Column 1: focused visible mixed-app stack (2 Safari + 1 Terminal)
        #expect(snapshot.columns[1].columnIndex == 1)
        #expect(snapshot.columns[1].visibility == .visible)
        #expect(snapshot.columns[1].isFocused == true)
        #expect(snapshot.columns[1].appGroups.count == 2)
        #expect(snapshot.columns[1].appGroups[0].appName == "Safari")
        #expect(snapshot.columns[1].appGroups[0].count == 2)
        #expect(snapshot.columns[1].appGroups[0].isFocused == true)
        #expect(snapshot.columns[1].appGroups[1].appName == "Terminal")
        #expect(snapshot.columns[1].appGroups[1].count == 1)

        // Column 2: separate Terminal column, partly visible past right display edge (720 + 900 = 1620 > 1440)
        #expect(snapshot.columns[2].columnIndex == 2)
        #expect(snapshot.columns[2].visibility == .partial)
        #expect(snapshot.columns[2].appGroups.count == 1)
        #expect(snapshot.columns[2].appGroups[0].appName == "Terminal")

        // Column 3: off-screen right, Notes
        #expect(snapshot.columns[3].columnIndex == 3)
        #expect(snapshot.columns[3].visibility == .offScreenRight)
        #expect(snapshot.columns[3].visibility.isOffScreen == true)
    }

    @Test func updatingFocusSwitchesHighlightWithoutReprojecting() throws {
        let snapshot = try MiriDockSnapshot.project(
            json: Self.sampleStateJSON, excludingBundle: "io.github.samanyudas.miri.dev")
        let shifted = snapshot.updatingFocus(windowId: 301)

        #expect(shifted.focusedWindowId == 301)
        #expect(shifted.columns[1].isFocused == false)
        #expect(shifted.columns[2].isFocused == true)
        // A bare keyboard focus tap updates highlight without flashing a hidden contextual peek dock open.
        #expect(shifted.shouldRevealPeek(from: snapshot) == false)
        #expect(snapshot.shouldRevealPeek(from: snapshot) == false)
        #expect(snapshot.shouldRevealPeek(from: .empty) == false)

        let scrolled = MiriDockSnapshot(
            displayId: snapshot.displayId, nativeWorkspaceId: snapshot.nativeWorkspaceId,
            focusedWindowId: snapshot.focusedWindowId, columns: snapshot.columns,
            visibleColumnRange: snapshot.visibleColumnRange,
            leadingFrameX: (snapshot.leadingFrameX ?? 0) - 40)
        #expect(scrolled.shouldRevealPeek(from: snapshot) == true)
    }

    @Test func pickerFormatsLongDuplicateAndMissingTitles() {
        let windows = [
            MiriDockWindow(
                id: 1, bundleId: "com.apple.Safari", appName: "Safari",
                title: "Miri Workspace Documentation / Sources / MiriCore / fileA.swift", row: 0, isFocused: true,
                isVisible: true),
            MiriDockWindow(
                id: 2, bundleId: "com.apple.Safari", appName: "Safari",
                title: "Miri Workspace Documentation / Sources / MiriCore / fileB.swift", row: 1, isFocused: false,
                isVisible: true),
            MiriDockWindow(
                id: 3, bundleId: "com.apple.Safari", appName: "Safari", title: "Docs", row: 2, isFocused: false,
                isVisible: true),
            MiriDockWindow(
                id: 4, bundleId: "com.apple.Safari", appName: "Safari", title: "Docs", row: 3, isFocused: false,
                isVisible: true),
            MiriDockWindow(
                id: 5, bundleId: "com.apple.Safari", appName: "Safari", title: "   ", row: 4, isFocused: false,
                isVisible: true),
        ]

        let items = MiriDockPickerItem.items(for: windows, maxTitleLength: 32)
        #expect(items.count == 5)
        #expect(items[0].displayTitle.contains(" … "))
        #expect(items[0].displayTitle.hasSuffix("fileA.swift"))
        #expect(items[1].displayTitle.hasSuffix("fileB.swift"))
        #expect(items[0].displayTitle != items[1].displayTitle)
        #expect(items[0].fullTitle.hasSuffix("fileA.swift"))
        #expect(items[0].secondaryLabel == nil)

        // Duplicate titles get distinct stack-position secondary labels.
        #expect(items[2].secondaryLabel != nil)
        #expect(items[3].secondaryLabel != nil)
        #expect(items[2].secondaryLabel != items[3].secondaryLabel)

        // Missing title falls back to localized untitled label + stack position.
        #expect(items[4].displayTitle == String(localized: "Untitled window"))
        #expect(items[4].secondaryLabel != nil)

        // Distinct long titles that collide after middle truncation also receive stack-position labels.
        let colliding = [
            MiriDockWindow(
                id: 10, bundleId: "com.apple.Safari", appName: "Safari",
                title: "Miri Workspace Alpha / middle-section-one / Document.swift", row: 0, isFocused: false,
                isVisible: true),
            MiriDockWindow(
                id: 11, bundleId: "com.apple.Safari", appName: "Safari",
                title: "Miri Workspace Alpha / middle-section-two / Document.swift", row: 1, isFocused: false,
                isVisible: true),
        ]
        let collidingItems = MiriDockPickerItem.items(for: colliding, maxTitleLength: 32)
        #expect(collidingItems[0].displayTitle == collidingItems[1].displayTitle)
        #expect(collidingItems[0].secondaryLabel != nil)
        #expect(collidingItems[1].secondaryLabel != nil)
        #expect(collidingItems[0].secondaryLabel != collidingItems[1].secondaryLabel)

        // A literal "Untitled window" colliding with an empty title also gets a stack-position label.
        let untitledCollision = [
            MiriDockWindow(
                id: 20, bundleId: "com.apple.Safari", appName: "Safari", title: "", row: 0, isFocused: false,
                isVisible: true),
            MiriDockWindow(
                id: 21, bundleId: "com.apple.Safari", appName: "Safari",
                title: String(localized: "Untitled window"), row: 1, isFocused: false, isVisible: true),
        ]
        let untitledItems = MiriDockPickerItem.items(for: untitledCollision)
        #expect(untitledItems[0].secondaryLabel != nil)
        #expect(untitledItems[1].secondaryLabel != nil)
        #expect(untitledItems[0].secondaryLabel != untitledItems[1].secondaryLabel)

        // Embedded newlines collapse to spaces and whitespace-only titles normalize to empty.
        #expect(MiriDockPickerItem.normalizedTitle("PR #592\nReview comments") == "PR #592 Review comments")
        #expect(MiriDockPickerItem.normalizedTitle("   \n  ") == "")

        // Tabbed columns share row == 0 in Paneru; disambiguators still stay unique by item position.
        let sameRowTabs = [
            MiriDockWindow(
                id: 30, bundleId: "com.apple.Safari", appName: "Safari", title: "Docs", row: 0, isFocused: true,
                isVisible: true),
            MiriDockWindow(
                id: 31, bundleId: "com.apple.Safari", appName: "Safari", title: "Docs", row: 0, isFocused: false,
                isVisible: true),
        ]
        let sameRowItems = MiriDockPickerItem.items(for: sameRowTabs)
        #expect(sameRowItems[0].secondaryLabel == String(localized: "Window 1 in stack"))
        #expect(sameRowItems[1].secondaryLabel == String(localized: "Window 2 in stack"))
    }

    @Test func geometryAnchorsHoverBandsDragThresholdAndMagneticPockets() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

        let bottom = MiriDockGeometry.dockFrame(size: CGSize(width: 240, height: 52), in: screen, placement: .bottom)
        #expect(bottom.midX == 720)
        #expect(bottom.minY == MiriDockGeometry.edgeInset)

        let topLeft = MiriDockGeometry.dockFrame(
            size: CGSize(width: 240, height: 52), in: screen, placement: .topLeft)
        #expect(topLeft.minX == MiriDockGeometry.edgeInset)
        #expect(topLeft.maxY == screen.maxY - MiriDockGeometry.edgeInset)

        let left = MiriDockGeometry.dockFrame(size: CGSize(width: 56, height: 220), in: screen, placement: .left)
        #expect(left.minX == MiriDockGeometry.edgeInset)
        #expect(left.midY == 450)

        let right = MiriDockGeometry.dockFrame(size: CGSize(width: 56, height: 220), in: screen, placement: .right)
        #expect(right.maxX == screen.maxX - MiriDockGeometry.edgeInset)
        #expect(right.midY == 450)

        #expect(MiriDockGeometry.isPointerInHoverBand(CGPoint(x: 700, y: 4), in: screen, placement: .bottom))
        #expect(!MiriDockGeometry.isPointerInHoverBand(CGPoint(x: 700, y: 200), in: screen, placement: .bottom))
        #expect(MiriDockGeometry.isPointerInHoverBand(CGPoint(x: 80, y: 896), in: screen, placement: .topLeft))
        #expect(MiriDockGeometry.isPointerInHoverBand(CGPoint(x: 4, y: 450), in: screen, placement: .left))
        #expect(MiriDockGeometry.isPointerInHoverBand(CGPoint(x: 1436, y: 450), in: screen, placement: .right))

        #expect(!MiriDockGeometry.exceedsDragThreshold(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 103, y: 103)))
        #expect(MiriDockGeometry.exceedsDragThreshold(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 108, y: 100)))

        #expect(MiriDockGeometry.magneticPocket(for: CGPoint(x: 720, y: 30), in: screen) == .bottom)
        #expect(MiriDockGeometry.magneticPocket(for: CGPoint(x: 80, y: 870), in: screen) == .topLeft)
        #expect(MiriDockGeometry.magneticPocket(for: CGPoint(x: 30, y: 450), in: screen) == .left)
        #expect(MiriDockGeometry.magneticPocket(for: CGPoint(x: 1410, y: 450), in: screen) == .right)
        // Generous edge-zone magnetism: moving partway toward an edge snaps to it instead of bouncing back.
        #expect(MiriDockGeometry.magneticPocket(for: CGPoint(x: 720, y: 260), in: screen) == .bottom)
        #expect(MiriDockGeometry.magneticPocket(for: CGPoint(x: 400, y: 450), in: screen) == .left)
        #expect(MiriDockGeometry.magneticPocket(for: CGPoint(x: 1040, y: 450), in: screen) == .right)
        #expect(MiriDockGeometry.magneticPocket(for: CGPoint(x: 380, y: 680), in: screen) == .topLeft)
        #expect(MiriDockGeometry.magneticPocket(for: CGPoint(x: 720, y: 450), in: screen) == nil)

        // Magnetic pull starts at 0% on the 35% zone boundary (zero jump) and tugs smoothly toward the pocket.
        let boundaryPt = CGPoint(x: 1440 * 0.35, y: 450)
        let boundaryPulled = MiriDockGeometry.magneticPullCenter(for: boundaryPt, pocket: .left, in: screen)
        #expect(abs(boundaryPulled.x - boundaryPt.x) < 0.01)
        let nearLeftPt = CGPoint(x: 144, y: 450)
        let nearLeftPulled = MiriDockGeometry.magneticPullCenter(for: nearLeftPt, pocket: .left, in: screen)
        #expect(nearLeftPulled.x < nearLeftPt.x)
    }

    @Test func settingsPersistAndValidateDockOptions() throws {
        var settings = MiriSettings()
        #expect(settings.miriDock == true)
        #expect(settings.miriDockPlacement == .bottom)
        #expect(settings.miriDockVisibility == .contextualPeek)
        #expect(settings.miriDockHideDelayMs == 500)
        #expect(settings.miriDockDimInactive == false)

        settings.miriDock = false
        settings.miriDockPlacement = .left
        settings.miriDockVisibility = .always
        settings.miriDockHideDelayMs = 800
        settings.miriDockDimInactive = true

        let (updated, skipped) = try settings.applying(
            to: try TOMLDocument(""), reduceMotion: false, appBundleIdentifier: "io.github.samanyudas.miri.dev")
        #expect(skipped.isEmpty)

        let reloaded = try MiriSettings(document: updated)
        #expect(reloaded.miriDock == false)
        #expect(reloaded.miriDockPlacement == .left)
        #expect(reloaded.miriDockVisibility == .always)
        #expect(reloaded.miriDockHideDelayMs == 800)
        #expect(reloaded.miriDockDimInactive == true)
        #expect(reloaded.miriDockPlacement.isVertical == true)
        #expect(MiriDockPlacement.topLeft.isVertical == false)

        let badPlacement = try TOMLDocument("[miri]\nmiri_dock_placement = \"center\"\n")
        #expect(throws: ConfigurationIssue.self) {
            _ = try MiriSettings(document: badPlacement)
        }

        let badVisibility = try TOMLDocument("[miri]\nmiri_dock_visibility = \"never\"\n")
        #expect(throws: ConfigurationIssue.self) {
            _ = try MiriSettings(document: badVisibility)
        }

        let badHideDelay = try TOMLDocument("[miri]\nmiri_dock_hide_delay_ms = 50\n")
        #expect(throws: ConfigurationIssue.self) {
            _ = try MiriSettings(document: badHideDelay)
        }
    }

    @Test func parsesEngineSubscriptionEvents() {
        let focus = MiriDockEngineEvent.parse(line: Data(#"{"event":"window_focused","window_id":42}"#.utf8))
        #expect(focus == .windowFocused(windowId: 42))

        let onScreen = MiriDockEngineEvent.parse(
            line: Data(
                #"{"event":"on_screen_changed","windows":[{"window_id":10}],"active":{"focused_window_id":10}}"#.utf8)
        )
        #expect(onScreen == .onScreenChanged(visibleWindowIds: [10], focusedWindowId: 10))

        let windows = MiriDockEngineEvent.parse(line: Data(#"{"event":"windows_changed"}"#.utf8))
        #expect(windows == .layoutChanged)
    }

    @Test func appliesOnScreenEventImmediatelyAndComputesScrollDirection() throws {
        let snapshot = try MiriDockSnapshot.project(
            json: Self.sampleStateJSON, excludingBundle: "io.github.samanyudas.miri.dev")
        let next = snapshot.applyingOnScreen(visibleWindowIds: [301, 401], focusedWindowId: 401)

        #expect(next.focusedWindowId == 401)
        #expect(next.visibleColumnRange == 2...3)
        #expect(next.columns[0].visibility == .offScreenLeft)
        #expect(next.columns[1].visibility == .offScreenLeft)
        #expect(next.columns[2].visibility == .visible)
        #expect(next.columns[3].visibility == .visible)
        #expect(next.columns[3].isFocused == true)
        #expect(next.scrollDirection(from: snapshot) == 1)
        #expect(snapshot.scrollDirection(from: next) == -1)
    }

    @Test func treatsEdgeParkedWindowsAsOffScreenEvenWhenEngineReportsVisibleTrue() throws {
        let json = Data(
            """
            {
              "active": { "display_id": 2, "native_workspace_id": 36, "focused_window_id": 200 },
              "virtual_workspaces": [
                {
                  "native_workspace_id": 36,
                  "active": true,
                  "shown": true,
                  "windows": [
                    {
                      "window_id": 100, "bundle_id": "com.ardia.app", "app_name": "Ardia", "title": "Left",
                      "focused": false, "floating": false, "visible": true, "column": 0, "row": 0,
                      "frame": { "x": -578, "y": -1046, "width": 649, "height": 1042 }
                    },
                    {
                      "window_id": 200, "bundle_id": "com.notion.id", "app_name": "Notion", "title": "Center",
                      "focused": true, "floating": false, "visible": true, "column": 1, "row": 0,
                      "frame": { "x": 66, "y": -1046, "width": 1912, "height": 1042 }
                    },
                    {
                      "window_id": 300, "bundle_id": "com.helium.app", "app_name": "Helium", "title": "Right",
                      "focused": false, "floating": false, "visible": true, "column": 2, "row": 0,
                      "frame": { "x": 1973, "y": -1046, "width": 726, "height": 1042 }
                    }
                  ]
                }
              ]
            }
            """.utf8)
        let bounds = CGRect(x: 62, y: -1080, width: 1920, height: 1080)
        let snapshot = try MiriDockSnapshot.project(
            json: json, excludingBundle: "io.github.samanyudas.miri.dev", displayBounds: bounds)
        #expect(snapshot.columns.count == 3)
        #expect(snapshot.columns[0].visibility == .offScreenLeft)
        #expect(snapshot.columns[1].visibility == .visible)
        #expect(snapshot.columns[2].visibility == .offScreenRight)
        #expect(snapshot.visibleColumnRange == 1...1)
    }

    @Test func scrollNavigationHelpersStepColumnsAndStacks() throws {
        let snapshot = try MiriDockSnapshot.project(
            json: Self.sampleStateJSON, excludingBundle: "io.github.samanyudas.miri.dev")
        // Column 1 has stacked Safari (201, 202 focused) and Terminal (203).
        #expect(snapshot.adjacentStackWindowId(step: -1) == 201)
        #expect(snapshot.adjacentStackWindowId(step: 1) == 203)
        #expect(snapshot.adjacentColumnWindowId(step: -1) == 101)
        #expect(snapshot.adjacentColumnWindowId(step: 1) == 301)

        // Focusing a single-window column (Notes 401) returns nil for stack stepping and clamps at the right edge.
        let unique = snapshot.updatingFocus(windowId: 401)
        #expect(unique.adjacentStackWindowId(step: 1) == nil)
        #expect(unique.adjacentColumnWindowId(step: 1) == nil)
        #expect(unique.adjacentColumnWindowId(step: -1) == 301)

        // Interleaved app rows (Safari row 0, Terminal row 1, Safari row 2) step in engine row order, not app-group order.
        let interleaved = MiriDockSnapshot(
            displayId: 1, nativeWorkspaceId: 1, focusedWindowId: 10,
            columns: [
                MiriDockColumn(
                    columnIndex: 0,
                    appGroups: [
                        MiriDockAppGroup(
                            id: "0:safari", bundleId: "com.apple.Safari", appName: "Safari",
                            windows: [
                                MiriDockWindow(
                                    id: 10, bundleId: "com.apple.Safari", appName: "Safari", title: "Top", row: 0,
                                    isFocused: true, isVisible: true),
                                MiriDockWindow(
                                    id: 12, bundleId: "com.apple.Safari", appName: "Safari", title: "Bottom", row: 2,
                                    isFocused: false, isVisible: true),
                            ],
                            isFocused: true),
                        MiriDockAppGroup(
                            id: "0:terminal", bundleId: "com.apple.Terminal", appName: "Terminal",
                            windows: [
                                MiriDockWindow(
                                    id: 11, bundleId: "com.apple.Terminal", appName: "Terminal", title: "Mid", row: 1,
                                    isFocused: false, isVisible: true)
                            ],
                            isFocused: false),
                    ],
                    isFocused: true, visibility: .visible)
            ],
            visibleColumnRange: 0...0)
        #expect(interleaved.adjacentStackWindowId(step: 1) == 11)
        #expect(interleaved.updatingFocus(windowId: 11).adjacentStackWindowId(step: 1) == 12)
        #expect(interleaved.updatingFocus(windowId: 12).adjacentStackWindowId(step: -1) == 11)
    }
}
