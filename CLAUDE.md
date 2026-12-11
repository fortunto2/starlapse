# CLAUDE.md — Starlapse

Long-exposure astrophotography for iPhone: manual camera control, frame stacking, star
alignment, night time-lapse, and a dark-sky aiming overlay.

## The three facts this app is built around

Read these before changing anything in `Services/`. Every architectural decision follows
from them, and each one contradicts an assumption people bring from DSLR astrophotography.

1. **Aperture is not adjustable.** iPhone lenses have fixed apertures. "Opening up" means
   picking a faster lens (main ≈ f/1.78 vs ultra-wide f/2.2), nothing more.
2. **A single frame caps at ~1 second.** `activeFormat.maxExposureDuration` is the hard
   ceiling; Night mode's 30 s is private API. Everything longer is **stacked**, not held.
   `CaptureSettings.totalLightSeconds` is the user's intent; `frameCount` is the truth.
3. **Capture cannot run in the background.** iOS force-stops `AVCaptureSession` when the
   app backgrounds. The substitute is `isIdleTimerDisabled` plus screen brightness at 0.2
   (0.05 was unreadable outdoors) and a red-on-black UI option. Do not add `UIBackgroundModes` — it buys nothing and risks review.

## Stack

Swift 6 (strict concurrency, `complete`) · SwiftUI · Metal · AVFoundation · CoreMotion ·
XcodeGen · SPM · Swift Testing · SwiftLint · iOS 18+ · Xcode 26

## Layout

```
Package.swift            SkyKit + StackKit + CLI — platform-free domain, testable on a Mac
Sources/
  SkyKit/                where things are in the sky; what is worth shooting tonight
  StackKit/              star detection + frame registration (pure Float math)
  SkyKitCLI/             `starlapse-sky` — CLI-first entry to the domain
  StackKitCLI/           `starlapse-stack` — compare stacking pipelines on an emulated sky
  Starlapse/
    App/                 @main
    Models/              CaptureSettings, TimelapseSettings, AimGuidance
    Services/            CaptureEngine, FrameAccumulator, StackEngine, TimelapseWriter,
                         AttitudeProvider, Shaders/Stacking.metal
    ViewModels/          CaptureViewModel (@Observable @MainActor)
    Views/               CaptureView, ManualControlsView, SkyOverlayView, NightTheme
Tests/                   SkyKitTests, StackKitTests (emulated sky), StarlapseTests
```

## Commands

`make help` lists everything. The ones that matter:

```bash
make test          # SPM tests, a few seconds on a Mac, no simulator
make integration   # CLI against the domain: tonight's aiming advice
make build         # simulator build (compile check)
make install       # build for device + install on the paired iPhone
make lint          # SwiftLint, currently zero warnings
make loss          # product loss from analytics; a change names which term it moves
```

## Concurrency model

Swift 6 strict mode is on, so this is not optional reading.

- `CaptureEngine`, `FrameAccumulator`, `StackEngine`, `TimelapseWriter` are
  `@unchecked Sendable` **by contract**: every method runs on the single capture queue.
  AVFoundation and Metal are queue-confined by design; wrapping them in actors would
  suspend on blocking calls and gain nothing.
- `CaptureViewModel` and `AttitudeProvider` are `@MainActor @Observable`.
- **Frames are pushed, never pulled.** The main actor must never call into the accumulator
  to render something. The first version did — `refreshPreview()` resolved on the main
  thread while the capture queue was mid-frame, sharing one command queue and one display
  texture — and it crashed at the end of every session. Now `StackEngine` pushes
  `PreviewFrame` as each render completes, and the accumulator alternates between **two**
  display textures so the one handed over is never the one being written.
- **Control work must not queue behind frames.** Frames arrive on the capture queue with
  late frames kept; when processing is slower than arrival (Moon mode), GCD never reached a
  block behind them, so Stop did nothing and `start()` hung in `apply` ("0 / 0", 26 Nov
  2026). `CaptureQueue.run`/`perform` go through a mailbox that every frame drains first.
- **Never send a bare `MTLTexture` or `CVPixelBuffer` across an isolation boundary.**
  `PreviewFrame` is `@unchecked Sendable` under the double-buffering guarantee documented
  on the type; `onSegmentReady` must consume its texture synchronously; `onFinished`
  carries a `RenderedImage` (plain `Data`), not GPU memory.

## The crash that took three tries

Symptom: the app died at the end of every shoot. Two rounds of fixes went into the Metal
pipeline — both found real races, neither stopped the crash. The third round pulled the
crash report off the device, and it named the culprit in one frame:

