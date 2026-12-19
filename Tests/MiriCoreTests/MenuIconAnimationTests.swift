import Testing

@testable import MiriCore

struct MenuIconAnimationTests {
    @Test func stoppingTransitionsToUncoupledHollowPoseAndFinishesFasterThanStarting() {
        let managing = MenuIconPose.resting(for: .managing)
        let stopped = MenuIconPose.resting(for: .stopped)
        let stop = MenuIconTransition(from: managing, to: .stopped, reduceMotion: false)
        let start = MenuIconTransition(from: stopped, to: .managing, reduceMotion: false)

        #expect(stop.totalDuration < start.totalDuration)
        #expect(stop.pose(at: 0) == managing)
        #expect(stop.pose(at: stop.totalDuration) == stopped)
        #expect(start.pose(at: 0) == stopped)
        #expect(start.pose(at: start.totalDuration) == managing)
        #expect(stopped.leftOffset < managing.leftOffset)
        #expect(stopped.rightOffset > managing.rightOffset)
        #expect(stopped.rightScale < managing.rightScale)
    }

    @Test func rightPaneStaggersBehindLeftPaneWhenStartingFromRest() {
        let managing = MenuIconPose.resting(for: .managing)
        let stop = MenuIconTransition(from: managing, to: .stopped, reduceMotion: false)

        let early = stop.pose(at: 0.001)
        #expect(early.leftOffset < managing.leftOffset)
        #expect(early.leftFillOpacity < managing.leftFillOpacity)
        #expect(early.rightOffset == managing.rightOffset)
        #expect(early.rightScale == managing.rightScale)
        #expect(early.rightOpacity == managing.rightOpacity)

        let mid = stop.pose(at: stop.totalDuration * 0.5)
        #expect(mid.leftOffset < early.leftOffset)
        #expect(mid.rightOffset > managing.rightOffset)
        #expect(mid.rightScale < managing.rightScale)
        #expect(mid.rightOpacity < managing.rightOpacity)
    }

    @Test func interruptingMidFlightMovesBothPanesImmediatelyWithoutReStagger() {
        let managing = MenuIconPose.resting(for: .managing)
        let stop = MenuIconTransition(from: managing, to: .stopped, reduceMotion: false)
        let midStop = stop.pose(at: stop.totalDuration * 0.45)

        let reverseToManaging = MenuIconTransition(
            from: midStop, to: .managing, reduceMotion: false, staggerRightPane: false)
        #expect(reverseToManaging.pose(at: 0) == midStop)

        let nextFrame = reverseToManaging.pose(at: 0.016)
        #expect(nextFrame.leftOffset > midStop.leftOffset)
        #expect(nextFrame.rightOffset < midStop.rightOffset)
        #expect(reverseToManaging.pose(at: reverseToManaging.totalDuration) == managing)
    }

    @Test func reduceMotionCrossfadesOpacityWithFixedStrokeAndNoMovement() {
        let managing = MenuIconPose.resting(for: .managing, reduceMotion: true)
        let stopped = MenuIconPose.resting(for: .stopped, reduceMotion: true)
        let stop = MenuIconTransition(from: managing, to: .stopped, reduceMotion: true)

        for fraction in [0.0, 0.25, 0.5, 0.75, 1.0] {
            let pose = stop.pose(at: stop.totalDuration * fraction)
            #expect(pose.leftOffset == 0)
            #expect(pose.rightOffset == 0)
            #expect(pose.rightScale == 1)
            #expect(pose.leftFillBlur == 0)
            #expect(pose.leftStrokeWidth == stopped.leftStrokeWidth)
        }

        let mid = stop.pose(at: stop.totalDuration * 0.5)
        #expect(mid.leftFillOpacity > stopped.leftFillOpacity && mid.leftFillOpacity < managing.leftFillOpacity)
        #expect(mid.rightOpacity > stopped.rightOpacity && mid.rightOpacity < managing.rightOpacity)
        #expect(stop.pose(at: stop.totalDuration) == stopped)
    }
}
