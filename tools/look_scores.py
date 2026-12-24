#!/usr/bin/env python3
"""What a look does to a page: is the paper more even, and is anything lost? One line per group.

  tools/look_scores.py --captures DIR --out OUT [--repo DIR] [--look clean] [--set dev | --cases 154432,171935]
                       [--jobs 3] [--json FILE] [--keep DIR] [--each]

A look (Clean colour, Greyscale, Black & white: PageLook.swift) is a view of the flattened
picture. Each case's flattened picture is taken from an eval_loop run of the same build
(OUT/runs/<kit>/<case>/flattened.jpg; made and kept in OUT/runs/shade-on-<kit>/ when there is
none), and the look is made from that JPEG by the analyser (`--look NAME --picture`): the call
the app makes, on a JPEG as the app keeps one. The geometry is the same, so the two pictures
differ only by the look. The numbers, each before and after where it has both:

  uneven    how far paper cells of 4 mm stand from the paper within 30 mm of them, RMS, %
            (tools/shade_added.py's measure, with the flattened picture as "the photo").
  shaded    paper cells more than 4 % darker than the page's paper before; `left` is the part
            still more than 4 % darker after, `left8` still more than 8 %. All % of paper cells.
            A pale tinted box counts as shade: read `left` as an upper limit.
  faint     faint strokes: pixels 4 to 15 % under the paper right beside them (within 2 mm), with
            nothing deeper than 20 % within 0.6 mm (so not the soft edge of dark print), in
            connected pieces that run 1.5 mm or more (shorter specks are the paper's grain). Their
            middle depth before and after, %; `weaker`, the share whose depth fell below half;
            `gone`, the share left under 2 %. A look that erases faint ink shows here. On real
            pages most of what this finds is still grain, show-through and the relief of
            creases, not ink: read `gone` as an upper limit, and look at the pictures.
  made up   bare paper (under 2 % deep before) that is over 4 % deep after: grain, show-through
            or creases the look brought out. % of the bare paper pixels.
  colour    cells of 1.5 mm with strong colour before (a fifth of their level or more): the
            middle ratio of their colour's strength after to before, and `lost`, the share that
            kept under half. Greyscale and Black & white lose it by design.
  white     share of the picture at full white after, %.
  washed    the washout: the share of the flattened picture's ink that the look turns white, %.
            Ink: pixels more than 10 % darker than the page's paper (the 80th percentile of its
            luminance), or coloured (channels more than 40 levels apart). White: every channel at
            240 or more. Paper in shade or in warm light counts as ink here, so on a page of text
            most of it is light rightly evened: read it as a change between two builds, and look at
            the pages where it is high (the twenty highest are listed; --before FILE, the --json of
            another build, puts that build's figure beside each and counts the pages up and down).

What it does not measure: wide pale marks (a light stamp, a grey box) against a shadow of the
same depth, which brightness alone cannot tell apart; and sheet D's wedge, ramp and ladder of
faint text (docs/EVAL_LOOP.md, "Ink lost by each look"), which need the sheet placed. Reading is
scored by the loop itself: `tools/eval_loop.py --variant "--look clean" --against NAME`.

Groups: books, mail (letters, receipts, handwriting), the rest of the real scans, the printed
test sheets; the pages tagged `shadow` or `dark` by eye; and each mean again by document.
Development set only. Results name private captures, and --keep writes their pictures: keep
both outside the repository.
"""
import argparse, concurrent.futures as cf, json, os, subprocess, sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import eval_loop as ev
import page_scores as ps
import shade_added as sa

FAINT_LEAST = 0.04      # a faint stroke is at least this far under its paper, as a share
FAINT_MOST = 0.15       # ... and at most this
NEAR_DARK = 0.20        # nothing deeper than this within NEAR_MM: else it is the edge of dark print
NEAR_MM = 0.6
BESIDE_MM = 2.0         # the paper beside a stroke: the grey closing over this width
STROKE_MM = 1.5         # a stroke runs at least this far; shorter specks are the paper's grain
GONE = 0.02             # a stroke under this depth is no longer seen
BARE = 0.02             # paper under this depth is bare
MADE_UP = 0.04          # bare paper over this depth after the look was brought out by it
STRONG_COLOUR = 0.2     # a cell's colour strength, (max - min) / max of its channels
COLOUR_CELL_MM = 1.5
INK_DARKER = 0.10       # washout: ink is this far under the page's paper, as a share ...
INK_COLOUR = 40         # ... or has its channels further apart than this, grey levels
PAPER_PERCENTILE = 80   # washout: the page's paper is this percentile of its luminance
WHITE_FROM = 240        # washout: turned white, every channel at this or more
WORST = 20
LOOKS = ("clean", "greyscale", "blackAndWhite")
KINDS = ("book", "mail", "rest", "sheet")
MAIL_GROUPS = ("mail-flat", "mail-curled", "mail-zigzag", "receipts", "handwriting")


