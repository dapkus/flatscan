#!/usr/bin/env python3
"""Make blind side-by-side panels for a judge to compare variants of a scan.

  make_panels.py ROOT --variants before,after [--out DIR] [--seed 1]

ROOT holds <case>/<variant>.png (or .jpg), the layout the Mac yardstick uses.
For every case that has all the named variants (2 to 4) this picks the hard
regions, generically, and writes one panel picture per region: the same region
cut from each variant at full resolution, side by side, in random order,
lettered A, B, C, D. Nothing in the panel or in tasks.jsonl says which letter
is which variant; that is in private/key.json, which the judge never sees.

Regions, per case:
  difference   where the variants differ most (after lining them up)
  small print  where the text lines are closest together
  edge         corners of the picture, to catch content that was cut off
  control      one region picked at random among the inked ones
  page         the whole page, reduced, for looks and for cut content
  fixed        any --region given by hand

Output:
  OUT/panels/<id>.png     the panels
  OUT/tasks.jsonl         id, panel path, letters, kind of question
  OUT/private/key.json    id -> case, region box, which variant is which letter

Evaluation only. Numpy and PIL; nothing here is linked into the app.
"""
import argparse, json, os, random, sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont

Image.MAX_IMAGE_PIXELS = None
LETTERS = "ABCD"
OUTSIDE = (255, 0, 255)          # magenta: beyond the edge of the picture
PANEL_WIDTH = 1600
SEPARATOR = 6
HEADER = 30


# ---------------------------------------------------------------- helpers

def box_blur(a, r):
    """Mean over a (2r+1) square, by integral image. Edges use what is there."""
    if r <= 0:
        return a.astype(np.float64)
    h, w = a.shape
    ii = np.zeros((h + 1, w + 1), np.float64)
    ii[1:, 1:] = np.cumsum(np.cumsum(a, 0, dtype=np.float64), 1)
    y0 = np.clip(np.arange(h) - r, 0, h); y1 = np.clip(np.arange(h) + r + 1, 0, h)
    x0 = np.clip(np.arange(w) - r, 0, w); x1 = np.clip(np.arange(w) + r + 1, 0, w)
    s = ii[y1][:, x1] - ii[y0][:, x1] - ii[y1][:, x0] + ii[y0][:, x0]
    return s / ((y1 - y0)[:, None] * (x1 - x0)[None, :])


def normalise(g, r):
    """Local contrast: what is left when slow light and shade are taken out."""
    g = g.astype(np.float64)
    mean = box_blur(g, r)
    var = np.maximum(box_blur(g * g, r) - mean * mean, 0)
    return (g - mean) / (np.sqrt(var) + 8.0)


