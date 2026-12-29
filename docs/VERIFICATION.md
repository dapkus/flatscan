# Verification

How we show, for each release, that the whole app still works. Written
2026-12-29, at version 0.56. Sections 1 to 4 say what is true now; 5 to 8 say
what is to be built.

## 1. The rule

**A fix for something that used to work ships with a test that fails without the
fix.** The pull request says that the test was seen to fail, and adds a line to the
table in section 4.

Where no automatic test is possible (the camera, the depth sensor, ARKit, a real
upload, the install), it adds a line to the phone checklist in section 6 instead,
and says why no test could do it.

## 2. What is checked today

| Check | When | What it proves | What it does not |
|---|---|---|---|
| `flattenkit-linux`, `flattenkit-macos` | Each pull request, each push to main | The kit tests (some 630) pass, on drawn pages and made-up depth. The Mac job also builds the evaluation's copy of the app's reader, and reads two printed pages with it, each lying all four ways. | Anything in the app. Quality on real paper. |
| Drawn pages, in `flattenkit-linux` | The same | Six drawn pages, flattened with the app's preset, come out within limits: outline, size, straight print, even light, the cut, the mark. | Quality on real paper: they are far cleaner than any scan. |
| `tools-tests` | The same | The tests under `tools/` pass on made-up pages: the yardsticks measure what they claim, and the train's rules and report hold. | Any score on real scans. |
| `capture-app` | The same | The app compiles for a phone. | That it runs. |
| `app-unit-tests` | The same | 95 unit tests of documents, pages, exported files, the wait for unfinished pages, uploads, storage and recovery (`App/FlatScanCaptureTests`) pass in the simulator, and the UI tests compile. | The screens, but for one test of the page screen's look. |
| `app-screens` | Before each build is sent, on the commit to be sent. By hand on a branch. | Twenty-three UI tests in the simulator, on two Macs side by side: five tours of the screens, saving with a page unfinished, seven simulated scans (one of an open book), and ten that press the buttons and check what each press does. | Anything on a pull request, unless someone starts it there. The Release build itself. |
| TestFlight | Twice an hour, if the app or the kit changed on `main` | The kit tests and the app's unit and UI tests passed on the one commit that is sent. A report goes with each build. | It does not wait for any score. |
| `tools/eval_loop.py` | By hand | Outline, gutter, mark and reading on 158 real scans, against an earlier build. The figures are kept in `tools/verified` and shown with each build of that kit. | CI cannot run it: the scans are private. |
| `tools/same_bytes.py` | By hand | Which dev pictures a change moved. | Whether they moved for the better. |
| The phone | When the owner scans | Everything real. | There is no fixed list, and no record. |

Three weak points:

1. **Quality is checked only when someone remembers.** The last changes were scored on
   Linux. HISTORY records no recent run of the held-out set, the app's own reader on
   the Mac, or the phone.
2. **`main` is not protected.** A pull request can be merged while its checks are red.
3. **`main` can be red for a while.** See "Fast loop, slow proof" below.

### Fast loop, slow proof

The working loop is kept fast, and the slow checks are paid for once a release, not once
a pull request.

| | Runs on | Checks | Time |
|---|---|---|---|
| **Fast** | Every pull request. The only thing a merge waits for. | Kit tests on Linux and macOS; the app and its UI tests compile; the app's unit tests; the tools' tests. | Under 10 minutes |
| **Slow** | The commit the train is about to send, with every merge since the last build in it. | The kit tests again, and the UI tests in the simulator. | About 35 minutes, side by side |

- To run the UI tests on a branch before merging, start them by hand: Actions, App screens,
  Run workflow, and pick the branch. Do so for a change that moves controls or touches
  scanning. Nothing waits for it.
- When the slow checks run, red is red. A failed UI test is run once more, since the machine
  is sometimes starved, and a test that needed that is named in the report.
- When they fail, nothing is sent and the commit is marked. The report names the tests that
  failed and lists the merges in the batch, and says which touched the app, the kit or the
  tests. The culprit is in that short list: run App screens by hand on the merge in the
  middle, and halve again.
- **A red train is mended or taken back before other work merges.**

What this trades: a fault that only the slow checks see gets onto `main`, and `main` can stay
red until the next train has found it, up to one look and one run, a little over an hour. The
fault is then one of several merges, not one. A build is never sent from a red commit.

