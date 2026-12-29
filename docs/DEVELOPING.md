# Developing FlatScan

## Where things stand

Phase 0, the feasibility spike, is complete: the decision is to go on with
modelling the page from depth and photo evidence and rendering it flat. The app
scans, flattens, reads and builds documents. [PLAN.md](PLAN.md) says what is on, what is off and what is open;
[HISTORY.md](HISTORY.md) says what was tried. Keep PLAN.md current as work
lands and short; finished stories go in HISTORY.md.

## Repo layout

| Path | Contents |
|------|----------|
| `App/` | `FlatScanCapture`, the iPhone scanner. `project.yml` defines the Xcode project. |
| `Packages/FlattenKit/` | Pure Swift package: the math, and a tool that analyses captures. See its [README](../Packages/FlattenKit/README.md). |
| `docs/` | Spec, plan, history, and the [capture format](CAPTURE_FORMAT.md). |
| `infra/` | CloudFormation template for the bucket that test captures are uploaded to. |
| `tools/` | The evaluation loop, scorers and judge (see [EVAL_LOOP.md](EVAL_LOOP.md)). Evaluation only. |
| `.github/` | The workflows: CI, App screens, TestFlight, Bisect, Late record and Auto-merge. |

## What you need

- A Mac with Xcode 16 or later. Uploading to TestFlight needs Xcode 26 or
  later; CI does that.
- XcodeGen: `brew install xcodegen`.
- An iPhone with LiDAR (12 Pro or later) on iOS 17 or later.
- A free Apple account is enough for signing. The app expires after 7 days;
  reinstall it.

