#!/usr/bin/env python3
"""Evening the light on a crumpled page: the prototype of FlattenKit's CreaseShadows.swift.

This file and the Swift do the same steps with the same numbers, so that what was
measured here (README.md beside this file) says something about the Swift.

  crease_shadows.py in.jpg out.png [--dpi 287] [--step 0.07] [--kernel-mm 8]

The steps:
  1. The page is everything but the white painted round it (white that touches the
     picture's border).
  2. A grid of 2 mm cells; in each the level 90% of its pixels lie below, per channel:
     paper, not the thin strokes of print on it.
  3. Close the grid over 8 mm (a running maximum, then a running minimum): print and
     tints narrower than that are filled from the paper beside them.
  4. Cells under half as bright as their surroundings are pictures.
  5. Start from the cells within 7% of the page's own paper level and take in, step by
     step, every cell that differs by 7% at most, in every channel, from a neighbour
     already taken. Light changes gradually over paper; print has an edge. What is not
     reached (a grey block, a picture, a shadow with a hard edge all round) is left
     alone: its background is filled in from the paper round it.
  6. Divide every pixel by the background at its place, as EvenLight.swift does (white
     point and all); what comes out above paper white is squeezed in under 255.

Evaluation only: nothing here is linked into the app or FlattenKit.
"""
import math, sys, time
import numpy as np

LUM = np.array([0.299, 0.587, 0.114])          # red, green, blue

DEFAULTS = dict(cell=0.002, percentile=0.9, kernel=0.008, wide=0.05, content_share=0.5,
                seed_share=0.93, follow_step=0.07, min_paper=0.25, paper_white=240.0,
                max_gain=3.0, min_gain=0.5, white_share=0.15, max_colour_change=1.0 / 3,
                neutral_tolerance=0.03)


def outside_mask(rgb, ignore=((255, 255, 255),)):
    """Pixels of an ignored colour joined to the picture's border through others like them."""
    h, w = rgb.shape[:2]
    flat = np.zeros((h, w), bool)
    for c in ignore:
        flat |= (rgb == np.array(c, np.uint8)).all(axis=2)
    import cv2
    n, lab = cv2.connectedComponents(flat.astype(np.uint8), connectivity=4)
    edge = np.unique(np.concatenate([lab[0], lab[-1], lab[:, 0], lab[:, -1]]))
    return flat & np.isin(lab, edge[edge > 0])


