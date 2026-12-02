# Refactor run, 2 Dec 2026

Branch `fortunto2/refactor-starlapse`, base `1c0a72b` (main). Unattended, not merged, not pushed to main.

## Verdict on the codebase

There was no large debt to pay. No function over 150 lines, no module over 1000 (the largest
hand-written file is 500 lines; `StarCatalog+BSC5.swift` at 858 is a data table). SwiftLint already
holds functions to 60 lines and files to 500. What was there: copy-paste in the app layer, a
dozen dead declarations, mode-switching rules living in views, and pure logic with no test.
That is what the commits below address. The run changed 0 features and 0 dependencies.

## Baseline (on `1c0a72b`, before any edit)

| Check | Result |
|---|---|
| `swift test` | green, 2 min 12 s |
| `swiftlint` | 0 violations in 153 files |
| `make build` (simulator) | BUILD SUCCEEDED |
| `make test-app` (iPhone 17 Pro, iOS 27.0 simulator) | **red before I started**: 27 tests, 2 failing, see below |

Two app tests were red on the untouched tree and are still red. Neither is touched by this branch:

- `ProAccessTests` "Buying Pro in the local store unlocks it": 60 s time limit exceeded. The log
  shows `StoreKitServiceError … Error updating Storefront` from the simulator's StoreKit.
- `TimelapseRecoveryTests` "Frames written before the process dies still play…":
  `RecoveredClips.isPlayable(part)` false, `pending.count == 1` false, and on the second run also
  `writer.framesWritten == 12`. The log shows `FFW_QT/ISO signalled err=-12780`: the simulator's
  encoder. The issue count moved between 2 and 3 on identical code for that test, so it is flaky
  as well as red. CLAUDE.md calls this test the pin for the 24 Nov lost-night fix, so a red pin
  on the iOS 27 simulator deserves a look on a device.

After a timed-out test `xcodebuild` goes into `simctl diagnose --timeout=600`, so `make test-app`
takes 11 minutes to print its 8 lines. I ran the tests through a wrapper that stops xcodebuild
30 s after the summary line.

## What changed, per commit

| Commit | What | Why |
|---|---|---|
| `46a0f4a` FrameAccumulator: one compute pass helper | `run(_:over:waiting:)` and `floats(in:)` replace the same 8-line Metal sequence in 6 kernels and 2 float readbacks. File 483 → 470 lines. | Six copies of buffer/encoder/dispatch/commit/wait. One behaviour change: `resolve()` now returns its display texture to the pool when Metal gives no command buffer (before, that slot leaked). |
| `895e0fd` UITEST flags and log subsystem | `UITestFlags` (9 switches) replaces 22 `ProcessInfo.environment["UITEST_…"]` reads; `Logger.starlapse(_:)` replaces 11 copies of the subsystem string. | A typo in a string key is a switch that silently never fires. |
| `7ea6406` Remove declarations nothing reads | `CameraServiceProtocol`, `DetectionRecord`, `DetectorSettings.previewTone`, `TimelapseSettings.deadTime`, `ScratchStore.bytesInUse`, `AttitudeProvider.roll`, `StackEngine.transientDetector`, `CameraCapabilities.supportsAppleProRAW`/`deviceModel`, `PlateMatch.Correction.rotationDegrees`. File renamed to `Services/SensorFrame.swift`. | Found by periphery, each confirmed by grep over Sources, Tests, docs, tools. `roll` was written 30 times a second and never read. |
| `1764d51` PlateMatch.solve(frame:) | Detect-then-solve in one call, used by the overlay's sky lock and the detector's pointing. | Both sites built the same `StarDetector(threshold: 5, maxStars: 150)`. |
| `67ee97c` Saving helpers | `libraryAccess(reporting:)` and `saveFailed(_:)` in `CaptureViewModel+Saving`. | The access-denied block appeared 4 times, the failure block twice. |
| `8b5c6a4` Mode switching in the view model | `select(_ choice: ModeChoice)` and `setTimelapse(_:to:)`; 9 writes of `model.mode` in 4 views now go through them. | "Leave the Moon, then set the mode" was a rule each view had to remember. |
| `8cd3d19` Session outcome, model imports | `CaptureViewModel.outcome(isTimelapse:hasVideo:progress:)` is a pure static function with `SessionOutcomeTests`. `AimGuidance` returns radians (no SwiftUI), `RenderedImage` no longer makes a `UIImage` (no UIKit). `AimGuidanceTests` added. | The outcome decides the `capture_finished` rows that count lost nights; it had no test. Models imported two UI frameworks for one line each. |
| `76e631b` Autofocus | `sample(_:progress:…)` and `abandonFocus(restoring:…)`. | The coarse and fine passes were the same loop twice, the give-up path the same 3 lines twice. |
| `199d9ab` StatusPanels | `showerRow`, `proRow`, `linkRow`, `sessionFooter`. | `conditionsPanel` was 85 lines nested five deep; the footer was copied under both session panels. |
| `9d21b57` nightChip | One view modifier for the mode row and the light presets. | Same 10-line style twice, differing by height. |
| `e15b68e` Attitude aim | `AttitudeProvider.aim(m31:m32:m33:)` static, with `AttitudeAimTests`. | The sign conventions that place the whole overlay had no test. |

