#!/usr/bin/env python3
"""Does the light evening add shade the photo does not have? One line per case.

  tools/shade_added.py --captures DIR --out OUT [--repo DIR] [--set dev | --cases 233141,161909]
                       [--jobs 3] [--maps DIR] [--json FILE]

Each case is flattened twice by the same build, as the app does and with `--no-shading`.
The geometry is the same in both, so the two pictures differ only by what the tone step
did. Each is cut into cells of 4 mm; a cell's paper light is the 90th percentile of its
brightness (print, which is darker, falls below it). A cell is paper when it is inside the
page, near white, and not a block of print. Each cell is then compared with the middle
paper light of the cells within 30 mm of it, in its own picture:

  added     paper the photo lit evenly (within 2 % of its surroundings) that the tone step
            left more than 4 % darker than its surroundings (`added`) or lighter (`lit`)
  removed   paper the photo had more than 4 % darker or lighter than its surroundings that
            the tone step brought within 2 %
  left      paper more than 4 % darker than the page's paper in the photo and still more
            than 4 % darker afterwards: real shadow the step did not take out. `left8` is
            the part still more than 8 % darker (about 20 levels of 240).
  worse     cells whose distance from their surroundings grew by more than 4 points

All are % of the paper cells. The default-run picture is taken from an eval_loop run of the
same build when there is one (OUT/runs/<kit>/<case>/flattened.jpg), else made and kept in
OUT/runs/shade-on-<kit>/; the `--no-shading` one is kept in OUT/runs/shade-off-<kit>/. `--maps DIR` writes a picture per case (photo light,
evened light, what was added in red and left in blue): these show private pages; keep DIR
outside the repository.

Development set by default. Results name private captures: keep them out of the repository.
"""
import argparse, concurrent.futures as cf, json, os, subprocess, sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import eval_loop as ev

CELL_MM = 4.0          # side of a cell
REACH_MM = 30.0        # a cell's surroundings: paper cells within this far of it
EVEN = 0.02            # within this fraction of the surroundings is even
SHADE = 0.04           # beyond this fraction is shade (about 10 levels of 240)
DEEP = 0.08            # shade still this deep counts as left8
PAPER_FLOOR = 0.45     # a cell under this share of the page's paper is print, not shaded paper
PAPER_TINT = 0.14      # a paper cell's channels differ by this fraction of its level at most


def light_grid(picture, dpi):
    """Per cell: 90th percentile of brightness, its colour spread, and whether it is fill."""
    from PIL import Image
    Image.MAX_IMAGE_PIXELS = None
    im = np.asarray(Image.open(picture).convert("RGB"), dtype=np.float32)
    cell = max(4, int(round(CELL_MM / 25.4 * dpi)))
    gh, gw = im.shape[0] // cell, im.shape[1] // cell
    im = im[:gh * cell, :gw * cell]
    blocks = im.reshape(gh, cell, gw, cell, 3).transpose(0, 2, 1, 3, 4).reshape(gh, gw, cell * cell, 3)
    lum = blocks @ np.array([0.299, 0.587, 0.114], dtype=np.float32)
    level = np.percentile(lum, 90, axis=2)
    top = np.percentile(blocks, 90, axis=2)
    tint = (top.max(axis=2) - top.min(axis=2)) / np.maximum(1, level)
    flat = lum.std(axis=2) < 0.6           # painted outside the page: one colour
    return level, tint, flat


def surroundings(level, paper, reach):
    """Middle level of the paper cells within `reach` cells of each cell."""
    gh, gw = level.shape
    out = np.full(level.shape, np.nan, dtype=np.float32)
    for y in range(gh):
        y0, y1 = max(0, y - reach), min(gh, y + reach + 1)
        for x in range(gw):
            x0, x1 = max(0, x - reach), min(gw, x + reach + 1)
            m = paper[y0:y1, x0:x1]
            if m.sum() >= 8:
                out[y, x] = np.median(level[y0:y1, x0:x1][m])
    return out