def paper_grid(rgb, inside, cell, percentile):
    """Per cell and channel the level `percentile` of its page pixels lie below; -1 where
    under 30% of the cell is page."""
    h, w = rgb.shape[:2]
    gh, gw = -(-h // cell), -(-w // cell)
    v = np.full((gh, gw, 3), -1.0)
    for gy in range(gh):
        ys = slice(gy * cell, min(h, gy * cell + cell))
        for gx in range(gw):
            xs = slice(gx * cell, min(w, gx * cell + cell))
            m = inside[ys, xs]
            n, total = int(m.sum()), m.size
            if n == 0 or n * 10 < total * 3:
                continue
            want = max(1, math.ceil(n * (1 - percentile)))        # the want-th brightest
            px = rgb[ys, xs][m]
            v[gy, gx] = np.partition(px, n - want, axis=0)[n - want]
    return v


def running_extreme(a, r, maximum):
    """Maximum (or minimum) over a square of radius r; unknown cells (-1) take no part."""
    if r <= 0:
        return a.copy()
    known = a[..., :1] >= 0
    pad = (-np.inf if maximum else np.inf)
    x = np.where(known, a, pad)
    f = np.maximum if maximum else np.minimum
    for axis in (1, 0):
        out = x.copy()
        for k in range(1, r + 1):
            for sgn in (-1, 1):
                sh = np.full_like(x, pad)
                src = [slice(None)] * 3; dst = [slice(None)] * 3
                if sgn > 0:
                    src[axis] = slice(k, None); dst[axis] = slice(0, -k)
                else:
                    src[axis] = slice(0, -k); dst[axis] = slice(k, None)
                if k < x.shape[axis]:
                    sh[tuple(dst)] = x[tuple(src)]
                out = f(out, sh)
        x = out
    return np.where(np.isfinite(x), x, -1.0)


def running_mean(a, r):
    """Mean over a square of radius r, of known cells only; -1 where none is in reach."""
    if r <= 0:
        return a.copy()
    known = (a[..., 0] >= 0)
    s = np.where(known[..., None], a, 0.0)
    gh, gw = known.shape
    cs = np.zeros((gh + 1, gw + 1, a.shape[2])); cs[1:, 1:] = s.cumsum(0).cumsum(1)
    cn = np.zeros((gh + 1, gw + 1)); cn[1:, 1:] = known.cumsum(0).cumsum(1)
    y0 = np.maximum(0, np.arange(gh) - r); y1 = np.minimum(gh, np.arange(gh) + r + 1)
    x0 = np.maximum(0, np.arange(gw) - r); x1 = np.minimum(gw, np.arange(gw) + r + 1)
    box = lambda t: t[y1][:, x1] - t[y0][:, x1] - t[y1][:, x0] + t[y0][:, x0]
    n = box(cn)
    return np.where(n[..., None] > 0, box(cs) / np.maximum(n[..., None], 1), -1.0)


def follow(back, start, allowed, step):
    """Cells reached from `start` through neighbours (up, down, left, right) that differ
    by `step` at most in every channel."""
    lg = np.log(np.maximum(back, 1.0))
    lim = math.log(1 + step)
    right = np.abs(lg[:, 1:] - lg[:, :-1]).max(axis=2) <= lim       # cell (y, x) with (y, x+1)
    down = np.abs(lg[1:] - lg[:-1]).max(axis=2) <= lim              # cell (y, x) with (y+1, x)
    taken = start & allowed
    while True:
        new = np.zeros_like(taken)
        new[:, 1:] |= taken[:, :-1] & right
        new[:, :-1] |= taken[:, 1:] & right
        new[1:] |= taken[:-1] & down
        new[:-1] |= taken[1:] & down
        new &= allowed & ~taken
        if not new.any():
            return taken
        taken |= new


def fill(back, have):
    """Cells not in `have` take the background round them: ring by ring inward (the mean
    of the filled cells among the eight neighbours), then relaxed forty times (each the
    mean of the three-by-three round it) so that no seam shows."""
    back = np.where(have[..., None], back, 0.0)
    filled = have.copy()
    hole = ~have

    def box(a):
        p = np.pad(a, ((1, 1), (1, 1)) + ((0, 0),) * (a.ndim - 2))
        gh, gw = a.shape[:2]
        return sum(p[dy:dy + gh, dx:dx + gw] for dy in range(3) for dx in range(3))

    while not filled.all():
        n = box(filled.astype(float))
        s = box(np.where(filled[..., None], back, 0.0))
        new = ~filled & (n > 0)
        if not new.any():
            break
        back[new] = s[new] / n[new][:, None]
        filled |= new
    if hole.any() and filled.any():
        ones = box(filled.astype(float))
        for _ in range(40):
            m = box(np.where(filled[..., None], back, 0.0)) / np.maximum(ones[..., None], 1)
            back[hole & filled] = m[hole & filled]
    return back, filled


def sheet_colour(grid, paper, light, share):
    """The middle colour of the brightest share of the paper cells, each divided by the
    light there (EvenLight.swift's sheetColour)."""
    idx = np.flatnonzero(paper.ravel() & (light.ravel() > 1))
    if len(idx) < 8:
        return None
    g = grid.reshape(-1, 3)[idx] / light.ravel()[idx][:, None]
    l = g @ LUM
    order = np.argsort(-l, kind="stable")[: max(8, int(len(idx) * share))]
    top = np.sort(g[order], axis=0)
    return top[len(order) // 2]


def chroma(p):
    l = float(p @ LUM)
    return float(np.abs(p / l - 1).max()) if l > 0 else 0.0


def even_crease_shadows(rgb, pixels_per_meter, ignore=((255, 255, 255),), **options):
    """Returns (picture, report). `rgb` is height x width x 3, 8 bits, red first."""
    o = dict(DEFAULTS); o.update(options)
    report = dict(applied=False, colourCorrected=False, reason=None)
    start = time.time()
    h, w = rgb.shape[:2]
    cell = max(2, int(round(o["cell"] * pixels_per_meter)))
    inside = ~outside_mask(rgb, ignore)
    grid = paper_grid(rgb, inside, cell, o["percentile"])
    known = grid[..., 0] >= 0
    if known.sum() < 16:
        report["reason"] = "too little of the picture is page"
        return rgb, report

    # 3. Close: print narrower than the kernel is filled from the paper beside it.
    r = max(1, math.ceil(o["kernel"] / 2 * pixels_per_meter / cell))
    back = running_extreme(running_extreme(grid, r, True), r, False)

    # 4. Pictures: far darker than their surroundings.
    rw = max(r + 1, math.ceil(o["wide"] / 2 * pixels_per_meter / cell))
    around = running_mean(running_extreme(back, rw, True), rw)
    l, la = back @ LUM, around @ LUM
    picture = known & (l < o["content_share"] * la)

    # 5. Follow the paper through gradual changes of light.
    allowed = known & ~picture
    if not allowed.any():
        report["reason"] = "too little bare paper to go by (a page printed all over)"
        return rgb, report
    # Where to start: the cells within a little of the page's own paper level (the level
    # nine tenths of the cells lie below), in every channel. A block of tint or a patch
    # of shade is not a start, however big; it is reached only if the light leads there.
    ref = np.array([np.sort(back[..., c][allowed])[min(int(allowed.sum()) - 1, int(allowed.sum() * 0.9))] for c in range(3)])
    seed = (back >= o["seed_share"] * ref[None, None, :]).all(axis=2)
    paper = follow(back, allowed & seed, allowed, o["follow_step"])
    report["pictureShare"] = round(float(picture.sum() / known.sum()), 3)
    report["followedShare"] = round(float(paper.sum() / known.sum()), 3)
    if paper.sum() < o["min_paper"] * known.sum():
        report["reason"] = "too little bare paper to go by (a page printed all over)"
        return rgb, report
    back, filled = fill(back, paper)
    back = running_mean(np.where(filled[..., None], back, -1.0), 1)
    # The closing rides the brightest paper within its reach, a little above the paper's
    # usual level. Bring it down by the middle ratio of the paper cells to it (a few
    # percent at most), so that ordinary paper comes out at paper white, not under it.
    ratio = np.sort((grid[paper] @ LUM) / np.maximum(back[paper] @ LUM, 1.0))
    back = np.where(back >= 0, back * min(1.0, max(0.95, float(ratio[len(ratio) // 2]))), -1.0)
    back_lum = np.where(back[..., 0] >= 0, back @ LUM, -1.0)

    # The sheet's colour, and whether a modest change makes it neutral (as EvenLight.swift).
    sheet = sheet_colour(grid, paper & known, back_lum, o["white_share"])
    if sheet is None or sheet @ LUM <= 0:
        report["reason"] = "too little bare paper to go by"
        return rgb, report
    lo, hi = 1 / (1 + o["max_colour_change"]), 1 + o["max_colour_change"]
    sheet_lum = float(sheet @ LUM)
    gains = np.clip(np.where(sheet > 0, sheet_lum / np.maximum(sheet, 1e-9), hi), lo, hi)
    colour = chroma(sheet * gains) <= o["neutral_tolerance"]
    levels = np.sort(back_lum[paper])
    own = levels[min(len(levels) - 1, int(len(levels) * 0.9))]
    target = o["paper_white"] if colour else min(o["paper_white"], own)

    # 6. Divide.
    fy = (np.arange(h) + 0.5) / cell - 0.5
    fx = (np.arange(w) + 0.5) / cell - 0.5
    gh, gw = known.shape
    y0 = np.clip(np.floor(fy).astype(int), 0, gh - 1); y1 = np.minimum(gh - 1, y0 + 1)
    x0 = np.clip(np.floor(fx).astype(int), 0, gw - 1); x1 = np.minimum(gw - 1, x0 + 1)
    ty = np.clip(fy - y0, 0, 1)[:, None, None]; tx = np.clip(fx - x0, 0, 1)[None, :, None]
    okc = (back[..., :1] >= 0).astype(float)
    b0 = np.where(okc > 0, back, 0.0)

    def corner(ys, xs, wt):
        return b0[ys][:, xs] * wt * okc[ys][:, xs], wt * okc[ys][:, xs]
    parts = [corner(y0, x0, (1 - tx) * (1 - ty)), corner(y0, x1, tx * (1 - ty)),
             corner(y1, x0, (1 - tx) * ty), corner(y1, x1, tx * ty)]
    wsum = sum(p[1] for p in parts)
    b = sum(p[0] for p in parts) / np.maximum(wsum, 1e-12)
    bl = b @ LUM
    g = np.clip(target / np.maximum(bl, 1e-9), o["min_gain"], o["max_gain"])[..., None]
    if colour:
        g = g * np.where(b > 1, np.clip(bl[..., None] / np.maximum(b, 1e-9), lo, hi), 1.0)
    v = rgb.astype(np.float64) * g
    # Brighter than paper white: squeezed into the room left under 255, all three
    # channels by the same factor so that the colour does not turn.
    white = o["paper_white"]
    room = 254.5 - white
    top = v.max(axis=2)
    if room > 0:
        squeezed = white + room * (1 - np.exp((white - top) / room))
        v = v * np.where(top > white, squeezed / np.maximum(top, 1e-9), 1.0)[..., None]
    out = np.clip(np.floor(v + 0.5), 0, 255).astype(np.uint8)
    change = inside & (wsum[..., 0] > 0) & (bl > 1)
    out = np.where(change[..., None], out, rgb)
    def spread(g):       # how uneven the followed paper is: standard deviation over mean, percent
        v = (g @ LUM)[paper]
        return round(float(100 * v.std() / v.mean()), 2)
    report.update(spreadBeforePercent=spread(grid),
                  spreadAfterPercent=spread(paper_grid(out, inside, cell, o["percentile"])))
    report.update(applied=True, colourCorrected=bool(colour),
                  reason=None if colour else "the paper is coloured: only the brightness was evened",
                  colourGains=[round(float(x), 3) for x in gains] if colour else [1, 1, 1],
                  target=float(target), seconds=round(time.time() - start, 2))
    return out, report


def main():
    import cv2
    a = sys.argv[1:]
    opt = {}
    dpi = 11.3 * 25.4          # the test pages: 11.3 pixels a millimetre
    while len(a) > 2:
        k, val = a[-2], float(a[-1]); a = a[:-2]
        if k == "--dpi": dpi = val
        elif k == "--step": opt["follow_step"] = val
        elif k == "--kernel-mm": opt["kernel"] = val / 1000
        else: raise SystemExit(__doc__)
    if len(a) != 2:
        raise SystemExit(__doc__)
    rgb = cv2.imread(a[0])[..., ::-1]
    out, report = even_crease_shadows(np.ascontiguousarray(rgb), dpi / 0.0254, **opt)
    cv2.imwrite(a[1], out[..., ::-1])
    print(a[0], report)


if __name__ == "__main__":
    main()