```
_dispatch_assert_queue_fail
swift_task_isCurrentExecutorWithFlagsImpl
closure #1 in CaptureViewModel.save(image:)
PHPhotoLibrary _performCancellableChanges
```

**A third-party API's callback block, written inline inside a `@MainActor` method, inherits
main-actor isolation.** Swift 6 then emits a runtime executor check inside that block. When
the API runs it on its own queue — as `PHPhotoLibrary.performChanges` does — the check fires
and SIGTRAPs the process. The fix is `nonisolated` on the function that owns the call.

Two rules from this:

1. Any framework callback that is not documented to run on the main queue must be reached
   from a `nonisolated` function. Grep before adding one: `performChanges`,
   `addCompletedHandler`, delegate callbacks, completion handlers.
2. **Pull the crash report before theorising.** `xcrun devicectl device info files --device
   <uuid> --domain-type systemCrashLogs` lists them; `devicectl device copy from` fetches
   one. Symptom-shaped reasoning ("it dies when capture ends, so it's the renderer") cost
   two full rounds of work on the wrong subsystem.

## The crash that only happened on someone else's phone

Build 3's first review: *"when I allow Starlapse to access my camera, the app autocloses
when I try to open it; if I don't allow it, the app opens perfectly."* Three stars.

The App Store Connect API had nothing — `asc performance diagnostics` returns an empty list
for the build — but **Xcode's Organizer had three crash points**, and they named the fault in
one line each. Everything below is measured from those reports; the first round of fixes was
reasoned from the source alone and got the cause wrong.

| Device | iOS | Raised in |
|---|---|---|
| iPhone 17 Pro (iPhone18,1) | 26.6.1 | `-[AVCaptureSession commitConfiguration]` |
| iPhone 17 Pro Max (iPhone18,2) | 27.0 | `-[AVCaptureSession commitConfiguration]` |
| iPhone 15 (iPhone15,4) | 26.6.2 | `setActiveVideoMinFrameDuration:` → `setExposureModeCustomWithDuration:ISO:` |

Both are `EXC_CRASH (SIGABRT)` from `objc_exception_throw`: **AVFoundation reports a refusal
by raising `NSException`, which Swift cannot catch.** The process dies. On the iPhone 17s it
died 0.2 s after launch, which is exactly what the reviewer described.

### One: the format choice lived inside the transaction that cannot fail

`configure()` held the whole setup in one `beginConfiguration`/`commitConfiguration`, and set
`activeFormat` inside it. That puts the single decision that differs between iPhone models
inside the single operation whose refusal is fatal — and `commitConfiguration` is where the
refusal surfaces, with no indication of which part it disliked.

The transaction now contains only what every iPhone supports: an input, an output, a
connection. The format is chosen **after** the commit, against a live session, where "no" is
a caught error and `FormatChoice` hands over the next candidate. Formats are a ranked list
rather than one answer, for exactly that reason.

### One and a half: two more assertions inside that same transaction

Found by re-reading the block for anything else it was *telling* the session rather than
asking it, and both are on the suspect list for the same commit:

- `sessionPreset = .inputPriority` was assigned blind. `canSetSessionPreset` is
  AVFoundation's own predicate for it. Where the session refuses, the format belongs to the
  session and choosing one behind its back only loses, so the app now runs on the session's
  format and logs that it did.
- `videoSettings` asked for BGRA **before** the output was attached, and
  `availableVideoPixelFormatTypes` is empty until then — a question nothing can answer yet,
  whose validation lands at commit. Attached first, then asked, then set.

### Two: the shutter and the frame window have an order

The camera holds one invariant — the shutter must fit inside the frame duration — and checks
it on **both** setters. Narrowing the window makes AVFoundation re-apply the exposure already
in force, and if that no longer fits, it raises from inside `setActiveVideoMinFrameDuration`.

So: widen the window before lengthening the shutter, shorten the shutter before narrowing the
window. `FormatChoice.frameWindowFirst` is that rule, with tests, because getting it backwards
is not a wrong picture — it is a dead process.

### Three: build 8 moved the refusal, it did not remove it

17 Sep, iPhone 17 Pro Max, iOS 27.0, **1.0.1 (8)**: `SIGABRT` from
`-[AVCaptureSession startRunning]`, 3.4 s after launch. The format was chosen after the
commit, but against a session that was **not running yet**, so nothing validated it until
`startRunning` — where AVFoundation checks the format against the graph and raises. The
`configure()` comment claimed the session was "already live"; it was not.

