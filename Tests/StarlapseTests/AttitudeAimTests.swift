import Testing
@testable import Starlapse

/// The camera's direction from the attitude matrix. The reference frame is x north, y west,
/// z up. The matrix's third row (m31, m32, m33) is where the screen's outward normal, the
/// body's +z, points in that frame, and the rear camera looks the opposite way: a normal
/// pointing west (m32 = +1) is a camera looking east. A sign slip here mirrors the overlay.
@Suite("Aim from device attitude")
struct AttitudeAimTests {

    /// The screen normal's north, west and up components, as CoreMotion's matrix holds them.
    private func aim(_ m31: Double, _ m32: Double, _ m33: Double) -> (azimuth: Double, altitude: Double) {
        let aim = AttitudeProvider.aim(m31: m31, m32: m32, m33: m33)
        return (aim.azimuth, aim.altitude)
    }

    @Test("Flat on a table, screen up (the identity attitude), the camera looks at the ground")
    func flat() {
        #expect(abs(aim(0, 0, 1).altitude + 90) < 1e-9)
    }

    @Test("Screen to the ground, the camera looks at the zenith")
    func zenith() {
        #expect(abs(aim(0, 0, -1).altitude - 90) < 1e-9)
    }

    @Test("Upright, the camera looks where the screen's back faces")
    func upright() {
        // Screen facing south: the camera looks north, on the horizon.
        let north = aim(-1, 0, 0)
        #expect(abs(north.azimuth) < 1e-9)
        #expect(abs(north.altitude) < 1e-9)
        // Screen facing west: the camera looks east.
        #expect(abs(aim(0, 1, 0).azimuth - 90) < 1e-9)
        // Screen facing east: the camera looks west.
        #expect(abs(aim(0, -1, 0).azimuth - 270) < 1e-9)
    }

    @Test("A matrix entry a hair past one does not become NaN")
    func roundingPastOne() {
        #expect(abs(aim(0, 0, -1.000_000_1).altitude - 90) < 1e-9)
    }
}
