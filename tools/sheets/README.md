# Sheet scorers (Linux, OpenCV)

Score flattened pictures of the v2 test sheets against `docs/target/v2`. Evaluation
only: nothing here is linked into the app or FlattenKit. Needs `opencv-python` 4.7+.

    pdfimages -j scan.pdf pages/p          # pictures out of an exported PDF
    pdftoppm -r 300 -gray -png App/FlatScanCapture/TestSheets/FlatScanTestSheets-Letter.pdf truth/t

    python3 score_a.py docs/target/v2/layout-v2.json 0.954 out_a pages/p-000.jpg
    python3 score_c.py docs/target/v2/layout-v2.json truth/t-3.png 0.954 out_c pages/p-002.jpg
    python3 outline.py 11.3 outlines.jpg pages/p-*.jpg

`0.954` is the print scale (see `docs/target/v2/README.md`); `11.3` is pixels per real
millimetre, which `score_a.py` prints. Each scorer reports whole-page error after a
turn, shift and scale, and the wrinkle part after a local fit over 30 mm, and writes
an error-map picture.

First run, 2026-12-14, 14 pages from one exported PDF:

| Sheet | Scan | Whole page RMS / worst, mm | Local RMS, mm |
|---|---|---|---|
| A | tri-fold | 1.47 / 3.25 | 0.15 |
| A | crumpled, top part | 1.25 / 3.09 | 0.29 |
| A | crumpled, lower part | 1.53 / 3.35 | 0.21 |
| C | tri-fold | 0.85 / 2.44 | 0.14 |
| C | crumpled, five scans | 0.85 to 3.12 / 2.9 to 12.8 | 0.23 to 2.84 |

On the tri-fold A, rows beside each crease are 8.3 to 9.1 mm apart where 9.54 is true.
Outlines stray from a rectangle by 0.6 to 0.8 mm RMS on three of the four folded pages
(2.5 on the fourth) and by 0.9 to 3.8 mm on the ten crumpled ones.
