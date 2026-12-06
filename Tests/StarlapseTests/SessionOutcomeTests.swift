import Testing
@testable import Starlapse

/// The `outcome` of `capture_finished`. These rows are how a lost night gets counted, so
/// which name a session earns is pinned here, away from the camera.
@Suite("Session outcome")
struct SessionOutcomeTests {

    private func progress(frames: Int = 0, segments: Int = 0, clips: Int = 0) -> StackProgress {
        var progress = StackProgress()
        progress.framesStacked = frames
        progress.segmentsCompleted = segments
        progress.eventsRecorded = clips
        return progress
    }

    @Test("A time-lapse is judged by its clip, not by its frames")
    func timelapse() {
        let outcome = CaptureViewModel.outcome(isTimelapse:hasVideo:progress:)
        #expect(outcome(true, true, progress(frames: 40, segments: 4)) == .video)
        // Frames went in and no clip came out: the night of 24 Nov 2026.
        #expect(outcome(true, false, progress(frames: 40, segments: 4)) == .noVideo)
        // Stopped before the first output frame: nothing was lost, nothing was made.
        #expect(outcome(true, false, progress(frames: 3, segments: 0)) == .empty)
    }

    @Test("A still or a watch has a result once anything landed")
    func stillAndDetector() {
        let outcome = CaptureViewModel.outcome(isTimelapse:hasVideo:progress:)
        #expect(outcome(false, false, progress(frames: 1)) == .result)
        #expect(outcome(false, false, progress(clips: 1)) == .result)
        #expect(outcome(false, false, progress()) == .empty)
        // A clip URL left over from an earlier time-lapse does not make a still a video.
        #expect(outcome(false, true, progress(frames: 1)) == .result)
    }

    @Test("Review offers Save only when Photos would get something")
    func canSave() {
        let canSave = CaptureViewModel.canSave(isDetector:hasVideo:framesStacked:clips:)
        // Stopped before the first frame: the Save that used to end in save_failed{empty}.
        #expect(!canSave(false, false, 0, 0))
        // A time-lapse stopped before its first video frame keeps its frames as a photo.
        #expect(canSave(false, false, 4, 0))
        #expect(canSave(false, true, 0, 0))
        #expect(!canSave(true, false, 120, 0))
        #expect(canSave(true, false, 0, 2))
    }
}