def measure(on_picture, off_picture, dpi, maps=None, name=""):
    on, on_tint, on_flat = light_grid(on_picture, dpi)
    off, off_tint, off_flat = light_grid(off_picture, dpi)
    if on.shape != off.shape:
        return {"error": "the two pictures differ in size: the geometry is not the same"}
    inside = ~(on_flat | off_flat)
    if inside.sum() < 50:
        return {"error": "no page"}
    page_off = np.median(off[inside])
    paper = inside & (off_tint <= PAPER_TINT) & (off >= PAPER_FLOOR * page_off)
    # A second look with the paper's own level in place of the page's.
    page_off = np.median(off[paper]) if paper.sum() else page_off
    paper &= off >= PAPER_FLOOR * page_off
    n = int(paper.sum())
    if n < 50:
        return {"error": "too little paper"}
    page_on = np.median(on[paper])
    reach = int(round(REACH_MM / CELL_MM))
    d_off = off / surroundings(off, paper, reach) - 1
    d_on = on / surroundings(on, paper, reach) - 1
    ok = paper & np.isfinite(d_off) & np.isfinite(d_on)
    even = ok & (np.abs(d_off) <= EVEN)
    added = even & (d_on < -SHADE)
    lit = even & (d_on > SHADE)
    removed = ok & (np.abs(d_off) > SHADE) & (np.abs(d_on) <= EVEN)
    worse = ok & (np.abs(d_on) - np.abs(d_off) > SHADE)
    g_off, g_on = off / page_off - 1, on / page_on - 1
    left = paper & (g_off < -SHADE) & (g_on < -SHADE)
    left8 = paper & (g_off < -SHADE) & (g_on < -DEEP)
    pct = lambda m: round(100.0 * float(m.sum()) / n, 2)
    row = {"paper_cells": n, "added": pct(added), "lit": pct(lit), "removed": pct(removed),
           "worse": pct(worse), "left": pct(left), "left8": pct(left8),
           "shaded": pct(paper & (g_off < -SHADE)), "shaded8": pct(paper & (g_off < -DEEP)),
           "uneven_before": round(100 * float(np.sqrt(np.mean(d_off[ok] ** 2))), 2),
           "uneven_after": round(100 * float(np.sqrt(np.mean(d_on[ok] ** 2))), 2),
           "page_paper_photo": round(float(page_off), 1), "page_paper_evened": round(float(page_on), 1)}
    if maps:
        from PIL import Image
        os.makedirs(maps, exist_ok=True)
        def grey(v, ref):
            return np.clip(128 + (v / ref - 1) * 600, 0, 255)
        mark = np.stack([grey(on, page_on)] * 3, axis=2)
        mark[~paper] *= 0.5
        mark[added] = (255, 0, 0)
        mark[lit] = (255, 200, 0)
        mark[left & ~added] = (0, 90, 255)
        a = np.stack([grey(off, page_off)] * 3, axis=2)
        b = np.stack([grey(on, page_on)] * 3, axis=2)
        strip = np.concatenate([a, b, mark], axis=1).astype(np.uint8)
        Image.fromarray(strip).resize((strip.shape[1] * 6, strip.shape[0] * 6), Image.NEAREST).save(
            os.path.join(maps, name + ".png"))
    return row


def flatten(binary, folder, rundir, extra):
    """The analyser's picture for a case, as a JPEG kept in `rundir` (made once)."""
    jpg = os.path.join(rundir, "flattened.jpg")
    summary = os.path.join(rundir, "flatten.json")
    if os.path.exists(jpg) and os.path.exists(summary):
        return jpg, summary
    os.makedirs(rundir, exist_ok=True)
    still = json.load(open(os.path.join(folder, "capture.json"))).get("evalStillIndex", 0)
    try:
        subprocess.run([binary, folder, *ev.APP_FLAGS, "--still-index", str(still), *extra, "--out", rundir],
                       capture_output=True, text=True, timeout=900)
    except subprocess.TimeoutExpired:
        return None, None
    ppm = os.path.join(rundir, "flattened.ppm")
    if not os.path.exists(ppm) or not os.path.exists(summary):
        return None, None
    from PIL import Image
    Image.MAX_IMAGE_PIXELS = None
    Image.open(ppm).convert("RGB").save(jpg, quality=90)
    for f in ("flattened.ppm", "plain.ppm"):
        if os.path.exists(os.path.join(rundir, f)):
            os.remove(os.path.join(rundir, f))
    return jpg, summary


