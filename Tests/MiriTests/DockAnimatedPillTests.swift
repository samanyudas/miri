import AppKit
import QuartzCore
import Testing

@testable import Miri

/// Tests `DockAnimatedPillHostView` directly offscreen without showing any window on the desktop.
@Suite @MainActor struct DockAnimatedPillTests {
    @Test func adaptsDynamicFillAndStrokeColorsAcrossAquaAndDarkAqua() throws {
        let view = DockAnimatedPillHostView(frame: NSRect(x: 0, y: 0, width: 120, height: 48))
        view.appearance = NSAppearance(named: .aqua)
        view.update(
            rect: CGRect(x: 0, y: 0, width: 44, height: 44),
            cornerRadius: 10,
            fillColor: .labelColor,
            fillAlpha: 0.095,
            strokeColor: .labelColor,
            strokeAlpha: 0.22,
            strokeWidth: 1.0,
            shouldAnimate: false,
            springDuration: 0.28)

        let lightFill = try srgbColor(try #require(view.pillLayer.backgroundColor))
        let lightStroke = try srgbColor(try #require(view.pillLayer.borderColor))
        #expect(lightFill.redComponent < 0.2)
        #expect(abs(lightFill.alphaComponent - 0.095) < 0.01)
        #expect(lightStroke.redComponent < 0.2)
        #expect(abs(lightStroke.alphaComponent - 0.22) < 0.01)

        view.appearance = NSAppearance(named: .darkAqua)
        view.viewDidChangeEffectiveAppearance()

        let darkFillAfterAppearance = try srgbColor(try #require(view.pillLayer.backgroundColor))
        let darkStrokeAfterAppearance = try srgbColor(try #require(view.pillLayer.borderColor))
        #expect(darkFillAfterAppearance.redComponent > 0.8)
        #expect(abs(darkFillAfterAppearance.alphaComponent - 0.095) < 0.01)
        #expect(darkStrokeAfterAppearance.redComponent > 0.8)
        #expect(abs(darkStrokeAfterAppearance.alphaComponent - 0.22) < 0.01)

        view.update(
            rect: CGRect(x: 44, y: 0, width: 44, height: 44),
            cornerRadius: 10,
            fillColor: .labelColor,
            fillAlpha: 0.095,
            strokeColor: .labelColor,
            strokeAlpha: 0.22,
            strokeWidth: 1.0,
            shouldAnimate: false,
            springDuration: 0.28)

        let darkFillAfterUpdate = try srgbColor(try #require(view.pillLayer.backgroundColor))
        #expect(darkFillAfterUpdate.redComponent > 0.8)
        #expect(abs(darkFillAfterUpdate.alphaComponent - 0.095) < 0.01)
    }

    @Test func clearsStalePositionAndBoundsAnimationsWhenAxisMatchesTarget() {
        let view = DockAnimatedPillHostView(frame: NSRect(x: 0, y: 0, width: 160, height: 48))

        // Initial placement establishes baseline without animation.
        view.update(
            rect: CGRect(x: 0, y: 0, width: 40, height: 40),
            cornerRadius: 10,
            fillColor: .labelColor,
            fillAlpha: 0.095,
            strokeColor: nil,
            strokeAlpha: 0,
            strokeWidth: 0,
            shouldAnimate: true,
            springDuration: 0.28)
        #expect(view.pillLayer.animation(forKey: "position") == nil)
        #expect(view.pillLayer.animation(forKey: "bounds") == nil)

        // Move without resizing so the position animation attaches.
        view.update(
            rect: CGRect(x: 10, y: 0, width: 40, height: 40),
            cornerRadius: 10,
            fillColor: .labelColor,
            fillAlpha: 0.095,
            strokeColor: nil,
            strokeAlpha: 0,
            strokeWidth: 0,
            shouldAnimate: true,
            springDuration: 0.28)
        #expect(view.pillLayer.animation(forKey: "position") != nil)

        // Expand around the same center (midX = 30, midY = 20): bounds animates, stale position animation is removed.
        view.update(
            rect: CGRect(x: 0, y: 0, width: 60, height: 40),
            cornerRadius: 10,
            fillColor: .labelColor,
            fillAlpha: 0.095,
            strokeColor: nil,
            strokeAlpha: 0,
            strokeWidth: 0,
            shouldAnimate: true,
            springDuration: 0.28)
        #expect(view.pillLayer.animation(forKey: "position") == nil)
        #expect(view.pillLayer.animation(forKey: "bounds") != nil)

        // Shift without resizing: position animates, stale bounds animation is removed.
        view.update(
            rect: CGRect(x: 20, y: 0, width: 60, height: 40),
            cornerRadius: 10,
            fillColor: .labelColor,
            fillAlpha: 0.095,
            strokeColor: nil,
            strokeAlpha: 0,
            strokeWidth: 0,
            shouldAnimate: true,
            springDuration: 0.28)
        #expect(view.pillLayer.animation(forKey: "position") != nil)
        #expect(view.pillLayer.animation(forKey: "bounds") == nil)
    }

    private func srgbColor(_ cgColor: CGColor) throws -> NSColor {
        let nsColor = try #require(NSColor(cgColor: cgColor))
        return try #require(nsColor.usingColorSpace(.sRGB))
    }
}
