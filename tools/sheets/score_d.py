#!/usr/bin/env python3
"""Sheet D (legibility) scorer: how much of the small, faint and grey print survives a flattened page.

usage: score_d.py --reader APP_READER [--layout layout-sheetD.json] [--json out.json] picture [picture ...]

Give the flattened picture and, to compare, the plain one (`flattened.png plain.png`). Each picture is
read once with the app's own reader (tools/app_reader, macOS; see eval_loop.py), turned upright first.
The sheet is placed by the lines it reads: each printed line found in the reading ties its left end and
baseline to the layout, and a similarity fit (scale, turn, shift) maps the layout's millimetres onto the
picture. Grey patches are then measured where the fit puts them.

Measures, per picture:
  size ladders     per type size, % of characters misread (edits to the best-matching stretch of the
                   reading, over the line's length); "smallest read" is the smallest size from which every
                   larger size reads with <= 10 % misread. Helvetica and Courier apart.
  faint ink        the same per ink level (100 % down to the faintest); "faintest read" likewise.
  on grey          each line on a tint or reversed: misread %.
  receipt, table   misread % over the block, and % of number-bearing words read exactly.
  wedge            the 11 grey steps' lightness (L*, median of the inner half of each patch): how many
                   adjacent steps stay apart by >= 2 L* and in order (10 is all), and the paper-to-first-step
                   and last-two-steps gaps (clipping shows there first).
  ramp             share of the ramp's length whose lightness still falls (no flat ends or bands), and the
                   number of reversals larger than 2 L*.
  sheet            misread % and numbers read over every scored line, as one figure.

Evaluation only: nothing here is linked into the app or FlattenKit. It knows the test sheet; the app must not.
"""
import argparse, json, math, os, re, subprocess, sys, tempfile
import numpy as np
from PIL import Image

Image.MAX_IMAGE_PIXELS = None
HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.dirname(HERE))
import read_score as rs                                    # semi_global, tokens, norm: the yardstick's definitions

READ_OK = 10.0       # % misread at or under which a line counts as read


def read(reader, image):
    """Lines of the app's reader on an upright picture: [(text, confidence, box px [x, y, w, h])]."""
    with tempfile.NamedTemporaryFile(suffix=".png", delete=False) as f:
        path = f.name
    try:
        image.save(path)
        r = subprocess.run([reader, path, "--turns", "0"], capture_output=True, text=True, timeout=600)
        if r.returncode != 0:
            raise RuntimeError("app reader: " + r.stderr[-200:])
        d = json.loads(r.stdout)
    finally:
        os.remove(path)
    W, H = image.size
    return [(l["text"], l["confidence"], [l["box"]["x"] * W, l["box"]["y"] * H, l["box"]["width"] * W,
                                         l["box"]["height"] * H]) for l in d["lines"]]


def upright(reader, image):
    """The app reader's own choice of way up, as clockwise quarter turns."""
    with tempfile.NamedTemporaryFile(suffix=".png", delete=False) as f:
        path = f.name
    try:
        small = image.copy()
        small.thumbnail((2000, 2000))
        small.save(path)
        r = subprocess.run([reader, path, "--no-recovery"], capture_output=True, text=True, timeout=600)
        return json.loads(r.stdout)["turns"] if r.returncode == 0 else 0
    finally:
        os.remove(path)


def miss(truth, hay):
    t = rs.ns(truth)
    return 100.0 * rs.semi_global(t, hay) / max(1, len(t))


def key_share(truths, lines):
    from collections import Counter
    ob = Counter(rs.norm(w) for t, _, _ in lines for w in t.split() if rs.norm(w))
    kb = Counter(rs.norm(w) for t in truths for w in rs.tokens(t) if rs.norm(w) and re.search(r"\d", w))
    return 100.0 * sum(min(k, ob[w]) for w, k in kb.items()) / sum(kb.values()) if kb else None


