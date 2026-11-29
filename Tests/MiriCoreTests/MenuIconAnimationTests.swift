import Testing

@testable import MiriCore

struct MenuIconAnimationTests {
    @Test func stoppingAndStartingSpringPaneMovementWhilePreservingClassicFillAndStroke() {
        var sim = MenuIconSpringSimulation(initialState: .managing, reduceMotion: false)
        sim.setTarget(.stopped, reduceMotion: false)

        var sawStopOvershoot = false
        var steps = 0
        while !sim.isSettled, steps < 240 {
            sim.advance(by: 1.0 / 60.0)
            if sim.pose.leftOffset < -0.52 && sim.pose.rightOffset > 0.52 {
                sawStopOvershoot = true
            }
            steps += 1
        }

        #expect(sawStopOvershoot)
        #expect(sim.isSettled)
        #expect(sim.pose == .resting(for: .stopped))
        #expect(sim.pose.leftOffset == -0.5)
        #expect(sim.pose.rightOffset == 0.5)
        #expect(sim.pose.leftStrokeWidth == 1.4)
        #expect(sim.pose.rightOpacity == 0.30)

        sim.setTarget(.managing, reduceMotion: false)
        var sawStartOvershoot = false
        steps = 0
        while !sim.isSettled, steps < 240 {
            sim.advance(by: 1.0 / 60.0)
            if sim.pose.leftOffset > 0.03 && sim.pose.rightOffset < -0.03 {
                sawStartOvershoot = true
            }
            steps += 1
        }

        #expect(sawStartOvershoot)
        #expect(sim.isSettled)
        #expect(sim.pose == .resting(for: .managing))
        #expect(sim.pose.leftStrokeWidth == 1.6)
        #expect(sim.pose.rightOpacity == 0.45)
    }

    @Test func rightPaneStaggersBehindLeftPaneOnStop() {
        var sim = MenuIconSpringSimulation(initialState: .managing, reduceMotion: false)
        sim.setTarget(.stopped, reduceMotion: false)

        // At 16ms, left pane is already moving while right pane waits for its 25ms stagger.
        sim.advance(by: 0.016)
        #expect(sim.pose.leftOffset < 0)
        #expect(sim.pose.leftFillOpacity < 1)
        #expect(sim.pose.rightOffset == 0)
        #expect(sim.pose.rightOpacity == 0.45)

        // After 60ms total, both panes are in motion.
        sim.advance(by: 0.044)
        #expect(sim.pose.rightOffset > 0)
        #expect(sim.pose.rightOpacity < 0.45)
    }

    @Test func interruptingMidFlightPreservesContinuityAndSettlesToNewTarget() {
        var sim = MenuIconSpringSimulation(initialState: .managing, reduceMotion: false)
        sim.setTarget(.stopped, reduceMotion: false)
        for _ in 0..<5 { sim.advance(by: 1.0 / 60.0) }
        let midPose = sim.pose

        sim.setTarget(.managing, reduceMotion: false)
        #expect(sim.pose == midPose)

        // Both panes must keep moving on the very first frame after retargeting (no re-stagger freeze).
        sim.advance(by: 1.0 / 60.0)
        #expect(sim.pose.leftOffset != midPose.leftOffset)
        #expect(sim.pose.rightOffset != midPose.rightOffset)

        var steps = 0
        while !sim.isSettled, steps < 240 {
            sim.advance(by: 1.0 / 60.0)
            steps += 1
        }
        #expect(sim.isSettled)
        #expect(sim.pose == .resting(for: .managing))
    }

    @Test func reduceMotionCrossfadesOpacityWithoutMovement() {
        var sim = MenuIconSpringSimulation(initialState: .managing, reduceMotion: true)
        sim.setTarget(.stopped, reduceMotion: true)
        let targetStrokeWidth = MenuIconPose.resting(for: .stopped, reduceMotion: true).leftStrokeWidth

        var sawMidOpacity = false
        for _ in 0..<100 {
            sim.advance(by: 1.0 / 60.0)
            #expect(sim.pose.leftOffset == 0)
            #expect(sim.pose.rightOffset == 0)
            #expect(sim.pose.leftStrokeWidth == targetStrokeWidth)
            if sim.pose.leftFillOpacity > 0.1 && sim.pose.leftFillOpacity < 0.9 {
                sawMidOpacity = true
            }
            if sim.isSettled { break }
        }

        #expect(sawMidOpacity)
        #expect(sim.isSettled)
        #expect(sim.pose == .resting(for: .stopped, reduceMotion: true))
    }
}
