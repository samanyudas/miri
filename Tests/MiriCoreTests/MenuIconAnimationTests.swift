import Testing

@testable import MiriCore

struct MenuIconAnimationTests {
    @Test func stoppingTransitionsToUncoupledHollowPoseAndFinishesFasterThanStarting() {
        let stop = MenuIconTransition(
            from: .resting(for: .managing), to: .stopped, reduceMotion: false)
        let start = MenuIconTransition(
            from: .resting(for: .stopped), to: .managing, reduceMotion: false)

        #expect(stop.totalDuration < start.totalDuration)
        #expect(stop.pose(at: 0) == .resting(for: .managing))
        #expect(stop.pose(at: stop.totalDuration) == .resting(for: .stopped))
        #expect(start.pose(at: start.totalDuration) == .resting(for: .managing))
        #expect(stop.pose(at: stop.totalDuration).leftOffset == -0.55)
        #expect(stop.pose(at: stop.totalDuration).rightOffset == 0.85)
        #expect(stop.pose(at: stop.totalDuration).rightScale == 0.93)
    }

    @Test func rightPaneStaggersBehindLeftPaneWhenStartingFromRest() {
        let stop = MenuIconTransition(
            from: .resting(for: .managing), to: .stopped, reduceMotion: false)

        // At 20ms, the left pane has already begun moving and dissolving, while the right pane waits for its 25ms stagger.
        let early = stop.pose(at: 0.020)
        #expect(early.leftOffset < 0)
        #expect(early.leftFillOpacity < 1)
        #expect(early.rightOffset == 0)
        #expect(early.rightScale == 1)
        #expect(early.rightOpacity == 0.45)

        // By 100ms, both panes are mid-transition.
        let mid = stop.pose(at: 0.100)
        #expect(mid.leftOffset < early.leftOffset)
        #expect(mid.rightOffset > 0)
        #expect(mid.rightScale < 1)
        #expect(mid.rightOpacity < 0.45)
    }

    @Test func interruptingMidFlightMovesBothPanesImmediatelyWithoutReStagger() {
        let stop = MenuIconTransition(
            from: .resting(for: .managing), to: .stopped, reduceMotion: false)
        let midStop = stop.pose(at: 0.080)

        let reverseToManaging = MenuIconTransition(
            from: midStop, to: .managing, reduceMotion: false, staggerRightPane: false)
        #expect(reverseToManaging.pose(at: 0) == midStop)

        let nextFrame = reverseToManaging.pose(at: 0.016)
        #expect(nextFrame.leftOffset > midStop.leftOffset)
        #expect(nextFrame.rightOffset < midStop.rightOffset)
        #expect(reverseToManaging.pose(at: reverseToManaging.totalDuration) == .resting(for: .managing))
    }

    @Test func reduceMotionCrossfadesOpacityWithFixedStrokeAndNoMovement() {
        let stop = MenuIconTransition(
            from: .resting(for: .managing, reduceMotion: true), to: .stopped, reduceMotion: true)
        let targetStroke = MenuIconPose.resting(for: .stopped, reduceMotion: true).leftStrokeWidth

        for sample in [0.0, 0.04, 0.08, 0.12, 0.16] {
            let pose = stop.pose(at: sample)
            #expect(pose.leftOffset == 0)
            #expect(pose.rightOffset == 0)
            #expect(pose.rightScale == 1)
            #expect(pose.leftFillBlur == 0)
            #expect(pose.leftStrokeWidth == targetStroke)
        }

        let mid = stop.pose(at: 0.08)
        #expect(mid.leftFillOpacity > 0 && mid.leftFillOpacity < 1)
        #expect(mid.rightOpacity > 0.30 && mid.rightOpacity < 0.45)
        #expect(stop.pose(at: 0.16) == .resting(for: .stopped, reduceMotion: true))
    }
}
