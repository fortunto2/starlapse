import Foundation

/// What a session was, fixed when the shutter is pressed and read until the next press.
///
/// These were six separate properties of the view model, each named `session…`, set one by
/// one at the top of `start()`. As one value a new session cannot inherit a field from the
/// last one: `start()` builds a fresh `SessionFacts` and every field not named there is at
/// its default.
struct SessionFacts {
    /// A one-frame day photo rather than a stack.
    var isDayPhoto = false
    /// The hottest the phone got, for `capture_finished`.
    var heat = ProcessInfo.ThermalState.nominal
    /// The app ended the session itself because the phone went critical.
    var stoppedForHeat = false
    /// Gyroscope rate when the shutter was pressed: what the session's frame length is cut to.
    var holdRate: Double?
    /// The curve the session renders with: the day curve for a day photo, the chosen one otherwise.
    var tone = FrameAccumulator.ToneSettings()
    /// For the session's length in `capture_finished`.
    var startedAt = Date()
    /// Review opened with something Photos could take. Fixed on entry: a detector's Discard
    /// clears its clips before the review closes, and must still count as a discard.
    var reviewHasResult = false
}
