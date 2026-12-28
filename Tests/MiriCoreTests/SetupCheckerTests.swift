import Testing

@testable import MiriCore

struct SetupCheckerTests {
    private let ready = SetupObservation.ready()

    private func status(_ kind: SetupCheck.Kind, _ observation: SetupObservation) -> SetupStatus? {
        SetupChecker.evaluate(observation).first { $0.id == kind }?.status
    }

    @Test func passesAReadyMac() {
        let checks = SetupChecker.evaluate(ready)
        // The window overview swipe is off by default, so its check is added only once the user picks a finger count.
        #expect(checks.map(\.id) == SetupCheck.Kind.allCases.filter { $0 != .overviewGesture })
        #expect(checks.allSatisfy { $0.status == .passed })
        #expect(!checks.contains { $0.isBlocking })
    }

    @Test(arguments: [
        // fingers, strip, three-finger vertical, four-finger vertical, Three Finger Drag, passes
        (GestureFingers.three, StripGesture.four, 0, 2, false, true),
        (.three, .four, 2, 2, false, false),
        (.three, .four, 0, 0, true, false),
        (.three, .three, 0, 0, false, false),
        (.three, .off, 0, 0, false, true),
        (.four, .three, 0, 0, false, true),
        (.four, .three, 0, 2, false, false),
        // macOS keeps the four-finger value at 2 while Mission Control uses three fingers.
        (.four, .off, 2, 2, false, true),
        (.four, .three, 0, 0, true, true),
        (.four, .four, 0, 0, false, false),
    ])
    func overviewSwipeReportsWhatElseUsesTheSameFingers(
        fingers: GestureFingers, strip: StripGesture, three: Int, four: Int, drag: Bool, passes: Bool
    ) {
        let observation = SetupObservation.ready(
            threeFingerDrag: drag, threeFingerVerticalSwipe: three, fourFingerVerticalSwipe: four)
        let check = SetupChecker.overviewGestureCheck(
            fingers: fingers, stripGesture: strip, snapshot: GestureSettingsSnapshot(observation))
        #expect(check.id == .overviewGesture)
        #expect(!check.isBlocking)
        if passes {
            #expect(check.status == .passed)
        } else {
            guard case .problem = check.status else {
                Issue.record("Expected a problem, got \(check.status)")
                return
            }
        }
    }

    @Test(arguments: [GestureFingers.three, .four]) func overviewSwipeIsNotCheckedWhenMacOSDoesNotSay(
        _ fingers: GestureFingers
    ) {
        let observation = SetupObservation.ready(threeFingerVerticalSwipe: nil, fourFingerVerticalSwipe: nil)
        let check = SetupChecker.overviewGestureCheck(
            fingers: fingers, stripGesture: .off, snapshot: GestureSettingsSnapshot(observation))
        guard case .notChecked(let instructions) = check.status else {
            Issue.record("Expected notChecked, got \(check.status)")
            return
        }
        #expect(instructions.contains("Mission Control"))

        // Three Finger Drag takes three-finger swipes, so its setting has to be known too.
        let dragUnknown = SetupObservation.ready(threeFingerDrag: nil)
        let known = SetupChecker.overviewGestureCheck(
            fingers: fingers, stripGesture: .off, snapshot: GestureSettingsSnapshot(dragUnknown))
        #expect((known.status == .passed) == (fingers == .four))
    }

    @Test func visibleChecksShowOnlyTheSelectedStripGesture() {
        let checks = SetupChecker.evaluate(ready)
        let four = SetupChecker.visibleChecks(checks, stripGesture: .four, hasTrackpad: true).map(\.id)
        #expect(four.contains(.fourFingerGesture))
        #expect(!four.contains(.threeFingerGesture))

        let three = SetupChecker.visibleChecks(checks, stripGesture: .three, hasTrackpad: true).map(\.id)
        #expect(three.contains(.threeFingerGesture))
        #expect(!three.contains(.fourFingerGesture))

        let off = SetupChecker.visibleChecks(checks, stripGesture: .off, hasTrackpad: true).map(\.id)
        #expect(!off.contains(.fourFingerGesture))
        #expect(!off.contains(.threeFingerGesture))
        #expect(off.contains(.accessibility))
        #expect(off.contains(.stageManager))
    }

