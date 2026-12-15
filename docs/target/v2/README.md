# FlatScan test sheets, version 2

Four printed sheets for measuring how well a scan was flattened and how well it reads. The
app carries them as a PDF (`App/FlatScanCapture/TestSheets/`, Letter and A4) so that anyone
with the app can print them and send test scans. This folder holds what made them and the
answers used for scoring.

| Sheet | What is printed | What it measures |
|---|---|---|
| **A** | A board of 10 mm squares with a coded marker in each white square (19 × 25 squares) | Shape, at 432 known corners on a 10 mm pitch. Any piece of the page identifies itself, so nothing is lost on a crumpled sheet. |
| **B** | An ordinary letter: heading, address, paragraphs at 11, 9 and 7 pt, a ruled table, a list. No marks. | Whether flattening helps on a real-looking page: OCR error against `sheetB-text.txt`, and text-line straightness. Also checks that results on A and C are not artefacts of a gridded page. |
| **C** | Random speckle of 0.8 mm dots, about 45 % ink, inside four corner markers | A displacement map at every point: where wrinkles were left and how big. |
| **D** | Type from 12 pt down to 4 pt, print from black down to 10 % grey, a grey step wedge, text on grey, a mock receipt, fine lines, a table, a box to write in | Reading: the smallest and faintest print that survives, tone kept without clipping, receipt fields. |

Every sheet has two scale bars, 150 mm across the foot and 200 mm down the right edge.

All names, addresses, numbers and shops on the sheets are invented.

## Printing

- Print at **100 % / Actual size**, never "fit to page". Black and white is fine.
- A laser printer is best: sheets A and C are nearly half ink, and inkjet ink that heavy
  ripples the paper. With an inkjet, let the sheets dry flat before folding.
- **Measure both bars with a ruler** and record the lengths. In the app, type them on the
  Test sheets screen; they are written into each test scan's notes as `bars 150.2/199.6`.
  This separates the printer's scaling from the scanner's.
- **A sheet that printed small is still good.** "Fit to page" shrinks a sheet by 3–6 %.
  Do not reprint; measure the bars and tell the scorer:
  - print scale = reading ÷ nominal. With an inch ruler: inches × 25.4 ÷ 200 for the long bar.
  - The sheet scorer reads the `bars a/b` note and scales the truth to match.
  - `flatscan-analyze --score-target` takes `--print-scale f` (default 1). All its scores
    stay in real millimetres. Without the flag it prints "measured/expected size" when
    that is more than 1.5 % off, as a hint; it never applies the scale unasked.
  - The scale is used by the scorers only. The app and the flattener never see it.
  - The first printed set (2026-12-14) reads 7 1/2 to 7 17/32 in on the 200 mm bar:
    190.5–191.3 mm, print scale **0.954 ± 0.003**. Its notes should read `bars 143.1/190.8`
    until the 150 mm bar is measured too.
- On sheet D, a laser prints grey as sparse black dots. That is acceptable: the steps only
  need to stay in order. Check that the palest lines and the 4 pt lines printed at all.
- Print two or three copies. Crumpling uses one up, so do it last.

## Scans to make

For each sheet: flat; folded in thirds and opened; folded in half and opened; rolled or
curled; crumpled and opened out. For B and D also: in poor light; with a shadow across it.
The app's Test sheets screen lists these, labels each scan (`sheetB_thirds`, and so on) and
ticks them off.

## Files

- `make_targets.py <outdir> [--paper letter|a4]` makes sheets A to C (numpy, OpenCV 4.7+).
- `make_sheetD.py <outdir> [--paper letter|a4] [--handwriting scan.png [--handwriting-text lines.txt]]`
  makes sheet D (standard library). The handwriting box is blank by default. A scan of real
  writing can be printed into it; that is a person's own hand, so keep such a scan and its
  PDF out of this repository unless they agree.
- `layout-v2.json`, `layout-sheetD.json`: every corner, marker, block and scale bar in mm
  from the page's top-left corner (Letter). `layout-v2-a4.json`, `layout-sheetD-a4.json`: the
  same for A4. Sheet C's speckle differs between Letter and A4, because the area differs.
- `sheetB-order.txt`: sheet B's lines again, with paragraphs and table rows marked by hand for the reading-order
  scores (vocer, vrows). Keep it in step with `sheetB-text.txt` if the sheet changes; the scorer refuses it otherwise.
- `sheetB-text.txt`, `sheetD-text.txt`: the printed text, for OCR scoring. Sheet B's text is
  the same on both papers; `sheetD-text-a4.txt` is identical to the Letter one.
- The app's PDFs are the two generators' outputs joined, four pages, with the PDF's
  "print scaling: none" preference set. Ground-truth pictures are rendered from the PDF
  (`pdftoppm -r 600 -png`) when needed and are not kept here.

## Scoring (done off the phone)

- **A:** find the board's corners, compare with the layout. Report corners found, RMS and
  maximum error after a turn, shift and scale, and RMS after a local fit over 30 mm
  neighbourhoods (the wrinkle part alone).
- **B:** OCR character error by text size; line straightness.
- **C:** rough alignment from the four markers, then dense patch matching against the
  rendered sheet: a map in mm, with RMS and 95th percentile.
- **D:** OCR error per block; the smallest size and the faintest ink read at 95 % or better;
  wedge steps still distinct and in order; receipt fields exactly right out of 16; line pairs
  and handwriting by eye. Always beside the raw photo cropped to the page.

## Rule: the sheets are for scoring only

The app must not know the sheets. It may use what is printed on them only as it would use
print on any document.

- **Allowed:** generic cues used the same way on every page: edges, straight lines, rows of
  text, texture, parallax between photos.
- **Not allowed** anywhere in capture or flattening: detecting the markers or the board,
  checking whether a page is a test sheet, any setting or branch that behaves differently on
  test scans, and any prior taken from the layout (the 10 mm pitch, the page filling Letter
  exactly, where the corners are).
- **In the app** the sheets exist as a PDF and a screen that prints it, records the ruler
  readings, and names the next scan through its label and notes. The flattener never reads
  label or notes. `EvaluationIsolationTests` fails if capture or flattening code refers to
  the test-sheet code, or if that code carries any of the layout.
- **The answers** (layouts, texts, seeds) live here and in the scoring tools, which the app
  does not link.
- **Tuning:** do not tune only on the sheets. Keep the second, fourth, … scan of each sheet
  and shape as a held-out set that no threshold is chosen on, and always report sheet B and
  real documents next to A and C. A change that helps A but not B probably helps gridded
  pages, not paper.