| `799546c`, `d68019f` | Compile fix for `199d9ab`; first review's three nits. | See "Checks after". |
| `90d3d5e` Simplify pass | `selectStack(_:)`: the stack picker in the controls sheet goes through the view model too, so no view calls `leaveMoonMode()` itself. One unused import dropped. | `/simplify`, done as one pass. |
| `9f28368` Second review | `SkyMeterTests.solvesFromAFrame` for `PlateMatch.solve(frame:)`; `select`'s rule stated in its comment. | The new entry point had no test. |
| `0f94625` Two bugs from review | `FrameAccumulator.add` returns whether the GPU took the frame; `StackEngine.stack(_:transform:plan:)` counts a refused frame as rejected and does not advance the segment. `ReviewView`'s loop is an `onReceive` on the view instead of an observer that was never removed. | Both were on main before this branch and both were flagged by two reviews. **These are behaviour changes, not refactoring.** |

New tests: `SessionOutcomeTests` (2), `AimGuidanceTests` (4), `AttitudeAimTests` (4),
`MetalStackTests.refusedFrameIsNotCounted`, `SkyMeterTests.solvesFromAFrame`.

## Checks after (final, on `0f94625`)

| Check | Before | After |
|---|---|---|
| `swift test` | green | green: 136 tests in 20 suites |
| `swiftlint` | 0 violations, 153 files | 0 violations, 159 files |
| Simulator build | BUILD SUCCEEDED | BUILD SUCCEEDED (as part of the test run) |
| App tests, simulator | red: `ProAccessTests` (StoreKit timeout), `TimelapseRecoveryTests` | the same two red, 87 others green in 18 suites, 11 of them new |

`ProAccessTests` timed out in three of five runs and passed in two, on code that never touches
StoreKit: the simulator's store is flaky (`Error updating Storefront` in the log). The final run
was one of the three. The baseline run
printed "27 tests in 7 suites" because xcodebuild ran the suites in parallel shards and the
Makefile's `tail -8` kept one shard's summary; the later runs had parallel testing off.

Commits `46a0f4a`, `895e0fd`, `7ea6406` were each built before they were committed, and `46a0f4a`
ran the app tests on its own. After that the machine was overloaded (load average 300) and the
orchestrator limited the run to one full build, so `1764d51`…`e15b68e` were lint-checked one by
one and compiled together. That build found one error (`ShowerActivity` is nested in
`SkyDirector`), fixed in `799546c`. So **`199d9ab` through `e15b68e` do not compile on their own;
`799546c` and later do.** Squash `199d9ab` with `799546c` if bisecting matters.

`/code-review high` ran twice on `main...HEAD`. Neither found a regression from the diff. The
first gave three nits (fixed in `d68019f`); the second repeated two bugs that predate the branch
(fixed in `0f94625`) and asked for a test (`9f28368`). Two of its findings were not applied:

- **Squash `199d9ab`…`799546c`.** The branch is pushed, so that is a force-push, which this
  session may not do. A squash merge gives the same result.