## 3. Coverage

**Kit** is a unit test in FlattenKit. **App** is a unit test of the app's own code.
**Replay** is a kit test on the numbers logged by a real scan. **UI** is a simulator test.
**Drawn** is the six drawn pages scored in CI. **Eval** is the dev set, run by hand. **Phone** is by hand. "Covered" means an automatic test would fail if it broke. Something only Eval or
Phone checks is "partly" at best.

### Capture

| Function | Verified by | State |
|---|---|---|
| Find the page live and follow its outline | Kit, Replay, UI with a drawn page | Partly: Apple's page finder on a phone is not tested |
| Cues: move closer, hold still, too near | Kit, Replay, UI | Covered |
| Start by itself, once a page | Kit, Replay, UI (two pages; an open book; a hand over the page; the phone swung away) | Covered |
| Tap the shutter; end a scan early; Retake or Keep after time runs out | UI | Covered |
| Take the sharpest photo; refuse or mend a bad one | Kit | Partly: the app's own part is not tested |
| Flashlight and the offer to use it | Kit (when to offer), UI (the button goes on and off) | Partly: a simulator has no lamp, so the light itself by hand |
| Portrait and landscape | UI | Partly: on a phone ARKit turns the picture, in the simulator our code does |
| Manual mode, its settings, the sweep | Kit (sweep), UI (a Manual scan, in Captures with its depth and photos, flattened and shared) | Partly: with the settings as they come |
| Say so when the phone is full | App (a full disk is known as such, and what was not written is counted) | Partly: the message is not tested |

### Flattening

| Function | Verified by | State |
|---|---|---|
| Find the outline | Kit, Drawn, Eval | Partly: real paper by Eval only |
| Folds, curves, crumples | Kit, Drawn (no crumple), Eval | Partly: the same |
| Trim to the paper's edge; bring to paper size | Kit, Drawn (the size), Eval | Partly: the same |
| Even the light | Kit, Drawn, Eval | Partly: the same |
| Cut a book at its gutter; each page to its own edge | Kit, Drawn (the cut), Eval, UI (a made-up spread; a simulated book scanned, cut and saved) | Covered for a clean drawn book |
| Straighten the photo when no page is found | Kit | Covered |
| Turn the page upright by its print | Kit (the turning), CI on a Mac (the way up, of two clean pages) | Covered for clean print |
| Good, check or retake, and why | Kit, Drawn (five good, one retake), Eval | Partly: whether the mark is true, by Eval only |
| Flatten in the background, one at a time, within 60 s | UI (two pages) | Partly: with a lighter preset and a longer limit |
| Carry on after the app was closed mid-page | App (the folder a stopped run leaves, and a new launch) | Covered, for pages of a document |
| Refuse a scan with missing or damaged files, and say why | App (14 kinds, through the flattener) | Covered |

### Documents and pages