def kind(info):
    """Books, mail, the rest of the real scans, or a printed test sheet."""
    if info["sheet"] != "mail":
        return "sheet"
    group = info.get("group") or ""
    return "book" if group in ("book", "booklet") else ("mail" if group in MAIL_GROUPS else "rest")


def luminance(rgb):
    return rgb.astype(np.float32) @ np.array([0.299, 0.587, 0.114], dtype=np.float32)


def depth(lum, dpi):
    """How far each pixel lies under the paper right beside it, as a share, and that paper."""
    import cv2
    k = max(3, int(round(BESIDE_MM / 25.4 * dpi)) | 1)
    smooth = cv2.blur(lum, (3, 3))
    paper = cv2.morphologyEx(smooth, cv2.MORPH_CLOSE, cv2.getStructuringElement(cv2.MORPH_RECT, (k, k)))
    return 1 - smooth / np.maximum(paper, 1), paper


def strokes(mask, dpi):
    """The mask without its specks: the connected pieces that run STROKE_MM or more."""
    import cv2
    n, labels, stats, _ = cv2.connectedComponentsWithStats(mask.astype(np.uint8), connectivity=8)
    least = STROKE_MM / 25.4 * dpi
    long_enough = np.maximum(stats[:, cv2.CC_STAT_WIDTH], stats[:, cv2.CC_STAT_HEIGHT]) >= least
    long_enough[0] = False
    return long_enough[labels]


def washout(before, after):
    """The share of the ink of `before` that is white in `after`, %; None where there is no ink."""
    lum = luminance(before)
    ink = lum < (1 - INK_DARKER) * np.percentile(lum, PAPER_PERCENTILE)
    ink |= before.max(axis=2).astype(int) - before.min(axis=2) > INK_COLOUR
    return round(100 * float((after.min(axis=2)[ink] >= WHITE_FROM).mean()), 2) if ink.any() else None


def ink_and_colour(before, after, dpi):
    """The faint, made-up, colour and white numbers of two RGB arrays of one size."""
    import cv2
    lum_b, lum_a = luminance(before), luminance(after)
    d_b, paper_b = depth(lum_b, dpi)
    d_a, _ = depth(lum_a, dpi)
    k = max(3, int(round(NEAR_MM / 25.4 * dpi)) | 1)
    deepest = cv2.dilate(d_b, np.ones((k, k), np.uint8))
    page = np.percentile(paper_b[::7, ::7], 80)
    # Painted outside the page: one flat colour.
    fill = cv2.blur((cv2.Laplacian(lum_b, cv2.CV_32F) == 0).astype(np.float32), (9, 9)) > 0.9
    on_page = (paper_b >= 0.5 * page) & ~fill
    faint = (d_b >= FAINT_LEAST) & (d_b <= FAINT_MOST) & (deepest <= NEAR_DARK) & on_page
    faint = strokes(faint, dpi)
    row = {"faint_px": int(faint.sum())}
    if row["faint_px"] >= 200:
        b, a = d_b[faint], d_a[faint]
        row.update(faint_before=round(100 * float(np.median(b)), 2), faint_after=round(100 * float(np.median(a)), 2),
                   faint_weaker=round(100 * float((a < 0.5 * b).mean()), 2),
                   faint_gone=round(100 * float((a < GONE).mean()), 2))
    bare = (d_b < BARE) & (deepest < FAINT_LEAST) & on_page
    if bare.sum() >= 200:
        row["made_up"] = round(100 * float((d_a[bare] > MADE_UP).mean()), 2)
    c = max(4, int(round(COLOUR_CELL_MM / 25.4 * dpi)))

    def cells(im):
        gh, gw = im.shape[0] // c, im.shape[1] // c
        return im[:gh * c, :gw * c].astype(np.float32).reshape(gh, c, gw, c, 3).mean(axis=(1, 3))

    def strength(v):
        return (v.max(axis=2) - v.min(axis=2)) / np.maximum(v.max(axis=2), 1)

    cb, ca = cells(before), cells(after)
    sb, sa_ = strength(cb), strength(ca)
    coloured = (sb > STRONG_COLOUR) & (cb.max(axis=2) > 60)
    row["colour_cells"] = int(coloured.sum())
    if row["colour_cells"] >= 20:
        row.update(colour_ratio=round(float(np.median(sa_[coloured] / sb[coloured])), 3),
                   colour_lost=round(100 * float((sa_[coloured] < 0.5 * sb[coloured]).mean()), 2))
    row["white"] = round(100 * float((lum_a >= 254.5).mean()), 1)
    return row


