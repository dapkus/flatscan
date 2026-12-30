# FlatScan

An iPhone scanner for paper that will not lie flat. It measures the page's
shape with the phone's LiDAR sensor and camera, then flattens it in software:
a folded letter comes out as a flat, readable page, with its text and a PDF
that can be searched.

A normal scanner app finds four corners and stretches the photo to a
rectangle. The folds stay bent. FlatScan builds a small 3D model of the sheet
and unrolls it, the way you would peel a label off a bottle and press it flat.

**Who it is for.** Someone opening mail: letters folded in thirds, receipts
that curl, forms that spring back up. It needs an iPhone with LiDAR (a Pro
model, 12 Pro or later) on iOS 17 or later. Today it is a personal tool,
installed through TestFlight. It is not on the App Store.

## Where it stands

The app in this repository is still named `FlatScanCapture`. It began as a
test harness for recording captures and has grown into the scanner.

**Phase 0 is complete: the decision is to go ahead** (15 December 2026). LiDAR
depth joined with clues from the photos, such as parallax and shadows, gives the
shape of the paper, and the photo is then rendered flat. Much of Phases 1 and 2
is already built. Folded mail is close; crumpled paper is still hard.
[docs/PLAN.md](docs/PLAN.md) says what is on, what is off, what is open and what
comes next. The version is `MARKETING_VERSION` in
[App/project.yml](App/project.yml).

What works today:

- Scan a page with one tap. The scan runs until it has a sharp photo of the
  whole page (0.8 to 4 seconds) and says what it is waiting for.
- Flatten on the phone: flat pages, pages folded into panels, pages that
  curve. Trim to the paper, even out the light, stand the page the way its
  print reads.
- Read the print with Apple Vision. Show the text. Make a PDF whose text can
  be searched and copied.
- Multi-page documents: add, insert, rescan, reorder, turn and delete pages;
  choose a look (Original, Clean colour, Greyscale, Black & white); save a
  PDF, JPEGs, PNGs or the text through the Files picker; share the PDF; a list
  of past documents, from which several can be shared or deleted at once.
- Move a page's corners when the outline is wrong ("Adjust edges"), and show
  and save each page as Flattened, Plain or Photo.
- Keep every raw capture, and optionally send it to a private store for
  analysis.
- Print four test sheets from the app and score scans of them off the phone,
  and score whole sets with an evaluation loop.