| Function | Verified by | State |
|---|---|---|
| Documents lists them; a row opens | UI | Covered |
| Keep documents across a relaunch | App, UI (one document) | Covered |
| Open documents made by an older version | App (each shape a manifest has had), Kit (old captures) | Covered |
| Add, insert, reorder, rescan a page | App, UI (Add page, Rescan, Move down; Add page after up to the camera screen) | Covered |
| Delete a page | App, UI (a book's page) | Covered |
| Rename; name from the first line; delete a document | App, UI | Covered |
| Select several documents | UI (select, share, delete) | Covered |
| Rotate by hand | App (picture, numbers, text, thumbnail), UI | Covered |
| Process again | UI (the page is made once more) | Covered |
| Adjust edges, and Reset | Kit, UI | Covered |
| Flattened, Plain, Photo, Text, Shape | UI | Covered |
| Join and Split a book's pages | UI | Covered |
| Looks: Original, Clean, Greyscale, Black & white | App (kept, and stays on screen), Kit (pixels), UI (one chosen for a page, one for the document) | Covered |

### Reading and export

| Function | Verified by | State |
|---|---|---|
| Read the print (Apple Vision) | CI on a Mac (two clean pages), Eval on a Mac | Partly: real paper by Eval only |
| Reading order, paragraphs, tables, Markdown | Kit | Covered, given the lines |
| Save PDF | App (the file opened: pages, sizes, way up, look, searchable words in place), UI (the save sheet opens) | Covered |
| Save JPEGs, PNGs, text, Markdown; Share PDF, of one page or of several documents | App (the files opened), UI (each button hands its files to the system's sheet) | Covered, up to the sheet |
| Leave out what cannot be made, and say so | App | Covered |
| Wait for pages still being made; Cancel | App, UI (the line, Cancel, and the save sheet held back by an open page) | Covered |
| Save to Files, iCloud or Google Drive | Phone | By hand: another app's screen |

### Storage, upload and the rest

| Function | Verified by | State |
|---|---|---|
| Which captures to upload, and when | Kit, App (with a pretend server) | Covered |
| Sign, send, retry, show a failure | App (Amazon's published signatures; a pretend server) | Partly: a real upload is by hand ("Test upload") |
| What the zip of a scan holds | App (the zip opened) | Covered |
| Say that sharing is off | Kit (the words), App (the model says it) | Partly: not seen on the screen |
| Free up space; never remove a page in use | App, UI (asks, removes, then has nothing to remove) | Covered |
| Settings and the version line | UI | Covered |
| Large text | UI | Covered |
| Test sheets: print, share, tick off | Kit (the app does not use them), UI (the paper, the ruler, "Scan" and its note) | Partly: Print and Share are there and enabled, not pressed: a simulator has no printer, and no test opens the PDF |
| Battery log | Kit, a test of the tool | Partly: the phone's readings by hand |
| Install, launch, and update over the last version | Phone | By hand |

## 4. What has regressed, and what would catch it now

### It worked, then broke

| What broke | Fixed | Test now | Kind |
|---|---|---|---|
| A row in Documents would not open | PR 73 | `ScreensUITests`, the tour | UI |
| "Done" broke over two lines; labels cut at large text | PR 60, 76 | The same | UI |
| Sideways: picture names cut, Details cut off, Adjust edges cramped (0.29) | 0.30 | The landscape tours | UI |
| Crash when swiping while a book was cut in two (0.35) | 0.37 | `testPagesSplitWhileSwiping`; seen to fail without the fix | UI |
| Photo and Shape gone from a book's pages | 0.44 | `checkWholeBookViews`, in the tour | UI |
| Scans uploaded before their page was made, older ones passed over (0.26) | 0.27 | `UploadQueueTests` has the rule, `UploadTests` the app's use of it; seen to fail without the fix | Kit, App |
| Scans stopped arriving because sharing was off, and nothing said so | 0.26 | **Partly:** `SharingNoteTests` has the words, `UploadTests` that the app says them; not seen on the screen | Kit, App |
| A page in a look flashed back to Original | PR 52 | `PageLookScreenTests`; seen to fail without the fix | App |
| The evaluation's reader did not build on a Mac | PR 48 | Built in `flattenkit-macos` | CI |
| "Move closer" said falsely of a thick book (since 0.38) | 0.43, 0.46 | `LiveOutlineTrackerTests` | Kit |
| Shade added beside a fold | 0.28 | `ShadingCheckTests` | Kit |
| A row at a fold too tall (0.50) | 0.51 | **Partly:** `CreaseFromPhotoTests`; 084054 rests on a millimetre | Kit, Eval |
| A receipt one third brown (0.50) | 0.51 | `ShadingTests` | Kit |
| Letter size no longer named (0.50) | 0.51 | **Partly:** `PaperShapeTests`; 083143 and 144909 still not named | Kit, Eval |
| Pages that needed a look lost their mark (0.50) | 0.50, in part | **Partly:** `PageEvidenceTests`, `PaperToneTests`; not all came back | Kit, Eval |
| A book no longer cut in two (170924, at 0.51) | 0.53 | `SpreadTests` | Kit |
| A cut moved off the gutter (171347, at 0.53) | 0.56 | `SpreadTests` | Kit |

Seventeen: thirteen covered, four partly. The last six are what "quality felt
regressed" was. Each was a gain on most pages and a loss on a few. A kit test guards the
cause we found. Only the dev set can find the next one, so step 3 matters most for
quality.

### Faults that reached a build, not known to have worked before

| Fault | Fixed | Test now |
|---|---|---|
| A document that could not be deleted left the list, and was back at the next launch | PR 198 | `DocumentStorageTests`; seen to fail without the fix |
| A photo with a bad number made the scan unreadable | 0.19, 0.54 | `CaptureTests`, `StillCameraTests`; the app's guard: `RecoveryTests`, `testAPhotoWithBadNumbersIsKept` (UI) |
| A page whose making was cut short was shown as done at the next launch: no numbers or text, or a book's two pages gone | PR 207 | `RecoveryTests`; seen to fail without the fix |
| Exports dropped pages without a word, or saved empty text | 0.9 | `ExportTests`; seen to fail without the fixes |
| A JPEG's JFIF header gave its resolution without the unit (F28) | PR 202 | `ExportTests`; seen to fail without the fix |
| Sharing several documents said nothing of a page left out of one; a damaged page was saved as a JPEG that does not open | PR 202 | `ExportTests`; seen to fail without the fixes |
| Freeing space could have removed pages in use | 0.9 | `StorageTests`; seen to fail without the fix |
| An old scan made again lost its frames before it was sent again, and S3's whole copy was replaced by one without them | PR 206 | `StorageTests`; seen to fail without the fix |
| A deleted scan held up the uploads behind it; "retry" was offered with sharing off; the count of a queue went wrong when a page was scanned meanwhile; "Delete after upload" could take the newest scan | PR 206 | `UploadTests`, `StorageTests`; seen to fail without the fixes |
| Details drew over its own header | 0.15 | `testManualScanProcessAgainAndDetails` (UI): the notes are scrolled and its strip must not change; seen to fail |
| A scan too near the page ended "good" | 0.3 | `ScanDistanceTests` |
| A curled book waited 24 s to start | 0.10 | `ScanReplayTests` |
| The phone and the evaluation made different pictures | 0.23, 0.25 | `JPEGDecodeTests`, `MathsTests` |
| Half a spread came out, marked good | 0.52 | `OutlineJudgeTests`, `PageEvidenceTests` |
| A tap on Flattened, Text or Shape did nothing, now and then, with the camera running under the page | 0.57 | `checkEveryTapTakes`, in the two-page scan |
| Print turned toward a torn end, the page "like an open book" (000011, seen at 0.56) | 0.62 | `TrimTests.testATornEndDoesNotTurnThePrint`; seen to fail without the fix |

Looked into and not a fault: book shapes drawn inside out. The net agreed with the depth
([PLAN_DIARY.md](PLAN_DIARY.md)).

## 5. The proof each release carries

### Where it is

*Built.* `tools/release_report.py` writes the report,
and `tools/release_train.py` decides what is built.

Each build sent makes a **GitHub Release** on its tag, `testflight/N`. The report is the
release's text, so it opens on a phone. Attached are the same report as a file and the
simulator's screenshots (about 100 MB, all made-up pages). The report also stands in the
workflow's job summary, which is where to look when a build was stopped.

The repository is public, and so is the report. It holds only what is safe to publish.

### What must pass first

The upload waits for the kit tests and the app's tests. It does not wait for the drawn pages: each
pull request is held to those, and the report only shows them (step 10). If one fails, nothing is sent. The commit is marked as failed (the commit status
`release-train/tests`), so the train does not try it again every half hour; a hand-started run
does try again. Nor does the train try a later commit until something in `App/`, the kit or the
two workflows has changed since the red one. If the checks pass but the upload fails, or a
job breaks off with no test failed (GitHub loses the machine, say), the train tries that commit
once more, then waits for a newer one or a hand-started run (`release-train/upload`).

The train builds only when the app would differ from the last build: a change in `App/`, in the
kit's sources or `Package.swift`, or in `testflight.yml`. Docs, tools and tests alone wait for the
next change that does. A hand-started run with "force" builds whatever there is.

Only a run on `main` can send. A run started by hand on another branch is a trial: it makes the
checks and the report, and its upload job is skipped, so it sends nothing, tags nothing and
marks nothing. "dry_run" does the same on `main`.

### What it looks like

The figures below are made up.

```markdown
# FlatScan 0.57 (build 701), commit abc1234

**Sent to TestFlight.** Automatic checks: **passed**. Phone: not reported.

| Check | Result |
|---|---|
| Kit tests, macOS | 640 passed, 0 failed, 1 skipped |
| App unit tests | 48 passed, 0 failed |
| App UI tests, simulator | 9 passed, 0 failed; 1 only on the second try: testOnePageScansSideways |
| Drawn pages, flattened and scored | 6 of 6 within limits |

## Real scans

**On the Mac, with the app's reader: NOT RUN** for this kit (`db36d0ad4607`). Last record: 0.55, 2026-12-20, 156 scans.

**On Linux, without the app's reader**, kit `db36d0ad4607`:

| | This build | Build 690 |
|---|---|---|
| Scored | 0.56, 2026-12-29, 158 scans | 0.55, 2026-12-20, 156 scans |
| Outline right | 120 of 157 | 121 of 155 |
| ... | | |

- Wrong now, and not in build 690: outline 101010; gutter none. A scan new to the set counts too.

## Not checked in this build
- Real scans: what says NOT RUN above. The figures are of the kit, scored apart from this build.
- Camera, depth sensor, real upload, install: phone only.
- The app's tests run a Debug build in the simulator, not the build that was sent.

## Changes since build 690
- ...
```

"Not checked" is never left out. A test that needed a second try is named.

### The part only the Mac can run

*Built.* The dev set shows private mail, so CI in this repository must not read it or print
anything from it. The Mac session runs it, and records numbers only. Linux can score all but
the app's own reader, so it may leave a record too; the report keeps the two apart, and says
NOT RUN for the one that is missing. The commands are in [EVAL_LOOP.md](EVAL_LOOP.md),
"Recording a run".

- **When:** on the pull request, before merging any change to `Packages/FlattenKit/Sources`
  or to the reader.
- **Recorded in** `tools/verified/<kit key>-mac.json` or `-linux.json`, committed with the pull
  request. Two files, because two sessions make them on different days and neither may write over
  the other's. The key
  is the one `eval_loop.py` already makes from the kit's sources, so it names the code that
  was scored and does not change on merging, unless another change to the kit went in
  between.
- **Holds:** version, date, platform, reader key, number of scans; outlines right; gutters in
  tolerance, and the worst; pages marked rightly and wrongly; share misread by the app's reader;
  how far printed rules bend; and the case numbers with a wrong outline, a wrong gutter or a crash.
  Where the run was set against an earlier kit, also the number of pictures changed and the case
  numbers that got worse. `tools/record_eval.py` writes from a fixed list of such fields and
  refuses any other, so page text, file paths and pictures cannot get in. CI's `tools-tests`
  holds every file in the folder to the same list.
- **In a release:** the workflow works out the key of the commit it builds. If there is a
  record, the report shows its figures beside those of the last release. If not, it says NOT
  RUN and names the last record. A build that changed only the app keeps the kit's record.
- **Late:** when a record reaches `main`, the workflow `late-record.yml` writes its figures into the
  text of the releases with that kit, among the newest 20. It rewrites the block "Real scans" and
  nothing else, and never makes or moves a tag. The `report.md` attached to a release stays as it was
  sent. It is a workflow of its own, not a step of the train: it runs at once, only when there is a
  record, and touches nothing that sends. If a record lands in the minute in which a release is being
  made, start it by hand on `main`.

A missing record does not stop a build, since the Mac is not always on. A record with a
crash, or with a lost outline or gutter that the pull request does not explain, stops the merge.

## 6. Phone checklist

Done by hand, by the owner, in about ten minutes. Nothing else can check these. Reply with the
build number and any line that failed; the session writes the answer into the release.

1. Update from TestFlight over the last build. It opens, and old documents are there.
2. Settings shows the version and build you expect.
3. Scan a folded letter with "Start by itself". The outline sits on the page.
4. Turn the phone sideways and scan another. The outline still sits on the page.
5. Scan an open book. It comes out as two pages.
6. In a dim room, turn the flashlight on and off.
7. Scan with the shutter button.
8. Open each page. It is upright and flat, and nothing is cut off.
9. Save a PDF to Files. Open it and search for a word on the page.
10. Close the app while a page is being made. Open it again: the page finishes.
11. The cloud under Documents gets its tick. The Mac session confirms the scans arrived.

[EVAL_TASKS.md](EVAL_TASKS.md) is a different list: things to try once, for a new feature
or a measurement.

## 7. Building it

Each step is one pull request, complete when merged. The most useful come first.
Times added are estimates. They cost waiting, not money: GitHub's standard runners
are free for public repositories, five Macs at a time. Today a build takes about 14 minutes from
start to upload, and the app's tests about 25 to 40 (before step 1).

**1. The train waits for the app's tests, and each build has a report.** *Hard design.*
- Adds: the gate and report of section 5. `app-screens.yml` becomes callable, and loses
  `continue-on-error`. Every job builds the one commit the first job chose. A failed commit is
  marked and not retried by the schedule. The train skips merges that change nothing in the
  app: 8 of the last 39 builds were such.
- Files: `testflight.yml`, `app-screens.yml`, new `tools/release_report.py` and its test, DEVELOPING.
- Works when: a branch with a UI test made to fail sends nothing and says why; a good build has a
  release with its report.
- Built: `tools/release_train.py` decides, and lists the merges; `tools/release_report.py` writes the
  report. The scheduled train follows these rules only once the default branch holds them (BACKLOG H8).
- Time: a build goes from about 14 to about 40 minutes: 33 for the app's tests in the trial run, and 7 to
  make and send it. Splitting
  the UI tests over two Macs would make that about 30.

**2. Find why two UI tests fail on the first try.** *Hard design (diagnosis).*
- Adds: the cause of "The Shape tab shows no shape" and of the sideways scan's misses, and the
  mend, in the app or in the test.
- Files: `SimCaptureUITests.swift`; perhaps `ShapeView.swift`, `FlattenResultView.swift`.
- Works when: each passes 20 times running on CI with no second try. Seen on 2026-12-29: the Shape part of
  the two-page scan, and the sideways scan, 20 of 20 each.
- Found, in about 45 old runs and some 130 repeats:
  - *Shape: a fault in the app.* The camera runs on under an open page, and each of its readings, about 15 a
    second, redrew the page. A redraw between a tap and the control's answer put the old choice back. The
    readings are now held while a sheet covers the camera. With the mend undone 3 of 8 taps were lost, three
    runs of three.
  - *Sideways: the pretend camera.* It timed scans by the wall clock, and a starved Mac gave under 30 frames in
    the 4 s a scan may last. It now has its own clock (`testPageScansOnASlowMachine`; fails without it, three of
    three). Twice rarer: the outline log dropped an outline that stood still, and the test asked for a turn
    before the last was done.
- Time: none.

**3. The Mac's scores are recorded and shown.** *Hard design.*
- Adds: `tools/record_eval.py`, `tools/verified/`, the lines in the report, the update of a release
  when a record comes late, and the first record, for the kit then on `main`, with the app's reader.
- Files: those, `release_report.py`, a small workflow, EVAL_LOOP.
- Works when: a build shows real figures; a changed kit shows NOT RUN; a test proves that a field not
  on the list is refused.
- Built, with a record from Linux for the kit of 0.56 to 0.58. Left (BACKLOG C3): the Mac's record, and seeing a
  real release updated.
- Time: none on CI's Macs. Needs the Mac session.

**4. CI runs the tools' own tests.** *Chore.*
- Adds: a Linux job for `test_page_scores`, `test_straight_rule`, `test_power_report`,
  `judge/selftest` and step 1's and 3's tests.
- Files: `ci.yml`, EVAL_LOOP.
- Built: the job `tools-tests` finds every `tools/**/test_*.py` and `selftest.py`, so later tests need no edit.
- Works when: a yardstick broken on purpose turns the pull request red.
- Time: about 2 minutes on Linux; the four take 22 seconds here.

**5. App unit tests, and documents first.** *Well-specified building.* Issues 99, 101.
- Adds: a unit-test target, and a storage folder the tests can choose. Tests to add, insert, reorder,
  rescan, rename, rotate, set a look, delete, and open again from disk; a late result for a replaced
  page; a manifest that cannot be written; documents saved by older versions; and a look that stays
  put when another page finishes (PR 52).
- Files: `project.yml`, new `App/FlatScanCaptureTests/`, `DocumentStore.swift`, `CaptureLibrary.swift`,
  `FlattenResultView.swift`, `app-screens.yml`.
- Works when: undoing the fix of PR 52 fails a test, and the report counts the tests.
- Built: 29 tests, in the job `app-unit-tests` on every pull request; its summary has the count, and the artifact
  `app-unit-tests` the results. They are in the app's scheme, so `app-screens` runs them too. Undoing the fix of
  PR 52 fails one. The release's report counts them on a line of their own.
- Time: the tests take 5 seconds. Building and starting the simulator make the job about 8 minutes, as long as
  `flattenkit-macos` beside it, so a pull request waits no longer if a Mac is free.

**6. Exports are opened and checked.** *Well-specified building.*
- Adds: tests that make each kind of file from made-up pages and read it back: number and order of
  pages, size, turn, look, a book's two pages, searchable text, "fi" and "fl"; pages left out are named;
  no text at all is a failure, not an empty file.
- Files: `App/FlatScanCaptureTests/`.
- Works when: undoing each fix of PR 108 fails a test.
- Built: 17 tests (`ExportTests`). Each file is read back by other code than wrote it: PDFKit and the page's own
  drawing orders, and the headers of the pictures. Not opened: the test sheets' PDF.
- The resolution tag (BACKLOG F28) had one fault, mended: a JPEG's JFIF header gave the number without its unit. PNGs and
  the page sizes of a PDF were right. A look, a turn by hand and an older version's sideways page keep it.
- Time: the tests take about 25 seconds, most of it making looks in an unoptimised build.

**7. Export waits for pages still being made.** *Well-specified building.*
- Adds: "Finishing N pages…", then the export, as the owner decided on 14 December. A page that fails
  does not hold it up. A version bump, since the person sees it.
- Files: `DocumentView.swift`, `LibraryView.swift`, `DocumentExporter.swift`, tests, PRD.
- Works when: a test exports with one page unfinished and gets every page.
- Built: `ExportRun.swift`, and 9 tests (`ExportRunTests`). Several documents shared at once wait too, and so does a
  page being made again. Cancel stands beside the line.
- Time: a few seconds.

**8. Uploads and storage.** *Well-specified building.* Issue 102.
- Adds: tests with a pretend server: signing against Amazon's published example, retries, a failure
  shown and retried, a scan marked sent only once it was, the page made first, the "sharing is off"
  line. Freeing space spares pages in use, and spares all when documents cannot be read.
- Files: `S3Uploader.swift` (a session the tests can replace), `AppModel.swift`, `Storage.swift`, tests.
- Works when: undoing the app's part of 0.27 fails a test. No test uses the network.
- Built: 28 tests (`UploadTests`, `StorageTests`). A pretend server stands in the network's place and invented keys in
  the Keychain's, from the moment the tests' empty app starts. The zip that is sent is opened by the tests' own reader.
  Five faults found and mended (section 4). Left (BACKLOG C1): iOS pausing the app is imitated, not made to happen.
- Also: a UI test of step 7's line, its Cancel, and the save sheet that waits for an open page.
- Time: the 28 tests take about 11 seconds, the UI test 1 minute on the train.

**9. Interrupted work and bad photos.** *Well-specified building.* Issue 100.
- Adds: tests that stop after capture, while writing, and before the document is updated, then open the
  app's session again; and a simulated photo with bad numbers.
- Files: `DocumentSession.swift`, `Flattener.swift`, `SimCapturePlayer.swift`, tests.
- Works when: no page is lost, doubled or shown as done when it is not.
- Built: 12 tests (`RecoveryTests`). The flattener really runs on a small drawn photo; the folder is copied while it
  writes, which is what a stopped app leaves, and a new launch makes that page again. A fault found and mended (section 4).
  And a UI test, a simulated scan whose photos all come with bad numbers. Left: BACKLOG C1.
- Time: the 12 tests take about 20 seconds, 17 of them the real run; the UI test under 1 minute on the train.

**10. Scores on drawn pages, in public CI.** *Hard design.*
- Adds: six scenes from the kit's own generator (flat, folded in three, curled, open book, uneven light,
  a page off the photo's edge), each flattened with the app's preset and scored: outline, size, straightness
  of print, evenness, gutter, mark. Limits are in the repository. A change that must move one says why.
- Files: `DrawnPagesTests.swift`, `tools/drawn_scores.py`, `ci.yml`, `release_report.py`, `testflight.yml`.
- Works when: turning off the fold fit, the light step or the cut each fails it.
- Built: the job `flattenkit-linux` draws, flattens and scores them after the kit tests, and puts the table in its
  summary. The limits, with the measured values and the margins, are in `tools/drawn_scores.py`; how to run it is in
  [EVAL_LOOP.md](EVAL_LOOP.md), "Drawn pages". Each of the three, turned off, failed it in CI (the pull request has
  the figures). The scenes are drawn in the kit's tests, not its sources: a file there would change the kit's key, so the
  record of real scans would no longer stand and a build would go out for nothing.
- In the release's report: one line, from the figures CI left for the same kit. If there are none it says NOT RUN. It stops
  nothing.
- It guards the main path and no more. The pages have sharp print, simple light and a plain background; a page inside
  the limits says nothing of how good real scans are. Faults it found: BACKLOG F33, F34.
- Time: about 1 minute on Linux, none on a Mac.

**11. The reader is run in CI.** *Well-specified building.*
- Adds: the app's reader, which CI already builds, reads our printed test sheet B and a two-column page,
  drawn from the PDF, at all four turns. Limits on characters misread, order and the turn chosen.
- Files: `ci.yml`, `tools/reader_check.py` and its test.
- Works when: turning off the choice of turn fails it.
- Built: Vision does run on GitHub's Macs, so it is a step of `flattenkit-macos`, after the reader is built. Sheet B comes
  from the PDF the app carries; the two-column page is drawn by the script, from words made up for it. All eight readings
  had no character wrong, the order right and the turn right. With the choice of turn off, the six turned pages failed.
  The limits are in `tools/reader_check.py`. The pages are clean print: this says the reader works, not how well it
  reads real paper.
- Time: 1 minute.

**12. Press the buttons nothing presses.** *Well-specified building.*
- Adds, in the simulator: shutter, End scan, Retake and Keep, Flashlight, Rotate, Rescan, Process again, a
  look, Add page, the other Save choices, Share, Select, Free up space, the Test sheets screen, a manual scan;
  and that Details stays under its header.
- Files: `App/FlatScanCaptureUITests/`.
- Works when: section 3 has no "never pressed" left.
- Built: 9 tests (`ButtonsUITests`), each checked by what the press brings about. Trials broke
  a part behind each but `testShutterAndEndScan`; the tests failed (HISTORY).
- Not pressed, as a simulator has none of it: the lamp, a printer, and what another program does with a file. The
  app's side of the system's sheets is checked: which files it hands over, how many, and that none is empty.
- The app's tests now run on two Macs side by side (`app-screens.yml`).
- Time: a half takes about 30 to 40 minutes with its build, on Macs of uneven speed; the whole took 33 before.

**13. A simulated book.** *Well-specified building.*
- Adds: a script with an open book, scanned by itself, cut in two and saved; and UI runs of the two scripts
  that only the kit plays today (a hand over the page, the phone swung away).
- Files: `SimCapture.swift`, `SimCapturePlayer.swift`, `SimCaptureUITests.swift`.
- Works when: turning off the cut, or the wait for the spread, fails it.
- Built: the script `open-book` and 3 tests (`SimBookUITests`), with 3 kit tests of the script and of the cut. Both
  trials failed it, as did a page re-armed too soon or never.
- Found and mended: a page "worth a look" did not open when its row was pressed beside the words
  (`testAMarkedPageOpensAllAlongItsRow`).
- Time: 6 minutes.

**14. Shorten the phone lists.** *Chore.*
- Adds: `EVAL_TASKS.md` without what tests now cover. This page brought up to date.
- Files: docs.
- Works when: no line there repeats a test.
- Time: none.

Since step 12 the app's tests run on two Macs. A new class goes to the second; move one if the halves drift apart.

## 8. What only the owner can do

- **Make `main` the default branch.** GitHub runs scheduled workflows from the default branch, which is still
  a session branch. Today it stands at the same commit as `main`. If it falls behind, the train runs the
  old rules, without the gate.
- **Protect `main`,** requiring the five CI jobs, so red work cannot be merged. The app's tests can be added after
  step 2, once they also run on pull requests that do not touch `App/`.
- **Run the phone checklist** on the builds that matter.