    @Test func visibleChecksHideStripGesturesWhenNoTrackpadIsConnected() {
        let missingPrefs = SetupObservation.ready(
            threeFingerSwipe: nil, fourFingerSwipe: nil, threeFingerDrag: nil, hasTrackpad: false)
        let conflictingPrefs = SetupObservation.ready(
            threeFingerSwipe: 0, fourFingerSwipe: 2, threeFingerDrag: false, hasTrackpad: false)

        for observation in [missingPrefs, conflictingPrefs] {
            let checks = SetupChecker.evaluate(observation)
            for gesture in [StripGesture.off, .three, .four] {
                let visible = SetupChecker.visibleChecks(
                    checks, stripGesture: gesture, hasTrackpad: observation.hasTrackpad)
                #expect(!visible.contains { $0.isGestureCheck })
                #expect(visible.contains { $0.id == .accessibility })
                #expect(visible.contains { $0.id == .stageManager })
                let problems = visible.filter { if case .problem = $0.status { true } else { false } }
                #expect(problems.isEmpty)
            }
        }
    }

    @Test func recommendedStripGestureRequiresAConnectedTrackpad() {
        #expect(SetupChecker.recommendedStripGesture(current: .off, hasTrackpad: false) == .off)
        #expect(SetupChecker.recommendedStripGesture(current: .off, hasTrackpad: true) == .four)
        #expect(SetupChecker.recommendedStripGesture(current: .three, hasTrackpad: false) == .three)
        #expect(SetupChecker.recommendedStripGesture(current: .four, hasTrackpad: false) == .four)
        #expect(SetupChecker.recommendedStripGesture(current: .three, hasTrackpad: true) == .three)
    }

    @Test func blocksStartForPermissionSpacesAndCompetitors() {
        var observation = ready
        observation.accessibilityTrusted = false
        observation.spansDisplays = true
        observation.runningProcessNames.insert("paneru")
        observation.runningBundleIdentifiers.insert("bobko.aerospace")
        let blocking = SetupChecker.evaluate(observation).filter(\.isBlocking).map(\.id)
        #expect(blocking == [.accessibility, .separateSpaces, .competingManagers])
        guard case .problem(let message) = status(.competingManagers, observation) else {
            Issue.record("Expected a competing manager problem")
            return
        }
        #expect(message.contains("Paneru") && message.contains("AeroSpace"))
        guard case .problem(let spaces) = status(.separateSpaces, observation) else {
            Issue.record("Expected a Spaces problem")
            return
        }
        #expect(!spaces.isEmpty)
    }