- **Drop `_work/refactor-report.md` from the tree.** The run was told to commit it. It describes
  a branch, so delete it in the merge commit; the same content is in the brain inbox note
  "Starlapse refactor branch fortunto2/refactor-starlapse".

## Second pass (same day, after the first report)

| Commit | What | Why |
|---|---|---|
| `a7b47af` | `SkyDirector.conditions(at:date:twilight:scoreDarkness:)` used by `plan`, `bestTimeTonight` and `ShowerForecast`; `RobustStatistics.medianAndMAD(sorted:)` used by `StarDetector` and `DarkFrame` (the two copies with the same upper-median convention). 2 new tests. | Two items from "Left". Done by a subagent, diff read by me. |
| `50a2ce1` | `CaptureEngine+Exposure.swift`: `applyOnQueue`, `applyFrameWindow`, `applyExposure` moved byte for byte. `CaptureEngine.swift` 500 → 387 lines. `device` and `stubSky` went from `private` to internal for it. | The file sat on the lint limit. Subagent; I checked every removed line is present in the new file. |
| `20b6fba` | `SessionFacts` replaces six `session…` properties of the view model; `start()` (80 lines, five jobs) hands the writer to `attachWriter(to:)` and the screen to `holdScreen()`. `RecordedEvent`, `clearEvents`, `detectorSettings` moved to the extensions that use them. `CaptureViewModel.swift` 498 → 477. | The first step of the largest item in "Left". |
| `77636de` | Review fixes: the time-lapse plan takes `session.tone` like the still plan does; the local in `start()` no longer shadows `isDayPhoto`; `device` carries a queue-only comment. | `/code-review high` on the second pass. |

Checks on `77636de`: `swift test` green, 138 tests; SwiftLint 0 violations; app tests on a
temporary simulator 87 green and the same two red as on main (`ProAccessTests` StoreKit timeout,
`TimelapseRecoveryTests`), run on `20b6fba`; the review fixes after it were compiled by the
device build. **A Debug build of this commit is installed on the iPhone 14 Pro Max** (it replaced
the App Store build 1.2.3 (34) with 1.2.3 (35)). The earlier build of the branch launched there:
camera session up, attitude in the true-north frame, no errors from the app in the device log.
Nobody has pressed the shutter on it yet; the phone locked before each later launch.

Third `/code-review high` (on the second pass only): no bug introduced. Applied: the three in the
last row. Not applied: `darkness: 1` as a placeholder in the shower scans (it was there before,
now it has a parameter name); a golden test per caller of `RobustStatistics` (the star-detection
and dark-frame suites already run through it); one `session` value means a heat change
re-evaluates readers of any session field (at most three changes per session).

**One behaviour note:** a time-lapse used to read the live `tone` when its plan was built and
`session.tone` in review. They differ only if the curve is changed in the instant between the
shutter press and the camera accepting the settings. Now both read `session.tone`.

## Finish protocol: not merged

The protocol said to merge only if every check is green. On the final commit (`f47fac3`, which
adds the pitfalls to CLAUDE.md): `swift test` green (138), SwiftLint 0, device build succeeded,
app tests 87 green and **2 red**: `ProAccessTests` (StoreKit timeout) and
`TimelapseRecoveryTests` (simulator encoder). Both are red on main in the same way, so the branch
adds no failure, but "anything red" is the stated bar and nobody has pressed the shutter on the
installed build. main has not moved since `1c0a72b`, so there was nothing to rebase onto.

To merge as it stands (one commit on main, the report left out):
`git checkout main && git merge --squash fortunto2/refactor-starlapse && git reset -q HEAD _work && git commit`

## Left, and why

- **`CaptureViewModel` still has ~20 stored properties that are internal only because Swift's
  `private` is file-scoped.** The second pass took the six `session…` ones (`SessionFacts`).
  Next in the same pattern: review state (`reviewTone`, `reviewVideoURL`, `reviewEncoderFailures`,
  `reviewResult`), the meter (`meterTask`, `framingExposure`, `isDaylight`) and recovery
  (`recoveredClips`, `recoveryAnswered`). Views bind to several of them, so each is a view change
  too.
