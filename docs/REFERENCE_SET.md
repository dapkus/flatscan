# The reference set: print, flatbed, bend, scan

Known pages, printed. Each is scanned flat on a flatbed, then bent and scanned with FlatScan, Apple Notes
and Genius Scan. The flatbed picture and the printed words are the truth, so the verdict does not come from
this project. Scoring: [tools/reference_set](../tools/reference_set/README.md).

Times are guesses: the **minimum** about 40 minutes, the **full set** a little over an hour, the minimum included. Do the minimum first; it stands alone.

## 1. Print (5 min)

- [ ] Print [reference_pack.pdf](../tools/reference_set/reference_pack.pdf) on US Letter, one side, **100 % / Actual size**, black.
      A laser printer is best. Minimum: pages 2, 4, 6, 7, 8. Full: pages 1 to 8, and a second copy of 2 and 4. Page 9 says how to pick book pages.
- [ ] Pencil the copy on the back: `a` for the first print of a page, `b` for the second.
- [ ] Measure the 150 mm bar on page 7 with a ruler. Write it in `notes.txt`. If it is short, do not reprint: the flatbed shows the true size.
- [ ] Cut out both receipts on page 6 along the line. They are `R06a` and `R06b`.

## 2. Flatbed, before any bending (1 min a sheet)

**No flatbed? Skip this section for the printed pages.** They are drawn by us, so the scorer measures each scan
against the page as drawn. What is lost: the check on what the printer did to the page. Make up for it with the
ruler: measure the 150 mm bar on page 7, and the width and height of the dot grid's outer frame, to half a
millimetre, in `notes.txt`. Book pages have no drawing, so without a flatbed a book is scored on its words
only, and the Mac session types those from the page. A library or copy shop scanner will do as a flatbed if
it saves colour at 300 dpi with its enhancements off; many do not let you turn them off, and then it is not worth the trip.

- [ ] Clean glass. Sheet face down, roughly straight, lid shut.
- [ ] **300 dpi, colour, PNG or TIFF** (JPEG at top quality will do). The whole glass, not a cropped page.
- [ ] Turn **off**: auto-enhance, sharpen, descreen, text mode, background removal, auto-crop, straighten.
      A Mac's Image Capture: Kind "Color", Image Correction "None".
- [ ] One sheet on the glass at a time, one file each: `R02a_flatbed.png`. Receipts too: the two look alike to the scorer. A sheet bent before its flatbed scan has lost its truth: print another.
- [ ] Books: each page alone, pressed flat: `B02L_flatbed.png`, `B02R_flatbed.png`.

## 3. The shapes

On one sheet, go in the order given; each shape spoils the paper for the ones before it.

| Name | How to make it |
|---|---|
| `flat` | As printed, on the table. |
| `curl` | Roll it, print inwards, round a soup can (about 67 mm across). Hold for 30 seconds, let go, lay it down. Roll Letter pages so that left and right edges rise; roll a receipt from its short end. Measure how high the highest edge stands, and the width between the edges as it lies. Write both in `notes.txt`. |
| `fold` | In half, top to bottom. Press the crease with a nail. Open; let it stand as it likes. |
| `tri` | In thirds, as for an envelope. Press, open. |
| `crumple` | Squeeze into a loose ball, open, smooth twice with the flat of the hand. |
| `hand` | Held up in one hand, by one side, the phone in the other. |
| `open` | A book lying open by itself. |

From the two curl measures, with height *h* and width *w*: radius = (*w*²/4 + *h*²) / 2*h*. The scorer does not need it.

## 4. What to scan

**Minimum: 12 shapes, 36 scans.**

- [ ] R02a: `flat`, `tri`, `crumple`
- [ ] R04a: `curl`, `fold`
- [ ] R06a: `curl`, `crumple`
- [ ] R07a: `curl`, `tri`, `crumple`
- [ ] R08a: `flat`
- [ ] B02: `open` (one opening in the middle of a book, see page 9)

