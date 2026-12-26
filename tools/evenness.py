#!/usr/bin/env python3
"""How even the print of finished pictures is: a row drawn taller or flatter than the others at a fold, a right-hand
column that hangs lower than the left. No reference is needed, so every sheet with print can be looked at.

  tools/evenness.py --captures DIR NAME=RUNS [NAME=RUNS ...]            # the dev sheets that are not books, worst five
  tools/evenness.py --captures DIR --cases 083127,084054 NAME=RUNS ...  # some cases, one line each
  tools/evenness.py --captures DIR --moved NAME=RUNS NAME=RUNS          # the cases that differ most between two builds

RUNS is a folder with a folder for each case, holding flattened.jpg, .png or .ppm and flatten.json
(what tools/eval_loop.py keeps under OUT/runs/<build>, or any other).

tall, short  the row whose letters are tallest, or flattest, for their width, over the page's middle row (1.4: 1.4 times).
             Each word's ink is measured against the same word set in a plain font, and the slant of its row taken off;
             a row counts with 14 letters or more.
hang         how much lower the right end hangs than the left, millimetres over the page's width: from the ruled lines
             of 60 mm and more, and from words level with each other across an empty gap (the cells of a table).
             RMS over the page, and the second worst of them.

It finds what to look at. A page set in several fonts, or one that lies crooked as a whole, scores high and is none
the worse for it: compare builds, and look at the picture. Words are found by Tesseract. Dev cases only."""
import argparse, collections, concurrent.futures, glob, json, os, subprocess, sys, tempfile
import cv2
import numpy as np
from PIL import Image, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
FONT = "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf"
LEAST_SURE = 60          # Tesseract's confidence, percent: a misread word has no known shape
ROW_LETTERS = 14         # letters in a row that counts
LEAST_ROWS = 6           # rows on a page that has a middle row
LONG_RULE_MM = 60
CELL_GAP_MM = 45         # empty paper between two cells of one row
LEVEL_MM = 3.2           # further apart than this, two cells are of different rows
BELOW_LINE = set("gjpqy,;()[]{}|/$Q_")
Image.MAX_IMAGE_PIXELS = None


def words(picture):
    """(line, x, y, w, h, text) of each word read surely."""
    with tempfile.TemporaryDirectory() as t:
        path = os.path.join(t, "p.png")
        cv2.imwrite(path, picture)
        r = subprocess.run(["tesseract", path, "-", "--dpi", "300", "--psm", "3", "tsv"], capture_output=True, text=True,
                           env=dict(os.environ, OMP_THREAD_LIMIT="1"))
    out = []
    for l in r.stdout.splitlines()[1:]:
        c = l.split("\t")
        if len(c) > 11 and c[11].strip() and float(c[10]) > LEAST_SURE:
            out.append((tuple(map(int, c[1:5])), *[float(v) for v in c[6:10]], c[11].strip()))
    return out


