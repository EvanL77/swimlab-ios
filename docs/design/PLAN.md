# SwimLab iOS: plan to bring the web app to iPhone

> **Historical document.** This is the plan written on 2026-11-16, before any
> code. It has been carried out; see the [README](../../README.md) for what was
> built and [UI_PLAN.md](UI_PLAN.md) for the later UI redesign.

Status: proposal, 2026-11-16. Nothing in this folder is built yet.
Source of truth for "the web app": `swimlab-web` at commit `803cf41`
(live metrics, stroke-rate graph, stroke review).

## 1. Bottom line

- **This is a gap-fill, not a rewrite.** `swimlab-ai` already contains a
  native iOS app (`SwimLabAI/`, SwiftUI, iOS 17) and a Swift port of the
  counting engine (`AnalysisEngine/`). Both were checked today: the engine's
  28 tests pass, and the web app's 18 tests pass. The iOS app stopped at
  "import, track, show count and rate". Everything the web app gained since
  then is what's missing.
- **Build it native (SwiftUI), not as a web view wrapper.** The web app's
  frame-by-frame seeking was measured in `swimlab-ai` at roughly 1,000 times
  slower in WebKit than in Chrome, and every iOS web view is WebKit. Native
  decoding with `AVAssetReader` already exists and already runs the same
  MediaPipe model.
- **About two thirds of the remaining work is UI.** The analysis code still
  to port is about 200 lines of JavaScript (live metrics, rate series, edits,
  flags). The playback screen, timeline, review flow and charts are the bulk.
- **Rough size: 10 to 16 focused days** to a TestFlight build, by the phases
  in section 6. This is an estimate, not a measurement.
- **Two things need a physical iPhone and have never been measured:**
  processing speed on MediaPipe/CPU, and whether the 720-line decode cap
  costs accuracy (open questions 6 and 9 in the `swimlab-ai` findings log).
  Phase 1 settles both before any UI is built on top.

## 2. What exists and what is missing

| Web app feature | Where it lives in the web app | iOS today (`swimlab-ai`) | Work |
|---|---|---|---|
| Pick a video | `<input type=file>` | `PhotosPicker` plus file importer | Reuse |
| Pose tracking | `SwimLabTracking.extractFrames`: seeks at a fixed 25 fps, full resolution | `MediaPipePoseExtractor`: every frame at the clip's own rate, short side capped at 720 | Reuse, then settle sampling and resolution (section 4) |
| Pose model | `pose_landmarker_full` float16 v1, from CDN | Same file bundled in the app (9,398,198 bytes, the size the web plan records for `float16/1`) | Reuse. No network needed |
| Stroke count, rate, period, cycle regime | `analyzeStrokes` | `StrokeAnalysisEngine.analyze`, stage-level parity with Python | Reuse |
| Per-stroke times, including the estimated second stroke in cycle regime | `strokeTimesMS` in `analyzeStrokes` | Not in the Swift result | Port |
| Tracking gate over the active window | `tracking` in `analyzeStrokes` | `TrackingQualityReport` in the app, computed separately | Move into the engine so it matches the web definition |
| Trace for charts (smoothed signals, per-wrist prominence) | `trace` | Internal to the engine | Expose |
| Live count, rate, time per stroke, swim time during playback | `liveStrokeMetrics` | None | Port |
| Stroke rate over time, variation, fade | `strokeRateSeries` | None | Port |
| Add and remove strokes | `editStrokes` | None (roadmap: "not yet implemented") | Port |
| Doubtful-spot flags: gap, short, weak | `strokeFlags` | None | Port |
| Video with overlay: Off, Arms, Full pose | Canvas over `<video>` | `SkeletonOverlayView`, full pose only | Extend |
| Clock and live stats on the video | HUD elements | Static results card | Build |
| Timeline with stroke ticks, scrubbing, frame step | `drawTimeline`, pointer events | None | Build |
| Review flow: one question per flag, Replay, Skip, Undo all | Review bar | None | Build |
| Stroke-rate chart and four figures | `drawRateChart` | None | Build (Swift Charts) |
| Wrist-signal chart and tracking figures | `drawSignalChart`, `showReport` | Quality section without the chart | Build (Swift Charts) |
| Notes and warnings (patchy tracking, weak rhythm, one arm) | `showStrokes`, `showReport` | Partial | Port the copy and conditions |
| Export `landmarks.json` | Blob download | `LandmarkJSONExporter` | Reuse with a share sheet |
| Parity tests | `test/analysis.test.mjs` | `AnalysisEngineTests` | Extend (section 5) |
| Accuracy scoring against hand counts | `test/evaluate.mjs`, `test/clips/` | None | Add a Swift equivalent |

