import Testing

@testable import MiriCore

struct MenuIconAnimationTests {
    @Test func stoppingSettlesCleanlyToOpticallyBalancedHalfPointGridWithNoOvershoot() {
        var sim = MenuIconSpringSimulation(initialState: .managing, reduceMotion: false)
        sim.setTarget(.stopped, reduceMotion: false)

        var steps = 0
        while !sim.isSettled, steps < 200 {
            sim.advance(by: 1.0 / 60.0)
            // Critically damped stop never overshoots past resting offsets.
            #expect(sim.pose.leftOffset >= -0.5001)
            #expect(sim.pose.rightOffset <= 0.5001)
            steps += 1
        }

        #expect(sim.isSettled)
        #expect(sim.pose == .resting(for: .stopped))
        // Symmetric resting offsets (-0.5pt / +0.5pt) keep optical center balanced and stroke constant at 1.5pt.
        #expect(sim.pose.leftOffset == -0.5)
        #expect(sim.pose.rightOffset == 0.5)
        #expect(sim.pose.leftStrokeWidth == 1.5)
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
        #expect(sim.pose.rightScale < 1)
        #expect(sim.pose.rightOpacity < 0.45)
    }

    @Test func interruptingMidFlightPreservesContinuityAndSettlesToNewTarget() {
        var sim = MenuIconSpringSimulation(initialState: .managing, reduceMotion: false)
        sim.setTarget(.stopped, reduceMotion: false)
        for _ in 0..<5 { sim.advance(by: 1.0 / 60.0) }
        let midPose = sim.pose

        sim.setTarget(.managing, reduceMotion: false)
        #expect(sim.pose == midPose)

        var steps = 0
        while !sim.isSettled, steps < 200 {
            sim.advance(by: 1.0 / 60.0)
            steps += 1
        }
        #expect(sim.isSettled)
        #expect(sim.pose == .resting(for: .managing))
    }

    @Test func reduceMotionCrossfadesOpacityWithoutMovementOrScale() {
        var sim = MenuIconSpringSimulation(initialState: .managing, reduceMotion: true)
        sim.setTarget(.stopped, reduceMotion: true)

        var sawMidOpacity = false
        for _ in 0..<100 {
            sim.advance(by: 1.0 / 60.0)
            #expect(sim.pose.leftOffset == 0)
            #expect(sim.pose.leftFillScale == 1)
            #expect(sim.pose.rightOffset == 0)
            #expect(sim.pose.rightScale == 1)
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
