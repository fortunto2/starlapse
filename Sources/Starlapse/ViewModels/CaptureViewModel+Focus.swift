import Foundation
import StackKit

/// Focusing on starlight.
///
/// The problem this solves: autofocus is useless against a night sky — there is nothing for
/// it to hunt on — and "just set infinity" is not quite right either. `lensPosition = 1.0`
/// is the mechanical end stop, and the sharpest point sits slightly inside it, at a place
/// that differs between individual lenses and moves overnight as the phone cools.
///
/// So it focuses the way observatories do: step the lens, measure how big the stars come
/// out, keep the position where they are smallest.
extension CaptureViewModel {

    /// Run a focus sweep. Only meaningful while framing, under a sky with visible stars.
    func autofocus() async {
        guard let captureEngine, let stackEngine, state == .aiming, !isFocusing else { return }

        isFocusing = true
        focusProgress = 0
        defer { isFocusing = false }

        let sweep = FocusSweep()
        let startedAt = settings.focusPosition

        // The coarse pass fills the first 60% of the bar, the fine pass the rest.
        var samples = await sample(
            sweep.coarsePositions(), progress: 0...0.6, engine: captureEngine, stack: stackEngine
        )
        guard let rough = sweep.bestPosition(from: samples) else {
            // Nothing measurable: cloud, a lens cap, or pointed at the ground. Leave the
            // lens exactly where the user had it rather than guessing.
            await abandonFocus(restoring: startedAt, engine: captureEngine)
            return
        }

        samples += await sample(
            sweep.finePositions(around: rough), progress: 0.6...1, engine: captureEngine, stack: stackEngine
        )
        guard let best = sweep.bestPosition(from: samples) else {
            await abandonFocus(restoring: startedAt, engine: captureEngine)
            return
        }

        settings.focusPosition = best
        try? await captureEngine.apply(activeSettings)

        let sharpness = samples
            .filter(\.metric.isUsable)
            .min { $0.metric.sharper(than: $1.metric) }?
            .metric.halfFluxDiameter

        focusResult = isMoonMode ? .foundMoon(position: best) : .found(position: best, starSize: sharpness ?? 0)
        logger.info("Autofocus settled at \(best, format: .fixed(precision: 3))")
    }

    func cancelAutofocus() {
        isFocusing = false
    }

    /// One pass of the sweep: measure each position in turn, moving the bar across
    /// `progress`. Stops early, with what it has, when the sweep is cancelled.
    private func sample(
        _ positions: [Float],
        progress: ClosedRange<Double>,
        engine: CaptureEngine,
        stack: StackEngine
    ) async -> [FocusSweep.Sample] {
        var samples: [FocusSweep.Sample] = []
        for (index, position) in positions.enumerated() {
            guard isFocusing else { break }   // cancelled
            samples.append(await measure(position, engine: engine, stack: stack))
            let done = Double(index + 1) / Double(positions.count)
            focusProgress = progress.lowerBound + done * (progress.upperBound - progress.lowerBound)
        }
        return samples
    }

    /// The sweep found nothing to measure: put the lens back and say so.
    private func abandonFocus(restoring position: Float, engine: CaptureEngine) async {
        settings.focusPosition = position
        try? await engine.apply(activeSettings)
        focusResult = isMoonMode ? .noMoon : .noStars
    }

    /// Set a lens position and read back how sharp the stars are at it.
    private func measure(
        _ position: Float,
        engine: CaptureEngine,
        stack: StackEngine
    ) async -> FocusSweep.Sample {
        var probing = activeSettings
        probing.focusPosition = position
        try? await engine.apply(probing)

        // Discard one frame: the sensor may already have been mid-exposure when the lens
        // moved, and a frame straddling the move measures neither position.
        _ = await stack.measureFocus(onMoon: isMoonMode)
        let metric = await stack.measureFocus(onMoon: isMoonMode)

        return FocusSweep.Sample(position: position, metric: metric)
    }

    enum FocusResult: Equatable, Sendable {
        case found(position: Float, starSize: Double)
        case noStars
        /// Moon mode: focused on the disc's edge, which has no size in pixels to report.
        case foundMoon(position: Float)
        case noMoon

        var message: String {
            switch self {
            case .found(let position, let size):
                String(format: String(localized: "Focused at %.3f — stars %.1f px"), position, size)
            case .noStars:
                String(localized: "No stars to focus on. Point at open sky, or wait for cloud to pass.")
            case .foundMoon(let position):
                String(format: String(localized: "Focused on the Moon at %.3f"), position)
            case .noMoon:
                String(localized: "No Moon to focus on. Put the disc in the frame, or wait for cloud to pass.")
            }
        }
    }
}