    @Test func detectsChainYourMacByBundleIdentifierOrProcessNames() {
        for configure: (inout SetupObservation) -> Void in [
            { $0.runningBundleIdentifiers.insert("com.ahmedgagan.paneru") },
            { $0.runningProcessNames.insert("ChainYourMac") },
            { $0.runningProcessNames.insert("PaneruHelper") },
        ] {
            var observation = ready
            configure(&observation)
            #expect(
                SetupChecker.hasCompetingManager(
                    runningBundleIdentifiers: observation.runningBundleIdentifiers,
                    runningProcessNames: observation.runningProcessNames))
            #expect(
                SetupChecker.runningCompetingManagers(
                    runningBundleIdentifiers: observation.runningBundleIdentifiers,
                    runningProcessNames: observation.runningProcessNames) == ["ChainYourMac"])
            guard case .problem(let message) = status(.competingManagers, observation) else {
                Issue.record("Expected ChainYourMac to block start")
                return
            }
            #expect(message.contains("ChainYourMac"))
        }
    }

    @Test func everyCompetingManagerHasAProcessNameForBackgroundPolling() {
        for manager in SetupChecker.competingManagers {
            #expect(!manager.processNames.isEmpty)
            for processName in manager.processNames {
                #expect(SetupChecker.competingProcessNames.contains(processName))
            }
        }
        #expect(
            SetupChecker.runningCompetingManagers(
                runningBundleIdentifiers: [],
                runningProcessNames: ["Amethyst"]) == ["Amethyst"])
    }

    @Test func warnsWithoutBlockingWhileASnappingAppRuns() {
        var observation = ready
        observation.runningBundleIdentifiers.insert("com.knollsoft.Rectangle")
        let checks = SetupChecker.evaluate(observation)
        guard case .problem(let message) = checks.first(where: { $0.id == .snappingApps })?.status else {
            Issue.record("Expected a snapping app problem")
            return
        }
        #expect(message.contains("Rectangle"))
        #expect(!checks.contains { $0.isBlocking })
        observation.runningBundleIdentifiers.remove("com.knollsoft.Rectangle")
        #expect(status(.snappingApps, observation) == .passed)
    }

    @Test(arguments: [
        (15, 0, "Accessibility", false),
        (26, 4, "Accessibility", false),
        (27, 0, "Device Control and Data Access", false),
        (27, 2, "Device Control and Data Access", false),
        (27, 3, "System & App Protection Override", true),
        (28, 0, "System & App Protection Override", true),
    ])
    func accessibilityPanePolicyAdaptsAcrossMacOSTiers(
        major: Int, minor: Int, expectedName: String, requiresSystemPrompt: Bool
    ) {
        let pane = AccessibilityPane(macOSMajorVersion: major, macOSMinorVersion: minor)
        #expect(pane.name == expectedName)
        #expect(pane.requiresSystemPrompt == requiresSystemPrompt)
        #expect(pane.dragTileSupported == !requiresSystemPrompt)

        var observation = ready
        observation.accessibilityTrusted = false
        observation.macOSMajorVersion = major
        observation.macOSMinorVersion = minor
        guard let accessibilityCheck = SetupChecker.evaluate(observation).first(where: { $0.id == .accessibility }),
            case .problem(let message) = accessibilityCheck.status
        else {
            Issue.record("Expected an Accessibility problem")
            return
        }
        #expect(message.contains(expectedName))
        #expect(accessibilityCheck.settingsButtonHelp?.contains(expectedName) == true)
    }

    @Test func systemSettingsButtonTitlesAndHelpMatchTargetPanes() {
        let readyChecks = Dictionary(uniqueKeysWithValues: SetupChecker.evaluate(ready).map { ($0.id, $0) })
        #expect(readyChecks[.accessibility]?.settingsButtonTitle == "Open System Settings")
        #expect(
            readyChecks[.accessibility]?.settingsButtonHelp?.contains("Device Control and Data Access") == true)
        #expect(readyChecks[.separateSpaces]?.settingsButtonTitle == "Open System Settings")
        #expect(readyChecks[.fourFingerGesture]?.settingsButtonTitle == "Open Trackpad Settings")
        #expect(readyChecks[.threeFingerGesture]?.settingsButtonTitle == "Open Trackpad Settings")
        #expect(readyChecks[.competingManagers]?.settingsButtonTitle == nil)
        #expect(readyChecks[.competingManagers]?.settingsButtonHelp == nil)
        #expect(SetupChecker.competingBundleIdentifiers.contains("com.github.karinushka.paneru"))
        #expect(SetupChecker.competingProcessNames.contains("yabai"))
        #expect(SetupChecker.competingProcessNames.contains("paneru"))
        #expect(readyChecks[.snappingApps]?.settingsButtonTitle == nil)
        #expect(readyChecks[.snappingApps]?.settingsButtonHelp == nil)

        var dragObservation = ready
        dragObservation.threeFingerDrag = true
        let threeFingerDrag = SetupChecker.evaluate(dragObservation).first { $0.id == .threeFingerGesture }
        #expect(threeFingerDrag?.settingsButtonTitle == "Open System Settings")
    }

    @Test func neverReportsAnUnreadableSettingAsPassed() {
        let unknown = SetupObservation(
            accessibilityTrusted: true, spansDisplays: nil, stageManager: nil, threeFingerSwipe: nil,
            fourFingerSwipe: nil, threeFingerDrag: nil, edgeTiling: nil, menuBarTiling: nil, optionDragTiling: nil,
            hasTrackpad: true, runningBundleIdentifiers: [], runningProcessNames: [], macOSMajorVersion: 27)
        let checks = SetupChecker.evaluate(unknown)
        for kind in [SetupCheck.Kind.separateSpaces, .stageManager, .macOSTiling] {
            guard case .notChecked = checks.first(where: { $0.id == kind })?.status else {
                Issue.record("\(kind) should be Not checked")
                continue
            }
        }
        for kind in [SetupCheck.Kind.fourFingerGesture, .threeFingerGesture] {
            guard case .unableToVerify = checks.first(where: { $0.id == kind })?.status else {
                Issue.record("\(kind) should be Unable to verify")
                continue
            }
        }
        #expect(!checks.contains { $0.isBlocking })
    }

    @Test func aFourFingerValueThatThreeFingersOverrideIsNoConflict() {
        var observation = ready
        observation.threeFingerSwipe = 2
        observation.fourFingerSwipe = 2
        #expect(status(.fourFingerGesture, observation) == .passed)
        observation.threeFingerSwipe = 0
        #expect(status(.fourFingerGesture, observation) != .passed)
    }

    @Test func aFourFingerValueIsUnverifiedWhenTheThreeFingerValueIsUnreadable() {
        var observation = ready
        observation.threeFingerSwipe = nil
        observation.fourFingerSwipe = 2
        guard case .unableToVerify = status(.fourFingerGesture, observation) else {
            Issue.record("Expected Unable to verify")
            return
        }
    }

    @Test func aFourFingerConflictSaysThatOffStopsDesktopSwipes() {
        var observation = ready
        observation.fourFingerSwipe = 2
        observation.threeFingerSwipe = 0
        guard case .problem(let message) = status(.fourFingerGesture, observation) else {
            Issue.record("Expected a four-finger conflict")
            return
        }
        #expect(message.contains("stops swiping between desktops"))
        #expect(message.contains("three fingers"))
        #expect(message.contains("keeps swiping between desktops"))
    }

    @Test func reportsGestureConflicts() {
        var observation = ready
        observation.fourFingerSwipe = 2
        observation.threeFingerSwipe = 1
        guard case .problem = status(.fourFingerGesture, observation),
            case .problem(let pages) = status(.threeFingerGesture, observation)
        else {
            Issue.record("Expected gesture conflicts")
            return
        }
        #expect(pages.contains("Swipe between pages"))
        observation.threeFingerSwipe = 0
        observation.threeFingerDrag = true
        guard case .problem(let drag) = status(.threeFingerGesture, observation) else {
            Issue.record("Expected a Three Finger Drag conflict")
            return
        }
        #expect(drag.contains("Three Finger Drag"))
        #expect(SetupChecker.evaluate(observation).filter(\.isBlocking).isEmpty)
    }

    @Test func reportsEachMacOSTilingOptionThatIsOn() {
        var observation = ready
        observation.edgeTiling = true
        observation.optionDragTiling = true
        guard case .problem(let message) = status(.macOSTiling, observation) else {
            Issue.record("Expected a tiling conflict")
            return
        }
        #expect(message.contains("Drag windows to left or right edge of screen to tile"))
        #expect(message.contains("Hold ⌥ key while dragging windows to tile"))
        #expect(!message.contains("menu bar"))
        #expect(SetupChecker.evaluate(observation).filter(\.isBlocking).isEmpty)
        observation = ready
        observation.menuBarTiling = true
        guard case .problem(let menuBar) = status(.macOSTiling, observation) else {
            Issue.record("Expected a menu bar tiling conflict")
            return
        }
        #expect(menuBar.contains("Drag windows to menu bar to fill screen"))
    }

    @Test func aTilingOptionThatIsOnOutranksOneThatCannotBeRead() {
        var observation = ready
        observation.edgeTiling = nil
        observation.menuBarTiling = true
        guard case .problem = status(.macOSTiling, observation) else {
            Issue.record("Expected a tiling conflict")
            return
        }
        observation.menuBarTiling = false
        guard case .notChecked(let manual) = status(.macOSTiling, observation) else {
            Issue.record("Expected Not checked")
            return
        }
        #expect(manual.contains("Drag windows to left or right edge of screen to tile"))
    }

    @Test(arguments: [
        GestureSettingsSnapshot(threeFingerSwipe: 0, fourFingerSwipe: 0, threeFingerDrag: false),
        GestureSettingsSnapshot(threeFingerSwipe: 1, fourFingerSwipe: 2, threeFingerDrag: false),
        GestureSettingsSnapshot(threeFingerSwipe: 2, fourFingerSwipe: 2, threeFingerDrag: false),
        GestureSettingsSnapshot(threeFingerSwipe: 0, fourFingerSwipe: 0, threeFingerDrag: true),
        GestureSettingsSnapshot(threeFingerSwipe: nil, fourFingerSwipe: nil, threeFingerDrag: nil),
    ])
    func evaluateGesturesMatchesFullEvaluation(snapshot: GestureSettingsSnapshot) {
        var observation = ready
        observation.threeFingerSwipe = snapshot.threeFingerSwipe
        observation.fourFingerSwipe = snapshot.fourFingerSwipe
        observation.threeFingerDrag = snapshot.threeFingerDrag

        let full = SetupChecker.evaluate(observation).filter(\.isGestureCheck)
        #expect(SetupChecker.evaluateGestures(snapshot) == full)
    }

    @Test func accessibilityRelaunchPolicyTriggersOnlyWhenStaleProcessWaitsAndOutOfProcessIsTrusted() {
        let policy = AccessibilityRelaunchPolicy(cooldown: 10)
        #expect(
            policy.shouldRelaunch(
                inProcessTrusted: false, outOfProcessTrusted: true,
                isRunning: false, isWaitingForSetup: true,
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: false,
                lastRelaunchAt: nil, now: 100))
        #expect(
            !policy.shouldRelaunch(
                inProcessTrusted: true, outOfProcessTrusted: true,
                isRunning: false, isWaitingForSetup: true,
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: false,
                lastRelaunchAt: nil, now: 100))
        #expect(
            !policy.shouldRelaunch(
                inProcessTrusted: false, outOfProcessTrusted: false,
                isRunning: false, isWaitingForSetup: true,
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: false,
                lastRelaunchAt: nil, now: 100))
        #expect(
            !policy.shouldRelaunch(
                inProcessTrusted: false, outOfProcessTrusted: true,
                isRunning: false, isWaitingForSetup: true,
                isQuitting: false, stoppedByUser: true, isLicenseBlockingStart: false,
                lastRelaunchAt: nil, now: 100))
        #expect(
            !policy.shouldRelaunch(
                inProcessTrusted: false, outOfProcessTrusted: true,
                isRunning: false, isWaitingForSetup: true,
                isQuitting: true, stoppedByUser: false, isLicenseBlockingStart: false,
                lastRelaunchAt: nil, now: 100))
        #expect(
            !policy.shouldRelaunch(
                inProcessTrusted: false, outOfProcessTrusted: true,
                isRunning: false, isWaitingForSetup: true,
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: true,
                lastRelaunchAt: nil, now: 100))
        #expect(
            !policy.shouldRelaunch(
                inProcessTrusted: false, outOfProcessTrusted: true,
                isRunning: true, isWaitingForSetup: true,
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: false,
                lastRelaunchAt: nil, now: 100))
        #expect(
            !policy.shouldRelaunch(
                inProcessTrusted: false, outOfProcessTrusted: true,
                isRunning: false, isWaitingForSetup: false,
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: false,
                lastRelaunchAt: nil, now: 100))
    }

    @Test func accessibilityRelaunchPolicyEnforcesCooldownAndHandlesBackwardClockJump() {
        let policy = AccessibilityRelaunchPolicy(cooldown: 10)
        #expect(
            !policy.shouldRelaunch(
                inProcessTrusted: false, outOfProcessTrusted: true,
                isRunning: false, isWaitingForSetup: true,
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: false,
                lastRelaunchAt: 100, now: 109.9))
        #expect(
            policy.shouldRelaunch(
                inProcessTrusted: false, outOfProcessTrusted: true,
                isRunning: false, isWaitingForSetup: true,
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: false,
                lastRelaunchAt: 100, now: 110))
        #expect(
            policy.shouldRelaunch(
                inProcessTrusted: false, outOfProcessTrusted: true,
                isRunning: false, isWaitingForSetup: true,
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: false,
                lastRelaunchAt: 200, now: 100))
    }

    @Test func accessibilityRelaunchPolicyBacksOffFallbackPollProbesWhileAllowingNotifications() {
        let policy = AccessibilityRelaunchPolicy(cooldown: 10, initialPollBackoff: 5, maximumPollBackoff: 30)
        #expect(policy.pollInterval(afterNegativeProbes: 0) == 5)
        #expect(policy.pollInterval(afterNegativeProbes: 1) == 10)
        #expect(policy.pollInterval(afterNegativeProbes: 2) == 20)
        #expect(policy.pollInterval(afterNegativeProbes: 3) == 30)
        #expect(policy.pollInterval(afterNegativeProbes: 8) == 30)

        #expect(
            policy.shouldProbe(
                trigger: .poll, inProcessTrusted: false, isRunning: false, isWaitingForSetup: true,
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: false,
                lastRelaunchAt: nil, lastProbeAt: nil, consecutiveNegativeProbes: 0, now: 100))
        #expect(
            !policy.shouldProbe(
                trigger: .poll, inProcessTrusted: false, isRunning: false, isWaitingForSetup: true,
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: false,
                lastRelaunchAt: nil, lastProbeAt: 100, consecutiveNegativeProbes: 1, now: 109.9))
        #expect(
            policy.shouldProbe(
                trigger: .poll, inProcessTrusted: false, isRunning: false, isWaitingForSetup: true,
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: false,
                lastRelaunchAt: nil, lastProbeAt: 100, consecutiveNegativeProbes: 1, now: 110))
        #expect(
            policy.shouldProbe(
                trigger: .notification, inProcessTrusted: false, isRunning: false, isWaitingForSetup: true,
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: false,
                lastRelaunchAt: nil, lastProbeAt: 100, consecutiveNegativeProbes: 5, now: 101))
        #expect(
            !policy.shouldProbe(
                trigger: .notification, inProcessTrusted: false, isRunning: false, isWaitingForSetup: true,
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: false,
                lastRelaunchAt: 100, lastProbeAt: nil, consecutiveNegativeProbes: 0, now: 105))
        #expect(
            !policy.shouldProbe(
                trigger: .notification, inProcessTrusted: true, isRunning: false, isWaitingForSetup: true,
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: false,
                lastRelaunchAt: nil, lastProbeAt: nil, consecutiveNegativeProbes: 0, now: 200))
        #expect(
            !policy.shouldProbe(
                trigger: .notification, inProcessTrusted: false, isRunning: true, isWaitingForSetup: true,
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: false,
                lastRelaunchAt: nil, lastProbeAt: nil, consecutiveNegativeProbes: 0, now: 200))
        #expect(
            !policy.shouldProbe(
                trigger: .notification, inProcessTrusted: false, isRunning: false, isWaitingForSetup: false,
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: false,
                lastRelaunchAt: nil, lastProbeAt: nil, consecutiveNegativeProbes: 0, now: 200))
        #expect(
            !policy.shouldProbe(
                trigger: .notification, inProcessTrusted: false, isRunning: false, isWaitingForSetup: true,
                isQuitting: true, stoppedByUser: false, isLicenseBlockingStart: false,
                lastRelaunchAt: nil, lastProbeAt: nil, consecutiveNegativeProbes: 0, now: 200))
        #expect(
            !policy.shouldProbe(
                trigger: .notification, inProcessTrusted: false, isRunning: false, isWaitingForSetup: true,
                isQuitting: false, stoppedByUser: true, isLicenseBlockingStart: false,
                lastRelaunchAt: nil, lastProbeAt: nil, consecutiveNegativeProbes: 0, now: 200))
        #expect(
            !policy.shouldProbe(
                trigger: .notification, inProcessTrusted: false, isRunning: false, isWaitingForSetup: true,
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: true,
                lastRelaunchAt: nil, lastProbeAt: nil, consecutiveNegativeProbes: 0, now: 200))
    }

    @Test func accessibilityRelaunchPolicyAllowsPendingRecoveryAfterCancelAndHonorsGuards() {
        let policy = AccessibilityRelaunchPolicy(cooldown: 10, initialPollBackoff: 5, maximumPollBackoff: 30)
        // Cancel Automatic Start (stoppedByUser: true, isWaitingForSetup: false) still probes/relaunches
        // while stranded windows await recovery.
        #expect(
            policy.shouldProbe(
                trigger: .notification, inProcessTrusted: false, isRunning: false, isWaitingForSetup: false,
                isQuitting: false, stoppedByUser: true, isLicenseBlockingStart: false, hasPendingRecovery: true,
                lastRelaunchAt: nil, lastProbeAt: nil, consecutiveNegativeProbes: 0, now: 200))
        #expect(
            policy.shouldProbe(
                trigger: .poll, inProcessTrusted: false, isRunning: false, isWaitingForSetup: false,
                isQuitting: false, stoppedByUser: true, isLicenseBlockingStart: false, hasPendingRecovery: true,
                lastRelaunchAt: nil, lastProbeAt: nil, consecutiveNegativeProbes: 0, now: 200))
        #expect(
            policy.shouldRelaunch(
                inProcessTrusted: false, outOfProcessTrusted: true, isRunning: false, isWaitingForSetup: false,
                isQuitting: false, stoppedByUser: true, isLicenseBlockingStart: false, hasPendingRecovery: true,
                lastRelaunchAt: nil, now: 200))
        // Pending recovery also permits recovery relaunch if the license gate is active.
        #expect(
            policy.shouldRelaunch(
                inProcessTrusted: false, outOfProcessTrusted: true, isRunning: false, isWaitingForSetup: false,
                isQuitting: false, stoppedByUser: false, isLicenseBlockingStart: true, hasPendingRecovery: true,
                lastRelaunchAt: nil, now: 200))
        // Guards that must still hold even when recovery is pending: quitting, running, trusted, cooldown, negative probe.
        #expect(
            !policy.shouldProbe(
                trigger: .notification, inProcessTrusted: false, isRunning: false, isWaitingForSetup: false,
                isQuitting: true, stoppedByUser: true, isLicenseBlockingStart: false, hasPendingRecovery: true,
                lastRelaunchAt: nil, lastProbeAt: nil, consecutiveNegativeProbes: 0, now: 200))
        #expect(
            !policy.shouldRelaunch(
                inProcessTrusted: false, outOfProcessTrusted: true, isRunning: true, isWaitingForSetup: false,
                isQuitting: false, stoppedByUser: true, isLicenseBlockingStart: false, hasPendingRecovery: true,
                lastRelaunchAt: nil, now: 200))
        #expect(
            !policy.shouldRelaunch(
                inProcessTrusted: true, outOfProcessTrusted: true, isRunning: false, isWaitingForSetup: false,
                isQuitting: false, stoppedByUser: true, isLicenseBlockingStart: false, hasPendingRecovery: true,
                lastRelaunchAt: nil, now: 200))
        #expect(
            !policy.shouldRelaunch(
                inProcessTrusted: false, outOfProcessTrusted: true, isRunning: false, isWaitingForSetup: false,
                isQuitting: false, stoppedByUser: true, isLicenseBlockingStart: false, hasPendingRecovery: true,
                lastRelaunchAt: 195, now: 200))
        #expect(
            !policy.shouldRelaunch(
                inProcessTrusted: false, outOfProcessTrusted: false, isRunning: false, isWaitingForSetup: false,
                isQuitting: false, stoppedByUser: true, isLicenseBlockingStart: false, hasPendingRecovery: true,
                lastRelaunchAt: nil, now: 200))
    }

    @Test func setupInspectionOverrideOnlyActivatesInDeveloperBuildsWithExplicitArgument() {
        let key = SetupInspectionOverride.argumentKey
        let dev = AppIdentity.developerBundleID
        let release = AppIdentity.releaseBundleID

        #expect(SetupInspectionOverride.isUnreadableEnabled(bundleIdentifier: dev, argumentDomain: [key: "YES"]))
        #expect(SetupInspectionOverride.isUnreadableEnabled(bundleIdentifier: dev, argumentDomain: [key: "1"]))
        #expect(SetupInspectionOverride.isUnreadableEnabled(bundleIdentifier: dev, argumentDomain: [key: true]))
        #expect(!SetupInspectionOverride.isUnreadableEnabled(bundleIdentifier: dev, argumentDomain: [key: "NO"]))
        #expect(!SetupInspectionOverride.isUnreadableEnabled(bundleIdentifier: dev, argumentDomain: [:]))
        #expect(!SetupInspectionOverride.isUnreadableEnabled(bundleIdentifier: release, argumentDomain: [key: "YES"]))
        #expect(!SetupInspectionOverride.isUnreadableEnabled(bundleIdentifier: nil, argumentDomain: [key: "YES"]))

        let overridden = SetupInspectionOverride.applyingUnreadable(ready)
        #expect(overridden.accessibilityTrusted == ready.accessibilityTrusted)
        #expect(overridden.hasTrackpad == ready.hasTrackpad)
        #expect(overridden.runningBundleIdentifiers == ready.runningBundleIdentifiers)
        #expect(overridden.runningProcessNames == ready.runningProcessNames)
        #expect(overridden.macOSMajorVersion == ready.macOSMajorVersion)
        #expect(overridden.spansDisplays == nil)
        #expect(overridden.stageManager == nil)
        #expect(overridden.edgeTiling == nil)
        #expect(overridden.menuBarTiling == nil)
        #expect(overridden.optionDragTiling == nil)
        #expect(overridden.threeFingerSwipe == nil)
        #expect(overridden.fourFingerSwipe == nil)
        #expect(overridden.threeFingerDrag == nil)

        let checks = Dictionary(uniqueKeysWithValues: SetupChecker.evaluate(overridden).map { ($0.id, $0.status) })
        #expect(checks[.accessibility] == .passed)
        if case .notChecked = checks[.separateSpaces] {
        } else {
            Issue.record("Expected Not checked for separateSpaces")
        }
        if case .notChecked = checks[.stageManager] {} else { Issue.record("Expected Not checked for stageManager") }
        if case .notChecked = checks[.macOSTiling] {} else { Issue.record("Expected Not checked for macOSTiling") }
        if case .unableToVerify = checks[.fourFingerGesture] {
        } else {
            Issue.record("Expected Unable to verify for fourFingerGesture")
        }
        if case .unableToVerify = checks[.threeFingerGesture] {
        } else {
            Issue.record("Expected Unable to verify for threeFingerGesture")
        }
    }
}