- **Median with the mean-of-two-middles convention** stays in two places (`LuckySelector`,
  `SkyMeter.median`): they differ on empty input (trap vs NaN). `FocusMetric` and `StackQuality`
  keep a one-line upper median.
- **`clamped(to:)` declared three times** (SkyKit public, app internal, StackKit private). StackKit
  and SkyKit share no base module, so two copies is the floor; the app's copy exists because not
  every app file imports SkyKit.
- **`ProPaywallView` and the Pro section of `ManualControlsView`** look alike and are not the same:
  different layouts, different follow-up (dismiss vs "No Pro purchase on this Apple Account").
- **Views calling services directly** (`ManualControlsView` reads `CrashDiagnostics`, `ShowerAlerts`,
  `SkyDataset`, `Analytics`; `LightPicker` owns `@AppStorage("lightPreset")`), and
  `SkyDataset.contribution` taking the view model's `SkyMeasurement.Start`. Real leaks, each a
  behaviour-adjacent change in settings UI.
- **Unused but kept:** `ThemeMode.title` and `CaptureMode.title` (removing them strands translated
  strings in the catalog), `CaptureEngine.stop()` (the session is never stopped; kept as the
  counterpart of `start()`), `SensorFrame.index`, `FormatFacts.shortestFrame`.
- **Duration and shutter formatting in five places** with slightly different thresholds. Unifying
  them changes what some labels say.

## Found, not fixed

- `SkyEvents.moonPhases` and `ShowerForecast.nextNewMoon` find the new Moon by two different
  searches (hourly local minimum vs 3-hour steps over 35 days). "Darkest night" in the events
  sheet and "NEW in…" on the overlay can disagree by a day.
- `CameraCapabilities.supportsAppleProRAW` was `discovery.devices.count >= 3`, which is not what
  ProRAW support means. Nothing read it; it is gone.

## Risks for whoever merges

1. **Nothing here was shot on a phone** (it launches on one, see "Second pass"). The Metal path is covered by `MetalStackTests` on the
   simulator; the camera, the mode switching and the review flow were checked by build, lint and
   reading. Before a release: one still, one Moon shot (enter, shoot, leave: the lens, ISO and
   curve must come back), one short time-lapse, one autofocus sweep, on a device.
2. **No Release build was made** (one-build limit). Every `UITestFlags` use sits inside
   `#if DEBUG`, confirmed by the reviewer's grep, but the proof is
   `xcodebuild -project Starlapse.xcodeproj -scheme Starlapse -configuration Release -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO -jobs 2 build`.
3. **Time-lapse toggle in the controls sheet**: switching it off now goes through
   `select(.exposure)`, which calls `leaveMoonMode()`. The old setter did not. Unreachable today,
   because turning time-lapse on already leaves the Moon, so the toggle is never on in Moon mode.
4. **Three behaviour changes in the pipeline and review, all on failure or teardown paths.**
   `FrameAccumulator.resolve()` releases its display texture when Metal has no command buffer.
   A frame whose decode or compute pass fails is now counted as rejected instead of stacked
   (`0f94625`); in Moon mode that also counts toward the `moonAttempts` cap that ends a session.
   The review player's loop is delivered by `onReceive`, so it stops with the view; check that a
   time-lapse still loops in review on a device.
5. **String catalog**: "PRO" and "›" in `StatusPanels` now reach `Text` through a
   `LocalizedStringKey` parameter instead of a literal. Same keys at runtime; if Xcode's
   extraction marks anything stale on the next build, that is why.
6. **Git flow**: CLAUDE.md says work on main; this is a branch because the run was told to stay
   off main. 23 commits, fast-forwardable from `1c0a72b`.

## Left on disk

The irreversible-command guard refuses recursive deletes in this session, so the build
directories I created in the worktree are still there, all gitignored, about 1.7 GB with `build` (283 MB, the device build):
`build-sim` (562 MB), `build-test` (637 MB), `.build` (210 MB). From the worktree root:
`make clean`, or delete those three directories by hand. periphery also left a 1.5 GB cache at
`~/Library/Caches/com.github.peripheryapp` (outside the worktree, not touched). The simulator
device created for the tests is deleted.
