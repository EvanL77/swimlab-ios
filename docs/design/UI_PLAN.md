# SwimLab iOS: plan to redo the UI for iPhone

> **Design record.** Kept to show how the UI was planned and built; section 12
> logs each phase as it landed.

Status: revision 2, approved 2026-11-27. Phases 0 to 6 built; see
section 12 for progress.
Scope: the SwiftUI app in `SwimLab/`. The engine (`Packages/AnalysisEngine`),
extraction and `SwimSession`'s counting logic stay as they are.
`swimlab-web` stays the reference for **counting**, not for **layout**.

Changes since revision 1: live analytics are now the centre of the result
screen; the rate chart is shown by default; review replays automatically and
supports undoing each correction; the clip library is required before release;
landscape gets an optional HUD; background tracking and themes are deferred;
regression tests, error states and device testing are now explicit phases.

## 1. Bottom line

- **The current app is the web page, stacked.** `ContentView` is one
  `ScrollView` of web panels. On a 6.1" portrait screen the video scrolls away
  from the numbers and the chart that describe it.
- **The defining feature is the sync.** Video, stroke ticks, live count,
  live rate and the rate chart all follow one playhead, forwards, backwards
  and while scrubbing. The redesign keeps that on one screen without scrolling,
  instead of trading it for a simpler results page.
- **Fix the structure, not the identity.** Pinned edge-to-edge video, native
  navigation and sheets, fewer boxes and labels. Navy surfaces, pool aqua,
  blue = left wrist, orange = right wrist, mono race-clock figures all stay.
- **No engine changes.** Every number on screen comes from what the engine
  already computes (`StrokeSet`, `LiveMetrics`, `RateSeries`, `StrokeFlag`)
  from precomputed stroke times. Playback never reruns pose estimation.
- **Rough size: 14 to 21 focused days** to a release candidate, by the phases
  in section 7, including the library and a device pass. An estimate, not a
  measurement.

## 2. What is wrong on iPhone today

Seen in `docs/screenshots/` (iPhone 17 Pro Simulator) and the code.

| # | Problem | Where | Effect |
|---|---|---|---|
| 1 | One long scroll page. The video scrolls away as soon as you look at a chart. | `ContentView.body` | The live sync, the best part of the app, can't be seen: chart and video are never on screen together (`13-unslop-scrolled.png`). |
| 2 | A landscape clip gets about a quarter of the height, inside a bordered panel with margins. | `PlayerSection.playerWidth` | The swimmer is small. |
| 3 | Timecode HUD and Overlay picker float over the video. | `PlayerSection.videoBox` | They can hide the swimmer's arms. |
| 4 | Review is a wall of 5 to 7 equal-weight buttons (`FlowLayout`). | `ReviewBar` | The answer doesn't stand out from Replay, Done or Add stroke (`03-review-question.png`). |
| 5 | Two-step start: Choose video, then Analyze. | `ContentView.header` | An extra tap and a useless in-between state. |
| 6 | The header spends ~150 pt on title, tagline and file name. | `ContentView.header` | Pushes the result below the fold. |
| 7 | Instructions and legends in text: "Tap the chart to jump", "Use the pencil to check". | `RateSection`, `TrackingSection` | Reads like a web page. |
| 8 | Developer detail in the main flow: MediaPipe, frame counts, rhythm strength, Export landmarks.json. | `TrackingSection` | Crowds out what a swimmer wants. |
| 9 | Custom web buttons and bordered panels everywhere; no navigation bar, toolbar, sheets or menus. | `Theme.swift` | Doesn't feel like an iPhone app. |
| 10 | Portrait only; no slow motion; nothing is saved between launches. | project settings, `PlaybackController`, `SwimSession` | Comparable apps all offer landscape, slow-mo and a clip list. |

## 3. What comparable apps do

| App | What it is | Pattern worth taking |
|---|---|---|
| Hudl Technique / Coach's Eye | Coach video review (Hudl now points users to OnForm) | Video fills the screen; thumb-operated scrubbing; slow motion; tools below the video, not on it. |
| OnForm | Paid coach video platform | Library of clips as home; player with a bottom toolbar. Reviews complain about the subscription push. |
| Swim Coach Plus HD | Swim-specific video app (iPad) | Stroke rate and speed computed from the video, shown next to the clip. |
| Cadence Coach, Swim Coach Tools | Tap-along stroke-rate tools | One big rate number, readable on deck. |
| SwimPulse, Swim Smooth | Watch-based swim analytics | Headline metrics, then a stroke-rate chart. |
| MotionCoach, KinetiQ, Form Analyzer, Stride | AI pose apps (general sports) | Skeleton overlay as a toolbar toggle; share sheet for export. |
| Apple Photos, Apple Fitness, TV sports graphics | Platform and broadcast references | Filmstrip scrubber under the video; a big live figure with small secondary figures; compact on-video score bug in landscape. |