The simulator has no camera and no depth sensor. It can show the screens,
and in a Debug build it can play a made-up scanning session through the
app's own scan code; see [Screens in the simulator](#screens-in-the-simulator)
and [Simulated captures](#simulated-captures).

## Build and run the capture app

The `.xcodeproj` is generated and never committed. To change the project, edit
`App/project.yml` and generate again.

```bash
cd App
xcodegen
open FlatScanCapture.xcodeproj
```

In Xcode, select the `FlatScanCapture` target, open Signing & Capabilities,
and choose your team. Pick your phone as the run destination and press Run.
Trust the developer certificate on the phone if it asks.

To check that the app compiles, without signing (this is what CI does):

```bash
cd App
xcodebuild -project FlatScanCapture.xcodeproj -scheme FlatScanCapture \
  -destination 'generic/platform=iOS' -configuration Debug \
  CODE_SIGNING_ALLOWED=NO build
```

The app depends on the local FlattenKit package (`Packages/FlattenKit`),
declared under `packages` in `App/project.yml`, and runs it on each capture.
A change to FlattenKit's public names can break the app build.

[App/README.md](../App/README.md) explains the screen and the two modes.

## Screens in the simulator

The **App screens** workflow (`.github/workflows/app-screens.yml`) runs the
app in an iPhone simulator. The release train calls it on the commit it is about
to send, on two Macs side by side, each with half of the tests; a last job puts their
results together. Pull requests do not run it, as it takes 30 to 40 minutes; CI only
checks that the tests compile. To run it on a branch, start it by hand (Actions,
App screens, Run workflow, and pick the branch), as you should for a change that
moves controls or touches scanning. A UI test
(`App/FlatScanCaptureUITests`) tours the screens at the default text size and
at Accessibility XL, and takes a screenshot of each: the scan screen in Scan
and Manual modes, Settings, Documents, a document, a page, its look menu, its
text, the rest of the document (the Look choices and the Save section) and
the Save PDF picker, and scrolls to the foot of Settings. It also checks
that Done, Documents and the Scan/Manual switch are there, can be pressed,
and are one line high; that the bottom row's controls, Settings' rows and
the page's buttons are whole (not shrunk or cut to "…"), on screen and clear
of each other; and that the instruction does not cover the Details button.

The tour runs again with the simulator turned sideways, at both text sizes
(`land-NN-…` and `land-axl-NN-…`): the scan screen with the same checks, plus
that the controls stand in the column on the trailing side with the shutter
in its middle and the flashlight, Details and the instruction on the picture
clear of them; Manual mode; Documents; the sample document; and its first
page, whose Rescan and Delete are whole and apart and whose picture choice
sits beside the picture.

At the accessibility text sizes the app lays some rows out another way
(`dynamicTypeSize.isAccessibilitySize`, or `ViewThatFits` to stack a row
that does not fit): Documents, Captures and Done beside the shutter become
symbols with the words as their spoken labels, and Settings opens full
height. Keep that in mind when adding a control to a row.

To see the screenshots: open the run under Actions (App screens, or TestFlight
for the train's own) and download the `app-screens` artifact at the foot of its
summary page. A build that was sent has them attached to its GitHub Release. It is a zip of PNGs named
`default-01-scan.png`, `axl-01-scan.png` and so on, kept 14 days.

A failed test stops the build. Each test may be run a second time, because the
hosted machine is sometimes starved; one that needed it is named in the run's
summary and in the release's report, with what the first try said. The run also
fails if a test in the sources left no result.

The tour's waits end as soon as the screen or control is there, and give up
after 30 s: they are patience, not checks of speed. The limit that checks the
app is the 9 s from "Hold still to scan" to the page, in the simulated scan.

In the simulator the app runs no AR session and shows a grey placeholder
where the camera picture goes (`#if targetEnvironment(simulator)`). The launch
argument `-uiScreens`, read only in Debug simulator builds
(`UIScreensSample.swift`), gives it a made-up two-page document with a drawn
page and invented text. Nothing of this is built for a phone.

With `-uiScreensSplitting` as well, the sample's book starts whole as page 2, and
once the UI test asks, each swipe between the pages cuts it into its two pages or
joins them again, 25 times, from 0 to 0.32 s after the finger starts
(`testPagesSplitWhileSwiping`): a page may come or go while another slides.

`ButtonsUITests` presses the buttons, and checks each by what it brings about. With
`-uiScreensMore` as well there is a second document, and old scans for "Free up space".
Its base class, `AppUITestCase`, has the waits: use `expect` and `tap`, which wait for a
condition, and no sleeps. The save and share sheets are other programs, whose controls do not always
show themselves to a test on CI. So the app says what it handed them
(`files.save-4-jpg`: four JPEGs, none empty) and takes the sheet down when the test asks
(`simFiles` in `SimCapturePlayer.swift`).

## Simulated captures

In a Debug build in the simulator, the launch argument `-simCapture <script>`
plays a made-up scanning session in place of the camera: a table with a
drawn page on it (white paper, dark bars for lines of print, a layout of its
own for each page), a depth map of the table, the camera's pose, and photos
on request. The frames go through the recorder's own code from the moment
they arrive, as ARKit's do: the page finder (Vision), "Start by itself", the
scan rules, the photos, capture writing and flattening. Only the source
differs (`FrameSource.swift`: `SourceFrame`, `SourceStill`).

Scripts (FlattenKit `SimCapture.swift`, `SimScript`):

- `two-pages`: the camera over the empty table for 6 s, then over page 1 and held
  still; once a scan has ended, held 5 s more; the page turned in place to
  page 2; held. The UI test uses this one.
- `hand-over`: page 1 scanned, then a hand passes over it. No second scan
  should start.
- `swing-away`: page 1 scanned, the camera swung away for 2 s and back. The
  same page is scanned again.
- `open-book`: the camera comes in over an open book, which is then covered for half a
  second; its left page is in view alone for about a second, then both. No scan may start on the one page;
  the whole book is scanned once and cut in two. Used by `SimBookUITests`, as are the two above.
- `too-near`: held nearer to page 1 than a scan may be, so one never becomes good (in the app,
  `SimCapturePlayer.swift`).

To run one by hand: in Xcode, edit the FlatScanCapture scheme, add
`-simCapture two-pages` under Run, Arguments, and run on an iPhone simulator.
It sets Scan mode and "Start by itself" on, and closes any open document.

CI's App screens job runs `SimCaptureUITests`: it lets the session run without
asking the app anything (the app says how far it is by Darwin notifications,
`SimSignal`), then reads the app's own record, checks the cues, that each scan starts by
itself and the second only after the page is turned, that both pages are
flattened, and that the document opens from Documents and Save PDF… opens
the picker. Its screenshots are named `sim-NN-…`; what the screen said,
moment by moment, is printed in the job's log (`sim-log`).

The session runs on the camera's own clock, which moves with the frames, by a
fifteenth of a second at the most for each. A phone gives 30 frames a second; a
busy CI machine at times drew under 8, and a scan, which needs 30 with depth
inside 4 s, ran out of time. Now a slow machine plays the session slowly. The
times in the record are by that clock. `-simFrameRate 6` holds the player to 6
frames a second, to stand for such a machine (`testPageScansOnASlowMachine`).

A second session, `testOnePageScansSideways`, starts with the simulator
turned sideways: the camera view must be 4:3 wide, the outline as drawn must
be the page finder's corners turned as the screen stands (the app keeps each
outline as drawn, with the finder's corners beside it, in a hidden
`simOutlineLog` element). The simulator is turned upright and back as the
camera comes closer, and again every second from one second after "Hold still
to scan" until page 1 has scanned by itself. A scan
the phone turned during (the record notes which way up the screen stood) must
still land its page, and upright at the end the view stands 3:4 again. Like
the two-page session it judges from the app's record, read at the end. In
the simulator the turn from the sensor's picture to the view is written out
(`ViewOrientation.pictureToView`); on a phone it is ARKit's
`displayTransform` for the interface orientation, which this cannot check.

To add a script: add a `SimScript` in `SimCapture.swift` (a list of
`SimSegment`s: a name, a duration, where the camera goes, which page lies on
the table, a hand, and `untilScans` to hold a moment until the app has
finished that many scans) and list it in `SimScript.all`. `SimCaptureTests`
plays each script through `ScanIdle` on Linux, with the outline taken from
the truth; add a check there for what the script should do.
`SimFlattenTests` writes a held scan to a capture folder as the recorder
would (`SimCapture.recorded`) and flattens it as the app does: both drawn
pages must come out Letter size, stacked from every reading, and marked fine.

CI builds the Debug app optimised (`-O`), as the phone's is. Run from Xcode,
flattening is slow: the unoptimised Debug build of FlattenKit took 70 to 100 s a page with the app's preset on Linux
(about 1.5 s optimised), most of it the fine net, and several minutes a
page on CI's simulator. A simulated session therefore flattens with a
lighter preset (100 DPI, no fine net; `Flattener.swift`) and a 240 s limit
in place of the phone's 60 s; the UI test waits up to 300 s for both pages.
The session checks the flow, not the flattening; `SimFlattenTests` checks
both presets on Linux. Each `-simCapture` launch deletes the simulator's
documents and captures first, so the session starts from an empty library.

What it cannot show. The depth is a clean plane with a millimetre of noise,
far cleaner than LiDAR; the picture is drawn without blur, glare, shadow or
lens; a sheet is flat, and the book bends only at its gutter; photos are 1920 × 1440, not 4032 × 3024; the
simulator's Vision is not the phone's: there the page finder uses plain
rectangles (its own fallback on a phone), as document segmentation in the
simulator gave the same band down one side of the view whatever the picture
held. It tests the flow and the rules, not
flattening quality or what a phone's sensors do. The player is compiled only
for Debug simulator builds (`#if DEBUG && targetEnvironment(simulator)`): a
phone, and TestFlight, have no way to fake a scan.

## The release train

Work lands on `main` by pull request and goes out by itself:

1. Open a pull request against `main`. The Auto-merge workflow asks GitHub to
   squash it in once the CI jobs pass. They take under 10 minutes, and are
   all a merge waits for. Label it `hold` to keep it out.
2. Twice an hour the TestFlight workflow looks at `main`. If the app or the kit
   has changed since the last build sent, it takes the newest commit, with every
   merge since then, and runs the slow checks on it: the kit's tests and the
   app's UI tests.
3. If all pass, it sends a build, tags the commit `testflight/N`, N being the
   build number, and publishes the report as a GitHub Release on that tag.
4. If one fails, it sends nothing and marks the commit, so the next look leaves
   it alone. The report in the run's summary names the tests that failed and
   the merges in the batch. **A red train is mended or taken back before other
   work merges.** If two merges or more could be to blame, the workflow Bisect starts
   and names the first bad one (below). After a mend is merged the train goes on by itself. If the
   machine was at fault, start the workflow by hand on `main`.
5. A change merged while a build is under way goes out with the next one.

Merges that change only docs, tools or tests make no build. Build numbers skip:
every look counts, built or not. The report also shows the scores on real scans,
if they were recorded for that kit ([EVAL_LOOP.md](EVAL_LOOP.md), "Recording a
run"); a record that comes later is written into the release's text by the
workflow Late record. No build waits for one. The rules are in `tools/release_train.py`;
what this trades, and what the report holds, in
[VERIFICATION.md](VERIFICATION.md).

**Bisect** goes through the merges between a good commit and a bad one by halves and
runs the failing tests on each it stops at. The answer is in its run's summary; it changes
nothing. By hand: Actions, Bisect, Run workflow, on `main`. Choose `kit` or `app`, and
name the tests that fail, or it runs all of them on each commit: for the app perhaps an hour, not
the ten to fifteen minutes that one or two take. Left empty, "good" is the last build sent and "bad" the newest commit. To
see only which merges it would look through:

```bash
python3 tools/bisect_train.py run --check app --list
```

GitHub takes scheduled workflows from the default branch, not from `main`. While
they differ, a change to `testflight.yml` or `app-screens.yml` counts only once
it is on the default branch too.

The version (`MARKETING_VERSION` in `App/project.yml`) is set by hand. Bump
the second number in any pull request that changes what the person sees or
what a scan comes out as: a new screen or control, a changed hint, a flattening
step turned on. Fixes that only restore intended behaviour, speed-ups with
identical output, tools and docs do not bump it. The build number still counts
by itself. Settings shows both, version and build, at its foot.

One-time settings on GitHub: Settings, General, "Allow auto-merge" is on; a
rule on `main` requires a pull request and the checks `flattenkit-linux`,
`flattenkit-macos`, `capture-app` and `app-unit-tests`. As of 2026-12-22 neither is set, and the
default branch is still a session branch, so the Auto-merge workflow does
nothing (it checks first); merge by hand. The train itself runs: a scheduled
run checks out `main` whatever the default branch is.

## Send a build to TestFlight

For installing without a cable. On GitHub, open Actions, choose TestFlight,
and press Run workflow. Pick `main`: on any other branch the run is a trial,
which makes the checks and the report and sends nothing. "force" builds even if
the app has not changed. A run started while another is under way waits, but the
next half-hourly look takes its place in the queue; if it was cancelled, start
it again. The build appears in the TestFlight app once Apple has
processed it.

The workflow needs three repository secrets: `ASC_KEY_ID`, `ASC_ISSUER_ID`
and `ASC_KEY_P8`, from an App Store Connect API key with the Admin role. The
team ID and bundle ID are in `App/project.yml`. Apple accepts uploads only
from a recent Xcode, so the workflow uses the newest one on the runner.

## Capture a test set

Capture these pages:

- flat
- tri-fold (a letter folded in thirds)
- half-fold
- curled
- wrinkled

For each, try a few distances around
30 to 40 cm. Vary the lighting. The app does not ask for a label: the Mac
session labels each upload from its photos. Pick the paper's size under Paper
when you know it. The default, "auto", leaves the size to the flattener and
records no answer. The app remembers the last choice. The size you pick is the
answer key: it lets us check the measured size, and later train a filter that
decides when to trust the page's shape.

### Two modes: Scan and Manual

A switch above the shutter row, changeable at any time. The screen is the
picture, the instruction, the switch, a "Start by itself" row and the shutter
row (Documents, shutter, Done, a gear). The gear opens the Settings sheet:
"This scan" (paper and a note; in Manual mode also the capture settings,
including Sweep), sharing, test sheets and storage, and in Manual mode
after-capture settings.
Manual mode shows a summary row of the next scan's settings that opens the
same sheet. The result never pops over the camera. Every scan is
kept, flattened and uploaded in both, good or bad; none is thrown away or
retaken for you. The paper and note stay in both.

**Scan** is the scan as a user gets it (`ScanJudge.swift`,
`ARKitRecorder.swift`, `PageFinder.swift`). Tap the shutter once. The scan
runs until it is good, at least 0.8 s and at most 4 s. A second press ends it
early. What the screen shows:

- **The page's outline**, drawn on the page in the camera view. Vision's
  document segmentation finds it about six times a second
  (`VNDetectDocumentSegmentationRequest`; plain rectangles if that fails),
  off the main thread, one picture at a time. It finds any sheet of paper and
  knows nothing of what is printed on it; it is for the screen and the page
  check only and is never handed to the flattener. With no page found, a dim
  dashed frame shows where one goes. "Page outline: on/off" under Details
  turns it off, should it ever sit wrong; the page check then uses depth
  alone.
- **One instruction**, large, at the top, there before the tap: "Point at the
  page", "Move closer", "Move back a little", "Move back to show the whole
  page", "Show the whole page", "Hold still to scan" (with "Start by itself"
  on, and only while a start is coming), "Reading depth…", "Scanned. Turn the
  page, or tap to scan again" (after a scan, until a new page is in view),
  "Hold still, then tap", "Hold still", "Focusing…", "Too fast — hold
  still", "Now move a little to the
  side", "More light", "Tilt to lose the glare". One at a time, each held at
  least 0.7 s. VoiceOver speaks each change. For the first three scans a hint
  sits under it: "Lay the page down, hold the phone above it, keep still."
- **A ring round the shutter that fills while the phone is held still on the
  page** (`ScanSnapshot.progress`, `holding`). It stops and backs off when
  the phone moves, except while the scan has asked for a move to the side.
  The scan is good when every check is met and the ring is full.
- **A clear ending.** Good: a tap, the picture freezes with a green outline
  and a tick, then the result. Out of time: the picture freezes with an amber
  outline and one sentence ("The phone was moving. Hold it still and try
  again."), with **Retake** and **Keep**. Either way the scan is saved,
  flattened and uploaded; Retake only skips its result screen. The choice is
  written to `scan.afterTimeLimit`.
- **"Start by itself when the page is still"** (off unless switched on): a
  whole, still page in view for 0.6 s starts the scan without a tap, once
  the phone has stopped coming closer (the distance fell no more than 8 mm
  in the last 0.5 s), so the hand following "Move closer" does not carry on
  inside 25 cm mid-scan. The same
  page is not scanned twice; take it out of view for a second to arm it
  again. The shutter always works. Manual mode hides the switch (it starts
  scans in Scan mode only).

Why this shape, in Norman's terms. The first design showed the system's
insides: five lights for five checks, and a ring that counted them. The
signifier now sits on the object itself, an outline on the page. There is one
instruction, in plain verbs, and it is there before the tap, so nobody has to
guess that the phone must be still. The ring maps to the one thing the hand
does: hold still and it fills, move and it drains. The state of the system
shows without its internals. The end is unmistakable, and a bad end says what
went wrong and offers the way back.

Behind the instruction the scan still watches five checks. They show by name
under Details, and as labelled lights in Manual mode:

- **Page in view**: the outline is whole (clear of the view's edges) and
  fills 30 % of the view or more, 25–55 cm away. With no outline: the middle
  of the depth map reads well at that distance.
- **Sharp photo**: one photo measured sharp. Each photo's edges are measured
  (below); 2.4 px wide or less counts as sharp, over 3.0 px as soft. Between
  the two, or with too little print to measure, the old estimate decides: the smear worked out from the
  phone's turning and sliding between video frames, the exposure time and
  the distance, 4 px or less.
- **Depth**: 30 frames of good depth with normal tracking.
- **Second view**: two other photos 6 mm or more to the side. Waited for when
  "Sharpen creases" is on, or for 2 s when the page looks bent.
- **Light**: not too dark, no large blown-out patch. After 2 s it no longer
  holds the scan open.

Photos are taken at steady moments, five at most; up to three are taken on a
clock even while the phone moves, so a scan always has some. The page is
flattened from the sharpest photo (`bestStillIndex`), not the first: the one
with the narrowest measured edges when two or more could be measured, else
the one with the least motion. A scan that ends at the time limit or by hand
is saved all the same.

**Measured sharpness** (`ScanMeasure.sharpness`, method `edgeWidth8`). The
motion estimate is a guess about the hand; it cannot see focus, and the
phone's stabiliser makes it too gloomy. So each photo is measured, like
running a fingernail across the print to feel how crisp the edges are. On a
grid of full-resolution patches over the page, every pixel on a strong edge
(brightness changes by 24 of 255 over 8 pixels) compares that change with the
single-pixel steps inside it. A crisp edge makes the change in one step; a
soft one spreads it. The result is the edge's width in photo pixels, the
worse of across and down: 1 is crisp, 8 is the ceiling, lower is sharper. It
does not depend on how dark the print is. A blank page has no strong edges
and gives no number, not a bad one. Photos from ten real scans ran 1.4 to
3.4 px within a single scan, and the first photo was the sharpest in half of
them. It takes about 10 ms a photo, on a side queue.

**Focus, live.** The same measure runs on the video picture five times a
second (`FocusWatch`), beside the best seen on this page. A picture 1.3 times
wider-edged than that best, or a lens that reports it is moving, shows
"Focusing…": the ring neither fills nor drains and no photo is asked for,
for 1.5 s in a scan at most. Autofocus is switched on explicitly. Closer
than 25 cm the instruction is "Move back a little": the lens cannot focus
much nearer. A scan that ran out of time with a still phone but no sharp
photo lists "focus" under `missing` and says so.

**Enough pixels.** Fine print needs about 10 photo pixels to the millimeter
(254 dpi); the page gets focal length ÷ distance, about 9.7 at 30 cm and
11.6 at 25 cm. Under 10, with the page spanning less than 80 % of the view
and the phone more than 28 cm away, the instruction is "Move closer": for
4 s before a scan and 1.5 s into one, then it gives way. Both distance cues
hold on a little past their limits so they do not flicker: "Move back a
little" clears at 27 cm, "Move closer" at 10.5 pixels to the millimeter.
The words on the screen go from one of the two straight to the other only
once the new one has stood 0.4 s. "Move closer" for a page small by area is
not said when the page already spans 80 % of the view one way. While "Move
back a little" stands a scan does not end "good"; one that stays too near
ends at the time limit with `near` under `missing`. From 0.43 the
80 % is of the whole sheet or book, by the widest drawing of its outline in the
last 1.5 s, not of the one drawing followed (STAGES.md). The
aim is a page that fills the view, no nearer than 25 cm: about 300 dpi at
25 cm, 250 at 30, 215 at 35. Each photo records its distance and pixels to
the millimeter. `scan` records the
page's pixels per millimeter and the outline's sides in photo pixels.

**The photos themselves** are the camera's full picture, 4032 × 3024, from
`captureHighResolutionFrame` on the video format ARKit recommends for it,
saved as JPEG at quality 0.9 (0.8 before, about 3.6 MB a photo; now about
half as much again).

**Manual** shows every control. With "End the scan when it is good" off, the
burst is the fixed one, as before, and is flattened from its first photo; the
checks are still watched and recorded, but decide nothing. With it on, the
time limit (2, 4 or 6 s) and "Photos at steady moments only" can be varied.

Each ARKit capture records what happened under `scan` in `capture.json`, and
`motion` on each photo (see `CAPTURE_FORMAT.md`). All the thresholds are
guesses, named in `ScanTuning` and copied into `scan.thresholds`; tune them
from uploads. The settings under Manual ("Sharpen creases", upload
and copy) keep applying in Scan mode.

### Documents (Scan mode)

In Scan mode a scan is a page of a document. Manual mode is the harness as
before: one capture, its result sheet, and it joins no document.

- **Scanning.** A good scan (or one kept after the time limit) joins the open
  document; the first starts one. No result sheet: the camera is ready at
  once. A scan sent back with Retake joins nothing, but is still flattened
  and uploaded.
- **The strip** under the camera shows the pages. A spinner means the page is
  not flattened yet; a dot means it should be checked: red for a clear
  fault, else amber. Opening the page says why. Tap a page for
  the result screen, with Rescan (the next scan replaces that page), Delete
  and Move earlier/later under it.
- **Done** shows the document: name, pages, Look, Save PDF / JPEGs / PNGs /
  text / Markdown through the system's Files picker, Share PDF. Closing that screen ends
  the document. "Add page" (the last row of the pages, and + in the bar)
  reopens it and scans onto the end. Hold a page, or swipe it, for "Add
  page before / after", Retake, Move and Delete; hold and drag to reorder
  (Edit shows handles). After "Add page before / after" the strip says
  where pages are going ("Adding after page 2") and each scan follows the
  last, so a run of scans stays in order. The order shown is the order
  saved and exported.
  Saving or sharing while pages are still being made says "Finishing 2 pages…"
  and goes on by itself when they are done, with Cancel beside it. A page that
  cannot be made does not hold it up: it is left out, and a line says which.
  Leaving the screen ends the wait.
- **Documents** (left of the shutter) lists past documents.
- **Looks.** The document screen has a Look picker: Original (the default),
  Clean (paper to white, ink and colour kept), Grey, B&W (for text). It sets
  every page. Under an open page, the look button sets that page alone; the
  document's footer names pages with a look of their own, and choosing a
  look for the document resets them. Thumbnails, the page view, the PDF, the
  JPEGs and the PNGs show the look; grey looks are written as one grey
  channel. Nothing about looks is asked while scanning; a new
  page takes the document's look.

- **Picture.** Flattened, Plain or Photo on an open page is also how that page
  is saved: thumbnails, the PDF, the JPEGs and the PNGs follow, and a line under
  the picture says so when it is not Flattened. The document keeps the choice
  (`picture` in `document.json`); a rescan or new edges go back to Flattened. The
  text was read on the flattened picture and its lines lie where they are there,
  so a page saved as Plain or Photo goes into the PDF without text (the export
  says which); the text files still hold its text. Looks apply to Flattened and
  Plain; the photo stays as taken. A capture opened from Captures is no page of
  a document: there the choice is only a view.
  A page of a book cut in two offers Flattened, and Photo and Shape of both
  pages (the whole spread's, to look at only: nothing is chosen and Rotate is
  off). Plain and Adjust edges are on the whole spread ("Join pages").
- **Adjust edges**, under an open page: the photo with the page's outline, four
  corners to drag, and a magnified view of the spot. Done makes the page again
  inside that outline, in the background; Reset, then Done, goes back to the
  automatic one. Where no page was found, or none could be made, it is the main
  button at the top. It is not offered once the scan's raw data has been removed
  to save space (Details says so).

How it is built:

| File | Job |
| --- | --- |
| `AdjustEdgesView.swift` | The Adjust edges screen |
| `UserOutlineStore.swift` | The person's outline on disk (`outline_user.json`), and what the screen starts from |
| `ShownPicture.swift` | Which file a page is shown and saved from |
| `DocumentModel.swift` | `ScanDocument`, `DocumentPage`: plain Codable values |
| `DocumentStore.swift` | Disk: `Application Support/Documents/<id>/document.json` and `thumb-<capture>.jpg` |
| `DocumentSession.swift` | What the screens observe; every change is saved at once |
| `FlattenQueue.swift` | One flattening at a time |
| `DocumentExporter.swift` | PDF, JPEGs, PNGs, text and Markdown into the temporary folder |
| `ExportRun.swift` | One saving or sharing: waits for pages still being made, then has the files made |
| `PageLooks.swift` | Looks: names, the cached picture of a page in a look, thumbnails in a look |
| `PageStripView.swift`, `DocumentView.swift`, `LibraryView.swift` | The screens |

Things to know before changing it:

- A page is a capture folder, named in `document.json`. The document holds
  no pictures but thumbnails. A rescanned page keeps the names of the
  captures it replaced in `replaced`; those captures stay on disk and in S3.
- Each capture's `capture.json` gains `document` (id, page index, what it
  replaced), written before flattening so the uploaded zip carries it.
- "Delete from phone once uploaded" now spares every capture that is a page
  of a saved document (`CaptureLibrary.deleteUploaded`). Replaced captures
  and those of deleted documents or pages are purged as before. Deleting a
  capture by hand in Captures still removes it; the page then says its scan
  is gone and export leaves it out.
- `Flattener.run` starts its time limit when called, so `AppModel.flatten`
  goes through `FlattenQueue`, which hands over one job at a time. Only one
  page's full pictures are in memory at once; export also works a page at a
  time.
- Pages still "waiting" at launch are flattened again (`DocumentSession.resume`).
  Nothing runs while the app is in the background.
- A look is a view, never an edit. `flattened.jpg` and the photo are not
  touched; the look's picture is made from `flattened.jpg` by FlattenKit's
  `applyPageLook` (`PageLook.swift`) off the main thread and kept in
  `Library/Caches/PageLooks/`, named after the flattened file's size and
  time, so a turned or redone page makes it again. Original is the flattened
  file itself, byte for byte. Text is read from `flattened.jpg` as before;
  the PDF lays that text over the look's picture (a look moves nothing).
  Black & white sets each pixel against the paper round it (a few noise
  widths under it), keeps areas wider than a stroke that are neither paper
  nor solid ink (photos, colour, highlighter) in grey, and drops lone specks
  of one or two pixels.
- The document's name is the date until the first page's text gives a
  confident first line; a name typed by hand is never replaced.

### Flattening

The app always flattens through a flexible net shaped by the depth and by the
photo's print and edges (`SheetMesh.swift`). On 61 real documents it
straightened the print on 28 and harmed one; it costs under a second on a
desktop.

"Sharpen creases from all photos (experimental, slower)" is off by default. With it on:

- The app reads the capture's other photos and uses the print's shift between
  them to sharpen creases (`ParallaxRelief.swift`). It needs two or more other
  photos and 6 mm or more of phone motion; if not, the result screen's details
  say why the photos were not used. The four extra photos cost about 150 MB of
  memory while it runs. On ordinary mail it makes no clear difference.

Either way:

- A paper picked under Paper holds the page to that size, which steadies a
  curled sheet.
- Once the pictures are saved, the phone reads the print on the flattened one
  with Apple Vision (`TextReader.swift`), and on the plain one to compare. It
  saves `ocr.json` (each line's text, confidence and box, with word counts and
  confidence for both pictures) and `text.txt` (the text in reading order) in
  the capture folder, so they travel in the zip. Reading is skipped when
  flattening has left under 15 s of its minute.
- The page is read more than once, because Vision drops whole legible lines
  at random and which ones changes with the picture's size (on receipts and
  handwriting a reread at nine tenths moved the error by 5–15 points). The
  flattened picture is read at full size and at 0.9×, and the readings are
  merged line by line: the surer reading of a line wins, a line only one
  reading saw is kept, and a line cut differently replaces the pieces it
  covers only if it reads clearly more. `ocr.json` (version 2) lists each
  reading under `passes`, with how many merged lines each gave.
- Small print gets a second look. Vision shrinks a big page before reading
  it, so 4–6 point print is lost on a full page yet reads well when its block
  is handed over alone. Lines under a tenth of an inch high (30 px at 300 dpi)
  are gathered into blocks, each block is cut out with one line's margin and
  read by itself, and its lines are merged by the same rules (`pass` 2). At
  most six blocks and six seconds. `ocr.json` (version 3) records the blocks
  and how many lines they gave under `smallPrint`.
- Skipped lines are read back. Vision now and then skips a whole clean
  line, and reading the same picture again does not bring it back; reading
  the line's own strip does. `LineRecovery.swift` (pixels and boxes only, no
  Vision, builds on Linux) finds ink that no line covers: darker than its
  surroundings, ruled lines removed, each read line masked along its own
  corners with a margin, then letter-sized pieces grouped by baseline (four
  or more, spanning four line heights). Each row is cut across the whole
  column of print with a line height of margin, bordered in the paper's own
  colour, and read alone; a row that gives nothing is read once more at
  1.5×. A reading is added (`pass` 3) only if it has three letters or
  digits, is not already in the text, has no letters from outside ASCII and
  no "|", and holds an English word or mostly digits. At most twelve rows
  and three seconds. `ocr.json` (version 4) records the search under
  `missingLines`, and each line's own `corners`.