What does not work yet, from the plan's open problems and the first run of the
sheet scorers on 14 test pages (see
[the history](docs/HISTORY.md#third-round-pull-requests-and-the-first-sheet-scorers)):

- **The page is not always found.** A dark table or a dark spine can be taken
  for the page's edge; a banknote, a round coaster or paper on a 3D object may
  not be found at all; a note on an envelope can lose out to the envelope.
  Small things pull the phone nearer than the depth sensor works well.

- **Crumpled paper is not flattened well.** Five crumpled scans of the
  speckle sheet came out between 0.85 and 3.12 mm RMS from true, with worst
  points from 2.9 to 12.8 mm. The depth sensor cannot see fine wrinkles.
- **Paper is lost at creases.** Folded sheets come out 1.2 to 3.2 mm short
  across each crease.
- **Edges are only partly straight.** A side is held where print runs along
  it or much of it is in doubt; crumpled and curled sides stay irregular.
- **Light is uneven on crumpled pages**, with clipped highlights.
- **Reading is imperfect.** When last measured with the app's reader, receipts
  read 7.2% wrong and handwriting 22.3% on the development set. Text is shown
  as layout (headings, paragraphs, lists and tables, guessed from the page and
  not yet tuned), as lines, or as Markdown.
- **Capture still lets bad scans through.** The after-scan checks and the
  scan screen have not been tried on a phone with real thresholds.
- Not built: splitting a book spread into its two pages; HEIC and TIFF export;
  direct Google Drive sign-in.
- Page size is not yet trustworthy to the 2% the spec asks for.

## How it works

**Capture.** ARKit records a burst: a LiDAR depth map (256 × 192) and the
phone's position for every frame, and up to five full photos (4032 × 3024)
taken at steady moments. While it runs, the screen draws the page's outline
(Apple Vision's document segmentation, for the screen only) and gives one
instruction at a time: "Hold still", "Move closer", "More light". Each photo's
sharpness is measured from the width of its edges, and the sharpest is the
one flattened. The raw burst is kept in a documented
[capture format](docs/CAPTURE_FORMAT.md).

**Stacking.** One depth reading is noisy by about 2 mm. The phone's tracked
position puts every reading of the burst in one frame; each is then nudged to
fit the others and they are averaged, with outliers thrown out. On a table a
stack fits a folded sheet to 0.5–1.2 mm. If the readings disagree, the page
moved, and those nearest the photo that agree are kept.

**Finding the page.** Neither sensor is enough alone. Depth gives the plane
the page lies on. The photo is redrawn as seen from straight above that
plane, and the four sides are looked for there as straight lines, scored by
edge pixels and paper colour. Depth confirms a side where it steps down to
the table. A judge that scores several candidate outlines chooses when the
page is an open spread. If no page is found, the app says so and keeps the
straightened photo, or the photo as taken; the corners can then be set by
hand.

**The shape of the sheet.** Three models, coarse to fine:

1. *Folds.* Flat panels joined at straight, parallel creases, or a smooth
   curve across the bend that may kink where a crease is sharp. The fit
   chooses how many panels, and between panels and curve.
2. *A net.* A mesh with a node every few millimetres is settled on the depth
   readings. Its strings keep their length, because paper does not stretch;
   it resists bending a little, but lets a sharp crease through. The photo's
   print lines and paper edges also shape it. The app always flattens through
   this net.
3. *Parallax* (optional, off). Print on raised paper shifts between photos
   taken a few centimetres apart. That shift sharpens creases the depth
   sensor blurs.

**Unrolling.** Each node of the net already knows its place on the flat
sheet, so laying it flat is a lookup. For each pixel of the flat page the app
finds where it sat in space, then where that landed in the photo, and copies
the colour. The app asks for 300 dpi.

**Trim.** The paper's own edge is followed along each side, what lies outside
is painted white, and the page is squared. If it is shaped like a common
paper size it is made exactly that size. Each trimmed side is then moved onto
a straight line, but only where bare paper lies just inside it.

**Light.** Each panel faces the light at its own angle. The brightness of
bare paper is a map of the light alone, so the app estimates it panel by
panel, ignoring the ink, and divides it out. The light is also evened across
each fold seam.

**Straightening by the print.** Long lines of text and rules are laid down
straight. What wobble is left in them is measured and taken out, and the step
undoes itself if the lines do not come out straighter.

**Orientation and text.** Apple Vision reads the flattened page. The way up
is picked by reading a small copy at all four quarter turns, and the page is
stored upright. The page is read at two sizes and the readings merged line by
line, blocks of small print are read again alone, and lines the reader
skipped are read back from their own strips. All of it happens on the phone.

**PDF, documents, export.** The PDF is the flattened picture with the text
laid over it unseen. A scan is a page of a document; a document is a folder
on the phone that names its captures. Each page can be shown in one of four
looks. Export is a PDF, a JPEG or PNG per page, or the text.

**Uploading captures (optional).** Each capture can be sent as a zip to a
private S3 bucket, so that real scans reach the analysis without a Mac in
between. The app signs the upload itself; the key it holds can add files but
not read or list them, and uploads expire after a week. A build with a key
built in uploads nothing until the person switches on "Share my scans for
testing". The bucket's name and keys are never in this repository.

**Test sheets and scorers.** The app carries four printable sheets: a board
of coded squares (A), an ordinary letter (B), a random speckle (C), and a
page of small and faint print (D). Scans of them are scored off the phone:
`tools/sheets` measures shape error in millimetres on A and C and how far an
outline strays from a rectangle; `tools/read_score.py` measures reading
error; `tools/judge` lets a vision model compare variants blind;
`tools/eval_loop.py` runs a build over a fixed set of captures and reports
each group against noise bands. The sheets
are for scoring only. The app must not recognise them, and a test
(`EvaluationIsolationTests`) fails if the flattening code refers to them.

## History

The work began on 11 December 2026. What was tried, what worked and what
was dropped, with the numbers, is in [docs/HISTORY.md](docs/HISTORY.md). The
plan holds what is true now and what comes next; its old running notes are in
[docs/PLAN_DIARY.md](docs/PLAN_DIARY.md).

## Build

You need a Mac with Xcode 16 or later, XcodeGen, and a LiDAR iPhone. The
simulator has no camera or depth sensor.

```bash
brew install xcodegen
cd App
xcodegen
open FlatScanCapture.xcodeproj
```

The math package builds and tests without a phone, on macOS or Linux:

```bash
cd Packages/FlattenKit
swift test
```

CI runs the package tests on Linux and macOS and builds the app without
signing. Work goes to `main` by pull request; twice an hour a workflow sends
any new `main` to TestFlight. Signing, the release train, the S3 bucket and
the analysis tool are covered in [docs/DEVELOPING.md](docs/DEVELOPING.md),
with the rule for bumping the version.
App usage is in [App/README.md](App/README.md).

## Read more

- [docs/SPEC.md](docs/SPEC.md): what the product is meant to be.
- [docs/BACKLOG.md](docs/BACKLOG.md): what is left to do.
- [docs/PLAN.md](docs/PLAN.md): what is built, what is on and off, and what is
  open.
- [docs/HISTORY.md](docs/HISTORY.md): what was tried and dropped, with the
  measurements.
- [docs/SENSOR.md](docs/SENSOR.md): what the depth sensor can and cannot see on
  paper, measured from the raw maps.
- [docs/EVAL_LOOP.md](docs/EVAL_LOOP.md): scoring a build on a fixed set of
  captures.
- [docs/VERIFICATION.md](docs/VERIFICATION.md): what is tested, what has regressed,
  and the proof each release carries.
- [docs/EVAL_TASKS.md](docs/EVAL_TASKS.md): things to try on the phone.
- [docs/DEVELOPING.md](docs/DEVELOPING.md): building, the scan screen, how
  flattening and reading are wired, CI, the rules of the road.
- [docs/CAPTURE_FORMAT.md](docs/CAPTURE_FORMAT.md): the files a capture
  holds; the contract between the app and the analysis tools.
- [docs/target/v2/README.md](docs/target/v2/README.md): the test sheets, how
  to print them, and the rule that the app must not know them.
- [tools/sheets/README.md](tools/sheets/README.md): the sheet scorers and
  their first run.
- [App/README.md](App/README.md): the app's screens and modes.
- [Packages/FlattenKit/README.md](Packages/FlattenKit/README.md): the math
  package and the `flatscan-analyze` tool.

## Credits

Built by Pete Dapkus and Claude.

The launch screen is drawn after Edwin
Abbott's *Flatland* (1884).

Licence: [PolyForm Strict 1.0.0](LICENSE.md). The source may be read and the app used for noncommercial purposes; it may not be distributed or changed. See [NOTICE.md](NOTICE.md), which also says whom to ask for other terms.