None of them count strokes automatically while the video plays and ask only
about the doubtful spots. That, plus the live sync, is what the result screen
is built around.

## 4. Definitions: strokes and cycles

The UI must use these words consistently. They match the engine and the web.

- **Stroke** = one arm's hand entry. Freestyle and backstroke take two strokes
  per cycle. The count, the timeline ticks and the Strokes list are strokes.
- **Cycle** = both arms, two strokes (`StrokeAnalysisResult.cycleCount`).
- **Stroke rate** = strokes per minute (`/min`). Shown everywhere as
  "strokes/min" on first use, "/min" after.
- **Cycle regime.** When only one arm is tracked cleanly, each detected event
  is a whole cycle and counts as two strokes; the second stroke's time is
  estimated. The UI shows those estimated ticks hollow, and the Strokes list
  marks them "estimated", so the count never silently looks more certain than
  it is.

Open question: many swim coaches quote rate in cycles per minute. See
decision 2.

## 5. The new design

### 5.1 Flow

```
Home (library) ──choose video──▶ Tracking ──▶ Result ──rotate──▶ Full-screen player
 │                                  │            │
 │                              (cancel →        ├─ Review (bottom sheet)
 │                               back to Home)   ├─ Tracking details (sheet)
 └─ Filming guide (sheet)                        └─ ⋯ menu: Overlay, Rename, Share,
                                                    Undo all, Re-analyze, Export
```

- **Home.** Before phase 6: empty state with "Choose swim video" (Photos
  picker; Files in a menu) and "How to film". From phase 6: the clip library
  (5.6) above the same button.
- **Choosing a video starts tracking.** No Analyze button. Re-analyze lives in
  the ⋯ menu.
- **Tracking screen.** First frame as a still, progress bar, "Frame 120 of
  277", Cancel. Leaving the app pauses tracking, as today.

### 5.2 Result screen (portrait)

Priority from top to bottom, as requested:

```
┌──────────────────────────────┐
│ ‹ Clips      ben.MOV     ◐ ⋯ │  nav bar; ◐ = tracking quality dot
├──────────────────────────────┤
│                              │
│   1. VIDEO, edge to edge     │  pinned
│                              │
├──────────────────────────────┤
│ 2. ▶ ‹ › 0:07.5  0.5×        │  controls
│    |‖|‖|‖|‖|‖|  ticks        │  timeline: auto ticks, flags amber,
├──────────────────────────────┤           edits aqua, estimated hollow
│ 3. 39 /min        4 of 6     │  LIVE: rate · stroke count
│    avg 33/min · last 1.53 s · 0:06.4    LIVE secondary
├──────────────────────────────┤
│ 4. ● 1 stroke to check    ›  │  only when there are open flags
├──────────────────────────────┤
│ 5. [ Stroke rate | Strokes ] │  segmented, Stroke rate default
│    ╭─╮  ╭──●──╮   rate chart │  playhead + highlighted current point
│ ───╯ ╰──╯     ╰──            │
│    Clip: avg 33 · 31–46 · 30%│  CLIP statistics, muted
└──────────────────────────────┘
   video, 2, 3 and 4 never scroll; section 5 scrolls if it must
```

- **Video, pinned, edge to edge.** No border or margins; nothing on the video
  but a small clock while playing. Overlay (Off / Arms / Full pose) moves to a
  toolbar button and the ⋯ menu. Tall (portrait) clips are capped at 45% of
  the screen height and centred on black, so sections 2 to 4 always fit.
- **Controls and timeline.** Play/pause, frame step, clock, speed cycling 1x /
  0.5x / 0.25x, and the stroke-marked timeline (`TimelineBar`, reworked).
  Drag to scrub; a light `sensoryFeedback(.selection)` as the playhead crosses
  each stroke.