- The way up is picked by a quick look at a small copy at all four quarter
  turns. Vision reads upside-down print, so the score also weighs which way
  each line runs; "no turn" stays unless another turn wins by 15%. The four
  scores are in `ocr.json` under `orientation`. Lines of under three letters
  or digits do not count, a turn needs six words that read its way, and a
  line whose box stands taller than wide counts against the turn. The careful
  reading then checks the pick by each line's corners: if most words still
  run the wrong way, the page is turned the rest of the way and read once
  more.
- A page whose print reads another way up is stood upright for good:
  `flattened.jpg` and `plain.jpg` are written again turned (from the pixels
  in hand, so they are packed once), `flatten.json` is turned with them
  (`quarterTurnsClockwise` counts every turn), and `ocr.json` gets
  `turnedBy` (degrees clockwise) with `totals.turnsClockwise` back at 0.
  Every screen and export then shows the stored picture as it is. To undo,
  turn the pictures back by `turnedBy`; the photos as taken are never
  touched. The person can turn a page by hand (Rotate left / right in the
  page's menu, the turn button on the page screen); the page is then read
  again the new way up. Code: `PageTurn.swift`, pure parts in
  `PageTurnGeometry.swift`.
- On a page that is overwhelmingly Latin, a line of one or two characters
  in another script is dropped: a printed square read as a stray letter.
- The unseen text in the PDF is set without ligatures, so "first" is found
  and copied as "first" (check: `pdftotext` on an exported PDF).
- A document is named from its first page: the first line in the top two
  fifths that is not small print and holds a real word, never a line in the
  bottom 15%. The name follows when the first page is rescanned, turned,
  moved or deleted, until the person names the document.
- The plain picture is read once, to compare. Its lines that fall where the
  flattened picture has none are listed under `plainOnly`: a sign that
  flattening lost something. They are not merged into the text, because the
  two pictures are warped differently.
- The second reading and the plain one are each skipped when the flattening
  time limit is near.
- The result screen's Text tab shows the text, to select, copy or share, and
  warns when the reader was unsure. Its PDF button shares one page: the
  flattened picture with the text laid over it unseen, so the PDF can be
  searched. Captures flattened by older builds have no text until Redo.
- The reader is given pixels only, never the capture's tag or remarks.

Each capture is a folder under the app's `Documents/Captures/`. Copy the
folders to the Mac with Finder (select the phone, open the Files tab, drag out
`Captures`) or with the Files app (On My iPhone, FlatScan Capture, Captures).
Put them in a top-level `captures/` folder in your clone. Git ignores it.

### Room on the phone

A scan is 20 to 75 MB while raw: every depth frame of the burst (depth,
confidence and a preview, about 190 KB a frame) and up to five photos at about
5 MB each. `Storage.swift` keeps that from filling the phone:

- Before each scan the app checks free room: under 500 MB it warns, under
  150 MB it refuses, with one plain message on the scan screen.
- Once a scan's zip is uploaded, its depth frames, previews and spare photos
  are removed ("Trim uploaded scans to save space", on by default). The page
  keeps `capture.json`, the photo it was made from, `flattened.jpg`,
  `plain.jpg`, `flatten.json`, `ocr.json` and `text.txt`, and a book's two
  page folders (`spread-page1`, `spread-page2`, `spread.json`). The newest six
  scans stay whole. A trimmed scan holds `.raw-trimmed` and cannot be
  flattened again; the zip in the test storage has the whole of it.
- "Free up space…" on the scan screen does the same by hand, says first what
  it will remove, and also removes uploaded test scans that are in no
  document. With sharing off it trims all but the newest six.
- At launch the app removes its own leftovers under `tmp` (zips whose upload
  was cut short).

The app writes only inside its own container (`Documents/Captures`,
`Application Support/Documents`, `tmp`), to the copy folder the person chose,
and to S3.

## Test sheets in the app

The app carries four printable sheets so that people it is shared with can make
test data. They are described in `docs/target/v2/README.md`; the PDFs (Letter and
A4, four pages each) are in `App/FlatScanCapture/TestSheets/` and are copied into
the app bundle as resources.

The **Test sheets** screen (`TestSheetsView`) does four things:

- **Print or share** the PDF. iOS has no "actual size" switch for a PDF, so the
  screen asks for paper of the page's own size and tells the tester to choose
  100 % where a scale is offered.
- **Record the ruler check.** The tester types what the 150 mm and 200 mm bars
  measure, and optionally their initials.
- **Ask for consent.** "Share my scans for testing" is off until switched on
  (`TestSheets.sharingAllowed`, UserDefaults key `testSheets.shareScans`).
- **List the scans to make**, 24 in all: each sheet flat, folded in thirds, folded
  in half, curled and crumpled, plus poor light and a shadow for sheets B and D.
  "Scan this" sets the next capture's label (`sheetB_thirds`) and notes
  (`sheet B; thirds; bars 150.2/199.6; paper Letter; by PD`) and returns to the
  camera. A row is ticked once a capture with its label exists.

That is all it may do. The sheets are for scoring only: capture and flattening
code must not refer to `TestSheets`, and the test-sheet code holds none of the
sheets' layout. `EvaluationIsolationTests` checks both. The flattener never reads
label or notes.

To change the sheets, edit the generators in `docs/target/v2/`, run both for each
paper, join the two PDFs per paper, and replace the files in
`App/FlatScanCapture/TestSheets/`. The layouts and texts in `docs/target/v2/`
must be regenerated in the same step, since scoring depends on them.

## Uploading captures to S3

The app can also upload each capture's zip to an S3 bucket, so that captures
reach the analysis environment without a Mac in between.

`infra/capture-bucket.yaml` is a CloudFormation template. It makes:

- a private bucket, HTTPS only, whose objects are deleted after 7 days;
- an uploader user that can only add objects under `captures/`. It cannot
  read, list or delete;
- a reader user that can only list the bucket and read `captures/`.

```bash
aws cloudformation deploy --template-file infra/capture-bucket.yaml \
  --stack-name flatscan-captures --capabilities CAPABILITY_IAM
```

The stack's outputs give the bucket name, the region and the two user names.
The template makes no access keys. Create one for each user in the IAM
console.

- The uploader's key goes into the app on the phone and nowhere else: tap
  **Set up…** next to *Upload captures to S3*, fill in the bucket, region,
  access key ID and secret access key, press **Test upload**, and switch
  uploading on. The secret key is kept in the phone's Keychain.
  To skip the typing, copy one line on a Mac signed in to the same Apple
  account, `flatscan-s3:<bucket>:<region>:<access key ID>:<secret access key>`,
  and tap **Paste settings** on the phone: the clipboard carries it across,
  the form is filled in, and the app clears the clipboard.
  Or build it in: set the repository secrets `FLATSCAN_S3_BUCKET`,
  `FLATSCAN_S3_REGION`, `FLATSCAN_S3_ACCESS_KEY_ID` and
  `FLATSCAN_S3_SECRET_ACCESS_KEY` and the TestFlight workflow puts them into the
  app, which then uploads with nothing to set up on the phone. The key sits in
  the app's Info.plist, readable by anyone who has the build, so use the
  upload-only key and keep the build to your own testers.
- The reader's key goes into the analysis environment and nowhere else.
- Never put either key, the bucket name or the account number in the repo, in
  an issue or in a chat. The repo is public.

Each capture is uploaded as `captures/<capture folder name>.zip`, the same zip
that is copied to the chosen folder. Uploads are deleted after 7 days, so
download what you want to keep. To change that, set the template's
`ExpiryDays` parameter.

A dropped or reset connection is tried again, up to four tries in all (after
2, 6 and 15 seconds). If all four fail, a **Retry upload** button appears over
the camera view; the capture stays on the phone either way.

A capture is uploaded once its page is settled: made, or given up on (its
flattening failed, or was never asked for). Captures not yet on S3 are swept up
at launch, when the app comes back, when sharing is switched on, when the
flattener goes idle, and by Retry; one whose page is waiting or being made is
left for later (`UploadQueue` in FlattenKit). The `.uploaded` mark records what
was sent (the sizes and times of `capture.json`, `flatten.json`,
`flattened.jpg` and `ocr.json`); when those change ("Process again", a page
turned) the capture is sent again under the same name, unless its raw frames
have been trimmed since. In Scan mode a small cloud under Documents shows a
scan on its way, and a cloud with a tick once all sent this session are there.

With **Delete from phone once uploaded** on, a capture is removed from the
phone once S3 has answered 200 for its zip. The newest capture is kept, so its
flattened page can still be opened. Captures whose upload failed are never
removed. Uploaded captures are marked "uploaded" in the list.

The app signs the upload itself (AWS Signature Version 4, in
`App/FlatScanCapture/S3Uploader.swift`); there is no AWS SDK in the app.

## Run the tests

On a Mac:

```bash
cd Packages/FlattenKit
swift test
```

On Linux without Swift installed:

```bash
docker run --rm -v "$PWD/Packages/FlattenKit":/pkg -w /pkg swift:6.0-noble swift test
```

The app's own unit tests (`App/FlatScanCaptureTests`), on a Mac:

```bash
cd App
xcodegen
xcodebuild test -project FlatScanCapture.xcodeproj -scheme FlatScanCapture \
  -only-testing:FlatScanCaptureTests -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
```

They run inside an empty app (`UnitTestHost.swift`), not the real one, and each
test keeps its library in a temporary folder (`AppFolders.testFolder`), so the
simulator's own documents are never touched. Pages are drawn and words invented.
`LibraryTestCase` has the helpers: start a new test class from it. Uploads go to a
pretend server and every key is invented (`UploadTestCase`, `S3Uploader.pretendServer`,
`S3Settings.pretendKeys`); without one the host refuses every send, so no test reaches
the network or the Keychain.

## Analyse a capture

The analysis tool lives in the FlattenKit package. See
[Packages/FlattenKit/README.md](../Packages/FlattenKit/README.md) for how to
run it.

## Measure flattening quality

Compare designs by a number, not by eye. Two yardsticks:

1. **The dot target.** Print `docs/target/flatscan-target-letter.pdf` at 100%
   on US Letter. Check with a ruler that the dots span 180 mm × 240 mm; if
   not, the printer scaled the page. Capture it flat, folded hard, rolled and
   puckered, then run
   `flatscan-analyze <capture-folder> --score-target --out <dir>`.
   It prints how far the dots lie from where they were printed, in
   millimetres, for the flattened picture, the single-plane picture and the
   photo alone with its corners pulled square.
2. **Lines of print**, for ordinary mail with no target:
   `flatscan-analyze <capture-folder> --score-lines --out <dir>` reports how
   straight and how parallel the lines of text are in the same three pictures.

For scoring many captures at once use the evaluation loop,
[EVAL_LOOP.md](EVAL_LOOP.md). What the columns mean, and their limits, are in
[Packages/FlattenKit/README.md](../Packages/FlattenKit/README.md#score-a-flattened-picture).

## CI

`.github/workflows/ci.yml` runs on every pull request and on each push to main.
A newer commit on a branch cancels the run for the older one. Its jobs:

- `tools-tests` runs the tests under `tools/`.

- `flattenkit-linux` runs the tests in the `swift:6.0-noble` container. Then it flattens six
  drawn pages as the app does and holds them to limits ([EVAL_LOOP.md](EVAL_LOOP.md),
  "Drawn pages"); the table is in the run's summary.
- `flattenkit-macos` runs them on macOS. Then it builds the app's reader and has it read two
  printed pages at all four turns ([EVAL_LOOP.md](EVAL_LOOP.md), "The reader in CI").
- Both use `swift test -c release -Xswiftc -enable-testing`: optimized, the
  suite takes two minutes; unoptimized, eighteen.
- `capture-app` generates the project with XcodeGen and builds it for iOS
  without signing.
- `app-unit-tests` runs the app's unit tests in the simulator. The count is in
  the run's summary; the artifact `app-unit-tests` holds the results as
  `xcresulttool get test-results tests` gives them.

Fix a red build. Do not skip it.

## Rules of the road

- [CAPTURE_FORMAT.md](CAPTURE_FORMAT.md) is the contract between the app and
  the analysis tools. Change both sides together and bump `formatVersion`.
- FlattenKit stays pure Swift. No Apple-only imports in the library, so that it
  tests on Linux.
- Never rotate rasters in the capture app. They stay in sensor orientation.
- Follow the conventions in the format doc: matrices are row-major, camera
  axes are +x right, +y down, +z forward.
- Keep the original capture code. It becomes the app's developer mode later.
- Keep [PLAN.md](PLAN.md) current when work lands; move finished stories and
  failed ideas to [HISTORY.md](HISTORY.md).
- The printed target is for evaluation only. The scorers live in `FlattenEval`,
  which the app does not link. Flattening may use printed marks only in a
  generic way (edges, lines, text rows, texture, parallax), never the target
  itself. `EvaluationIsolationTests` enforces this.

## Working with Claude

Device work belongs in a Claude Code session on the Mac: building, installing,
pulling captures, and analysing real data. Math and docs can be done in a
cloud session. It cannot compile iOS code or reach the phone.

A session remembers nothing. Anything not written in the repo is lost.

## Things only the phone can settle

Check these on the first run. Record the answers in the repo.

1. Does ARKit deliver scene depth with the high-resolution video format? The
   app retries with the default format if it does not. Read `settings.videoFormat`
   and `warnings` in `capture.json` to see which one ran.

## LLM judge (blind scan comparison)

`tools/judge/` lets a vision model compare scan variants without knowing
which is which. It is for evaluation only: nothing in the app or FlattenKit
uses it. Python 3 with numpy and Pillow.

```bash
python3 tools/judge/selftest.py                      # synthetic pages, a few seconds
python3 tools/judge/make_panels.py ROOT --variants before,after --out OUT --seed 1
# a judge follows tools/judge/JUDGE.md and writes OUT/verdicts.jsonl
python3 tools/judge/tally.py OUT/private/key.json OUT/verdicts.jsonl [second.jsonl]
```

`ROOT` holds `<case>/<variant>.png`. Each panel shows one region from every
variant, side by side, in random order, labelled A/B/C/D. The judge reads
only `OUT/panels/` and `OUT/tasks.jsonl`; `OUT/private/key.json` is for the
tally alone. A second judge's file gives Cohen's kappa.

To draft truth text for a new page, see `tools/judge/truth_from_llm.md`; by
hand or by judge, write one line of the file per line of print.
Drafts start with `# LLM draft, unreviewed`; a person must check them.

Keep real mail out of the repo: write `OUT` to a scratch folder.
