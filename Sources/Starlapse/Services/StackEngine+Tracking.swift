import Foundation
import simd
import StackKit

// Star tracking, split out when `StackEngine.swift` reached the file-length limit (Dec 2026,
// the lost-reference restart). Same queue contract: every call runs on the capture queue.
extension StackEngine {

    /// Star and disc positions are in the quarter-size luma buffer; the shader samples the frame.
    var lumaToFrame: Double {
        Double(accumulator.width) / Double(max(accumulator.lumaWidth, 1))
    }

    /// Detect stars and solve this frame's transform back to the reference frame.
    func track(_ frame: SensorFrame) -> simd_float3x3? {
        guard let luminance = accumulator.readLuminance(from: frame.pixelBuffer) else { return nil }

        let stars = detector.detect(
            in: luminance,
            width: accumulator.lumaWidth,
            height: accumulator.lumaHeight
        )
        progress.starsTracked = stars.count

        switch StarTracking.decide(starCount: stars.count, hasReference: !referenceStars.isEmpty) {
        case .drop:
            return nil
        case .stackInPlace:
            return matrix_identity_float3x3
        case .reference:
            // First frame with stars defines the reference frame; nothing to solve.
            referenceStars = stars
            referencePose = (frame.timestamp, shakeLog?.attitude(at: frame.timestamp))
            accumulatedTransform = .identity
            progress.alignmentResidual = 0
            return matrix_identity_float3x3
        case .align:
            break
        }

        // Straight onto the reference, from where the last frame landed: chained steps compound.
        // And never turned further than the gyroscope saw the phone turn, plus the sky's turn.
        let twist = referencePose.attitude.flatMap { start in
            shakeLog?.attitude(at: frame.timestamp).map { CameraTurn.twist(from: start, to: $0) }
        }
        let allowed = CameraTurn.allowance(gyroTwist: twist, elapsed: frame.timestamp - referencePose.time)
        guard let step = aligner.align(moving: stars, reference: referenceStars, initialGuess: accumulatedTransform),
              step.isTrustworthy, abs(step.transform.rotation) <= allowed else { return nil }

        accumulatedTransform = step.transform
        progress.alignmentResidual = step.residual

        // Luma-buffer coordinates up to the full frame; rotation does not depend on scale.
        let scaled = accumulatedTransform.translationScaled(by: lumaToFrame)

        // The shader walks accumulator coordinates back to frame coordinates, which is the
        // inverse of the frame-to-reference transform solved above.
        return scaled.inverted.matrix
    }
}
