import Foundation

/// Choosing what the shutter does.
///
/// The mode row, the Moon chip, the controls sheet, a deep link and the screenshot hooks all
/// switch modes, and each used to spell out the same two steps: leave the Moon, then set the
/// mode. The order is the rule (Moon mode borrows the lens, the gain and the curve, and has
/// to give them back before a night mode reads them), so it lives here once. No view calls
/// `enterMoonMode()` or `leaveMoonMode()` itself.
extension CaptureViewModel {

    /// The four buttons of the mode row. The Moon is a stack mode of a still, not a
    /// `CaptureMode`, which is why this is its own list.
    enum ModeChoice {
        case exposure, moon, timelapse, detector
    }

    /// Every night choice leaves the Moon first, including ones reached with the Moon
    /// already off, where leaving is a no-op.
    func select(_ choice: ModeChoice) {
        switch choice {
        case .moon:
            enterMoonMode()
        case .exposure:
            leaveMoonMode()
            mode = .still
        case .timelapse:
            leaveMoonMode()
            mode = .timelapse(timelapse)
        case .detector:
            leaveMoonMode()
            mode = .detector(detectorSettings)
        }
    }

    /// Pick a night stack (stars, trails…) from the controls sheet. The Moon is not in that
    /// list; choosing from it while on the Moon leaves the Moon first, as the mode row does.
    func selectStack(_ stackMode: StackMode) {
        leaveMoonMode()
        settings.stackMode = stackMode
    }

    /// The detector's settings ride inside the mode; outside a watch they are the defaults.
    var detectorSettings: DetectorSettings {
        get {
            if case .detector(let settings) = mode { return settings }
            return .default
        }
        set { mode = .detector(newValue) }
    }

    /// Change one time-lapse setting. The running mode carries its own copy of the
    /// settings, so an edit has to be pushed into it or the session starts on the old one.
    func setTimelapse<Value>(_ keyPath: WritableKeyPath<TimelapseSettings, Value>, to value: Value) {
        timelapse[keyPath: keyPath] = value
        mode = .timelapse(timelapse)
    }
}
