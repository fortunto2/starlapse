import Foundation
import PhotoScreen
import SkyKit
import SkyMeter
import StackKit

/// Where the phone pointed when a stack began, and what the finished stack says about the
/// sky. Split from the main view model to keep it inside the size limit.
struct SkyMeasurement {
    struct Start {
        let aim: HorizontalCoordinates
        let location: GeographicCoordinates
        let date: Date
        let fieldOfView: Double
        /// What the sensor ran at, taken when capture began: by review `activeSettings`
        /// already describes framing again.
        var lens = ""
        var iso = 0.0
        var shutter = 0.0
    }

    var start: Start?
    var reading: SkyReading?
    var isMeasuring = false
    /// The detector's camera, solved from a watched frame's stars. Until it is, meteors are
    /// kept as clips but not placed on the sky: a compass bearing is not a measurement.
    var detectorPointing: CameraPointing?
    /// The first saved shot waits here, as a JPEG, while the dataset question is open.
    var pendingContribution: (SkyDataset.Contribution, Data?)?
    var asksConsent = false
    /// The detector's retrying plate solve; cancelled when the session ends.
    var solving: Task<Void, Never>?
}

extension CaptureViewModel {

    /// Called as a still stack begins. Without a location there is no sky to compare with.
    func beginSkyMeasurement() {
        sky.solving?.cancel()
        sky = SkyMeasurement()
        let measurable = if case .still = mode { true } else { mode.isDetector }
        guard measurable, let location = attitude.location else { return }
        let used = activeSettings
        sky.start = SkyMeasurement.Start(
            aim: attitude.aim, location: location, date: Date(),
            fieldOfView: Double(settings.lens.fieldOfView),
            lens: used.lens.displayName, iso: Double(used.iso), shutter: used.frameExposure
        )
    }

    /// Called in review. The stack is read once, then measured off the main actor: the
    /// catalogue match walks nine thousand stars a few times, about a second on a phone.
    func measureSky() {
        guard case .still = mode, let start = sky.start, let stackEngine else { return }
        sky.isMeasuring = true
        let middle = start.date.addingTimeInterval(Date().timeIntervalSince(start.date) / 2)
        Task {
            guard let stack = await stackEngine.skyLuminance() else {
                sky.isMeasuring = false
                return
            }
            let pointing = CameraPointing(center: start.aim, roll: 0, horizontalFieldOfView: start.fieldOfView)
            let reading = await Task.detached(priority: .userInitiated) {
                SkyMeter().measure(
                    image: stack, pointing: pointing, moment: SkyMoment(location: start.location, date: middle)
                )
            }.value
            guard sky.start?.date == start.date else { return }
            sky.reading = reading
            sky.isMeasuring = false
        }
    }

    // MARK: - Meteors

    struct RecordedEvent: Identifiable, Sendable {
        let id = UUID()
        let url: URL
        let date: Date
        let isStreak: Bool
        let angle: Double
        /// On the sky, when the camera's pointing was solved from its stars.
        let meteor: MeteorObservation?
    }

    /// Throw away every clip the detector caught that was not saved.
    func clearEvents() {
        ScratchStore.remove(events.map(\.url))
        events = []
    }

    func recordEvent(url: URL, event: Transient, frame: LumaImage.Size) {
        // A flash is not a meteor: only streaks have a direction to place on the sky.
        let pointing = event.isStreak ? sky.detectorPointing : nil
        let meteor: MeteorObservation? = pointing.flatMap { pointing in
            sky.start.map { start in
                MeteorAstrometry.observe(
                    event, frame: frame, pointing: pointing, moment: SkyMoment(location: start.location, date: Date())
                )
            }
        }
        events.insert(
            RecordedEvent(url: url, date: Date(), isStreak: event.isStreak, angle: event.angle, meteor: meteor),
            at: 0
        )
    }