In the product vision but in neither app yet: a filming guide before the
first import. It is included in Phase 5 because the App Store audience needs
it more than laptop users do.

## 3. Approach

1. **Make `swimlab-ios` the app's home.** Initialise it as its own git
   repository and copy in `SwimLabAI/` and `AnalysisEngine/` from
   `swimlab-ai` (with the fixtures). `swimlab-ai` keeps the Python validator
   and the canonical Phase 0 fixtures. This changes the 2026-09-11 rule that
   `swimlab-ai` owns the iOS app, so record it in the findings log and the
   vault. See decision 1.
2. **Keep the web app as the experiment bench.** Algorithm changes are
   tried and scored in `swimlab-web` first, where iteration takes seconds,
   then ported to Swift against golden files (section 5). The iPhone app
   never gets its own tuning.
3. **Port in dependency order:** extraction parity, then the engine
   additions, then playback, then review and charts, then polish. Each phase
   ends at a gate, as in the `swimlab-ai` roadmap.
4. **Stay on-device and offline.** The model is bundled, so the app makes no
   network requests at all. That keeps the "no signup, free, private"
   promise and makes the App Store privacy label "Data Not Collected".

### Target layout

```
swimlab-ios/
  PLAN.md
  SwimLab.xcworkspace            CocoaPods workspace (MediaPipeTasksVision)
  SwimLab/
    App/                         SwimLabApp, SwimSession (observable state)
    Extraction/                  MediaPipePoseExtractor, PickedVideo
    Player/                      PlayerView, PoseOverlay, HUD, Timeline
    Review/                      ReviewBar, edit actions
    Charts/                      RateChart, SignalChart, TrackingCard
    Guide/                       Filming guide, empty state
    Export/                      LandmarkJSONExporter
    Resources/                   pose_landmarker_full.task, assets
  Packages/AnalysisEngine/
    Sources/AnalysisEngine/      existing engine + StrokeReview additions
    Tests/                       existing fixtures + web golden files
  Tools/                         clip evaluation (Swift port of evaluate.mjs)
```

`SwimSession` holds what the web page keeps in `lastResult` and `edits`: the
frames, the base analysis, the added and removed stroke times, the dismissed
flags, and the derived strokes, rate series and flags. Every view reads from
it, so a correction updates everything at once, as `applyEdits` does on the
web.

### Web to Swift mapping

| Web | Swift |
|---|---|
| `SwimLabAnalysis.analyzeStrokes` | `StrokeAnalysisEngine.analyze` (exists; add stroke times, tracking, trace) |
| `liveStrokeMetrics` | `LiveMetrics.at(timeMS:)` |
| `strokeRateSeries` | `StrokeRateSeries` |
| `editStrokes` | `StrokeEdits.apply(to:)` |
| `strokeFlags` | `StrokeFlags.find(base:current:)` |
| `SwimLabTracking.extractFrames` | `MediaPipePoseExtractor.extract` (exists) |
| `<video>` + `requestAnimationFrame` loop | `AVPlayer` + `TimelineView(.animation)` reading `player.currentTime()` |
| Overlay canvas | SwiftUI `Canvas` over the player layer |
| Timeline canvas + pointer capture | `Canvas` + `DragGesture`, seeking with zero tolerance |
| Frame step buttons | Seek by one sample interval, as the web does |
| Chart canvases with click-to-seek | Swift Charts with `chartOverlay` tap-to-seek |
| CSS colour tokens (`--accent`, `--left`, `--right`, …) | Asset-catalog colours with the same names and values |
| Export download | `ShareLink` |