def one(job):
    case, info, folder, binary, out, key, maps = job
    row = {"case": case, "group": info.get("group") or info.get("condition") or info.get("sheet")}
    try:
        # An eval_loop run of this build has the picture already; never write into its folder.
        scored = os.path.join(out, "runs", key, case)
        if os.path.exists(os.path.join(scored, "result.json")) and os.path.exists(os.path.join(scored, "flattened.jpg")):
            on, s_on = os.path.join(scored, "flattened.jpg"), os.path.join(scored, "flatten.json")
        else:
            on, s_on = flatten(binary, folder, os.path.join(out, "runs", "shade-on-" + key, case), [])
        # (An eval_loop picture stands as the phone saved it: the other one must lie the same way.)
        stood = json.load(open(s_on)).get("quarterTurnsClockwise", 0) if s_on else 0
        off, _ = flatten(binary, folder, os.path.join(out, "runs", "shade-off-" + key, case), ["--no-shading", "--turns", str(stood)])
        if not on or not off:
            row["error"] = "no picture"
            return row
        s = json.load(open(s_on))
        row["tone"] = s.get("tone")
        row.update(measure(on, off, s.get("dpi", 300), maps, case))
    except Exception as e:                                   # a broken case must not stop the set
        row["error"] = f"{type(e).__name__}: {e}"
    return row


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--captures", required=True)
    ap.add_argument("--out", required=True, help="an eval_loop --out directory, outside the repository")
    ap.add_argument("--repo", default=ev.REPO)
    ap.add_argument("--set", default="dev", choices=("dev", "quick"))
    ap.add_argument("--cases")
    ap.add_argument("--jobs", type=int, default=3)
    ap.add_argument("--maps", help="write a light-map picture per case here (private)")
    ap.add_argument("--json", help="write every row here (private)")
    a = ap.parse_args()
    captures = os.path.abspath(os.path.expanduser(a.captures))
    out = os.path.abspath(a.out)
    for p in (out, a.maps, a.json):
        if p and os.path.commonpath([os.path.abspath(p), ev.REPO]) == ev.REPO:
            sys.exit("results and maps name and show private captures: keep them outside the repository")
    cases = ev.pick(ev.manifest(captures), a.set, a.cases)
    if not cases:
        sys.exit("no cases")
    if any(v["heldout"] for v in cases.values()):
        sys.exit("held-out cases are for final checks only; this tool is for the development set")
    binary, key, _ = ev.build(os.path.abspath(a.repo), out)
    cache = os.path.join(out, "cache-jpeg-best")
    jobs = [(c, cases[c], ev.prepare(captures, c, cache), binary, out, key, a.maps) for c in cases]
    with cf.ProcessPoolExecutor(a.jobs) as ex:
        rows = list(ex.map(one, jobs, chunksize=1))
    if a.json:
        json.dump({"kit": key, "rows": rows}, open(a.json, "w"), indent=1)
    print(f"kit {key}, {len(rows)} cases; % of paper cells ({CELL_MM:.0f} mm), see --help")
    print(f"{'case':<32}{'group':<16}{'added':>7}{'lit':>7}{'removed':>9}{'worse':>7}{'left':>7}{'left8':>7}{'uneven % before, after':>26}")
    good = [r for r in rows if "error" not in r]
    for r in sorted(rows, key=lambda r: -r.get("added", -1)):
        if "error" in r:
            print(f"{r['case']:<32}{str(r['group']):<16}  {r['error']}")
            continue
        print(f"{r['case']:<32}{str(r['group']):<16}{r['added']:>7.2f}{r['lit']:>7.2f}{r['removed']:>9.2f}{r['worse']:>7.2f}"
              f"{r['left']:>7.2f}{r['left8']:>7.2f}{r['uneven_before']:>14.2f}{r['uneven_after']:>12.2f}")
    if good:
        m = lambda k: sum(r[k] for r in good) / len(good)
        print(f"{'mean of ' + str(len(good)):<48}{m('added'):>7.2f}{m('lit'):>7.2f}{m('removed'):>9.2f}{m('worse'):>7.2f}"
              f"{m('left'):>7.2f}{m('left8'):>7.2f}{m('uneven_before'):>14.2f}{m('uneven_after'):>12.2f}")
        print(f"cases with added shade over 0.5 % of paper: {sum(1 for r in good if r['added'] > 0.5)}")


if __name__ == "__main__":
    main()
