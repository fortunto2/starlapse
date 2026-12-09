import Testing
@testable import Starlapse

/// A third of time-lapses ended with nothing (1.2.3): stopped before the first video frame.
/// The countdown to it and what an early stop keeps are pinned here.
@Suite("First video frame")
struct FirstVideoFrameTests {

    private func progress(frames: Int = 0, segments: Int = 0, perSegment: Int = 10) -> StackProgress {
        var progress = StackProgress()
        progress.framesStacked = frames
        progress.segmentsCompleted = segments
        progress.framesPerSegment = perSegment
        return progress
    }

    @Test("Counts down the frames and seconds to the first video frame")
    func countdown() throws {
        let first = try #require(FirstVideoFrame(progress: progress(frames: 3), frameExposure: 1))
        #expect(first.framesLeft == 7)
        #expect(first.secondsLeft == 7)
        #expect(first.secondsNeeded == 10)
        // A segment can hold more frames than it needs on the last one: never a negative count.
        #expect(FirstVideoFrame(progress: progress(frames: 12), frameExposure: 1)?.framesLeft == 0)
    }

    @Test("Gone once the first video frame exists, and for plans without segments")
    func disappears() {
        #expect(FirstVideoFrame(progress: progress(frames: 13, segments: 1), frameExposure: 1) == nil)
        // Framing and watching: `framesPerSegment` stays 0.
        #expect(FirstVideoFrame(progress: progress(perSegment: 0), frameExposure: 1) == nil)
    }

    @Test("An early stop with frames keeps a photo; without, it says how long a frame takes")
    func earlyStop() {
        #expect(FirstVideoFrame(progress: progress(frames: 4), frameExposure: 1)?.earlyStop == .photo(frames: 4))
        #expect(
            FirstVideoFrame(progress: progress(frames: 0), frameExposure: 0.5)?.earlyStop
                == .nothing(secondsNeeded: 5)
        )
    }

    @Test("A Stop before the engine took the plan still knows the first frame's size")
    func fromSettings() {
        let first = FirstVideoFrame(timelapse: .default, frameExposure: 1, framesStacked: 0)
        #expect(first.earlyStop == .nothing(secondsNeeded: 10))
    }

    @Test("Durations read as seconds, then minutes")
    func durationText() {
        #expect(FirstVideoFrame.durationText(0) == "1 s")
        #expect(FirstVideoFrame.durationText(6.2) == "7 s")
        #expect(FirstVideoFrame.durationText(89) == "89 s")
        #expect(FirstVideoFrame.durationText(300) == "5 min")
    }

    @Test("The default time-lapse needs ten one-second frames for its first video frame")
    func defaultPlan() {
        let plan = SegmentPlan.timelapse(SegmentPlanTests.settings, timelapse: .default, tone: .init())
        #expect(plan.framesPerSegment == 10)
    }

    @Test("A time-lapse from the hand shortens its frames like a still, a watch does not")
    func handAdapts() {
        let adapts = CaptureViewModel.adaptsToHand(_:stackMode:)
        #expect(adapts(.still, .stars))
        // 1.2.4: kept one-second frames in the hand, and the motion gate dropped all of them.
        #expect(adapts(.timelapse(.default), .stars))
        #expect(!adapts(.detector(.default), .stars))
        #expect(!adapts(.timelapse(.default), .moon))
    }
}
