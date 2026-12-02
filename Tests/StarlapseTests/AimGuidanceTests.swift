import Foundation
import SkyKit
import Testing
@testable import Starlapse

@Suite("Aim guidance")
struct AimGuidanceTests {

    private func guidance(from: (Double, Double), to: (Double, Double)) -> AimGuidance {
        AimGuidance(
            from: HorizontalCoordinates(azimuth: from.0, altitude: from.1),
            to: HorizontalCoordinates(azimuth: to.0, altitude: to.1)
        )
    }

    @Test("The turn takes the short way round north")
    func shortWayRound() {
        // From 350° to 10° is 20° to the right, not 340° to the left.
        #expect(abs(guidance(from: (350, 30), to: (10, 30)).azimuth - 20) < 1e-9)
        #expect(abs(guidance(from: (10, 30), to: (350, 30)).azimuth + 20) < 1e-9)
    }

    @Test("Tilt is signed: positive raises the phone")
    func tilt() {
        #expect(guidance(from: (90, 20), to: (90, 45)).altitude == 25)
        #expect(guidance(from: (90, 45), to: (90, 20)).altitude == -25)
    }

    @Test("On target inside six degrees of sky, not six degrees of compass")
    func onTarget() {
        #expect(guidance(from: (90, 40), to: (93, 42)).isOnTarget)
        #expect(!guidance(from: (90, 40), to: (100, 40)).isOnTarget)
        // Near the zenith 30° of azimuth is a small step across the sky.
        #expect(guidance(from: (0, 88), to: (30, 88)).isOnTarget)
    }

    @Test("The arrow points up for a tilt and sideways for a turn")
    func arrow() {
        #expect(abs(guidance(from: (90, 20), to: (90, 45)).arrowRadians) < 1e-9)
        #expect(abs(guidance(from: (90, 30), to: (120, 30)).arrowRadians - .pi / 2) < 1e-9)
        #expect(abs(guidance(from: (120, 30), to: (90, 30)).arrowRadians + .pi / 2) < 1e-9)
    }
}