The web's narrow-container layout (stats strip under the video, two columns
of figures) is already the phone layout, so the visual design carries over
with little change.

## 4. Things that differ on iPhone and must be settled

- **Sampling rate.** The web samples every clip on a fixed 25 fps grid. The
  iOS extractor reads every frame at the clip's own rate, which is 30, 60 or
  240 fps on iPhone footage. All ten hand-labelled web clips were scored at
  25 fps. Recommendation: resample to a fixed grid near 25 to 30 fps (frame
  stride, or an `AVVideoComposition` with a fixed frame duration, which also
  evens out variable-rate recordings). It keeps results comparable with the
  web's and cuts the work for 60 fps clips by more than half. Confirm on the
  four pool clips in Phase 1.
- **Decode resolution.** iOS caps the short side at 720. That cost `jcc_v2`
  about 8 points of pose detection in the Python reproduction, while `ben`
  was unaffected. The web decodes at full resolution. Measure 720 against
  1080 on the device, for both accuracy and speed, and decide once.
- **Stroke times need fractions of a millisecond.** In cycle regime the web
  places the second stroke at the midpoint of two peaks, which can be a half
  millisecond. The Swift engine uses `Int` milliseconds. Use `Double` for
  stroke times so flags and edits match the web exactly.
- **Processing in the background.** iOS suspends an app shortly after it
  leaves the screen. Keep the screen awake while tracking, request
  background time for short interruptions, and make cancel and resume clear.
  This replaces the web's "keep the tab in front" note.
- **iPhone video formats.** HEVC, HDR and slow-motion clips all need a test
  import. The existing reader converts to BGRA and handles the four
  rotation transforms. Slow-motion clips are the main reason to resample.
- **MediaPipe ships only through CocoaPods.** CocoaPods has announced that
  its package index becomes read-only (the date given was December 2026);
  existing versions stay installable. Check the current status and whether
  MediaPipe offers Swift Package Manager before Phase 0, and vendor the
  frameworks into the repository if the install path looks fragile.
- **Public release needs the paid Apple Developer Program** ($99 a year) for
  TestFlight and the App Store. Free provisioning only covers Evan's own
  phone, with builds that expire after 7 days.

## 5. Keeping the two apps in agreement

The existing contract (Python, JavaScript and Swift agree to 1e-6 at every
stage on three fixtures) covers `analyzeStrokes` only. The review layer
exists only in JavaScript, so the web app becomes its oracle:

1. Add `test/export-goldens.mjs` to `swimlab-web`. For the three fixtures
   and the ten clips in `test/clips/`, it writes one JSON file per clip
   with: `strokeTimesMS`, `tracking`, the `strokeRateSeries` output, the
   `strokeFlags` output, `liveStrokeMetrics` at a fixed set of times, and
   the result of a scripted edit (remove one stroke, add one, re-flag).
2. Copy those files into `AnalysisEngineTests/Fixtures/web/` and replay them
   in Swift: numbers within 1e-6, counts, flag kinds and ids exact.
3. The ten web clips are extracted at 25 fps, a rate the Swift engine has
   never been tested at. Replaying them is also the first check that the
   engine's frame-window rounding holds at 25 fps.
4. A change to the analysis in `swimlab-web` regenerates the golden files.
   The Swift tests then fail until the port catches up, which is the point.

### Reference scores the iOS app must match

From `node test/evaluate.mjs` in `swimlab-web`, run 2026-11-16 on the
landmarks in `test/clips/` (extracted at 25 fps) with the hand counts in the
working copy of `test/clips/labels.json`. That file has uncommitted recounts
(`yt_short` 11 to 13, `1500` 6 to 7); commit them before using this table as
the reference.

"Web count" and "Warned" are the two columns the iOS app must reproduce
exactly. The rest must match within the tolerances below.