**Full: 14 shapes more, 42 scans.** Of these R08a waits its turn after `flat`.

- [ ] R01a: `curl`
- [ ] R03a: `flat`, `crumple`
- [ ] R05a: `curl`, `hand`
- [ ] R02b: `fold`, `hand`
- [ ] R04b: `tri`, `crumple`
- [ ] R06b: `hand`
- [ ] R08a: `fold`, `crumple`
- [ ] B01, B03: `open` (near the front, near the back)
- [ ] R07a `tri`, scanned a second time with FlatScan straight after the first (take `2`): how much one app differs from itself.

**Two odd shapes more, 6 scans (10 min).** Not rectangles. The scorer has not been tried on these.

- [ ] Print pages 6 and 7 once more. Receipt `R06c`: tear the bottom third off by hand, ragged, and keep the top.
      Grid `R07c`: draw round a saucer or small plate in the middle and cut the disc out.
- [ ] Flatbed each **after** cutting and before anything else, if you have one: `R06c_flatbed.png`, `R07c_flatbed.png`.
- [ ] R06c: `flat`, lying a little askew to the table's edge. R07c: `flat`.

## 5. Scanning each shape (about 75 seconds for three apps)

- [ ] Same table, same light, a table darker than the paper. No flash. Write the light in `notes.txt` once.
- [ ] **Do not touch the sheet between the three apps.** Same shape, three scans, then the next shape. Change which app goes first each time.
- [ ] Take each app's first result. Do not drag corners, crop or pick a filter in any of them. Scan again only if the app
      saved nothing, and write that in `notes.txt`: a failure is a result.
- [ ] **FlatScan:** sharing on. Before the scan put the name in the note (gear → This scan → Note), e.g. `R02a tri`. Nothing to export.
- [ ] **Notes:** new note → attachment button → Scan Documents, on Auto. Leave the filter it starts with. Save. One note for the
      whole session, one scan per shape; share each as PDF.
- [ ] **Genius Scan** (free, no account, no watermark): scan, keep what it chooses, export as JPEG at full size.
- [ ] Write in `notes.txt`: iPhone model, iOS version, FlatScan build, Genius Scan version, the filters Notes and Genius Scan used.

## 6. Names and where they go

`<page><copy>_<shape>_<app>_<take>`: `R02a_tri_notes_1.pdf`, `R06a_curl_genius_1.jpg`, `R02a_tri_flatscan_1.jpg`.
Apps are `flatscan`, `notes`, `genius`. Flatbed: `R02a_flatbed.png`. A book opening in one picture: `B02_open_notes_1.jpg`; one
page of it: `B02L_open_flatscan_1.jpg`. The words of a book page: `B02L.txt`, made by the Mac session.

- [ ] Put the flatbed files, the Notes and Genius Scan files and `notes.txt` in one folder on the Mac (AirDrop from the phone).
- [ ] FlatScan's captures go up to S3 by themselves and are deleted there after 7 days. Tell the Mac session the same week. It finds
      them by their notes, saves each `flattened.jpg` under the name above, and commits the folder to the **private captures repository**.
- [ ] **Nothing scanned goes into this repository.** It is public: a scan can show your table, hand or book.

## 7. Scoring (the Mac session)

```bash
python3 tools/reference_set/score.py --set FOLDER --maps FOLDER/maps --json FOLDER/scores.json
```

1. Read the flatbed rows first: each twin against the page as drawn. That is the floor of the printer, the flatbed and the scorer
   together. If its 95th percentile is over 0.5 mm, find out why before reading on.
2. Look at the maps of the worst rows and of any with `matched` under 90 %.
3. Compare the apps on the same shapes only, as the closing table does. With one scan per shape, a difference smaller than that
   between takes 1 and 2 of R07a says nothing.
4. The misread figure is Tesseract's. The app's own reader, Apple's Vision, runs only on the Mac (`tools/app_reader`); give that beside it, never mixed.

Do not tune on these scans. They are for the verdict.