    /// Orient the detector from its own frames: five seconds in, then once a minute until
    /// a frame shows enough stars (a cloud bank clears, the twilight ends).
    func solveDetectorPointing() {
        guard mode.isDetector, let start = sky.start, let stackEngine else { return }
        sky.solving = Task {
            try? await Task.sleep(for: .seconds(5))
            while !Task.isCancelled, state.isCapturing, mode.isDetector, sky.detectorPointing == nil {
                if let frame = await stackEngine.watchedLuminance() {
                    let guess = CameraPointing(
                        center: attitude.aim, roll: 0, horizontalFieldOfView: start.fieldOfView
                    )
                    let moment = SkyMoment(location: start.location, date: Date())
                    let solved = await Task.detached(priority: .utility) {
                        PlateMatch.solve(frame: frame, pointing: guess, moment: moment)
                    }.value
                    if let solved, solved.isTrustworthy { sky.detectorPointing = solved.pointing }
                }
                if sky.detectorPointing == nil, !Task.isCancelled { try? await Task.sleep(for: .seconds(60)) }
            }
        }
    }

    // MARK: - The dataset

    /// What the sensor actually ran at, as recorded when capture began: a detector session
    /// uses its own short frames, not the still settings on screen.
    private func camera(_ start: SkyMeasurement.Start) -> SkyDataset.Camera {
        SkyDataset.Camera(
            lens: start.lens, iso: start.iso, shutter: start.shutter,
            frames: progress.framesStacked, fieldOfView: start.fieldOfView,
            device: SkyDataset.deviceModel
        )
    }

    /// After a still is saved: send it, or ask the first time.
    func contribute(_ rendered: RenderedImage) async {
        // A Moon stack holds no sky worth measuring: its frames are too short for stars.
        guard SkyDataset.choice != false, settings.stackMode.measuresSky || settings.stackMode == .trails,
              let start = sky.start else { return }
        // A save in the second after review opens can beat the measurement; it is worth
        // waiting a few seconds for, the reading is the point of the contribution.
        for _ in 0..<20 where sky.isMeasuring { try? await Task.sleep(for: .milliseconds(250)) }
        // The photo goes only if it is a night sky with nobody in it (see PhotoScreen): the
        // first month carried a face, a hand and two living rooms. The reading alone still goes.
        let photo = await Task.detached(priority: .utility) { () -> Data? in
            guard let jpeg = SkyDataset.jpeg(from: rendered) else { return nil }
            guard let signals = PhotoScreen.signals(of: jpeg) else {
                // Could not look, as opposed to looked and refused: a broken screen would
                // otherwise stop every photo with nothing to show for it.
                SkyDataset.logger.error("Privacy screen could not run; photo withheld")
                return nil
            }
            return PhotoScreen.isPublishableSky(signals) ? jpeg : nil
        }.value
        guard photo != nil || sky.reading != nil else { return }
        let contribution = SkyDataset.contribution(kind: "stack", start: start, sky: sky.reading, camera: camera(start))
        if SkyDataset.choice == nil {
            sky.pendingContribution = (contribution, photo)
            sky.asksConsent = true
        } else {
            await SkyDataset.enqueue(contribution, photo: photo)
        }
    }

    /// The answer to the one-time question.
    func answerConsent(_ contribute: Bool) {
        SkyDataset.choice = contribute
        sky.asksConsent = false
        guard contribute, let pending = sky.pendingContribution else {
            sky.pendingContribution = nil
            return
        }
        sky.pendingContribution = nil
        Task { await SkyDataset.enqueue(pending.0, photo: pending.1) }
    }

    /// A finished watch: the meteors placed on the sky go in as data, without the clips.
    func contributeMeteors() {
        sky.solving?.cancel()
        let meteors = events.compactMap(\.meteor)
        guard SkyDataset.isEnabled, !meteors.isEmpty, let start = sky.start else { return }
        let contribution = SkyDataset.contribution(
            kind: "meteors", start: start, sky: nil, camera: camera(start), meteors: meteors
        )
        Task { await SkyDataset.enqueue(contribution, photo: nil) }
    }
}