| Clip | Source | Hand count | Web count | Delta | Warned | Regime | Rate (/min) | Per stroke (s) | Pose | Best wrist | Longest gap (s) | Rhythm | Flags |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `ben.MOV` | pool | 12 | 12 | 0 | no | cycle ×2 | 62.5 | 0.96 | 87% | 94% | 0.64 | 0.32 | 0 |
| `jcc_v2.mov` | pool | 10 | 10 | 0 | no | cycle ×2 | 56.6 | 1.06 | 64% | 96% | 0.76 | 0.52 | 0 |
| `ben2.MOV` | pool | 13 | 12 | −1 | no | cycle ×2 | 58.8 | 1.02 | 83% | 99% | 0.44 | 0.36 | 0 |
| `evan2.MOV` | pool | 11 | 9 | −2 | yes | stroke | 52.6 | 1.14 | 61% | 59% | 1.24 | 0.51 | 1 |
| `yt_short.mp4` | internet | 13 | 11 | −2 | no | stroke | 60.0 | 1.00 | 62% | 98% | 0.64 | 0.33 | 1 |
| `wiffen.mov` | internet | 8 | 8 | 0 | yes | cycle ×2 | 56.6 | 1.06 | 32% | 64% | 1.52 | 0.36 | 0 |
| `ncaa.MOV` | internet | 6 | 3 | −3 | yes | stroke | 43.5 | 1.38 | 44% | 71% | 1.04 | 0.23 | 0 |
| `1500.mov` | internet | 7 | 2 | −5 | yes | stroke | none | none | 18% | 100% | 0.68 | −0.12 | 0 |
| `100.mov` | internet | 6 or 7 | 1 | −5 | yes | stroke | none | none | 15% | 40% | 0.72 | 0.00 | 0 |
| `50.mov` | internet | 8 | 1 | −7 | yes | stroke | none | none | 5% | 100% | 0.72 | 0.00 | 0 |

Pose, best wrist and longest gap are measured over the active swim. Flags is
the number of doubtful spots the review flow raises before any edits.

Web accuracy against the hand counts: 4 of 10 within one stroke overall, and
3 of the 4 clips that show no warning.

What "matching" means:

- **Same landmarks in (the engine check):** count, regime, warned and flags
  exact; rate, per-stroke time, coverage, gap and rhythm within 1e-6.
- **Same video in (the whole-app check):** count, regime and warned exact.
  Rate within 3%, pose and best-wrist coverage within 5 points. The decoder
  differs between a browser and iOS, so landmarks will not be bit-identical.
- A wrong web count is still the target. `ncaa.MOV` should read 3 on iOS,
  not 6. Fixing the count is web work, ported afterwards.

## 6. Phases and gates

### Phase 0: repository and baseline (about half a day)

- `git init` here; copy the app, the engine and the fixtures; rename the
  app to SwimLab; resolve the CocoaPods question from section 4.
- Build and run in the Simulator on `ben.MOV`.

**Gate:** the app builds from this folder, the 28 engine tests pass, and
`ben.MOV` gives 12 strokes in the Simulator.

### Phase 1: extraction parity and speed (1 to 2 days, needs an iPhone)

- Add fixed-rate sampling. Run the four pool clips (`ben`, `ben2`, `evan2`,
  `jcc_v2`) and the six internet clips on the device at 720 and at 1080.
- Port `evaluate.mjs` so one command prints the same table as the web.
- Time a 60 s 1080p clip on the device.

**Gate:**
- On every clip, the iOS count, regime and warning match the reference
  table in section 5, with rate within 3% and pose and best-wrist coverage
  within 5 points. Any clip that differs is reported with its cause, and no
  analysis constant is changed to close the gap.
- 60 s of 1080p processes in 60 s or less on Evan's iPhone. If it does not,
  choose between a lower sampling rate, the 720 cap, and a longer wait,
  using the measured numbers.
- Sampling rate and decode size are decided and written down.

### Phase 2: engine additions (1 to 2 days)

- Expose stroke times, tracking and trace from `StrokeAnalysisEngine`.
- Port `liveStrokeMetrics`, `strokeRateSeries`, `editStrokes`, `strokeFlags`.
- Golden files and tests from section 5.

**Gate:** all golden tests pass for the 3 fixtures and 10 clips; the
existing 28 tests still pass.

### Phase 3: playback screen (2 to 3 days)

- Player with the overlay menu (Off, Arms, Full pose), clock, and live
  stats that follow playback.
