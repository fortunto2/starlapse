#if DEBUG
import Foundation

/// The launch environment that drives the app in the Simulator: screenshots and the checks
/// in `docs/plan`. `UITEST_SKY=1` is the master switch (a stub camera, a fixed place and a
/// fixed night); the rest pick the screen. DEBUG only, so a release build cannot read them.
///
/// One list on purpose: the keys used to be string literals at every site that asked, and
/// a typo in one is a switch that silently never fires.
enum UITestFlags {

    private static let environment = ProcessInfo.processInfo.environment

    private static func isOn(_ key: String) -> Bool { environment[key] == "1" }

    /// `UITEST_SKY=1`: no camera, no GPS, no store. Everything below assumes it.
    static let stubSky = isOn("UITEST_SKY")
    /// `UITEST_MOON=1`: the stub sky has a disc that answers shutter × ISO.
    static let moon = isOn("UITEST_MOON")
    /// `UITEST_DAY=1`: the stub sky is daylight and answers exposure.
    static let day = isOn("UITEST_DAY")
    /// `UITEST_PRO=1`: the entitlement is stood in for.
    static let pro = isOn("UITEST_PRO")
    /// `UITEST_CAPTURE=1`: press the shutter once the screen is up.
    static let capture = isOn("UITEST_CAPTURE")
    /// `UITEST_STOP_AFTER=<seconds>`: with `UITEST_CAPTURE`, press Stop that long after the
    /// shutter. The stub sky closes a video frame in ~10 s, faster than a tap can be scripted.
    static let stopAfter = environment["UITEST_STOP_AFTER"].flatMap(Double.init)
    /// `UITEST_OVERLAY=0`: start with the sky overlay off.
    static let hidesOverlay = environment["UITEST_OVERLAY"] == "0"
    /// `UITEST_MODE`: `detector`, `moon` or `timelapse`.
    static let mode = environment["UITEST_MODE"]
    /// `UITEST_PANEL`: `controls` or `paywall`.
    static let panel = environment["UITEST_PANEL"]
    /// `UITEST_AIM=az,alt`: where the phone points, in degrees; nil unless both parse.
    static let aim: (azimuth: Double, altitude: Double)? = {
        let parts = (environment["UITEST_AIM"] ?? "").split(separator: ",").compactMap { Double($0) }
        return parts.count == 2 ? (parts[0], parts[1]) : nil
    }()
}
#endif
