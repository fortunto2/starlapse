import Foundation

/// How far a running time-lapse is from its first video frame, and what stopping before it leaves.
///
/// Measured on 1.2.3, 7 days to 6 Dec 2026: 59 time-lapses ended `empty` against 66 videos.
/// 54 of the 59 ended inside 30 seconds, 35 with no frame stacked and 23 with one to nine.
/// Until the first segment closed, the panel said "Video frames 0 / 180", which reads as
/// "nothing is happening", and after Stop the review said "No video" even when the stacked
/// frames were right there, saveable as a photo. Both are answered here, away from the camera.
struct FirstVideoFrame: Equatable {
    /// Frames stacked into the segment that will become the first video frame.
    var framesStacked: Int
    /// Frames one video frame is built from: `SegmentPlan.framesPerSegment`.
    var framesNeeded: Int
    /// One frame's shutter, seconds. The camera's frame window can be longer, so this is a floor.
    var secondsPerFrame: Double

    /// Nil once the first video frame exists, or when the session is not building segments.
    init?(progress: StackProgress, frameExposure: Double) {
        guard progress.segmentsCompleted == 0, progress.framesPerSegment > 0 else { return nil }
        framesStacked = progress.framesStacked
        framesNeeded = progress.framesPerSegment
        secondsPerFrame = max(frameExposure, 0)
    }

    init(framesStacked: Int, framesNeeded: Int, secondsPerFrame: Double) {
        self.framesStacked = framesStacked
        self.framesNeeded = max(1, framesNeeded)
        self.secondsPerFrame = max(secondsPerFrame, 0)
    }

    /// From the settings, for a Stop that landed before the engine took the plan: its progress
    /// is still the viewfinder's and knows no segment size.
    init(timelapse: TimelapseSettings, frameExposure: Double, framesStacked: Int) {
        let plan = Int(timelapse.lightPerFrame / max(frameExposure, 0.001))
        self.init(framesStacked: framesStacked, framesNeeded: plan, secondsPerFrame: frameExposure)
    }

    var framesLeft: Int { max(0, framesNeeded - framesStacked) }
    var secondsLeft: Double { Double(framesLeft) * secondsPerFrame }
    /// Shooting one video frame takes, from an empty stack.
    var secondsNeeded: Double { Double(framesNeeded) * secondsPerFrame }

    /// What a time-lapse stopped before its first video frame leaves behind.
    enum EarlyStop: Equatable {
        /// Frames were stacked: review shows them and Save keeps them as a photo.
        case photo(frames: Int)
        /// Nothing was stacked: nothing to keep, only how long the first frame would have taken.
        case nothing(secondsNeeded: Double)
    }

    var earlyStop: EarlyStop {
        framesStacked > 0 ? .photo(frames: framesStacked) : .nothing(secondsNeeded: secondsNeeded)
    }

    /// "8 s", "3 min": the units stay English, like every other readout.
    static func durationText(_ seconds: Double) -> String {
        let whole = Int(seconds.rounded(.up))
        return whole < 90 ? "\(max(whole, 1)) s" : "\(Int((seconds / 60).rounded())) min"
    }
}