- Timeline with stroke ticks, active-window shading, drag to scrub, and
  frame-step buttons.
- Portrait and landscape clips, in portrait and landscape orientation.

**Gate:** on `ben.MOV`, the live count reaches 12 at the same moments as
the web app, the overlay stays on the swimmer while scrubbing, and
scrubbing feels immediate on the device.

### Phase 4: review, charts and export (2 to 3 days)

- Edit mode: add and remove a stroke at the playhead, Undo all.
- Review flow: one question per flag with Replay and Skip, using the web's
  wording.
- Stroke-rate chart with average, range, variation and fade.
- Tracking card: wrist-signal chart, coverage figures, warnings.
- Export `landmarks.json` through the share sheet, in the schema the web
  app and `evaluate` already read.

**Gate:** every web feature in section 2 has a working counterpart; a
correction updates the count, rate, chart and flags with no visible delay;
an exported file scores the same in `node test/evaluate.mjs` as on device.

### Phase 5: iPhone polish (2 to 3 days)

- Filming guide shown before the first import, and reachable afterwards.
- Empty, progress, cancel and error states; unsupported or unreadable video.
- VoiceOver labels, Dynamic Type, 44-point targets, haptics on add and
  remove.
- App icon, launch screen, the web's colour tokens.
- Temporary video copies are deleted after use.

**Gate:** a teammate who has never seen the app films, imports, reviews and
reads a stroke count without help.

### Phase 6: release (1 to 2 days of work, plus App Review)

- Privacy manifest, "Data Not Collected" label, third-party licence notice
  for MediaPipe (Apache-2.0).
- TestFlight to teammates, fix what they find, then App Store submission.

**Gate:** the TestFlight build runs the ten-clip table within the Phase 1
tolerances, and Evan signs off on submission.

### After v1

In order of value: recording inside the app with a framing overlay, a saved
library of analysed clips, and the race-footage engine once the web
experiments choose one. Multi-length clips and splits follow the web plan.

## 7. Out of scope for this conversion

- Race and livestream footage. The web app does not handle it yet either.
- Multiple swimmers, lengths, splits, distance per stroke.
- Accounts, sync, sharing, payments.
- iPad and Mac layouts.
- The quarter-turn rotation option, which exists only in the web test
  harness.

## 8. Risks

| Risk | Effect | Fallback |
|---|---|---|
| MediaPipe on CPU is too slow on the phone | Long waits on full-length clips | Lower sampling rate or the 720 cap, chosen from Phase 1 numbers |
| iOS and web track the same clip differently (decoder, scaling, sampling) | Counts disagree between the two apps | The Phase 1 gate catches it before UI work; align sampling and size first |
| The web analysis keeps changing during the port | Swift falls behind | Golden files make the gap a failing test; port at each gate, not continuously |
| CocoaPods install path degrades | Builds break on a fresh machine | Vendor the MediaPipe frameworks |
| App Review questions an app that only works on good footage | Delay | The filming guide and the in-app tracking warnings explain the limits up front |
| Counts are only as good as tracking (4 of 10 test clips within one stroke, 3 of the 4 unwarned clips) | Public users film worse footage than the test set | Warnings and one-tap corrections are in v1; the filming guide comes first in the flow |

## 9. Decisions for Evan

1. **Where the app lives.** Recommended: this folder becomes its own
   repository, seeded from `swimlab-ai`, which keeps the Python validator.
   Alternative: keep building inside `swimlab-ai` and use this folder only
   for the plan.
2. **Sampling.** Recommended: a fixed grid near 25 to 30 fps, confirmed in
   Phase 1. Alternative: every frame at the clip's own rate, as iOS does
   today.
3. **Decode size.** Decide from Phase 1 measurements: 720 or 1080.
4. **Apple Developer Program.** Needed for TestFlight and the App Store.
   The Xcode project already names a development team; confirm it is a paid
   membership.
5. **Minimum iOS version.** Recommended: stay on iOS 17, which the existing
   project targets and Swift Charts and the Observation framework support.
6. **App name and bundle identifier.** Today: `SwimLabAI`,
   `LyonsLLC.SwimLabAI`. A bundle identifier cannot change after release.
