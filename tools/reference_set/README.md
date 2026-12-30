# Reference set

Pages to print whose every word and mark is known, and a scorer that holds an app's picture of one against a
flatbed scan of the same sheet. How to print and scan: [docs/REFERENCE_SET.md](../../docs/REFERENCE_SET.md).

| Page | What is on it | What it adds to sheets A to D (`docs/target/v2`) |
|---|---|---|
| R01, R02, R03 | Full pages of body text at 11, 9 and 7 pt | B has the three sizes on one page; here each fills a page, so a fault in one place does not count against one size |
| R04 | A form: boxes, a 16-row table of numbers, 6 pt small print | Dense numbers |
| R05 | Two columns | Reading order |
| R06 | A receipt, 80 x 240 mm, two copies to cut out | A real narrow strip; D only prints one on a page |
| R07 | Dots 5 mm apart, 42 small markers among them | As A, twice as fine, with little ink, so the paper does not ripple |
| R08 | Black text beside the same size at 60 to 12 % ink; lines of 0.1 to 0.5 mm | Faint ink next to black that places it: is it gone, or only moved? |
| R09 | How to pick pages of a real book | Real curl at a spine |

Every page has a marker in each corner that names it, and a bar to measure (150 mm; 50 mm on the receipt). As with sheets A to D,
**the app and FlattenKit may not look for the markers**.

- `make_pack.py` writes `reference_pack.pdf`, `truth/*.txt` and `layout.json`: `python3 tools/reference_set/make_pack.py`
- `score.py` scores one picture or a folder; `score.py --help` explains each number
- `known_warps.py`, `test_reference_set.py`: pages bent by formula, and the scorer held to the formula

Needs `pip install numpy opencv-python-headless pillow pypdfium2 reportlab`, and Tesseract for the misread figures.

## How far to trust the scorer

Tested on drawn pages: folded, curled and crumpled by formula, then blurred, shaded, grained and JPEG-packed. The tests hold it to
0.05 mm on the mean, 0.10 mm on the 95th percentile and 0.40 mm on the worst point. An unbent page scores under 0.03 mm on the mean.

- The worst point is the weakest number: a patch is 8 mm wide, so a sharp step is smoothed, and a false match can set it. Look at the map.
  Tried by hand on R02 with far worse shapes (not in the tests): crumples three times as deep, a 25 degree fold and a 150 mm curl kept
  the mean within 0.05 mm and the 95th percentile within 0.06, but on the fold the worst point read 17.0 mm where 8.5 was true.
- Text pages say nothing about blank paper. R07 covers the whole page.
- `missing` counts ink that is gone and ink it could not find. A page bent too far to match shows as both unmatched and missing.
- A book's flatbed page is not flat near the spine. Trust the words there, not the mm.
- **Not yet tried on a real print, flatbed or phone picture.**
