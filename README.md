<p align="center">
  <img src="docs/images/hero.png" width="100%" alt="SwimLab: stroke counting from pose tracking">
</p>

# SwimLab for iPhone

[![Engine tests](https://github.com/EvanL77/swimlab-ios/actions/workflows/engine-tests.yml/badge.svg)](https://github.com/EvanL77/swimlab-ios/actions/workflows/engine-tests.yml)

**Counts freestyle strokes and stroke rate from an ordinary phone video of a
swimmer, entirely on device.** Pick a clip, and SwimLab tracks the swimmer's
pose frame by frame, finds each stroke from the wrist motion, and lets you
play the swim back with the live count and rate beside it, then check and
correct any stroke the counter was unsure of.

<p align="center">
  <img src="docs/images/library.png" width="23%" alt="Clip library with stroke counts">
  <img src="docs/images/result.png" width="23%" alt="Result screen: video, stroke timeline, live rate and count, rate chart">
  <img src="docs/images/review.png" width="23%" alt="Reviewing an uncertain stroke with the arm overlay at quarter speed">
</p>
<p align="center">
  <img src="docs/images/landscape.png" width="70%" alt="Full-screen landscape playback with the live rate and count">
</p>

This is one half of the SwimLab project. **[swimlab-web](https://github.com/EvanL77/swimlab-web)**
is where the counting algorithm is designed and scored against hand-labelled
clips. This repository is the native iOS app, which reproduces that algorithm
exactly in Swift and adds what a phone needs: offline pose tracking, a
playback and review interface, and a clip library.

## What it does

- **Tracks on device.** Google's MediaPipe Pose Landmarker runs on the phone;
  no video leaves it and no network is needed.
- **Counts strokes and stroke rate**, with a stroke timeline under the video
  that marks each stroke as counted, estimated or worth checking.
- **Shows live figures during playback.** The count ("6 of 14"), current rate,
  average, last interval and swim time follow the playhead, including when you
  scrub backwards or play at 0.25x.
- **Asks you about the strokes it is unsure of.** Each flagged stroke opens a
  question ("Two strokes very close together") with the segment looping in slow
  motion. Every correction can be undone on its own.
- **Says when not to trust it.** A tracking indicator turns amber or red when
  the swimmer was lost for too long or the rhythm is too weak, instead of
  showing a confident wrong number.
- **Keeps a library** of analysed clips, with edits saved, and exports the raw
  pose landmarks as JSON.

## How it works

```
video ──► frames on a 25 fps grid ──► MediaPipe pose (33 landmarks per frame)
      ──► per-wrist signal: (wrist_y − mid_shoulder_y) / torso_length
      ──► smoothing ──► stroke period by autocorrelation
      ──► peak detection, merging left/right peaks the tracker swapped
      ──► strokes, rate, tracking verdict and flags for review
```

- **Signal.** Each wrist's height relative to the shoulders, normalised by
  torso length so it does not depend on distance from the camera.
- **Period first, then peaks.** The stroke period is estimated by
  autocorrelation; peaks must then be at least 0.7 periods apart, so splash
  and jitter are not counted as strokes.
- **Label swaps.** MediaPipe swaps left and right wrists as the body rolls, so
  near-simultaneous peaks from the two wrists are merged into one stroke.
- **One-arm tracking.** When only one arm is tracked cleanly, each detected
  event is a whole arm cycle and counts as two strokes, under the conditions in
  [the engineering notes](docs/engineering-notes.md#doubling-rule).
- **Tracking gate.** The result is flagged unless a pose is found in at least
  60% of the swim, the clearer wrist in at least 80% of those frames, with no
  gap over one second.

The engine is a standalone Swift package, [`Packages/AnalysisEngine`](Packages/AnalysisEngine),
with no UI or MediaPipe dependency, so it is tested on its own.

## Findings

Porting a counter that already worked in the browser turned out to be a
measurement problem as much as a coding one.

- **The Swift engine matches the web exactly.** Given the same landmarks, it
  gives the same counts, stroke times, flags, warnings and tracking verdict,
  with every number within 1e-6. Golden files exported from the web app check
  this on 15 cases plus 30 scripted review edits.
- **Feeding it the same video is harder.** The extractor reproduces the frames
  the browser hands its tracker: Chromium's frame selection at each grid time,
  its microsecond truncation, and its own colour conversion, pixel-exact on
  H.264 video.
- **The pose tracker amplifies tiny differences.** On byte-identical frames,
  iOS and the browser agree on landmarks to 0.00004 at frame 0, 0.0017 at
  frame 1 and 0.05 at frame 2, then lose the swimmer on different frames.
  MediaPipe carries state between frames, so floating-point differences between
  WebAssembly and native code grow instead of fading.
- **So the reference itself is not stable.** The web app's own counts change on
  4 of 10 clips when the same frames reach it through a canvas instead of a
  video element, and the same iOS build gives 14 strokes on the iOS 18
  simulator and 12 on iOS 26.5. iOS matches the web's count on 4 of 10 clips and
  its warning on 8 of 10. No constant was tuned on iOS to close that gap: the fix
  is a counter that is robust to tracker noise, not a closer imitation of one
  noisy run.

Details, numbers and the commands behind each one are in
[docs/engineering-notes.md](docs/engineering-notes.md).

## Tests

- **Engine** (`Packages/AnalysisEngine`, 35 tests, run in CI): signal pipeline,
  period estimation and peak detection units, plus the golden tests against the
  web app.
- **App** (`SwimLabTests`): the screen state shows exactly what the engine
  computed; live figures are the same whether you scrub or play; each review
  correction is one undoable step; a saved clip reopens after a restart with
  the same result.

```bash
cd Packages/AnalysisEngine && swift test
```

## Building

Needs Xcode 26 and CocoaPods. The MediaPipe frameworks (about 1.2 GB) are not
stored in the repository.

```bash
LANG=en_US.UTF-8 pod install
./build.sh                       # Debug build for the iPhone 17 Pro simulator
open SwimLab.xcworkspace         # open the workspace, not the project
```

## Repository layout

```
SwimLab/                 the app (SwiftUI, iOS 17+)
  App/                   app entry, SwimSession (screen state), Home, Tracking, Result
  Extraction/            MediaPipe pose extraction, browser-matching frame converter
  Player/  Review/       playback, timeline, overlay, review sheet
  Charts/  Library/      rate chart and stroke list; saved clips
Packages/AnalysisEngine  the counting engine and its tests
Tools/                   clip runner, landmark comparison, Swift port of the web scorer
docs/                    engineering notes, design plans, screenshots
```

How the project was planned is in [docs/design](docs/design):
[PLAN.md](docs/design/PLAN.md) for the port and
[UI_PLAN.md](docs/design/UI_PLAN.md) for the iPhone interface, with a log of
each phase as it was built.

## Limitations and next steps

- **Footage matters.** Counting works best on a steady side view from deck
  level with one swimmer filling the frame. Broadcast, screen-recorded and
  distant footage tracks poorly; the app warns rather than guessing.
- **Freestyle, one length at a time.** Turns, other strokes and multiple
  swimmers are not handled.
- **Not yet measured on a physical iPhone.** All timings so far are from the
  Simulator on a Mac.
- **Robustness to tracker noise** is the main open problem (see Findings), and
  belongs in the shared algorithm in swimlab-web.
- **Swift Package Manager.** MediaPipe's CocoaPods are deprecated; moving to
  SPM would remove the 1.2 GB install step.

## License

MIT, see [LICENSE](LICENSE). The bundled MediaPipe model and libraries are
Google's, under Apache 2.0; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
