# Engineering notes

Detail behind the [README](../README.md): how the iOS engine is kept in
agreement with [swimlab-web](https://github.com/EvanL77/swimlab-web), what
happens when the same video goes through both apps, and the commands for
reproducing each result.

## Keeping the two apps in agreement

`swimlab-web` is the reference for counting. Algorithm changes are made and
scored there first, then ported here and checked against golden files that
the web app exports.

`swimlab-web/test/export-goldens.mjs` writes one golden file per fixture and
clip, plus one per extra landmark file passed to it. Regenerate after any
change to the web analysis:

```bash
F=Packages/AnalysisEngine/Tests/AnalysisEngineTests/Fixtures/web
node ../swimlab-web/test/export-goldens.mjs $F $F/ios/ios_ben.MOV.json $F/ios/ios_jcc_v2.mov.json
```

The two extra files are landmarks this app extracted. They cover
the differences in tracking between the two apps.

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

The second condition was added because the first alone flipped `ben.MOV`
between 12 and 6 on a 0.12 s difference in event spacing between the two
apps. It changes no web count.

### Placing strokes when one arm is tracked

When a clip meets the 90%/50% one-sided condition and its events are doubled,
a stroke's time comes from the tracked arm:

- An event needs a peak from the tracked wrist. A stray peak from the other
  one used to add a whole two-stroke cycle. The exception is a label swap: the
  other wrist's peak counts if the tracked wrist has no signal there and the
  peak lands on its rhythm.
- Events closer than 0.7 of that arm's own period are thinned to the higher
  peak. The first frame after a dropout can look like a peak: `jcc_v2.mov` had
  one at 4.40 s, worth two strokes. The period is measured with dropouts left
  in place, because closing them up shortens it.
- Only then is the interval that decides on doubling measured, on the events
  that are left.
- The other arm's stroke goes at the midpoint to the next event. After the
  last event it is counted only if the swim lasts that long, give or take a
  quarter of a stroke (`tailToleranceStrokes`).
- The tracked arm needs a rhythm of its own: a period and at least two peaks.
  Without one, every event counts as before. So the far arm's strays can still
  change the count on clips of a few seconds, too short to show that rhythm,
  and through the active window, which is found from both wrists.
- The rhythm is carried back before the first peak for as long as a swimmer is
  in view and the arm is moving, at most two arm cycles (`leadInMaxCycles`,
  `leadInMinTravel`). These strokes are estimates and are drawn as such.

`ben.MOV` showed why the count alone is not enough. It read 12, the right
number, but missed the first three strokes and invented three later ones.
Every stroke is now within about 0.25 s of the hand entry seen in the video.

The cost: carrying the rhythm back can add a stroke just before the first real
one. `jcc_v2.mov` reads 11 on both sets of landmarks, against a hand count of
10. Dropping the first estimate when the hand starts in front of the shoulder
gives 10, but it was rejected: with three clips cropped to start at many
different points, exact counts fell from 132 to 114 of 161.

## Same video in: what matches and what does not

The extractor reproduces what the web app feeds its tracker:

- the 25 fps grid, at full resolution
- the frame Chromium presents at each grid time, including its rule for
  trimmed clips (it drops the partial first frame) and its microsecond
  truncation
- for 8-bit standard-range video, the browser's own Y'CbCr to RGB conversion
  (`BrowserFrameConverter`), pixel-exact against canvas pixels on H.264

With the rules above, iOS gives the web's count on 5 of the 10 clips
(`ben.MOV`, `ben2.MOV`, `jcc_v2.mov`, `100.mov`, `50.mov`) and the web's warning on 8.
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

## Tracking time and OS-version sensitivity (2026-11-27)

Tracking time for `ben.MOV` (277 frames) through the auto-run path, in the
Simulator on a Mac. These are Mac timings, not iPhone timings:

| Simulator | Runtime | Tracking | Count |
|---|---|---|---|
| iPhone SE (3rd generation) | iOS 18.0 | 6.8 s | 14 |
| iPhone 17 Pro Max | iOS 26.5 | 11.2 s | 12 |

The same clip and the same build give 14 strokes on the iOS 18 runtime and
12 on iOS 26.5: the frame-to-frame tracker sensitivity described above, now
also between OS versions. Not investigated further.

To time a physical iPhone: run the Debug build from Xcode with
`-SwimLabAutoRun ben.MOV` and the clip in the app's Documents folder, then
read `Documents/AutoRun/ben.MOV.summary.json`.

Baseline screenshots from before the UI redesign, at default and
accessibility-extra-large text, are in `docs/screenshots/baseline/`.

## Reproducing the results

App-layer regression tests (`SwimLabTests/`): the screen state in
`SwimSession` must show exactly what the engine computed, and the review flow
must apply corrections as the engine defines them.

```bash
xcodebuild -workspace SwimLab.xcworkspace -scheme SwimLab -derivedDataPath build/dd \
  -destination "platform=iOS Simulator,name=iPhone 17 Pro" -only-testing:SwimLabTests test
```

Score the hand-labelled clips (same table as `node test/evaluate.mjs` in the
web repo):

```bash
swift run --package-path Tools/Evaluate evaluate ../swimlab-web/test/clips/labels.json
```

Run the ten clips through the app in a booted Simulator and score what it
extracted (the clips themselves are not in either repository):

```bash
Tools/run-clips.sh ../swimlab-web/data/clips build/clips
swift run --package-path Tools/Evaluate evaluate ../swimlab-web/test/clips/labels.json build/clips
```
