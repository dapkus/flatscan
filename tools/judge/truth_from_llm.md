# Drafting a reference transcript with a judge

The reading scores need a reference: the true text of the page. Typing one
by hand is slow. A capable vision model can draft it, if the draft is made
carefully and marked for what it is.

## Steps

1. Pick the best picture of the page: flat if there is one, 300 dpi, the
   right way up.
2. Cut it into tiles:

   ```
   tools/judge/make_truth_tasks.py page.png --case flat-arkit-20261213-083208 --out truth-083208
   ```

3. Give a judge `truth-083208/tasks.jsonl`, the `tiles/` folder and the
   instructions below. It writes `pass1.jsonl`.
4. Give a **second, separate** judge the same, with no sight of the first
   pass. It writes `pass2.jsonl`.
5. Stitch:

   ```
   tools/judge/merge_truth.py truth-083208/layout.json pass1.jsonl pass2.jsonl --out flat-arkit-20261213-083208.txt
   ```

   Lines the two passes read differently are marked with a `# CHECK`
   comment giving the other reading. A person, or a third pass shown only
   those tiles, settles them.
6. The file starts with `# LLM draft, unreviewed`. Change that line when a
   person has checked it. The scorers skip lines that start with `#`.

A draft made from one variant's picture leans toward that variant: its
slips become "truth". Draft from the raw photo or from a flat capture of the
same page, not from the variant under test.

## One line of the file per line of print

This holds for a transcript typed by hand too. The scorers look for each
line of the file, unbroken, somewhere in the reading. The reading goes line
by line, and across a spread or beside a side panel it runs on into
whatever sits next to the line. So a paragraph typed as one long line never
matches whole, and its error rate says nothing about the reading. On a
cookbook spread (15 Dec), paragraph lines gave 37 to 43 % misread; the same
words, one printed line per line, gave 0.5 %. Keep words broken at a line's
end as printed, hyphen and all, and give each column's line its own line of
the file. Text the file leaves out (the other page of a spread, say) costs
nothing, so transcribing one page of a spread is fine.

## Instructions for the judge

You are transcribing a page of a paper document from tiles: overlapping
pieces of the page, each shown at full size. Work through `tasks.jsonl` in
order; for each task open its tile and append one line to your output file.

Rules:

- **Read only this tile.** Do not carry words over from a neighbouring tile
  or fill in what "must" be there.
- **Exactly as printed:** case, punctuation, digits, spacing between
  columns reduced to single spaces. Do not correct spelling.
- **One entry per line of print,** top to bottom. For side-by-side columns,
  each column's line is its own entry.
- **Unreadable characters** are `▯`, one for each as nearly as you can tell.
- **Cut lines:** a line that runs off the left or right edge of the tile is
  still transcribed, as far as it shows, with `cut_left` or `cut_right` set.
  A line cut through by the top or bottom edge, with under half its height
  showing, is left out.
- **Where:** give `y`, the height of the line's middle as a share of the
  tile's height (0 at the top, 1 at the bottom), and `x`, where the line
  starts as a share of the tile's width. Two decimals are enough; it is used
  only to match lines between tiles.
- **Not print:** for handwriting set `"hand": true`; leave out stains,
  folds and pictures. Describe nothing.

One JSON object per tile:

```json
{"id": "flat-arkit-20261213-083208_r01_c00",
 "lines": [
  {"y": 0.08, "x": 0.05, "text": "Thank you for your payment of $1,482.60", "cut_left": false, "cut_right": false},
  {"y": 0.14, "x": 0.05, "text": "received on 14 December 2026. Your refer", "cut_left": false, "cut_right": true}
 ]}
```

An empty tile is `{"id": "...", "lines": []}`.
