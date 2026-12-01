# SwimLab for iPhone

The SwimLab stroke counter as a native SwiftUI app. It is a port of the web
app in `swimlab-web` (commit `803cf41`), which stays the reference: algorithm
changes are made and scored there first, then ported here against golden
files. `PLAN.md` is the plan this follows.

## Layout

```
SwimLab/                 the app (SwiftUI, iOS 17)
  App/                   SwimLabApp, SwimSession (all screen state), Home, Tracking and
                         Result screens, theme, copy
  Extraction/            MediaPipe pose extraction, browser-matching frame converter
  Library/               ClipStore: saved clips in Application Support/Clips, one
                         folder each (video, landmarks.json, edits.json, meta.json)
  Player/  Review/  Charts/  Guide/  Export/
Packages/AnalysisEngine  the counting engine and its tests
Tools/                   clip runner, landmark comparison, Swift port of evaluate.mjs
docs/screenshots/        Simulator screenshots of each feature
```

## Running it

Needs Xcode 26 and CocoaPods. The MediaPipe frameworks (about 1.2 GB) are not
in the repository.

```bash
LANG=en_US.UTF-8 pod install
./build.sh                       # Debug build for the iPhone 17 Pro simulator
open SwimLab.xcworkspace         # or run from Xcode; open the workspace, not the project
```

Engine tests, including the golden tests against the web app:

```bash
cd Packages/AnalysisEngine && swift test
```

App-layer regression tests (`SwimLabTests/SessionRegressionTests.swift`):
the screen state in `SwimSession` must show exactly what the engine computed,
and the review flow must apply corrections as the engine defines them. They
guard the UI redesign in `UI_PLAN.md`:

```bash
xcodebuild -workspace SwimLab.xcworkspace -scheme SwimLab -derivedDataPath build/dd \
  -destination "platform=iOS Simulator,name=iPhone 17 Pro" -only-testing:SwimLabTests test
```

Score the hand-labelled clips (same table as `node test/evaluate.mjs`):

```bash
swift run --package-path Tools/Evaluate evaluate ../swimlab-web/test/clips/labels.json
```

Run the ten clips through the app in a booted Simulator and score what it extracted:

```bash
Tools/run-clips.sh ../swimlab-web/data/clips build/clips
swift run --package-path Tools/Evaluate evaluate ../swimlab-web/test/clips/labels.json build/clips
```

## Keeping the two apps in agreement

`swimlab-web/test/export-goldens.mjs` (branch `one-sided-doubling`) writes one
golden file per fixture and clip, plus one per extra landmark file passed to
it. Regenerate after any change to the web analysis:

```bash
F=Packages/AnalysisEngine/Tests/AnalysisEngineTests/Fixtures/web
node ../swimlab-web/test/export-goldens.mjs $F $F/ios/ios_ben.MOV.json $F/ios/ios_jcc_v2.mov.json
```

The two extra files are landmarks this app extracted. They are where the
one-sided doubling rule changes the count, which none of the web clips reach.

Given the same landmarks, the Swift engine matches the web exactly: counts,
regime, stroke times, flags and ids, warnings and the tracking verdict, and
every number within 1e-6 (`WebGoldenTests`, 15 cases plus 30 scripted edits).

### Doubling rule

When only one arm is tracked cleanly, each detected event is a whole arm
cycle and counts as two strokes. The counter doubles when the rhythm is
periodic and either:

- events are more than 1.8 s apart, or
- one wrist is tracked in at least 90% of pose frames, the other in at most
  50%, and events are more than 1.4 s apart.

The second condition was added (swimlab-web `one-sided-doubling`) because the
first alone flipped `ben.MOV` between 12 and 6 on a 0.12 s difference in
event spacing between the two apps. It changes no web count.

## Same video in: what matches and what does not

The extractor reproduces what the web app feeds its tracker:

- the 25 fps grid, at full resolution
- the frame Chromium presents at each grid time, including its rule for
  trimmed clips (it drops the partial first frame) and its microsecond
  truncation
- for 8-bit standard-range video, the browser's own Y'CbCr to RGB conversion
  (`BrowserFrameConverter`), pixel-exact against canvas pixels on H.264

With the doubling rule above, iOS gives the web's count on 4 of the 10
clips (`ben.MOV`, `ben2.MOV`, `100.mov`, `50.mov`) and the web's warning on 8.
Counts still differ on the rest, and no constant was tuned on iOS to hide
that. The measured cause is MediaPipe's VIDEO-mode tracking, which
carries state from frame to frame and amplifies tiny numeric differences:

- On one still, iOS and the web give the same landmarks to 0.0001.
- On a sequence of byte-identical frames, they agree to 0.00004 at frame 0,
  0.0017 at frame 1 and 0.05 at frame 2, then lose the swimmer on different
  frames. WebAssembly and iOS arithmetic differ slightly, and the tracker
  amplifies it.
- The web app does not reproduce its own counts under the same kind of noise.
  Fed identical frames through a canvas instead of the `<video>` element, its
  counts change on 4 of the 10 clips (`jcc_v2` 10 to 6, `evan2` 9 to 10,
  `yt_short` 11 to 17, `wiffen` 8 to 4).
- The four pool clips are 10-bit HDR (HLG). The browser tone-maps them with
  its own curve, which is not reproduced here; those frames differ from the
  browser's by 9 to 15 grey levels on average.

So the reference counts are not stable to differences far below what a
viewer can see. Matching them exactly on iOS is not possible by changing the
iOS side; making the counter robust to this is web work.

Debug builds have hooks for this investigation (`AutoRun.swift`,
`ExtractionProbe.swift`, `-SwimLabStateless`, `-SwimLabDumpSteps`); none of
them are in Release builds.

## UI redesign baseline (UI_PLAN.md phase 0, 2026-11-27)

Screenshots of the current UI with `ben.MOV`, default and
accessibility-extra-large text, are in `docs/screenshots/baseline/`. At the
largest text size the header breaks words ("Swim-Lab", "Ana-lyze") and the
stroke count is cut off ("0 /…").

Tracking time for `ben.MOV` (277 frames) through the auto-run path, in the
Simulator on this Mac. These are Mac timings, not iPhone timings:

| Simulator | Runtime | Tracking | Count |
|---|---|---|---|
| iPhone SE (3rd generation) | iOS 18.0 | 6.8 s | 14 |
| iPhone 17 Pro Max | iOS 26.5 | 11.2 s | 12 |

The same clip and the same build give 14 strokes on the iOS 18 runtime and
12 on iOS 26.5: the frame-to-frame tracker sensitivity described above, now
also between OS versions. Not investigated further here.

Still to do for phase 0: the same timing on a physical iPhone (run the Debug
build from Xcode with `-SwimLabAutoRun ben.MOV` and the clip in the app's
Documents folder, then read `Documents/AutoRun/ben.MOV.summary.json`).

## Not done

Anything that needs a physical iPhone or a paid developer account: the speed
measurement and the 720 against 1080 comparison on device (Phase 1), plus
TestFlight and App Store submission. The app privacy manifest is in place.
The Photos and Files
pickers were not exercised in the Simulator; clips were loaded through the
debug auto-run path, which shares everything after the pick.

MediaPipe's CocoaPods are now marked deprecated in favour of Swift Package
Manager (`google-ai-edge/mediapipe`). Moving to SPM is a follow-up.