- **Live analytics** (the core of the screen):
  - Primary, large mono: **current stroke rate** (`LiveMetrics.rateSpm`, the
    rate over the last three strokes, as on the web) and **live stroke count**
    "4 of 6" (`LiveMetrics.strokeCount` of the clip total).
  - Secondary, small: **average rate** to this point, **last stroke interval**
    (time between the two most recent strokes before the playhead), **swim
    time** (`LiveMetrics.swimTimeS`).
  - All values are a pure function of the playhead time and the current
    `StrokeSet`, so they are right when playing, paused, scrubbing backward or
    jumping from the chart.
  - Animation: `contentTransition(.numericText())` on the count and rate when
    they change (once per stroke); a brief aqua flash on the count. The swim
    clock is not animated. Nothing animates while scrubbing faster than a
    stroke per frame.
  - Before the swim starts the figures show dashes; after it ends they show
    the final values with a small "Final" tag (`LiveMetrics.final`).
- **Live versus clip.** Live figures are white and sit directly under the
  timeline. Whole-clip statistics (average, range, variation, start-to-finish
  fade) sit under the chart, muted, behind a "Clip" label. Same unit styling,
  different place and weight; no figure appears in both without its label.
- **Review notification.** One row, amber dot, "1 stroke to check". Tapping
  it opens review (5.3). Hidden when there is nothing open; after review it
  becomes "Reviewed · 2 corrections" in grey, which also opens review to
  undo.
- **Stroke rate tab (default).** The rate chart (Swift Charts) with the moving
  playhead (`ChartPlayhead`), the current point enlarged and labelled, and
  drag-to-seek (`chartXSelection`). Clip statistics underneath.
- **Strokes tab.** Every stroke with time, interval and source (auto,
  estimated, added, kept after review); tap to seek. This is where manual add
  and remove live (toolbar `+` / `−` at the playhead while this tab shows).
- **Tracking quality.** A dot in the nav bar (green good / amber patchy / red
  poor) with the verdict as its accessibility label. Tapping it opens the
  Tracking details sheet: wrist chart, pose and wrist figures, rhythm
  strength, frames and fps, Export landmarks.json. When tracking is poor, a
  one-line warning also appears in the review row position.

Fits on screen: on a 6.1" iPhone (844 pt tall), status and nav bar ≈ 100,
16:9 video at 390 wide ≈ 220, controls and timeline ≈ 80, live metrics ≈ 90,
review row ≈ 44, segmented control ≈ 40, leaving ≈ 230 pt for the chart above
the home indicator. To be checked in phase 3 on the smallest supported phone.

### 5.3 Review sheet

Opening review seeks to the first open flag and plays the flagged segment
(flag start − 0.5 s to end + 0.5 s) at 0.25x, looping, overlay set to Arms.
The sheet stays at a small detent so the swimmer is visible above it.

```
 Stroke 4 · 0:07.5            1 of 2   ‹ ›
 Two strokes very close together.
 ┌──────────────────┐ ┌──────────────────┐
 │  There are two   │ │  It's only one   │
 └──────────────────┘ └──────────────────┘
          Skip        ↻ 1× / 0.25×
```

- Answers are written as statements about what the swimmer did, not as edit
  commands ("It's only one" rather than "Remove one"). Wording per flag kind
  lives in `Copy.swift`.
- Answering applies the correction at once: ticks, live figures, chart and
  clip statistics all update in the same frame, then the sheet moves to the
  next flag and replays it. After the last one the sheet shows a summary and
  closes.
- Touching the scrubber or the video stops the auto-replay; the sheet stays.
- **Undo per correction.** Each answer and each manual add or remove is one
  entry in an edit history. The sheet's summary and the Strokes list show
  each correction with an Undo button; ⋯ › Undo all stays.
- **Auto versus reviewed.** Timeline ticks and Strokes rows show the source:
  auto (white), estimated (hollow), added by you (aqua), kept after review
  (white with a check). The count reads "6 strokes · reviewed" once every flag
  is answered, "6 strokes · 1 unchecked" while some are open.

### 5.4 Full-screen landscape player

Rotating the phone, or the full-screen button, shows the video full screen
with controls and timeline that fade after 3 s, as in Photos. An optional HUD,
top-left, shows current rate and live count in a small translucent pill (two
figures, no labels beyond units). A HUD button toggles it; the choice is
remembered. The review sheet works here too, as a side panel.

### 5.5 Visual system