def ink_boxes(picture, mm, found):
    """Each word's box drawn close round its ink, by line: rules are taken out first."""
    ink = cv2.adaptiveThreshold(cv2.GaussianBlur(picture, (3, 3), 0), 255, cv2.ADAPTIVE_THRESH_MEAN_C, cv2.THRESH_BINARY_INV, 2 * int(3 / mm) + 1, 18)
    rules = cv2.morphologyEx(ink, cv2.MORPH_OPEN, np.ones((1, int(7 / mm)), np.uint8))
    ink[cv2.dilate(rules, np.ones((5, 5), np.uint8)) > 0] = 0
    _, _, box, mid = cv2.connectedComponentsWithStats(ink, connectivity=8)
    keep = (box[:, 4] > 12) & (box[:, 3] < 9 / mm) & (box[:, 2] < 14 / mm)
    keep[0] = False
    box, mid = box[keep], mid[keep]
    lines = collections.defaultdict(list)
    for line, x, y, w, h, text in found:
        m = (mid[:, 0] > x - 2) & (mid[:, 0] < x + w + 2) & (mid[:, 1] > y - .1 * h) & (mid[:, 1] < y + 1.1 * h)
        if m.sum() < max(1, len(text) // 2):
            continue
        q = box[m]
        x0, y0, x1, y1 = q[:, 0].min(), q[:, 1].min(), (q[:, 0] + q[:, 2]).max(), (q[:, 1] + q[:, 3]).max()
        lines[line].append((x0, y0, x1 - x0, y1 - y0, text))
    return lines


def on_line(text):
    return not any(c in BELOW_LINE for c in text)


def row_heights(lines, mm):
    """(log of height over width against the plain font, place down the page in mm) of each row."""
    font, rows = ImageFont.truetype(FONT, 200), []
    for ws in lines.values():
        feet = [(x + w / 2, y + h) for x, y, w, h, t in ws if on_line(t)]
        slants = [abs((b[1] - a[1]) / (b[0] - a[0])) for a in feet for b in feet if b[0] - a[0] > 12 / mm]
        slant = np.median(slants) if slants else 0
        v = []
        for x, y, w, h, t in ws:
            if sum(c.isalnum() for c in t) < 3:
                continue
            f = font.getbbox(t)
            v += [np.log(max(.4 * h, h - slant * w) / w / ((f[3] - f[1]) / (f[2] - f[0])))] * len(t)
        if len(v) >= ROW_LETTERS:
            rows.append((float(np.median(v)), float(np.mean([y + h / 2 for _, y, _, h, _ in ws]) * mm)))
    return rows


def hangs(picture, mm, lines):
    """(how much lower the right end is, mm over the page's width; place down the page, mm)."""
    out, width = [], picture.shape[1]
    ink = cv2.adaptiveThreshold(cv2.GaussianBlur(picture, (3, 3), 0), 255, cv2.ADAPTIVE_THRESH_MEAN_C, cv2.THRESH_BINARY_INV, 2 * int(3 / mm) + 1, 10)
    ink = cv2.morphologyEx(ink, cv2.MORPH_OPEN, np.ones((1, int(2.5 / mm)), np.uint8))
    ink = cv2.morphologyEx(ink, cv2.MORPH_CLOSE, np.ones((3, int(2 / mm)), np.uint8))
    n, label, box, _ = cv2.connectedComponentsWithStats(ink, connectivity=8)
    for i in range(1, n):
        x, y, w, h, area = box[i]
        if w < LONG_RULE_MM / mm or h > 8 / mm or area > w * 1.6 / mm:
            continue
        part, down, end = label[y:y + h, x:x + w] == i, np.arange(h)[:, None], int(5 / mm)
        a, b = [(part[:, k] * down).sum() / max(1, part[:, k].sum()) for k in (slice(0, end), slice(w - end, w))]
        out.append(((b - a) / w * width * mm, (y + (a + b) / 2) * mm))
    cells = [(x, x + w, y + h) for ws in lines.values() for x, y, w, h, t in ws if len(t) > 1 and on_line(t)]
    for c in cells:
        left = [q for q in cells if q[1] < c[0] and abs(q[2] - c[2]) < LEVEL_MM / mm] if c[0] > .55 * width else []
        near = max(left, key=lambda q: q[1], default=None)
        if near and c[0] - near[1] > CELL_GAP_MM / mm:
            across = (c[0] + c[1] - near[0] - near[1]) / 2
            out.append(((c[2] - near[2]) / across * width * mm, (c[2] + near[2]) / 2 * mm))
    return out


def measure(folder):
    found = [p for e in ("png", "jpg", "ppm") for p in glob.glob(os.path.join(folder, "flattened." + e))]
    if not found or not os.path.exists(os.path.join(folder, "flatten.json")):
        return None
    picture = np.array(Image.open(found[0]).convert("L"))
    mm = json.load(open(os.path.join(folder, "flatten.json")))["widthMM"] / picture.shape[1]
    lines = ink_boxes(picture, mm, words(picture))
    r, rows, h = {}, row_heights(lines, mm), hangs(picture, mm, lines)
    if len(rows) >= LEAST_ROWS:
        middle = np.median([a for a, _ in rows])
        for name, (a, at) in (("tall", max(rows)), ("short", min(rows))):
            r[name], r[name + "At"] = round(float(np.exp(a - middle)), 2), round(at)
    if h:
        r["hangRms"] = round(float(np.sqrt(np.mean([min(6, abs(v)) ** 2 for v, _ in h]))), 2)
        v, at = sorted(h, key=lambda q: -abs(q[0]))[min(1, len(h) - 1)]
        r["hang"], r["hangAt"] = round(float(v), 2), round(float(at))
    return r


KEYS = ("tall", "short", "hangRms", "hang")


def cost(key, v):
    return 1 / v if key == "short" else abs(v)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--captures", required=True)
    ap.add_argument("--cases")
    ap.add_argument("--moved", action="store_true")
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("runs", nargs="+", metavar="NAME=RUNS")
    a = ap.parse_args()
    sys.path.insert(0, HERE)
    import eval_loop
    cases = eval_loop.pick(eval_loop.manifest(a.captures), "dev", a.cases)
    cases = [c for c, v in cases.items() if a.cases or v["group"] != "book"]
    runs = dict(r.split("=", 1) for r in a.runs)
    jobs = [(n, c) for n in runs for c in cases]
    with concurrent.futures.ProcessPoolExecutor(a.jobs) as ex:
        got = dict(zip(jobs, ex.map(measure, [os.path.join(runs[n], c) for n, c in jobs])))
    at = lambda r, k: f" at {r[k + 'At']} mm" if k + "At" in r else ""
    if a.cases:
        for c in cases:
            for n in runs:
                r = got[(n, c)] or {}
                print(f"{c[-6:]} {n:8}", "  ".join(f"{k} {r[k]:.2f}{at(r, k)}" for k in KEYS if k in r) or "nothing measured")
        return
    for k in KEYS:
        have = [c for c in cases if all((got[(n, c)] or {}).get(k) is not None for n in runs)]
        if not have:
            continue
        print(f"{k}: {len(have)} sheets measured on every build")
        if a.moved and len(runs) == 2:
            old, new = runs
            by = sorted(have, key=lambda c: cost(k, got[(old, c)][k]) - cost(k, got[(new, c)][k]))
            for title, some in ((f"worse on {new}", by[:5]), (f"better on {new}", by[::-1][:5])):
                print(f"  {title}: " + ", ".join(f"{c[-6:]} {got[(old, c)][k]:.2f} -> {got[(new, c)][k]:.2f}" for c in some))
            continue
        for n in runs:
            worst = sorted(have, key=lambda c: -cost(k, got[(n, c)][k]))[:5]
            print(f"  {n:8} middle {np.median([abs(got[(n, c)][k]) for c in have]):.2f}; worst "
                  + ", ".join(f"{c[-6:]} {got[(n, c)][k]:.2f}{at(got[(n, c)], k)}" for c in worst))


if __name__ == "__main__":
    main()