def find_shift(a, b, limit):
    """(dy, dx) with a(y, x) ~ b(y - dy, x - dx), by phase correlation."""
    if a.shape != b.shape or min(a.shape) < 8:
        return 0, 0
    wy = np.hanning(a.shape[0])[:, None]; wx = np.hanning(a.shape[1])[None, :]
    fa = np.fft.rfft2((a - a.mean()) * wy * wx); fb = np.fft.rfft2((b - b.mean()) * wy * wx)
    cross = fa * np.conj(fb)
    r = np.fft.irfft2(cross / (np.abs(cross) + 1e-9), s=a.shape)
    limit = int(max(1, min(limit, a.shape[0] // 2 - 1, a.shape[1] // 2 - 1)))
    ys = np.r_[0:limit + 1, a.shape[0] - limit:a.shape[0]]
    xs = np.r_[0:limit + 1, a.shape[1] - limit:a.shape[1]]
    sub = r[np.ix_(ys, xs)]
    if sub.max() < 4 * np.abs(r).mean():          # no clear peak: do not move
        return 0, 0
    iy, ix = np.unravel_index(np.argmax(sub), sub.shape)
    dy = int(ys[iy]); dx = int(xs[ix])
    if dy > a.shape[0] // 2: dy -= a.shape[0]
    if dx > a.shape[1] // 2: dx -= a.shape[1]
    return dy, dx


def cut(rgb, x, y, w, h):
    """The box from an RGB array; magenta where the box leaves the picture."""
    out = np.empty((h, w, 3), np.uint8); out[:] = OUTSIDE
    H, W = rgb.shape[:2]
    sx0, sy0 = max(0, x), max(0, y); sx1, sy1 = min(W, x + w), min(H, y + h)
    if sx1 > sx0 and sy1 > sy0:
        out[sy0 - y:sy1 - y, sx0 - x:sx1 - x] = rgb[sy0:sy1, sx0:sx1]
    return out


def grey_of(rgb):
    return rgb[..., 0] * 0.299 + rgb[..., 1] * 0.587 + rgb[..., 2] * 0.114


def peaks(score, count, size, taken):
    """Top places in a score map, none overlapping one already taken."""
    score = score.copy()
    for (py, px) in taken:
        score[max(0, py - size[0]):py + size[0], max(0, px - size[1]):px + size[1]] = -np.inf
    found = []
    for _ in range(count):
        if not np.isfinite(score).any() or score.max() <= 0:
            break
        py, px = np.unravel_index(np.argmax(score), score.shape)
        found.append((int(py), int(px)))
        score[max(0, py - size[0]):py + size[0], max(0, px - size[1]):px + size[1]] = -np.inf
    return found


def line_pitch(ink):
    """Spacing of text lines in a patch of ink (True = ink), and how regular.

    Text gives a row (or column, if the page lies on its side) profile that
    repeats line after line. The lag of the first strong peak of its
    autocorrelation is the line spacing, which stands for the size of print.
    """
    best = (None, 0.0)
    for axis in (1, 0):
        p = ink.mean(axis=axis).astype(np.float64)
        p -= p.mean()
        if p.std() < 1e-3:
            continue
        ac = np.correlate(p, p, "full")[len(p) - 1:]
        ac /= ac[0] + 1e-12
        lo, hi = 3, min(60, len(ac) - 2)
        for lag in range(lo, hi):
            if ac[lag] > 0.3 and ac[lag] >= ac[lag - 1] and ac[lag] >= ac[lag + 1]:
                if ac[lag] > best[1]:
                    best = (lag, float(ac[lag]))
                break
    return best


def font(size):
    for path in ("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
                 "/System/Library/Fonts/Helvetica.ttc", "/Library/Fonts/Arial Bold.ttf"):
        if os.path.exists(path):
            try:
                return ImageFont.truetype(path, size)
            except OSError:
                pass
    return ImageFont.load_default()


def compose(cells, letters):
    """Cells side by side under their letters."""
    h = max(c.shape[0] for c in cells)
    w = sum(c.shape[1] for c in cells) + SEPARATOR * (len(cells) - 1)
    panel = Image.new("RGB", (w, h + HEADER), (0, 0, 0))
    draw = ImageDraw.Draw(panel); f = font(22)
    x = 0
    for cell, letter in zip(cells, letters):
        draw.rectangle([x, 0, x + cell.shape[1] - 1, HEADER - 1], fill=(255, 255, 255))
        draw.text((x + 8, 2), letter, fill=(0, 0, 0), font=f)
        panel.paste(Image.fromarray(cell), (x, HEADER))
        x += cell.shape[1] + SEPARATOR
    return panel


# ---------------------------------------------------------------- one case

def load_case(folder, variants):
    """RGB arrays, all at the first variant's size, or None if one is missing."""
    arrays = []
    for v in variants:
        path = next((os.path.join(folder, v + e) for e in (".png", ".jpg", ".jpeg")
                     if os.path.exists(os.path.join(folder, v + e))), None)
        if path is None:
            return None
        im = Image.open(path).convert("RGB")
        if arrays and im.size != (arrays[0].shape[1], arrays[0].shape[0]):
            im = im.resize((arrays[0].shape[1], arrays[0].shape[0]), Image.LANCZOS)
        arrays.append(np.asarray(im))
    return arrays


def plan_regions(arrays, a, rng):
    """Region boxes (x, y, w, h, kind, zoom) in full-resolution pixels."""
    H, W = arrays[0].shape[:2]
    n = len(arrays)
    cw = (PANEL_WIDTH - SEPARATOR * (n - 1)) // n          # one cell, panel pixels
    ch = int(min(a.cell_height, max(240, cw * 0.62)))
    f = max(1, int(round(W / 800)))                          # working scale
    small = [np.asarray(Image.fromarray(x).resize((W // f, H // f), Image.BOX).convert("L"), np.float64)
             for x in arrays]
    norm = [normalise(s, 12) for s in small]
    shifts = [(0, 0)] + [find_shift(norm[0], m, 0.03 * norm[0].shape[1]) for m in norm[1:]]
    content = box_blur(np.abs(norm[0]), 6) > 0.25           # where there is print or texture
    diff = np.zeros_like(norm[0])
    moved = [norm[0]]
    for m, (dy, dx) in zip(norm[1:], shifts[1:]):
        moved.append(np.roll(np.roll(m, dy, 0), dx, 1))
    for i in range(n):
        for j in range(i + 1, n):
            diff = np.maximum(diff, np.abs(moved[i] - moved[j]))
    rh, rw = max(2, ch // f // 2), max(2, cw // f // 2)      # half a region, working pixels
    diff_score = box_blur(diff * content, min(rh, rw))
    edge = max(rh, rw) // 3
    diff_score[:edge] = diff_score[-edge:] = 0; diff_score[:, :edge] = diff_score[:, -edge:] = 0

    regions, taken = [], []

    def add(cy, cx, kind, zoom=1):                           # centre, working pixels
        w, h = cw // zoom, ch // zoom
        x = int(np.clip(cx * f - w // 2, 0, max(0, W - w))); y = int(np.clip(cy * f - h // 2, 0, max(0, H - h)))
        regions.append((x, y, w, h, kind, zoom)); taken.append((cy, cx))

    for (ry, rx, rw_, rh_) in a.fixed:                       # by hand, as shares of the page
        regions.append((int(rx * W), int(ry * H), max(32, int(rw_ * W)), max(32, int(rh_ * H)), "fixed", 1))
    for (py, px) in peaks(diff_score, a.differences, (rh, rw), taken):
        add(py, px, "difference")

    # Small print: tiles of the first variant, by line spacing.
    g2 = np.asarray(Image.fromarray(arrays[0]).resize((W // 2, H // 2), Image.BOX).convert("L"), np.float64)
    ink_all = g2 < box_blur(g2, 24) * 0.78
    t = 160
    pitch = np.zeros(((H // 2) // (t // 2) + 1, (W // 2) // (t // 2) + 1))
    for iy, y in enumerate(range(0, H // 2 - t + 1, t // 2)):
        for ix, x in enumerate(range(0, W // 2 - t + 1, t // 2)):
            ink = ink_all[y:y + t, x:x + t]
            share = ink.mean()
            if 0.02 < share < 0.4:
                lag, strength = line_pitch(ink)
                if lag:
                    pitch[iy, ix] = strength / lag            # close lines, clearly periodic
    small_score = np.zeros_like(diff_score)
    for iy in range(pitch.shape[0]):
        for ix in range(pitch.shape[1]):
            if pitch[iy, ix] > 0:
                cy = (iy * (t // 2) + t // 2) * 2 // f; cx = (ix * (t // 2) + t // 2) * 2 // f
                if cy < small_score.shape[0] and cx < small_score.shape[1]:
                    small_score[cy, cx] = pitch[iy, ix]
    for (py, px) in peaks(small_score, a.small_print, (rh // 2, rw // 2), taken):
        add(py, px, "small print", zoom=2)

    corners = [(0, 0), (0, W), (H, 0), (H, W)]
    rng.shuffle(corners)
    for (cy, cx) in corners[:a.edges]:
        add(cy // f, cx // f, "edge")

    inked = np.argwhere(box_blur(content.astype(np.float64), min(rh, rw)) > 0.3)
    for _ in range(a.controls):
        free = [(int(y), int(x)) for y, x in inked
                if all(abs(y - ty) > rh or abs(x - tx) > rw for ty, tx in taken)]
        if not free:
            break
        cy, cx = free[rng.randrange(len(free))]
        add(cy, cx, "control")
    return regions, shifts, f


def region_cells(arrays, shifts, f, box):
    x, y, w, h, kind, zoom = box
    margin = 40
    ref = cut(arrays[0], x - margin, y - margin, w + 2 * margin, h + 2 * margin)
    ref_n = normalise(grey_of(ref), 10)
    cells, moves = [], []
    for arr, (dy, dx) in zip(arrays, shifts):
        gx, gy = x - dx * f, y - dy * f                       # after the page-wide shift
        if arr is arrays[0]:
            ry = rx = 0
        else:
            near = cut(arr, gx - margin, gy - margin, w + 2 * margin, h + 2 * margin)
            ry, rx = find_shift(ref_n, normalise(grey_of(near), 10), margin)
        cell = cut(arr, gx - rx, gy - ry, w, h)
        if zoom != 1:
            cell = np.asarray(Image.fromarray(cell).resize((w * zoom, h * zoom), Image.LANCZOS))
        cells.append(cell); moves.append([int(dx * f + rx), int(dy * f + ry)])
    return cells, moves


def page_cells(arrays, max_height):
    n = len(arrays)
    cw = (PANEL_WIDTH - SEPARATOR * (n - 1)) // n
    cells = []
    for arr in arrays:
        im = Image.fromarray(arr)
        s = min(cw / im.width, max_height / im.height)
        cells.append(np.asarray(im.resize((max(1, int(im.width * s)), max(1, int(im.height * s))), Image.LANCZOS)))
    return cells


QUESTIONS = {
    "region": ["transcripts", "most_readable", "defects"],
    "small print": ["transcripts", "most_readable", "defects"],
    "edge": ["transcripts", "most_readable", "defects", "cut_content"],
    "page": ["defects", "cut_content", "looks"],
}


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("root")
    ap.add_argument("--variants", required=True, help="2 to 4 variant names, comma separated")
    ap.add_argument("--out", default="judge-out")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--cases", help="only these cases, comma separated")
    ap.add_argument("--differences", type=int, default=2)
    ap.add_argument("--small-print", type=int, default=1)
    ap.add_argument("--edges", type=int, default=2)
    ap.add_argument("--controls", type=int, default=1)
    ap.add_argument("--no-page", action="store_true")
    ap.add_argument("--cell-height", type=int, default=520)
    ap.add_argument("--page-height", type=int, default=1100)
    ap.add_argument("--region", action="append", default=[],
                    help="a fixed region for every case: x,y,w,h as shares of the page (0-1)")
    a = ap.parse_args(argv)
    variants = [v for v in a.variants.split(",") if v]
    if not 2 <= len(variants) <= 4:
        sys.exit("give 2 to 4 variants")
    a.fixed = []
    for r in a.region:
        x, y, w, h = (float(v) for v in r.split(","))
        a.fixed.append((y, x, w, h))

    cases = sorted(d for d in os.listdir(a.root) if os.path.isdir(os.path.join(a.root, d)))
    if a.cases:
        cases = [c for c in cases if c in a.cases.split(",")]
    os.makedirs(os.path.join(a.out, "panels"), exist_ok=True)
    os.makedirs(os.path.join(a.out, "private"), exist_ok=True)

    entries, skipped = [], []
    for case in cases:
        arrays = load_case(os.path.join(a.root, case), variants)
        if arrays is None:
            skipped.append(case); continue
        rng = random.Random(f"{a.seed}/{case}")
        regions, shifts, f = plan_regions(arrays, a, rng)
        for box in regions:
            cells, moves = region_cells(arrays, shifts, f, box)
            entries.append({"case": case, "kind": box[4], "box": list(box[:4]), "zoom": box[5],
                            "cells": cells, "moves": moves})
        if not a.no_page:
            entries.append({"case": case, "kind": "page", "box": [0, 0, arrays[0].shape[1], arrays[0].shape[0]],
                            "zoom": 0, "cells": page_cells(arrays, a.page_height), "moves": None})
        print(f"{case}: {len(regions) + (0 if a.no_page else 1)} panels", flush=True)

    # Ids say nothing of the case or the kind; the order is shuffled.
    order = list(range(len(entries)))
    random.Random(f"{a.seed}/order").shuffle(order)
    key, tasks = {}, []
    for number, index in enumerate(order, 1):
        e = entries[index]
        pid = f"p{number:04d}"
        perm = list(range(len(variants)))
        random.Random(f"{a.seed}/{e['case']}/{e['kind']}/{e['box']}").shuffle(perm)
        letters = LETTERS[:len(variants)]
        panel = compose([e["cells"][i] for i in perm], letters)
        panel.save(os.path.join(a.out, "panels", pid + ".png"))
        shown = {"difference": "region", "control": "region", "fixed": "region"}.get(e["kind"], e["kind"])
        tasks.append({"id": pid, "panel": f"panels/{pid}.png", "letters": list(letters), "kind": shown,
                      "zoom": e["zoom"] if e["zoom"] > 1 else 1, "questions": QUESTIONS[shown]})
        key[pid] = {"case": e["case"], "kind": e["kind"], "box": e["box"], "zoom": e["zoom"],
                    "letters": {letters[k]: variants[i] for k, i in enumerate(perm)}, "moves": e["moves"]}
    with open(os.path.join(a.out, "tasks.jsonl"), "w") as fh:
        for t in tasks:
            fh.write(json.dumps(t) + "\n")
    json.dump({"seed": a.seed, "variants": variants, "root": os.path.abspath(a.root), "panels": key},
              open(os.path.join(a.out, "private", "key.json"), "w"), indent=1)
    print(f"{len(tasks)} panels for {len(cases) - len(skipped)} cases in {a.out}"
          + (f"; skipped (a variant is missing): {', '.join(skipped)}" if skipped else ""))
    return 0


if __name__ == "__main__":
    sys.exit(main())