`startRunning` now goes through `Hardware.perform`, and on refusal the device is put back on
the format the session picked at commit (`sessionFormat`) and started again; the view model
re-applies exposure against that format. Measured cause: the crash frame. That the chosen
format is what it refused is inference — the report carries no exception reason.

### Stop fixing the refusal of the day

Three builds, three refusals, each fixed where it surfaced, each followed by the next one
on a newer iPhone. 1.0.2 (build 11) stops treating it as a list of bugs:

1. **Only 8-bit `420v`/`420f` formats compete.** `FormatFacts.isEightBitVideo`. Newer
   phones list 10-bit, Apple Log and ProRes twins at the same size and frame rate, and the
   ranking could not tell them apart. They stay in the list, after everything else.
2. **`FormatQuarantine`: a format that kills the process kills it once.** Its name is
   written to defaults before the camera sees it and erased once the session runs on it.
   A note that survives to the next launch blocks that format on that lens for good.
   This is the part that works against refusals nobody has seen yet.
3. **`CrashDiagnostics` (MetricKit)** keeps the next crash *with* its
   `exceptionReason.composedMessage` — the line Organizer reports leave out — and the
   controls panel offers to share it. Nothing is sent automatically.

### What was kept, and labelled honestly

The pixel budget in `FormatChoice` was written for a **different** theory: that a 48 MP format
was winning the ranking and its 1.4 GB of textures got the app killed. The crash reports say
otherwise — these are exceptions, not jetsam. It stays because 28 bytes of GPU memory per
sensor pixel is a real bill and a 48 MP format is a real entry in the list, but it is
*reasoning*, not a measured cause. The measured causes are the two above.

Three rules from this:

1. **Pull the crash reports from Xcode Organizer, not just the API.** `asc performance
   diagnostics` covers MetricKit signatures; customer crash logs are not in the public API at
   all. `~/Library/Developer/Xcode/Products/<bundle-id>/Crashes/` is where Organizer puts them
   once opened, and each `.crash` file is plain text.
2. **Never hand the camera a value that was not clamped to what *this format* reports**, and
   read the limits back from the format rather than from the device or from memory.
   `maxExposureDuration` ignores the frame-rate floor: a format advertising 1 s while refusing
   to drop below 1.5 fps delivers 0.667 s.
3. **Every camera setter goes through `Hardware.perform` / `Hardware.attempt`** — the `@try`
   barrier in `Support/CameraExceptionBarrier.m`. It is the net under rules 1 and 2, not a
   replacement for them. A barrier that hides a wrong sequence buys a working app with wrong
   settings; the sequence still has to be right.

The same shape twice more, found while reviewing for it: `waitForReady` spun forever on a
writer that had failed (a frozen session, no log), and the detector's ring buffer sized itself
in frames rather than bytes. **A number that comes from the hardware needs a budget, not a
default.**

## The night that left nothing

24 Nov 2026, 1.2.1, iPhone 11 Pro: three hours of Star Trails time-lapse ended in one still,
no video. Two faults compounded. One failed `AVAssetWriter` silently dropped every later frame,
and the frames before it sat in a `.mov` with no index, which `ScratchStore.purgeLeftovers()`
deleted on the next launch. The signature in analytics: a time-lapse whose next event is a
**photo** save (`capture_saved{kind:photo}` after `capture_started{mode:timelapse}`). 80 in
90 days, but 78 under 10 minutes, most likely stopped before the first output frame; the
lost nights are the other two, 80 and 359 minutes. Relaunch with no save is ambiguous.

1.2.2: `TimelapseWriter` writes fragmented files (`movieFragmentInterval`, every 2 output
frames), starts a new part when the writer fails and joins the parts at the end;
`RecoveredClips` moves unfinished time-lapses out of `tmp` before the purge and the capture
screen offers them. `capture_saved` now carries `mode` (photo) and `encoder_failures` /
`recovered` (video), and `capture_finished` reports every session's outcome (`video`,
`no_video`, `empty`, `result`, and `interrupted` at the launch that rescues files), so the next
lost night is a count, not an inference. A review that closes without a save sends a second
`capture_finished` row, `discarded` or `save_failed{why: denied|error|empty}` (1.2.3,
`docs/plan/review-outcome.md`): count sessions without those two. Pinned by `TimelapseRecoveryTests`; without fragments the unfinished
file does not play (measured: the test goes red).

