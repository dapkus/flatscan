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
test harness for recording captures and has grown into the scanner. The plan
still counts the project as Phase 0: the go or no-go decision on the method
has not been made.

What works today:

- Scan a page with one tap. The scan runs until it has a sharp photo of the
  whole page (0.8 to 4 seconds) and says what it is waiting for.
- Flatten on the phone: flat pages, pages folded into panels, pages that
  curve. Trim to the paper, even out the light, stand the page the way its
  print reads.
- Read the print with Apple Vision. Show the text. Make a PDF whose text can
  be searched and copied.
- Multi-page documents: add, insert, rescan, reorder, turn and delete pages;
  save a PDF, JPEGs or the text through the Files picker; share the PDF; a
  list of past documents, from which several can be shared or deleted at once.
- Keep every raw capture, and optionally send it to a private store for
  analysis.
- Print four test sheets from the app and score scans of them off the phone.

What does not, measured on 14 test pages on 2026-12-14
(see [the plan](docs/PLAN.md#third-round-2026-12-14)):

- **Crumpled paper is not flattened well.** Five crumpled scans of the
  speckle sheet came out between 0.85 and 3.12 mm RMS from true, with worst
  points from 2.9 to 12.8 mm. The depth sensor cannot see fine wrinkles.
- **Paper is lost at creases.** On a tri-folded sheet, rows printed 9.54 mm
  apart come out 8.3 to 9.1 mm apart beside each crease.
- **Edges are not straight.** Outlines stray from a rectangle by 0.6 to
  0.8 mm RMS on three of four folded pages and by 0.9 to 3.8 mm on crumpled
  ones.
- **Light is uneven on crumpled pages**, with clipped highlights.
- **The text export has no structure**: no headings, paragraphs, lists or
  tables, only lines in reading order.
- **Capture still lets bad scans through.** In that run one crumpled sheet
  was saved as two partial pages, one page was saved upside down, and one
  blurred page was accepted.
- Not built: dragging the corners when the outline is wrong; colour, grey and
  black-and-white modes; PNG export; direct Google Drive sign-in.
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
the table. If the outline does not hold up once the page is unrolled, the app
falls back to a depth-only region and says so.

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
paper size it is made exactly that size.

**Light.** Each panel faces the light at its own angle. The brightness of
bare paper is a map of the light alone, so the app estimates it panel by
panel, ignoring the ink, and divides it out. A finer, local evening exists
and is off: it showed no gain a reader could see.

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
on the phone that names its captures. Export is a PDF, a JPEG per page, or
the text.

**Uploading captures (optional).** Each capture can be sent as a zip to a
private S3 bucket, so that real scans reach the analysis without a Mac in
between. The app signs the upload itself; the key it holds can add files but
not read or list them, and uploads expire after a week. A build with a key
built in uploads nothing until the person switches on "Share my scans for
testing". The bucket's name and keys are never in this repository.

**"Iron out wrinkles" (experimental, off).** A small pretrained model, UVDoc,
looks at the flattened picture and proposes a smoother one. Its picture is
kept only if the page's own lines of print are measurably straighter in it.

**Test sheets and scorers.** The app carries four printable sheets: a board
of coded squares (A), an ordinary letter (B), a random speckle (C), and a
page of small and faint print (D). Scans of them are scored off the phone:
`tools/sheets` measures shape error in millimetres on A and C and how far an
outline strays from a rectangle; `tools/read_score.py` measures reading
error; `tools/judge` lets a vision model compare variants blind. The sheets
are for scoring only. The app must not recognise them, and a test
(`EvaluationIsolationTests`) fails if the flattening code refers to them.

## History

All of it so far falls in four days of December 2026.

- **11 December.** Product spec and build plan. The capture format. A bare
  capture app. FlattenKit, the math package, with fold fitting, unfolding and
  stacking, tested on synthetic folded sheets. CI and a TestFlight workflow.
- **12 December.** First builds on a phone through TestFlight. Flattening on
  the phone. The page's edges found from photo and depth together. Captures
  copied to a chosen folder and uploaded to S3.
- **13 December.** Trim, square and scale to the paper's size; light evened
  panel by panel; a verdict after each scan. Bursts taken with the phone
  moving are stacked. Pages that curve are unrolled. The first yardsticks: a
  printed dot target and a text-line score. The net, and parallax between
  photos. Measurements showed that stacking works and that depth cannot see
  wrinkles.
- **14 December.** The app always flattens through the net. UVDoc ironing as
  an option. "What good means" was set: readable by eye, readable by OCR,
  looks flat, in that order. Text reading, the Text tab and the searchable
  PDF. Scan until good, then its screen redesigned after a first user could
  not read it. Output at 300 dpi. Multi-page documents. Test sheets A to D in
  the app. A reading yardstick and a blind judge. Pages stood upright. Then,
  by pull request: page turning and zoom, a tidier camera screen, selecting
  several documents, a launch screen after Abbott's *Flatland*, the sheet
  scorers and their first full run, and a release train for TestFlight (not
  yet in effect; see the plan).

The plan's dated sections hold the measurements behind each step, including
the things tried and dropped.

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

Signing, TestFlight, the S3 bucket and the analysis tool are covered in
[docs/DEVELOPING.md](docs/DEVELOPING.md).

## Read more

- [docs/SPEC.md](docs/SPEC.md): what the product is meant to be.
- [docs/PLAN.md](docs/PLAN.md): the build plan, and what each round of
  measurement showed.
- [docs/DEVELOPING.md](docs/DEVELOPING.md): building, the scan screen, how
  flattening and reading are wired, CI, the rules of the road.
- [docs/CAPTURE_FORMAT.md](docs/CAPTURE_FORMAT.md): the files a capture
  holds; the contract between the app and the analysis tools.
- [docs/target/v2/README.md](docs/target/v2/README.md): the test sheets, how
  to print them, and the rule that the app must not know them.
- [tools/sheets/README.md](tools/sheets/README.md): the sheet scorers and
  their first run.
- [Packages/FlattenKit/README.md](Packages/FlattenKit/README.md): the math
  package and the `flatscan-analyze` tool.

## Credits

Built by Pete Dapkus and Claude.

The "Iron out wrinkles" option uses the UVDoc model by Floor Verhoeven,
Tanguy Magne and Olga Sorkine-Hornung (MIT). See
[THIRD_PARTY.md](THIRD_PARTY.md). The launch screen is drawn after Edwin
Abbott's *Flatland* (1884).

Licence: [PolyForm Strict 1.0.0](LICENSE.md). The source may be read and the app used for noncommercial purposes; it may not be distributed or changed. See [NOTICE.md](NOTICE.md), which also says whom to ask for other terms.