- Native navigation bar, toolbar, `Menu`, sheets, `.borderedProminent` and
  `.bordered` buttons tinted aqua, replacing `ControlButtonStyle` for most
  actions.
- Drop the bordered `Panel` around every section; use spacing and hairline
  dividers. Cards only in sheets.
- No instructional text where behaviour is obvious; legends only on the
  Tracking details chart.
- Mono figures for every number; Dynamic Type tested at the three largest
  sizes.
- Dark theme only for now (decision 5).

### 5.6 Clip library (phase 6)

- Home lists saved analyses: thumbnail, name, date, count, average rate,
  review state. Tap to reopen instantly, without tracking.
- Rename (context menu or tap the title in the result screen), delete (swipe,
  with confirmation), nothing else. No accounts, sync, athletes or teams.
- Storage: one folder per clip in Application Support: the video copy,
  `landmarks.json` (the existing exporter format), `edits.json` (the edit
  history), `meta.json` (name, dates, engine version, saved count). Plain
  `Codable` files, no SwiftData: easy to inspect, test and migrate.
- On open, the engine reruns on the saved landmarks and edits (milliseconds,
  deterministic). If the engine version changed and the count differs from the
  saved one, the result shows "Recounted with a newer version" rather than
  changing silently.
- Every analysis is saved automatically when tracking finishes; edits save as
  they are made.

## 6. Error and edge states

| State | What the user sees |
|---|---|
| Video won't load or isn't a video | Home stays; inline error with the file name and "Choose another" (exists as `loadFailure`). |
| Tracking cancelled | Back to Home; nothing saved; no error. |
| Tracking failed | Tracking screen shows the error and "Try again" / "Choose another". |
| No swimmer found or too few strokes | Result screen with the video and a plain message instead of metrics; filming guide link. Saved so it can be watched. |
| Poor tracking | Full result, red quality dot, one-line warning ("Tracking was patchy; the count may be off") above the tabs. |
| Very short or very long clip | Same flows; check timeline and chart readability at both ends in phase 7. |
| Storage full when saving | Analysis still shown; "Couldn't save this clip" with the reason. |

## 7. Phases

Each phase ends with Simulator screenshots in `docs/screenshots/` on the
smallest supported iPhone and a Pro Max, one at the largest Dynamic Type
size, and the regression tests passing.

| Phase | Days | Work | Acceptance criteria |
|---|---|---|---|
| 0. Guardrails | 1 | App-level regression tests (below); baseline screenshots; first timing of tracking on a physical iPhone. | Tests pass on the current UI; device timing recorded in the README. |
| 1. Structure | 2–3 | `NavigationStack`; Home / Tracking / Result split; auto-start on import; pinned edge-to-edge video; ⋯ menu; error states from section 6. | Each error state reachable and shown as in section 6. Cancel returns Home. |
| 2. Player | 1–2 | Controls and timeline under the video; speed; haptics; frame step; nothing over the video; tick styles for auto/estimated/edited. | A flagged spot can be found and played at 0.25x one-handed. |
| 3. Live analytics | 2–3 | Live metric block; clip statistics; Stroke rate tab default with playhead, highlighted current point, drag-to-seek; quality dot. | Video, timeline, live metrics and chart visible together without scrolling on the smallest phone with a 16:9 clip. Scrubbing backward gives the same figures as playing forward to that time (unit test). No dropped frames during playback in Instruments. |
| 4. Review | 2–3 | Review sheet with auto-seek, slow-mo loop, statement answers; edit history with per-correction undo; auto vs reviewed marking; Strokes tab with add/remove. | Every flag answerable in one tap after opening review. Undoing any single correction restores exactly the prior count, ticks and chart (unit test). |
| 5. Landscape and polish | 2 | Full-screen player with HUD toggle; Tracking details sheet; native controls; copy pass; VoiceOver labels for live figures. | HUD can be hidden and stays hidden. VoiceOver reads count and rate. |
| 6. Library | 3–4 | Section 5.6. | Save, reopen, rename, delete work across app restarts; reopened clip shows the same count, edits and review state with no tracking. |
| 7. Device pass | 1–2 | Physical iPhone: tracking time, playback smoothness with live updates, readability on a pool deck in daylight, a few swimmers trying it unprompted. | Findings written up; fixes or new decisions listed before release. |

### Regression tests

- **Engine:** the existing `WebGoldenTests` and evaluation clips, unchanged.
  Any count change fails the build.