`empty` (stopped before the first video frame) was a third of time-lapses on 1.2.3, 54 of 59
inside 30 s. The panel now counts down to the first video frame (`FirstVideoFrame`), an early
stop with frames says the photo is kept, and `capture_finished` carries `seconds`, `rejected`
and `frames_per_video_frame` (h018). From 1.2.4 a review with nothing in it offers no
Save and closing it sends no `discarded`, so that row is now only what its doc says it is.

## Stacking is argued from an emulated sky, not from taste

`starlapse-stack compare` renders a linear sky with a known answer, pushes it through a
camera model (shot and read noise, hot pixels, a satellite, field drift, the BT.709 curve,
8- or 10-bit quantisation) and scores every pipeline against the truth. Same photons for
every candidate. `starlapse-stack tone` derives the display defaults. Measured on it:

- The shipped stack added **encoded** values as if they were light and divided by the
  session's frame count, which halved the brightness at the edge of a rotating field.
- 10-bit input buys under 2% faint-star SNR at phone noise levels. Not worth a riskier format.
- 4σ clipping (after 8 samples) removes a one-frame satellite at no SNR cost; 3σ cost 8%.
- Per-frame cosmetic correction (a lone spike 3× above its brightest neighbour) removes
  95–99% of hot pixels with no dark frames. Dark-frame subtraction is a UI step away.
- **The hand is measured, not guessed** (`Steadiness`, `HoldState`, `ShakeLog`). The shutter
  press reads the gyroscope: in the hand a still star stack gets shorter frames with the gain
  raised (`handheldAdapted`), and a frame the phone turned through is dropped
  (`framesMoved`). Alignment fixes wobble *between* frames; nothing fixes blur *inside* one.

The Metal path mirrors the CPU reference in `StackKit`: `decode_ycbcr`/`decode_bgra` into
linear `rgba16Float`, accumulate with Welford variance in a second texture, resolve by each
pixel's own coverage (alpha). The camera is asked for its native 4:2:0 planes when stacking;
the detector keeps BGRA because its ring buffer copies single-plane frames.

## The compass that froze

iPhone 17 Pro, iOS 27: overlay markers drawn once, never moved. `.xTrueNorthZVertical` was
requested before location was authorised, and CoreMotion delivered no samples and no error.
`AttitudeProvider.preferredFrame` now asks for true north only once location is granted,
magnetic north otherwise, and a 2-second watchdog steps down a frame that yields nothing.
`isHeadingAvailable` is set by the first sample, not by the call that asked for them.

## Lessons from the first field test

Three failures, all in the layer that no test could reach. They are listed because each
one has a general form worth remembering:

1. **Black screen.** `StackEngine` dropped every frame until a session began, so the
   framing preview had nothing to show. A live state was assumed by the view model and
   never implemented by the engine. → `Activity.live`.
2. **Crash after capture.** The main/capture-queue race above. Compiling under strict
   concurrency does not save you when the types are `@unchecked Sendable` — the unchecked
   part is a promise, and that promise was being broken.
3. **Unreadable text.** `dim` was `(0.42, 0.09, 0.07)` at screen brightness 0.05. Red-on-
   black protects dark adaptation, which is real and valuable, but text nobody can read
   protects nothing. → white by default, red behind a toggle, brightness 0.2.

A `MTLBlitCommandEncoder` does not scale, either — it copied the corner of a 4032px frame
into the drawable, which looks exactly like a broken camera. Presentation goes through a
render pass with aspect-fit sampling.

## Testing

The domain is separated from the platform precisely so it can be tested without a device:

- **Sky math** is anchored to external facts, not to itself — Polaris sits at the pole,
  the synodic month falls out of the periodic terms, the Moon is new on the day of the
  2026-08-12 solar eclipse.
- **Alignment** is tested against synthetic star fields rotated by a known angle, because
  a subtly misaligned stack just looks like a slightly soft photo and you find out in a
  field at 2am.
- **Align every frame to the reference, never to the previous frame.** Chained steps
  compound their error into a rotation of the whole stack ("the layers rotate in the hand",
  26 Nov 2026), and a hand wobbles tens of pixels, past the 12 px match radius, so
  `StarAligner` votes a shift first. `HandheldAlignmentTests` goes red without the vote.
- Never write a raw `timeIntervalSince1970` constant in a test. Use `Self.utc(y, m, d, h)`.
  The first draft had four such constants and three pointed at the wrong day.

## Don't

- Don't re-enable any automatic camera behaviour (HDR, stabilisation, low-light boost,
  subject-area monitoring, continuous AF/AE). Locking them is the whole product.
