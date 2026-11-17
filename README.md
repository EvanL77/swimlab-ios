# SwimLab for iPhone

The SwimLab stroke counter as a native SwiftUI app. It is a port of the web
app in `swimlab-web` (commit `803cf41`), which stays the reference: algorithm
changes are made and scored there first, then ported here against golden
files. `PLAN.md` is the plan this follows.

## Layout

```
SwimLab/                 the app (SwiftUI, iOS 17)
  App/                   SwimLabApp, SwimSession (all screen state), theme, copy
  Extraction/            MediaPipe pose extraction, browser-matching frame converter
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

`swimlab-web/test/export-goldens.mjs` (branch `add-export-goldens`) writes one
golden file per fixture and clip. Copy its output to
`Packages/AnalysisEngine/Tests/AnalysisEngineTests/Fixtures/web/` after any
change to the web analysis:

```bash
node ../swimlab-web/test/export-goldens.mjs Packages/AnalysisEngine/Tests/AnalysisEngineTests/Fixtures/web
```

Given the same landmarks, the Swift engine matches the web exactly: counts,
regime, stroke times, flags and ids, warnings and the tracking verdict, and
every number within 1e-6 (`WebGoldenTests`, 13 cases plus 26 scripted edits).

## Same video in: what matches and what does not

The extractor reproduces what the web app feeds its tracker:

- the 25 fps grid, at full resolution
- the frame Chromium presents at each grid time, including its rule for
  trimmed clips (it drops the partial first frame) and its microsecond
  truncation
- for 8-bit standard-range video, the browser's own Y'CbCr to RGB conversion
  (`BrowserFrameConverter`), pixel-exact against canvas pixels on H.264

Counts still differ on most clips, and no analysis constant was changed to
hide that. The measured cause is MediaPipe's VIDEO-mode tracking, which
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

## Not done

Anything that needs a physical iPhone or a paid developer account: the speed
measurement and the 720 against 1080 comparison on device (Phase 1), and all
of Phase 6 (privacy manifest, TestFlight, App Store). The Photos and Files
pickers were not exercised in the Simulator; clips were loaded through the
debug auto-run path, which shares everything after the pick.

MediaPipe's CocoaPods are now marked deprecated in favour of Swift Package
Manager (`google-ai-edge/mediapipe`). Moving to SPM is a follow-up.
