#!/usr/bin/env python3
"""Cut a page into readable tiles for a judge to transcribe.

  make_truth_tasks.py picture.png --case NAME [--out DIR] [--turn 90]

A whole page at 300 dpi is too big to read in one look, so it is cut into
overlapping tiles, each small enough to read at full size. The judge
transcribes each tile (truth_from_llm.md); merge_truth.py stitches the tiles
back into a draft reference for the case.

Give the picture the right way up, or say which way to turn it with --turn
(degrees anticlockwise, as PIL counts them).

Output:
  OUT/tiles/<id>.png   the tiles
  OUT/tasks.jsonl      id and tile path
  OUT/layout.json      where each tile sits on the page

Evaluation only.
"""
import argparse, json, os, sys

from PIL import Image

Image.MAX_IMAGE_PIXELS = None


def starts(length, tile, overlap):
    """Tile origins that cover `length` with at least `overlap` shared."""
    if length <= tile:
        return [0]
    step = tile - overlap
    n = -(-(length - tile) // step) + 1
    return [round(i * (length - tile) / (n - 1)) for i in range(n)]


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("picture")
    ap.add_argument("--case", required=True)
    ap.add_argument("--out", default="truth-out")
    ap.add_argument("--turn", type=int, default=0, choices=(0, 90, 180, 270))
    ap.add_argument("--tile-width", type=int, default=1200)
    ap.add_argument("--tile-height", type=int, default=800)
    ap.add_argument("--overlap", type=float, default=0.18, help="share of a tile that neighbours repeat")
    a = ap.parse_args(argv)

    im = Image.open(a.picture).convert("RGB")
    if a.turn:
        im = im.rotate(a.turn, expand=True)
    xs = starts(im.width, a.tile_width, int(a.tile_width * a.overlap))
    ys = starts(im.height, a.tile_height, int(a.tile_height * a.overlap))
    os.makedirs(os.path.join(a.out, "tiles"), exist_ok=True)
    tiles, tasks = [], []
    for r, y in enumerate(ys):
        for c, x in enumerate(xs):
            tid = f"{a.case}_r{r:02d}_c{c:02d}"
            w, h = min(a.tile_width, im.width - x), min(a.tile_height, im.height - y)
            im.crop((x, y, x + w, y + h)).save(os.path.join(a.out, "tiles", tid + ".png"))
            tiles.append({"id": tid, "row": r, "col": c, "x": x, "y": y, "w": w, "h": h})
            tasks.append({"id": tid, "tile": f"tiles/{tid}.png"})
    with open(os.path.join(a.out, "tasks.jsonl"), "w") as fh:
        for t in tasks:
            fh.write(json.dumps(t) + "\n")
    json.dump({"case": a.case, "picture": os.path.basename(a.picture), "turn": a.turn,
               "page": [im.width, im.height], "rows": len(ys), "cols": len(xs), "tiles": tiles},
              open(os.path.join(a.out, "layout.json"), "w"), indent=1)
    print(f"{len(tiles)} tiles ({len(ys)} rows x {len(xs)} columns) in {a.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