def one(job):
    case, info, folder, binary, out, key, look, keep = job
    row = {"case": case, "kind": kind(info), "group": info.get("group") or info.get("condition") or info.get("sheet")}
    try:
        from PIL import Image
        Image.MAX_IMAGE_PIXELS = None
        scored = os.path.join(out, "runs", key, case)
        if os.path.exists(os.path.join(scored, "result.json")) and os.path.exists(os.path.join(scored, "flattened.jpg")):
            flat, summary = os.path.join(scored, "flattened.jpg"), os.path.join(scored, "flatten.json")
        else:
            flat, summary = sa.flatten(binary, folder(), os.path.join(out, "runs", "shade-on-" + key, case), [])
        if not flat:
            row["error"] = "no picture"
            return row
        dpi = json.load(open(summary)).get("dpi", 300)
        there = os.path.join(out, "runs", f"look-{look}-{key}")
        os.makedirs(there, exist_ok=True)
        made = os.path.join(there, case + ".jpg")
        if not os.path.exists(made):
            ppm = os.path.join(there, case + ".ppm")
            r = subprocess.run([binary, "--look", look, "--picture", flat, "--dpi", str(dpi), "--out", ppm],
                               capture_output=True, text=True, timeout=600)
            if r.returncode != 0 or not os.path.exists(ppm):
                row["error"] = (r.stderr.strip().splitlines() or ["the look was not made"])[-1][:200]
                return row
            Image.open(ppm).convert("RGB").save(made, quality=90)
            os.remove(ppm)
        shade = sa.measure(made, flat, dpi)
        if "error" in shade:
            row["error"] = shade["error"]
            return row
        row.update(shade)
        before, after = np.asarray(Image.open(flat).convert("RGB")), np.asarray(Image.open(made).convert("RGB"))
        row.update(ink_and_colour(before, after, dpi))
        washed = washout(before, after)
        if washed is not None:
            row["washed"] = washed
        if keep:
            os.makedirs(keep, exist_ok=True)
            h = 1100
            both = [im.resize((max(1, im.width * h // im.height), h)) for im in (Image.fromarray(before), Image.fromarray(after))]
            sheet = Image.new("RGB", (both[0].width + both[1].width + 8, h), (255, 0, 255))
            sheet.paste(both[0], (0, 0))
            sheet.paste(both[1], (both[0].width + 8, 0))
            sheet.save(os.path.join(keep, case + ".jpg"), quality=88)
    except Exception as e:                                   # a broken case must not stop the set
        row["error"] = f"{type(e).__name__}: {e}"
    return row


COLUMNS = (("uneven_before", "uneven"), ("uneven_after", "after"), ("shaded", "shaded"), ("left", "left"), ("left8", "left8"),
           ("faint_before", "faint"), ("faint_after", "after"), ("faint_weaker", "weaker"), ("faint_gone", "gone"),
           ("made_up", "made up"), ("colour_ratio", "colour"), ("colour_lost", "lost"), ("white", "white"),
           ("washed", "washed"))


def by_document(rows):
    """One row per document: the mean of its scans' numbers."""
    docs = {}
    for r in rows:
        docs.setdefault(r.get("document", r["case"]), []).append(r)
    out = []
    for name, scans in docs.items():
        m = {"case": name, "kind": scans[0]["kind"], "tags": sorted({t for r in scans for t in r.get("tags", [])})}
        for key, _ in COLUMNS:
            v = [r[key] for r in scans if key in r]
            if v:
                m[key] = sum(v) / len(v)
        out.append(m)
    return out


def line(name, some):
    """One line of the table: the mean of each column over the rows that have it."""
    cells = []
    for key, _ in COLUMNS:
        v = [r[key] for r in some if key in r]
        cells.append(f"{sum(v) / len(v):>8.2f}" if v else f"{'-':>8}")
    return f"{name:<26}{len(some):>4}" + "".join(cells)


def table(rows):
    """The lines of the summary: every group by scan, then by document."""
    shadow = lambda some: [r for r in some if {"shadow", "dark"} & set(r.get("tags", []))]
    out = [f"{'':<26}{'n':>4}" + "".join(f"{title:>8}" for _, title in COLUMNS)]
    for title, some in (("scans", rows), ("documents", by_document(rows))):
        out.append(line(f"all {title}", some))
        out += [line(f"  {k}", [r for r in some if r["kind"] == k]) for k in KINDS]
        out.append(line("  tagged shadow or dark", shadow(some)))
    return out


def worst_washed(rows, was):
    """The pages that lose most ink to white, the other build's figure beside each, and the changes."""
    some = [r for r in rows if "washed" in r]
    old = {r["case"]: r["washed"] for r in was if "washed" in r}
    top = lambda r: max(r["washed"], old.get(r["case"], 0))
    out = [f"washed, the {WORST} highest" + (" (before > now)" if old else "")]
    for r in sorted(some, key=top, reverse=True)[:WORST]:
        out.append(f"  {r['case'][-6:]}  {r['kind']:<6}" + (f"{old[r['case']]:6.1f} >" if r["case"] in old else "") + f"{r['washed']:6.1f}")
    both = [r["washed"] - old[r["case"]] for r in some if r["case"] in old]
    if both:
        down, up = sum(d < -0.3 for d in both), sum(d > 0.3 for d in both)
        out.append(f"  {down} pages down, {up} up, {len(both) - down - up} within 0.3; the most up {max(both):+.1f}")
        out += [f"  up: {r['case'][-6:]} {old[r['case']]:.1f} > {r['washed']:.1f}" for r in some
                if r["case"] in old and r["washed"] - old[r["case"]] > 0.3]
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--captures", required=True)
    ap.add_argument("--out", required=True, help="an eval_loop --out directory, outside the repository")
    ap.add_argument("--repo", default=ev.REPO)
    ap.add_argument("--look", default="clean", choices=LOOKS)
    ap.add_argument("--set", default="dev", choices=("dev", "quick"))
    ap.add_argument("--cases")
    ap.add_argument("--jobs", type=int, default=3)
    ap.add_argument("--json", help="write every row here (private)")
    ap.add_argument("--before", help="the --json of another build: its washout beside this one's")
    ap.add_argument("--keep", help="write a before-and-after picture per case here (private)")
    ap.add_argument("--each", action="store_true", help="one line per scan as well")
    a = ap.parse_args()
    captures = os.path.abspath(os.path.expanduser(a.captures))
    out = os.path.abspath(a.out)
    for p in (out, a.keep, a.json):
        if p and os.path.commonpath([os.path.abspath(p), ev.REPO]) == ev.REPO:
            sys.exit("results name and show private captures: keep them outside the repository")
    cases = ev.pick(ev.manifest(captures), a.set, a.cases)
    if not cases:
        sys.exit("no cases")
    if any(v["heldout"] for v in cases.values()):
        sys.exit("held-out cases are for final checks only; this tool is for the development set")
    binary, key, _ = ev.build(os.path.abspath(a.repo), out)
    cache = os.path.join(out, "cache-jpeg-best")
    documents, _ = ev.load_documents(captures, out, None)
    jobs = [(c, cases[c], (lambda c=c: ev.prepare(captures, c, cache)), binary, out, key, a.look, a.keep) for c in cases]
    with cf.ThreadPoolExecutor(a.jobs) as ex:
        rows = list(ex.map(one, jobs))
    for r in rows:
        r["document"] = documents.get(r["case"], r["case"])
        r["tags"] = (ps.eye_mark(os.path.join(captures, "cases", r["case"])) or {}).get("tags", [])
    if a.json:
        json.dump({"kit": key, "look": a.look, "rows": rows}, open(a.json, "w"), indent=1)
    good = [r for r in rows if "error" not in r]
    print(f"kit {key}, look {a.look}, {len(good)} of {len(rows)} cases measured; see --help for the columns")
    if a.each:
        for r in sorted(good, key=lambda r: r["case"]):
            print(line(r["case"][-24:], [r]))
    print("\n".join(table(good)))
    print("\n".join(worst_washed(good, json.load(open(a.before))["rows"] if a.before else [])))
    for r in rows:
        if "error" in r:
            print(f"not measured: {r['case']}  {r['error']}")


if __name__ == "__main__":
    main()