def place(layout, lines):
    """Similarity map layout mm -> picture px from lines matched by text. Returns (M 2x3, matches, rms px)."""
    printed = [(l["text"], l["x"], l["y"]) for b in layout["blocks"] for l in b.get("lines") or []
               if len(rs.ns(l["text"])) >= 8]
    printed += [(it["text"], it["x"], it["y"]) for it in layout.get("labels", {}).get("items", [])]
    src, dst = [], []
    for text, x, y in printed:
        t = rs.ns(text)
        best = None
        for txt, _, box in lines:
            n = rs.ns(txt)
            if not n or len(n) > 3 * len(t):
                continue
            # The reading's line must hold the printed one, nearly whole, near its start.
            e = rs.semi_global(t, n)
            if e <= 0.15 * len(t) and n.find(t[:4]) in (0, 1) and (best is None or e < best[0]):
                best = (e, box)
        if best:
            bx, by, bw, bh = best[1]
            src.append((x, y)); dst.append((bx, by + 0.78 * bh))      # left end, baseline (descenders below)
    if len(src) < 6:
        return None, len(src), None
    src, dst = np.array(src, float), np.array(dst, float)
    keep = np.ones(len(src), bool)
    for _ in range(4):
        M = fit(src[keep], dst[keep])
        r = np.hypot(*(apply(M, src) - dst).T)
        cut = max(3 * np.median(r[keep]), 4.0)
        new = r <= cut
        if new.sum() < 6 or (new == keep).all():
            break
        keep = new
    M = fit(src[keep], dst[keep])
    r = np.hypot(*(apply(M, src[keep]) - dst[keep]).T)
    return M, int(keep.sum()), float(np.sqrt((r ** 2).mean()))


def fit(src, dst):
    """Least-squares similarity dst = s R src + t, as a 2x3 matrix."""
    ms, md = src.mean(0), dst.mean(0)
    a, b = src - ms, dst - md
    num = (a[:, 0] * b[:, 1] - a[:, 1] * b[:, 0]).sum()
    den = (a * b).sum()
    th = math.atan2(num, den)
    s = math.hypot(num, den) / (a ** 2).sum()
    R = s * np.array([[math.cos(th), -math.sin(th)], [math.sin(th), math.cos(th)]])
    return np.hstack([R, (md - R @ ms)[:, None]])


def apply(M, p):
    return np.asarray(p, float) @ M[:, :2].T + M[:, 2]


def lightness(image):
    rgb = np.asarray(image, np.float64) / 255.0
    lin = np.where(rgb <= 0.04045, rgb / 12.92, ((rgb + 0.055) / 1.055) ** 2.4)
    Y = lin @ np.array([0.2126, 0.7152, 0.0722])
    return np.where(Y > 0.008856, 116 * np.cbrt(Y) - 16, 903.3 * Y)


def patch(L, M, box, inset=0.25):
    """Median lightness of a layout box's inner part, sampled where the fit puts it."""
    x, y, w, h = box
    us = np.linspace(x + inset * w, x + (1 - inset) * w, 12)
    vs = np.linspace(y + inset * h, y + (1 - inset) * h, 12)
    pts = apply(M, np.array([(u, v) for v in vs for u in us]))
    H, W = L.shape
    xi, yi = np.clip(pts[:, 0].round().astype(int), 0, W - 1), np.clip(pts[:, 1].round().astype(int), 0, H - 1)
    return float(np.median(L[yi, xi]))


def ladder(block, key, hay):
    rows = [(l[key], miss(l["text"], hay)) for l in block["lines"]]
    by = {}
    for k, m in rows:
        by.setdefault(k, []).append(m)
    per = {k: round(float(np.mean(v)), 1) for k, v in by.items()}
    smallest = None
    for k in sorted(per, reverse=True):           # biggest first; stop at the first that fails
        if per[k] > READ_OK:
            break
        smallest = k
    return per, smallest


