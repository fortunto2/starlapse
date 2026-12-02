import AVFoundation
import CoreMedia
import Foundation

/// Applying manual exposure, focus and white balance to the device.
///
/// Split out of `CaptureEngine` to keep it inside the file-length limit; the order of the
/// two frame-window and exposure setters below is load-bearing (see `applyOnQueue`).
extension CaptureEngine {

    func applyOnQueue(_ settings: CaptureSettings) throws {
        #if DEBUG
        if UITestFlags.stubSky {
            if UITestFlags.moon {
                stubSky?.moonLight = settings.frameExposure * Double(settings.iso)
            }
            if UITestFlags.day {
                stubSky?.dayLight = settings.frameExposure * Double(settings.iso)
            }
            return
        }
        #endif
        guard let device else { throw CameraError.noCameraAvailable }

        // Every value below is clamped to what this format reports, and every call that
        // applies one goes through `Hardware`. AVFoundation answers an out-of-range
        // argument with an NSException, which Swift cannot catch and the user experiences
        // as the app closing the moment it is given camera access.
        let format = device.activeFormat
        let facts = FormatFacts(format)
        let exposure = settings.frameExposure.clamped(to: facts.shortestShutter...facts.longestFrame)
        let iso = settings.iso.clamped(to: facts.isoRange)
        let duration = CMTime(seconds: exposure, preferredTimescale: 1_000_000)
        // A shutter shorter than the format's shortest frame runs inside that frame.
        let windowSeconds = FormatChoice.frameWindow(
            for: exposure, bounds: FormatChoice.frameDurationBounds(format.videoSupportedFrameRateRanges)
        )
        let frame = FormatChoice.frameDuration(windowSeconds, in: format.videoSupportedFrameRateRanges)

        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }

        // The order of these two is not a detail; it is what killed the app on an iPhone 15.
        //
        // The hardware holds one invariant: the shutter has to fit inside the frame
        // duration. It checks that on *both* setters, and narrowing the frame duration
        // makes AVFoundation re-apply the exposure already in force — into a window that
        // is now too small for it. The answer is an exception thrown out of
        // `setActiveVideoMinFrameDuration`, which is exactly where the crash report
        // pointed, and an uncaught NSException ends the process.
        //
        // So: widen the window before lengthening the shutter, and shorten the shutter
        // before narrowing the window. Every intermediate state is then legal on its own.
        let window = device.activeVideoMaxFrameDuration.seconds
        if FormatChoice.frameWindowFirst(window: windowSeconds, currentWindow: window) {
            applyFrameWindow(frame, seconds: windowSeconds, on: device, format: format)
            applyExposure(duration, seconds: exposure, iso: iso, on: device)
        } else {
            applyExposure(duration, seconds: exposure, iso: iso, on: device)
            applyFrameWindow(frame, seconds: windowSeconds, on: device, format: format)
        }

        // Infinity, held. Autofocus in the dark hunts forever and lands on nothing.
        // A fixed-focus lens reports `.locked` as supported while refusing a custom lens
        // position — the ultra-wide on several iPhones is exactly that.
        if device.isFocusModeSupported(.locked) {
            let position = settings.focusPosition.clamped(to: 0...1)
            if device.isLockingFocusWithCustomLensPositionSupported {
                Hardware.attempt("focus at \(position)") {
                    device.setFocusModeLocked(lensPosition: position)
                }
            } else {
                Hardware.attempt("focus lock") { device.focusMode = .locked }
            }
        }

        if device.isWhiteBalanceModeSupported(.locked),
           device.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
            let temperature = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(
                temperature: settings.whiteBalanceKelvin, tint: 0
            )
            var gains = device.deviceWhiteBalanceGains(for: temperature)
            let ceiling = max(1, device.maxWhiteBalanceGain)
            gains.redGain = gains.redGain.clamped(to: 1...ceiling)
            gains.greenGain = gains.greenGain.clamped(to: 1...ceiling)
            gains.blueGain = gains.blueGain.clamped(to: 1...ceiling)
            Hardware.attempt("white balance \(settings.whiteBalanceKelvin)K") {
                device.setWhiteBalanceModeLocked(with: gains)
            }
        }
    }

    /// Pin the frame rate to the exposure, so the sensor is not asked for more frames a
    /// second than the shutter can deliver.
    ///
    /// `seconds` is already inside the format's frame-duration window: `frameWindow(for:)`
    /// clamps it there, raising a Moon shutter to the shortest frame. So this only has to
    /// survive a format that reports no window at all.
    private func applyFrameWindow(
        _ duration: CMTime,
        seconds: Double,
        on device: AVCaptureDevice,
        format: AVCaptureDevice.Format
    ) {
        guard FormatChoice.frameDurationBounds(format.videoSupportedFrameRateRanges) != nil else { return }
        Hardware.attempt("frame duration \(seconds)s") {
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
        }
    }

    /// The one call that actually pins both shutter and gain. Everything else on this
    /// device is now forbidden from touching them.
    private func applyExposure(
        _ duration: CMTime,
        seconds: Double,
        iso: Float,
        on device: AVCaptureDevice
    ) {
        guard device.isExposureModeSupported(.custom) else { return }
        Hardware.attempt("exposure \(seconds)s at ISO \(iso)") {
            device.setExposureModeCustom(duration: duration, iso: iso)
        }
    }
}
