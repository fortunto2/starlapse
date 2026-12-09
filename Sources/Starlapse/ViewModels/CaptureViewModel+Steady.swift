import Foundation
import StackKit

/// What the camera does now, and how a session adapts to a phone held in the hand.
///
/// A one-second frame from a hand is a smear, and stacking cannot undo blur inside a frame
/// (dataset, Nov 2026: handheld frames were the soft ones). So the shutter press reads the
/// gyroscope: a steady phone gets the frame length dialled in, a shaking one gets the
/// longest frame it can hold sharp, with the gain raised to keep the brightness.
extension CaptureViewModel {

    /// What the camera should be doing right now, derived from state rather than pushed at
    /// transition points. Framing gets short, high-gain frames; a session gets exactly what
    /// the user dialled in.
    var activeSettings: CaptureSettings {
        guard state.isCapturing else { return settings.forFraming(capabilities, metered: framingExposure) }
        if session.isDayPhoto { return dayPhotoSettings }
        // Watching needs short frames at a usable rate — an exposure long enough for a deep
        // stack would smear the meteor into the background and give three frames a second.
        if case .detector(let detector) = mode {
            var watching = settings
            watching.frameExposure = detector.frameExposure
            return watching
        }
        return handheldAdapted(settings)
    }

    /// A star stack or time-lapse shot from the hand: shorter frames, more gain, and for a
    /// still in Auto a length a person can hold. Tripod, Moon and day are untouched.
    ///
    /// Time-lapse was left out until 1.2.5: its one-second frames went to the motion gate from
    /// a hand and every one was dropped (1.2.4, 3 days: 12 of 15 time-lapses empty, each with
    /// `rejected` equal to every frame it saw). The time-lapse keeps its light per video frame;
    /// the segment just takes more, shorter frames.
    func handheldAdapted(_ settings: CaptureSettings) -> CaptureSettings {
        guard Self.adaptsToHand(mode, stackMode: settings.stackMode) else { return settings }
        let exposure = Steadiness.handheldExposure(rate: session.holdRate, longest: settings.frameExposure)
        guard exposure < settings.frameExposure else { return settings }
        var adapted = settings
        adapted.iso = Steadiness.compensatedISO(
            settings.iso, from: settings.frameExposure, to: exposure, ceiling: capabilities.isoRange.upperBound
        )
        adapted.frameExposure = exposure
        if autoLight, case .still = mode {
            adapted.totalLightSeconds = min(settings.totalLightSeconds, Self.handheldAutoSeconds)
        }
        return adapted
    }

    /// What the shutter press would do with the phone held as it is now, for the hint under
    /// the light picker. Nil where holding does not matter (no gyroscope, Moon, day).
    var holdAdvice: String? {
        guard Self.adaptsToHand(mode, stackMode: settings.stackMode), !isDayPhoto else { return nil }
        switch attitude.hold {
        case .unknown:
            return nil
        case .steady:
            return String(format: String(localized: "STEADY · %@ FRAMES"), Self.shutterText(settings.frameExposure))
        case .braced, .handheld:
            let exposure = Steadiness.handheldExposure(
                rate: attitude.shakeLog.recentRate(), longest: settings.frameExposure
            )
            return String(
                format: String(localized: "IN THE HAND · %@ FRAMES · REST THE PHONE FOR %@"),
                Self.shutterText(exposure), Self.shutterText(settings.frameExposure)
            )
        }
    }

    /// Which sessions shorten their frames in the hand: those that align on stars and stack
    /// more than one frame into a picture. Watching wants its own short frames anyway.
    nonisolated static func adaptsToHand(_ mode: CaptureMode, stackMode: StackMode) -> Bool {
        switch mode {
        case .still, .timelapse: stackMode.alignsStars
        case .detector: false
        }
    }

    /// 1/15 s under half a second, 0.6 s above it: how photographers read a shutter.
    static func shutterText(_ seconds: Double) -> String {
        seconds < 0.5
            ? String(format: "1/%.0f s", (1 / max(seconds, 1e-4)).rounded())
            : String(format: "%.1f s", seconds)
    }

    /// Auto's length in the hand: the median person saved after 51 s (Nov 2026), and arms
    /// shake more the longer they are held up.
    static let handheldAutoSeconds: Double = 30
}