- Don't stack a frame whose alignment failed — drop it. One frame of lost light costs far
  less than a smeared result.
- Don't use ARKit for aiming. World tracking is visual-inertial and blinds itself against
  a dark sky; `CMDeviceMotion` with `.xTrueNorthZVertical` works in total darkness.
- Don't use gamma for the display curve. Use the asinh stretch in `Stacking.metal`.
- Don't commit `Starlapse.xcodeproj` — it is generated by `xcodegen`.
- Don't add a seventh analytics event without changing the privacy policy (superduper-site-kit
  `registry/products/starlapse.yaml`, rendered at starlapse.app/privacy), the README and the
  "USAGE COUNTER" text in `ManualControlsView` in the same change. The six (`app_launched`,
  `capture_started`, `capture_finished`, `capture_saved`, `paywall_shown`, `pro_purchased`)
  are listed there by name, and the policy promises exactly those.

## Pitfalls from the December refactor

- **`make test-app` can hang ten minutes after it has finished.** A timed-out test sends
  xcodebuild into `simctl diagnose --timeout=600`; kill it once the "Test run with" line prints.
- **Two app tests are red on the simulator and say nothing about a change:** `ProAccessTests`
  (the simulator's StoreKit times out, three runs in six) and `TimelapseRecoveryTests` (the
  simulator's encoder fails, `err=-12780`). Compare with main before chasing either.
- **Nested SkyKit types need their parent in the app** (`SkyDirector.ShowerActivity`). Lint and
  `swiftc -parse` pass without it; only a build finds it, so build before each commit.
- **`private(set)` on the view model is file-scoped.** A member an extension file must write has
  to be internal; group such state in a struct (`SkyMeasurement`, `SessionFacts`) instead of
  adding another loose property.
- **Session facts are frozen at the shutter press** (`SessionFacts`, built in `start()`). Read
  `session.tone` and `session.isDayPhoto` after that, never the live `tone`/`isDayPhoto`: the
  live ones can change during the awaits and the review would not match what was rendered.
- **`CaptureEngine.device` is internal only for `CaptureEngine+Exposure.swift`.** It is
  capture-queue state; the compiler no longer stops a main-actor read, the rule does.
- **Mode switches go through `CaptureViewModel.select(_:)` / `selectStack(_:)`.** Leaving the Moon
  first is the rule (it borrows the lens, the gain and the curve); a view that sets `mode`
  itself skips it.

## Moon mode

`StackMode.moon` (`docs/plan/moon-mode.md`). Three rules it rests on:

- **The shutter is not the frame.** `FormatChoice.frameWindow` keeps the frame at the
  format's shortest duration while the shutter goes to `FormatFacts.shortestShutter`. Tying
  the two capped the shutter at ~1/30 s, five stops too long for a full Moon.
- **Meter, then wait.** After an exposure change the meter sleeps 1 s: frames in flight were
  shot at the old exposure, and metering one corrects the same error twice.
- **The disc's level is its 99th percentile.** One saturated pixel (a star, a hot pixel, the
  stub sky's meteor) read as a blown Moon and stepped the shutter down three stops at a time.

Verify in the Simulator with `UITEST_SKY=1 UITEST_MOON=1 UITEST_MODE=moon`: the stub disc
answers shutter × ISO.

## Open data

Contributions (opt-in, `Services/SkyDataset.swift`) land in D1 + R2 behind `server/`
(api.starlapse.app). Releases follow `/solo:open-dataset`: tables to
`fortunto2/starlapse-sky-data` (Zenodo mints a DOI per release; the hook is on), tables plus
photos to Hugging Face. `uv run server/dataset/export.py build && … publish`. The contributor
id is the delete secret and never ships; releases carry a salted code. Landing: `site/`.

**Privacy screen (`Sources/PhotoScreen`).** The first month (85 photos, Nov 2026) carried a
face indoors, a hand, parked cars and living rooms: every saved stack was uploaded. Since
1.2.2 a photo goes only if Vision says night sky (≥ 0.25) with no face, person, hand or
`people` label; thresholds set on those 85 (`PhotoScreenTests`). `export.py build` runs the
same screen (`starlapse-stack screen`) on every photo, so old uploads are withheld too. Star
counts and brightness cannot do this: JPEG noise reads as 150 "stars" in a dark room.

## Quality gate

1. Am I building bullshit? — re-read the request.
2. Is this code garbage? — would a senior accept it?
3. How do I make this amazing? — what insight is everyone missing?