def score(picture, layout, reader):
    image = Image.open(picture).convert("RGB")
    turns = upright(reader, image)
    if turns:
        image = image.rotate(-90 * turns, expand=True)
    lines = read(reader, image)
    hay = " ".join(rs.ns(t) for t, _, _ in lines)
    blocks = {b["id"]: b for b in layout["blocks"]}
    out = {"picture": picture, "turns": turns, "lines_read": len(lines)}

    for bid, key, name in (("size-helvetica", "size_pt", "helvetica"), ("size-courier", "size_pt", "courier"),
                           ("faint-ink", "ink", "faint")):
        if bid in blocks:
            per, smallest = ladder(blocks[bid], key, hay)
            out[name] = {"misread_pct": per, ("smallest_pt" if key == "size_pt" else "faintest_ink"): smallest}
    if "on-grey" in blocks:
        out["on_grey"] = [{"ground": l.get("ground"), "ink": l.get("ink"), "misread_pct": round(miss(l["text"], hay), 1)}
                          for l in blocks["on-grey"]["lines"]]
    for bid in ("receipt", "table"):
        if bid in blocks:
            ts = [rs.ns(l["text"]) for l in blocks[bid]["lines"] if rs.ns(l["text"])]
            n = sum(len(t) for t in ts)
            out[bid] = {"misread_pct": round(100.0 * sum(rs.semi_global(t, hay) for t in ts) / max(1, n), 1),
                        "numbers_pct": key_share(ts, lines)}
    scored = [rs.ns(l["text"]) for b in layout["blocks"] if b.get("scored_by") == "ocr"
              for l in b.get("lines") or [] if rs.ns(l["text"])]
    n = sum(len(t) for t in scored)
    out["sheet"] = {"misread_pct": round(100.0 * sum(rs.semi_global(t, hay) for t in scored) / max(1, n), 2),
                    "numbers_pct": key_share(scored, lines)}

    M, matched, rms = place(layout, lines)
    out["placed_by_lines"] = matched
    if M is None:
        out["placement_error"] = "too few lines matched to place the sheet"
        return out
    out["placement_rms_px"] = round(rms, 1)
    out["px_per_mm"] = round(math.hypot(M[0, 0], M[1, 0]), 3)
    L = lightness(image)
    if "wedge" in blocks:
        steps = blocks["wedge"]["steps"]
        Ls = [patch(L, M, s["box_mm"]) for s in steps]
        x, y, w, h = steps[0]["box_mm"]
        paper = patch(L, M, [x, y - h - 2, w, h * 0.6], inset=0.2) if y - h - 2 > 0 else None
        gaps = [a - b for a, b in zip(Ls, Ls[1:])]
        out["wedge"] = {"L": [round(v, 1) for v in Ls], "inks": [s["ink"] for s in steps],
                        "distinct_of_10": int(sum(1 for g in gaps if g >= 2.0)),
                        "first_gap": round(gaps[0], 1), "last_gap": round(gaps[-1], 1),
                        "paper_L": round(paper, 1) if paper is not None else None}
    if "ramp" in blocks:
        x, y, w, h = blocks["ramp"]["box_mm"]
        lo, hi = blocks["ramp"].get("ink_from_to", [0, 1])
        u = np.linspace(x + 0.5, x + w - 0.5, 200)
        prof = np.array([patch(L, M, [ui - 0.25, y, 0.5, h], inset=0.3) for ui in u])
        prof = prof if hi >= lo else prof[::-1]
        sm = np.convolve(prof, np.ones(5) / 5, mode="valid")
        d = np.diff(sm)
        falling = float((d < -0.05).mean())
        low, rev = sm[0], 0
        for v in sm[1:]:                                    # rises of more than 2 L* above the lowest so far
            if v > low + 2.0:
                rev += 1
                low = v
            low = min(low, v)
        out["ramp"] = {"falling_share": round(falling, 3), "reversals_over_2L": rev,
                       "L_ends": [round(float(sm[0]), 1), round(float(sm[-1]), 1)]}
    return out


def line(r):
    def g(k, sub, default="-"):
        return (r.get(k) or {}).get(sub, default)
    w = r.get("wedge") or {}
    ramp = r.get("ramp") or {}
    return (f"{os.path.basename(r['picture']):<16} sheet {g('sheet', 'misread_pct')} % misread, numbers "
            f"{(g('sheet', 'numbers_pct') or 0):.0f} %; smallest Helvetica {g('helvetica', 'smallest_pt')} pt, "
            f"Courier {g('courier', 'smallest_pt')} pt; faintest ink {g('faint', 'faintest_ink')}; receipt "
            f"{g('receipt', 'misread_pct')} %, table {g('table', 'misread_pct')} %; wedge {w.get('distinct_of_10', '-')}/10 "
            f"steps apart; ramp {100 * ramp.get('falling_share', 0):.0f} % falling, {ramp.get('reversals_over_2L', '-')} reversals"
            f"  (placed by {r.get('placed_by_lines')} lines, {r.get('placement_rms_px', '-')} px RMS)")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("pictures", nargs="+")
    ap.add_argument("--reader", required=True, help="the app_reader binary (eval_loop.py builds it on a Mac)")
    ap.add_argument("--layout", default=os.path.join(REPO, "docs", "target", "v2", "layout-sheetD.json"))
    ap.add_argument("--json")
    a = ap.parse_args()
    layout = json.load(open(a.layout))
    rows = [score(p, layout, a.reader) for p in a.pictures]
    for r in rows:
        print(line(r))
    if a.json:
        json.dump(rows, open(a.json, "w"), indent=1)


if __name__ == "__main__":
    main()