- **App layer (new, `SwimLabTests`):** for each golden fixture, load it into
  `SwimSession` without the UI and check that the numbers the views read
  (count, rate series, live metrics at a set of times, flags) equal the
  engine's. Scripted edits: answer, undo one, undo all, compare with the
  golden edit cases.
- **Persistence:** save and reload every fixture; count, edits and flags
  identical.
- **Live metrics:** for random playhead times, the value after seeking equals
  the value after playing to that time.

## 8. Files

| Change | Files |
|---|---|
| Split the screen | `ContentView.swift` → `HomeView.swift`, `TrackingView.swift`, `ResultView.swift`; `NavigationStack` in `SwimLabApp.swift` |
| Pinned player, overlay in toolbar | `PlayerSection.swift`, `PoseOverlay.swift` |
| Controls, timeline, speed, haptics, tick styles | `TimelineBar.swift`, `PlaybackController.swift` (`rate`, segment loop) |
| Live analytics | `StatsReadout` in `PlayerSection.swift` → `LiveMetricsView.swift`; last interval and running average derived in the app from `StrokeSet.strokeTimesMS` |
| Rate chart default, clip statistics | `RateSection.swift`, `ChartPlayhead.swift` |
| Strokes tab | new `StrokeList.swift` |
| Tracking dot and details sheet | `TrackingSection.swift` → `TrackingDetailsSheet.swift`; `LandmarkJSONExporter.swift` |
| Review sheet | `ReviewBar.swift` → `ReviewSheet.swift`; `FlowLayout` goes; answer wording in `Copy.swift` |
| Edit history and undo per correction | `SwimSession.swift` (replace the added/removed sets with an ordered list of corrections; the engine's `editStrokes` is still called with the sets derived from it) |
| Error states | `SwimSession.swift`, `HomeView.swift`, `TrackingView.swift` |
| Native controls, fewer panels | `Theme.swift` |
| Landscape and HUD | project settings (landscape for the full-screen view only), new `FullScreenPlayer.swift` |
| Library | new `ClipStore.swift` (folders and `Codable` files), `ClipLibraryView.swift` |
| Tests | `SwimLabTests/` (app layer, persistence, live metrics) |

`SwimSession` stays the single owner of screen state for the open clip;
`ClipStore` owns what is on disk.

## 9. Tradeoffs and conflicts

1. **Chart visible by default versus screen height.** Pinned video, controls,
   live metrics and the review row leave about 230 pt for the chart on a 6.1"
   phone with a 16:9 clip, less on smaller phones and with portrait clips.
   The plan caps tall video at 45% height and lets only the tab area scroll.
   If that is too tight on the smallest phone, the chart shrinks before the
   live metrics do.
2. **"Last stroke interval" is not what the web shows.** The web's live
   interval is the mean of the last three intervals (`LiveMetrics.strokeIntervalS`).
   A single last interval is jumpier and, in cycle regime, depends on an
   estimated stroke time. Computing it in the app needs no engine change but
   means iOS shows a figure the web does not. Decision 3.
3. **Live rate is the last three strokes, not instantaneous.** It lags a real
   tempo change by about two strokes. Making it more instant would be an
   engine change, to be tried in `swimlab-web` first. Not in this plan.
4. **Animation versus readability while scrubbing.** Numeric transitions look
   good at playback speed and blur during fast scrubbing; they are switched
   off while the scrubber is being dragged.
5. **Auto slow-motion replay versus control.** Automatic seeking and looping
   is effortless until the user wants to look elsewhere. Any touch on the
   video or scrubber stops it.
6. **Per-correction undo changes edit storage.** Today edits are two sets
   (added, removed). An ordered history is needed for single undo and for
   showing reviewed versus auto. The engine call stays the same, but the
   saved format in the library is the history, so it should be settled before
   phase 6.
7. **Library recount on open.** Recomputing from landmarks keeps one source
   of truth but means an engine update can change a saved count. The plan
   shows that rather than hiding it; the alternative (store final results,
   never recount) freezes old bugs.
8. **Storage.** Saved clips keep a full video copy; a few minutes of 4K is
   hundreds of MB. The library should show each clip's size. Trimming or
   compressing is out of scope.
9. **iOS port no longer mirrors the web layout.** `PLAN.md` treated the web as
   the source of truth for everything; this plan limits that to counting.

## 10. Deferred

- Background tracking (`BGContinuedProcessingTask`, iOS 26): only if phase 0
  or 7 shows tracking regularly takes long enough that people leave the app.
- Light or outdoor theme: only if the phase 7 daylight test shows the dark
  theme is hard to read on deck.
- Compare two clips side by side, sharing results as an image, Apple Watch,
  accounts, sync, athlete profiles, teams.

## 11. Decisions needed

1. **Let the iOS layout diverge from the web** (counting stays identical).
   Recommendation: yes.
2. **Rate unit:** strokes/min only, or also cycles/min (or seconds per cycle)
   for coaches? Recommendation: strokes/min everywhere, cycle time in the
   Strokes tab and Tracking details only.
3. **Last stroke interval:** single last interval, as asked, or the web's mean
   of the last three? Recommendation: show the single last interval, label it
   "last", and keep the three-stroke mean behind the current rate.
4. **Library storage format:** plain folders and `Codable` files (recommended)
   or SwiftData.
5. **Smallest supported iPhone** for the "fits without scrolling" criterion.
   Recommendation: the smallest phone iOS 17 still supports in the Simulator
   list, with a 16:9 clip.

## Sources

- [Swim Coach Plus HD](https://apps.apple.com/app/id431583002)
- [Onform: Video Analysis App](https://apps.apple.com/us/app/id1490334045) and [reviews](https://justuseapp.com/en/app/1490334045/onform-video-analysis-app/reviews)
- [Hudl Technique support](https://twww.hudl.com/support/technique), [Moving to OnForm from Hudl Technique](https://glennpaulley.ca/curling/2021/08/24/moving-to-onform-from-hudl-technique/), [Coach's Eye alternatives](https://coachway.io/articles/coachs-eye-alternatives/)
- [SwimPulse](https://apps.apple.com/us/app/id1415525976?l=en-us), [Swim Smooth](https://apps.apple.com/us/app/swim-smooth/id1516271521)
- [Cadence Coach](https://apps.apple.com/gr/app/cadence-coach/id1262128524?l=el), [Swim Coach Tools](https://apps.apple.com/us/app/id6775701429)
- [MotionCoach](https://apps.apple.com/app/id6759362075), [KinetiQ](https://apps.apple.com/us/app/id6759337768), [Stride](https://apps.apple.com/app/id6738590011), [Form Analyzer](https://apps.apple.com/am/app/form-analyzer/id6747382314)

## 12. Progress

**Phase 0 (2026-11-27).** `SwimLabTests/SessionRegressionTests.swift`
(30 cases), baseline screenshots in `docs/screenshots/baseline/`. Still open:
tracking time on a physical iPhone.

**Phase 1 (2026-11-27).** `RootView` (navigation) and `HomeView`,
`TrackingView`, `ResultView`; `ContentView` is gone and `PlayerSection` is now
the pinned, edge-to-edge `VideoStage`. Choosing a video starts tracking. The
overlay picker and the ⋯ menu (Undo all, Track again, Export landmarks, How to
film) are in the navigation bar. Screenshots in `docs/screenshots/phase1/`.

Checked in the Simulator: result on iPhone 17 Pro and SE with the video
pinned while the rest scrolls; tapping a chart seeks the visible video;
Track again shows progress and Cancel returns to the previous result; Cancel
on a new clip returns Home; back to Home keeps the last result one tap away;
an unreadable file returns Home with the error.

Not exercised: the tracking-failed screen and the no-strokes panel (no clip
triggers either), and the Photos and Files pickers (the debug auto-run path
skips them).

Differences from section 5 for phase 1:
- Until the library exists (phase 6), Home shows the last result as one row,
  so a back swipe does not lose an analysis that took a minute to track.
- Track again keeps the current result until the new run finishes.
- The clock and play button still sit on the video; they move under it in
  phase 2. The stats, review bar and charts are unchanged below it.

**Phase 2 (2026-11-27).** `PlayerControls` under the video: play/pause,
clock, frame back and forward, and speed (1x, 0.5x, 0.25x via
`PlaybackController.speed`), with the stroke timeline beneath. Nothing is
drawn over the video any more; tap plays and pauses, a sideways swipe jogs
one frame per 8 points. The timeline left the review bar. Ticks show the
source: solid (counted), hollow (estimated second stroke of a cycle), aqua
(added), amber (to check). A selection haptic fires as a scrub crosses a
stroke. The control row stops growing past xxLarge text. Screenshots in
`docs/screenshots/phase2/`.

Checked in the Simulator: set 0.25x, scrubbed to the amber tick and played
one-handed (one second of clip took about four); live figures followed;
tapping the video paused; an 80-point swipe moved back 10 frames. Haptics
cannot be felt in the Simulator and are not verified.

Not in phase 2: the segment loop for review moves to phase 4, where it is
used. The "kept after review" tick style also waits for phase 4's edit
history.

**Phase 3 (2026-11-28).** The live block (`LiveMetricsView`) is pinned under
the timeline: current rate and count ("6 of 14") large, with the running
average, last interval and swim time beneath, and a "Final" tag once the
swim is over. All of it comes from `LiveFigures.at(timeMS:strokes:)`, a pure
function over the engine's `LiveMetrics` and stroke times. The count and rate
roll with `numericText` and the count flashes aqua as a stroke lands, only
while playing. Below it, Stroke rate (default) and Strokes tabs. The rate chart
gets a playhead, the current point enlarged, tap and drag to seek
(`chartXSelection`, which leaves vertical scrolling alone), and the whole-clip
statistics underneath under a "Whole clip" label. The chart's height is
whatever is left on screen, so on an iPhone SE the video, timeline, live
figures and chart all show without scrolling. The Strokes tab lists every
stroke with time, interval and source; tap to seek; the reached row is marked.
The tracking dot (green good, amber weak rhythm, red patchy) opens a Tracking
sheet holding the wrist chart and Export; poor tracking also shows a one-line
warning above the tabs. Tests: `LiveFiguresTests` (scrubbing backward matches
playing forward at 60 Hz for 25 seeded times per clip; figures against the
engine; current chart point; dot against the engine's warning). Screenshots in
`docs/screenshots/phase3/`.

Choices and leftovers:
- The highlighted chart point has no number on it. The line is the engine's
  per-cycle series and the live rate is the last three stroke intervals; in
  cycle regime they differ (ben.MOV at 0:08.9: live 111, point about 90).
  Labelling the point would put two different rates side by side.
- At the end of the swim, "avg" switches to the clip's average (the engine's
  median-based rate), so it never disagrees with "Whole clip". Before that it
  is the mean of the intervals so far, gaps excluded.
- The review card now sits below the tabs until phase 4 turns it into the
  one-line row above them. The Tracking sheet is the existing section in a
  sheet; its polish (crowded stroke labels on the wrist chart) is phase 5.
- Not measured: dropped frames in Instruments, and haptics. Both need the
  device pass.

**Phase 4 (2026-11-28).** Corrections are an ordered history
(`Correction`, `SwimSession.history`): each review answer and each manual add
or remove is one entry, and the added, removed and dismissed lists the engine
and the flag filter take are added up from it (`Correction.totals`). Undoing
one entry leaves it out and re-derives; ⋯ › Undo all clears the history. The
old edit mode is gone: only opening review or the explicit add and remove
buttons change the count.

Review is a short sheet (`ReviewSheet`) opened from the "N to check" button
beside the tabs. It goes to the first spot, loops it at 0.25x with the arms
drawn (`PlaybackController.loop`), and offers two statement answers ("There
are two" / "It's only one", "It's a stroke" / "It's not a stroke", "One was
missed" / "None were missed"). An answer applies at once and the next spot
starts looping; ‹ › and Skip move between spots. Scrubbing, stepping or
tapping the video stops the loop and leaves the sheet; Replay restarts it.
With everything answered, the sheet lists the corrections, each with Undo.
Closing review puts the speed and overlay back. The button turns into
"Reviewed", and the count's caption reads "Strokes · 1 unchecked" or
"Strokes · reviewed". Strokes kept after review draw as a bright tick with a
dot and read "Kept" in the list. The Strokes tab has "Add at 0:07.9" and
"Remove 0:08.2" at the playhead, and the corrections with Undo under the
list. Estimated strokes now come from the original analysis, because the
engine's corrected set no longer marks them and they turned into plain ticks
after the first correction.

Tests: `CorrectionHistoryTests`:
- undoing the latest correction, again and again, restores each earlier
  screen exactly (strokes, rate series, flags, tick sources, review status);
- undoing any single correction equals the engine's result for the history
  without it;
- the review status follows the answers;
- the totals arithmetic.

The review regression test now opens review directly. The "viewing mode"
test became "answering without review open changes nothing".

Checked in the Simulator (SE, Pro Max):
- the spot loops at 0.25x;
- "It's only one" makes 12 strokes 11, and Undo restores them;
- "There are two" draws the kept tick;
- Done restores 1x and overlay Off;
- add and undo on the Strokes tab work;
- on the SE the sheet leaves the video, timeline and live figures visible;
- scrubbing stops the loop.

Not checked in the Simulator: a gap answer and moving between several spots
(ben.MOV has one flag; both paths are covered by the tests), and haptics.
Adding a stroke right after another opens a new "close together" flag. That
is the engine's flag rule working as designed.

**Phase 5 (2026-11-28).** `FullScreenPlayer`: turning the phone sideways
turns the result screen into the clip filling the screen. A button at the
end of the control row does the same in portrait (as a full-screen cover,
left by the same button).
- Controls sit on a translucent bar. A tap shows or hides them, and they fade
  3 s after the last touch while playing. A sideways swipe still steps frames
  (`FrameJog`, now shared with the inline video).
- The HUD (`LiveHUD`) is a small pill top-left with the live rate and count.
  Its toggle is remembered in `@AppStorage("showsHUD")`: hidden, it stayed
  hidden after relaunching the app.

Native controls: the custom `ControlButtonStyle` is gone. Review answers, the
Strokes tab's add and remove, and the filming guide use `.bordered` /
`.borderedProminent`.

Copy pass:
- The note under the result now only says how the count was made
  (`Copy.countNote`); the tracking and rhythm warnings live in the line above
  the tabs and the tracking dot, no longer repeated below.
- The rate tab's note is one line about arm cycles.

Tracking sheet: the wrist chart's stroke labels no longer overlap. Flagged
strokes are labelled first, and the rest only where they fit.

VoiceOver: the live block and the HUD read the same summary
(`LiveFigures.spokenSummary`), count first, then rate in words, and the live
block is marked as updating frequently. `voiceOverReadsCountAndRate` checks
it for every clip before, during and after the swim.

Not done: review as a side panel in landscape (the review button is in the
portrait screen, so review happens in portrait for now). Not checked: the
landscape player at the largest text sizes, and on a device.

**Phase 6 (2026-11-28).** Clip library (`ClipStore`, `SwimLab/Library/`).

How clips are stored:
- Each tracked clip is saved when tracking finishes. The video copy is moved
  (not copied) into `Application Support/Clips/<id>/`, beside
  `landmarks.json` (the export format), `edits.json` (the correction
  history, now `Codable`), `meta.json` (name, dates, engine version, saved
  count, rate and review state) and `thumbnail.jpg`.
- Every correction and undo saves the history at once. Track again on a saved
  clip replaces its landmarks and clears its corrections.
- `PickedVideo.deleteCopy` no longer touches a video inside the library.

Using the library:
- Home lists saved clips, newest first: still, name, count, rate, date, size
  on this iPhone, and "N to check" or "Reviewed" (the date drops the time to fit the SE). The introduction text shows only while the
  library is empty.
- Tapping a clip reopens it without tracking. The engine runs again on the
  saved landmarks and the saved history is applied.
- Swipe or long-press to rename or delete; delete asks first. The result
  screen's ⋯ menu also has Rename.
- If a reopened clip counts differently from its saved count, the result says
  so ("Recounted with a newer version: 12 when saved, 11 now") instead of
  changing silently. It shows once, then the new count is saved.
- If saving fails, the result is still shown with "Couldn't save this clip"
  and the reason, and stays reachable from Home.

Tests: `ClipLibraryTests`:
- every golden clip is saved with corrections, re-read by a new store, and
  reopened by a new session (as after a restart). The count, strokes, rate,
  flags, history, kept and estimated ticks, review state and frames are
  identical, with no tracking. An undo after reopening is saved too.
- rename and delete last;
- a changed count is shown;
- a failed save still shows the result and leaves the video in place.

Checked in the Simulator (SE): two clips tracked and listed with stills;
reopened ben.MOV instantly; answered its flag (14 to 13); after restarting the
app the list read "13 strokes · Reviewed"; renamed evan2.MOV, and the name
lasted a restart; deleted it after the confirmation, and its folder was gone.

Not done: reopening runs the engine on the main thread. That is fine for these
clips; long clips are to be timed in phase 7.
