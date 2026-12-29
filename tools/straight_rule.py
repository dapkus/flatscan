#!/usr/bin/env python3
"""How straight a long printed rule comes out on the page of a book, and how straight its end by the spine.

  tools/straight_rule.py --captures DIR NAME=RUNS                 # every dev book, a line for each page
  tools/straight_rule.py --captures DIR --cases 155828 NAME=RUNS  # some cases
  tools/straight_rule.py --captures DIR OLD=RUNS NEW=RUNS         # two builds: the same rule on both
  tools/straight_rule.py --captures DIR --draw OUT NAME=RUNS      # and each rule found, drawn (private pictures)

RUNS is a folder with a folder for each case, as tools/eval_loop.py keeps under OUT/runs/<build>. Only a spread the kit
cut in two is measured: on a page by itself the spine's side is known.

A printer's rule is straight, so any bend in it is ours. It is any long thin dark line of print that runs across to the
spine: under a page's head, above its foot, in a table. Nothing about where one book has its rules is known here.

bow    the furthest the rule lies from the straight line fitted to it, mm
spine  the same, over the third of it nearest the spine; "-" when it ends more than 40 mm from the spine
to     how far from the picture's edge at the spine the traced part ends, mm

It says nothing rather than guess. A page has no rule when no line is thin, dark all the way (print has gaps between
its letters), clear of ink on both sides (the paper's edge has paper on one side only), 60 mm long, free of jumps, and no drawn curve;
the reason of the nearest miss is given. Evaluation only: FlattenKit and the app know nothing of rules."""
import argparse, concurrent.futures, json, os, sys
import cv2
import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
WORK_MM = 0.1            # pixel of the picture a rule is looked for in
THICK_MM = 1.0           # a rule is thinner than this
CLEAR_MM = (0.7, 1.3)    # the paper on either side of it is looked at this far from its middle
STROKE_MM = 2.0          # ink runs on at least this far along a rule; hardly a letter has such a stroke
GAP_MM = 3.0             # a rule may be lost for this long (a speck, a fold's glare)
LEAST_MM = 60            # shorter than this is not a long rule
WHOLE = 0.9              # share of its length on which a rule is dark
CLEAR = 0.8              # share of its length with bare paper on both sides
DARK = 0.10              # a rule is this much darker than its paper ...
FAINT = 0.05             # ... and followed on into the spine's shade while it is this much darker
JUMP_MM = 0.45           # a rule's slope does not change by this (mm in a mm) from one millimetre to the next: a bend is no jump
REACH_MM = 40            # a rule that ends further from the spine than this says nothing of the paper beside it
BORDER_MM = 3.0          # a line this close along the picture's border is the paper's edge
CURVE = 0.2              # a line that turns by this (mm in a mm, over 5 mm) away from the spine is a drawn curve
STEEP = 0.12             # no page comes out so crooked: such a line is not across the page
Image.MAX_IMAGE_PIXELS = None


def relief(grey, mm):
    """(how much darker than the paper on both sides, how bright against the paper round about), shares of the paper."""
    def odd(v):
        return 2 * int(round(v / mm / 2)) + 1
    g = cv2.GaussianBlur(grey.astype(np.float32), (3, 3), 0)
    paper = cv2.dilate(g, np.ones((odd(5), odd(5)), np.uint8))
    paper = np.maximum(cv2.blur(paper, (odd(5), odd(5))), 1)
    share = g / paper
    return cv2.morphologyEx(share, cv2.MORPH_CLOSE, np.ones((odd(THICK_MM), 1), np.uint8)) - share, share


def strokes(thin, mm):
    """Pieces of thin line, each (x0, x1, its height at both ends, the heights by column)."""
    mask = cv2.dilate((thin > DARK).astype(np.uint8), np.ones((3, 1), np.uint8))
    mask = cv2.morphologyEx(mask, cv2.MORPH_OPEN, np.ones((1, int(STROKE_MM / mm)), np.uint8))
    n, label, box, _ = cv2.connectedComponentsWithStats(mask, connectivity=8)
    out = []
    for i in range(1, n):
        x, y, w, h, _ = box[i]
        if h > max(1.2 / mm, 2 * STEEP * w + 1.2 / mm):
            continue
        on = (label[y:y + h, x:x + w] == i) * np.maximum(thin[y:y + h, x:x + w], 0)
        total = on.sum(0)
        ys = y + (on * np.arange(h)[:, None]).sum(0) / np.maximum(total, 1e-6)
        ys = np.where(total > 0, ys, np.nan)
        ok = np.where(np.isfinite(ys))[0]
        if len(ok) < 2:
            continue
        ys = np.interp(np.arange(w), ok, ys[ok])
        out.append((x, x + w, ys))
    return sorted(out, key=lambda s: s[0])


def chains(pieces, mm):
    """Pieces that carry each other on, joined."""
    used, out = set(), []
    for a in range(len(pieces)):
        if a in used:
            continue
        used.add(a)
        run = [a]
        while True:
            x0, x1, ys = pieces[run[-1]]
            back = min(len(ys), int(8 / mm))
            slope = (ys[-1] - ys[-back]) / max(1, back - 1) if back * mm >= 4 else 0
            best = None
            for b in range(run[-1] + 1, len(pieces)):
                gap = pieces[b][0] - x1
                if gap > GAP_MM / mm:
                    break
                if b in used or gap < -2:
                    continue
                off = abs(pieces[b][2][0] - ys[-1] - slope * gap)
                if off <= 0.3 / mm and (best is None or off < best[0]):
                    best = (off, b)
            if best is None:
                break
            run.append(best[1]); used.add(best[1])
        out.append([pieces[i] for i in run])
    return out


def follow_on(thin, y, slope, x, step, mm):
    """The line followed from its end, millimetre by millimetre, while a fainter one is still there."""
    out, lost, w = [], 0, int(round(1 / mm))
    while 0 <= x + step * w < thin.shape[1] and lost < 2:
        x += step * w
        lo = max(0, x - w // 2)
        level = thin[:, lo:x + w // 2 + 1].mean(1)
        want = y + slope * step * w * (lost + 1)
        k = None
        for turn, least in ((0.35, FAINT), (0.65, DARK)):       # a plain line is followed round a sharper turn than a faint one
            a, b = int(want - turn / mm), int(want + turn / mm) + 2
            if a < 1 or b >= len(level) - 1:
                return out
            at = a + int(np.argmax(level[a:b]))
            if level[at] >= least and not (at in (a, b - 1) and max(level[at - 1], level[at + 1]) > level[at]):
                k = at
                break
        if k is None:
            lost += 1
            continue
        near = np.arange(k - 2, k + 3).clip(0, len(level) - 1)
        now = float((level[near] * near).sum() / level[near].sum())
        slope = 0.7 * slope + 0.3 * (now - y) / (step * w * (lost + 1))
        y, lost = now, 0
        out.append((float(x), y))
    return out


def curves(p, spine):
    """Whether a line turns steeply on the two thirds of it away from the spine. Paper dives into the spine; a line that dives
    at its other end was drawn so."""
    out = p[p[:, 0] >= p[0, 0] + (p[-1, 0] - p[0, 0]) / 3] if spine == "left" else p[p[:, 0] <= p[-1, 0] - (p[-1, 0] - p[0, 0]) / 3]
    slope = (out[5:, 1] - out[:-5, 1]) / (out[5:, 0] - out[:-5, 0])
    return len(slope) > 0 and np.max(np.abs(slope - np.median(slope))) > CURVE


def trace(grey, mm, spine):
    """(rules, reason): each rule as places (x, y) in mm every millimetre, x to the right and y down; and why the longest
    line that was not taken for one was not."""
    thin, share = relief(grey, mm)
    h, w = grey.shape
    found, near = [], (0, "no long thin line")
    for run in chains(strokes(thin, mm), mm):
        x0, x1 = run[0][0], run[-1][1]
        if (x1 - x0) * mm < LEAST_MM * 0.6:
            continue
        xs = np.concatenate([np.arange(a, b) for a, b, _ in run]); ys = np.concatenate([v for _, _, v in run])
        dark = len(np.unique(xs)) / (x1 - x0)
        at = np.arange(x0 + 0.5 / mm, x1 - 0.5 / mm, 1 / mm)
        pts = []
        for x in at:
            m = np.abs(xs - x) <= 0.5 / mm
            if m.any():
                pts.append((float(x), float(np.median(ys[m]))))
        if len(pts) < 10:
            continue
        ends = np.array(pts[:10]), np.array(pts[-10:])
        slopes = [np.polyfit(e[:, 0], e[:, 1], 1)[0] for e in ends]
        pts = follow_on(thin, pts[0][1], slopes[0], int(pts[0][0]), -1, mm)[::-1] + pts + follow_on(thin, pts[-1][1], slopes[1], int(pts[-1][0]), 1, mm)
        p = np.array(pts)
        length = (p[-1, 0] - p[0, 0]) * mm

        def refuse(why):
            nonlocal near
            near = max(near, (length, why))
        clear = []
        for x, y in p:
            up, down = ([share[int(min(h - 1, max(0, y + s * c / mm))), int(min(w - 1, x))] for c in np.linspace(*CLEAR_MM, 4)] for s in (-1, 1))
            clear.append(np.median(up) > 0.85 and np.median(down) > 0.85 and min(np.median(up), np.median(down)) > 0.9 * max(np.median(up), np.median(down)))
        if length < LEAST_MM:
            refuse(f"the longest line is {length:.0f} mm")
        elif abs(np.polyfit(p[:, 0], p[:, 1], 1)[0]) > STEEP:
            refuse("a line that does not run across the page")
        elif min(np.median(p[:, 1]), h - np.median(p[:, 1])) * mm < BORDER_MM:
            refuse("a line along the picture's border")
        elif dark < WHOLE:
            refuse(f"a line with gaps: dark on {100 * dark:.0f} % of its length")
        elif np.mean(clear) < CLEAR:
            refuse(f"a line with bare paper on both sides on {100 * np.mean(clear):.0f} % of its length only")
        elif np.max(np.abs(np.diff(p[:, 1], 2))) * mm > JUMP_MM:
            refuse("a line that jumps")
        elif curves(p, spine):
            refuse("a line that curves away from the spine")
        else:
            found.append(p * mm)
    return found, near[1]


def bend(rule, width_mm, spine):
    """The numbers of one rule. `spine`: "left" or "right"."""
    x, y = rule[:, 0], rule[:, 1]
    # One millimetre's reading is off by a fraction of a pixel; the middle of three is what counts.
    y = np.array([np.median(y[max(0, i - 1):i + 2]) for i in range(len(y))])
    off = y - np.polyval(np.polyfit(x, y, 1), x)
    third = (x[-1] - x[0]) / 3
    to = float(x[0] if spine == "left" else width_mm - x[-1])
    inner = x <= x[0] + third if spine == "left" else x >= x[-1] - third
    return {"bow": round(float(np.max(np.abs(off))) * 0.5, 2), "spine": round(float(np.max(np.abs(off[inner]))), 2) if to <= REACH_MM else None,
            "length": round(float(x[-1] - x[0]), 1), "at": round(float(np.median(y)), 1),
            "to": round(to, 1)}


def page_rules(picture, mm, spine):
    """{"rules": [...], "why": ...}: the rules of one page, longest first; `why` when there is none. `picture`: a grey page;
    `spine`: the side of it the spine is on, "left", "right", "top" or "bottom"."""
    if spine in ("top", "bottom"):          # a book on its side: turned so that the spine stands upright
        picture, spine = np.rot90(picture), {"top": "left", "bottom": "right"}[spine]
    small = cv2.resize(np.ascontiguousarray(picture), None, fx=mm / WORK_MM, fy=mm / WORK_MM, interpolation=cv2.INTER_AREA)
    found, why = trace(small, WORK_MM, spine)
    rules = sorted((dict(bend(r, small.shape[1] * WORK_MM, spine), points=r.round(2).tolist(), side=spine) for r in found), key=lambda r: -r["length"])
    return {"rules": rules, "why": None if rules else why}


def book_rules(folder):
    """[page 1, page 2] of a case's run, or why there is nothing to measure."""
    summary = os.path.join(folder, "flatten.json")
    if not os.path.exists(summary):
        return "not run"
    s = json.load(open(summary))
    pages = [next((p for e in ("ppm", "png", "jpg") if os.path.exists(p := os.path.join(folder, f"flattened-page{i}.{e}"))), None) for i in (1, 2)]
    if not s.get("spread") or not all(pages):
        return "not cut in two pages"
    sides = ("right", "left") if s["spread"].get("axis", "x") == "x" else ("bottom", "top")
    return [page_rules(np.array(Image.open(p).convert("L")), 25.4 / s["dpi"], side) for p, side in zip(pages, sides)]


def score_books(rows, folders, jobs):
    """Gives the eval's row of every book its "rules": for each page the rules found (without their points), and why not
    where there is none; or the reason nothing was measured. From the kept pictures, on every run of the eval."""
    books = [c for c in rows if rows[c]["group"] == "book"]
    with concurrent.futures.ProcessPoolExecutor(jobs) as ex:
        for c, v in zip(books, ex.map(book_rules, [folders[c] for c in books])):
            rows[c]["rules"] = v if isinstance(v, str) else [
                {"rules": [{k: x for k, x in r.items() if k not in ("points", "side")} for r in p["rules"]], "why": p["why"]} for p in v]


def report(rows):
    """The eval's section on printed rules; nothing when no book was scored."""
    got = {c: r["rules"] for c, r in rows.items() if "rules" in r}
    if not got:
        return []
    top = sorted(((h["bow"], c[-6:], i, h) for c, v in got.items() if not isinstance(v, str)
                  for i, p in enumerate(v, 1) if (h := headline(p))), key=lambda q: (-q[0], q[1], q[2]))
    return ["", "PRINTED RULES (books; how far a long straight rule of print comes out bent, mm; tools/straight_rule.py lists every page)",
            "  " + summary_line(got.values())] + (["  worst: " + ", ".join(f"{c} p{i} {b:.2f} (by the spine {mm2(h['spine'])})" for b, c, i, h in top[:8])] if top else [])


def mm2(v):
    return "-" if v is None else f"{v:.2f}"


def headline(page):
    """The rule a page is known by: the one furthest from straight."""
    return max(page["rules"], key=lambda r: r["bow"], default=None)


SAME_MM = 6              # a rule of one build and a rule of another this near each other down the page are the same


def pairs(old, new):
    """The rules both builds' pictures of a page show, each with its other, both read over the stretch both traces cover:
    a trace that stopped short of the bend at the spine reads straighter than one that did not."""
    out = []
    for a in old["rules"]:
        b = min((b for b in new["rules"] if abs(a["at"] - b["at"]) <= SAME_MM), key=lambda b: abs(a["at"] - b["at"]), default=None)
        if b is None:
            continue
        near = max(a["to"], b["to"])
        far = min(a["to"] + a["length"], b["to"] + b["length"])
        if far - near >= LEAST_MM * 0.8:
            out.append((over(a, near, far), over(b, near, far)))
    return out


def over(rule, near, far):
    """The rule read again between two distances from the spine."""
    p = np.array(rule["points"])
    # The points' x runs from the page's left side; the end nearest the spine says how far off that is.
    left = rule["side"] == "left"
    d = p[:, 0] - p[0, 0] + rule["to"] if left else p[-1, 0] - p[:, 0] + rule["to"]
    p = p[(d >= near - 0.01) & (d <= far + 0.01)]
    return dict(rule, **bend(p, p[-1, 0] + near, rule["side"]))


def draw(folder, page, i, out):
    p = next(p for e in ("ppm", "png", "jpg") if os.path.exists(p := os.path.join(folder, f"flattened-page{i}.{e}")))
    s = json.load(open(os.path.join(folder, "flatten.json")))
    im, mm = np.array(Image.open(p).convert("RGB"))[:, :, ::-1], 25.4 / s["dpi"]
    if s["spread"].get("axis", "x") != "x":
        im = np.ascontiguousarray(np.rot90(im))
    strips = []
    for r in page["rules"]:
        y0, y1 = int(max(0, r["at"] - 8) / mm), int((r["at"] + 8) / mm)
        plain = im[y0:y1].copy()
        marked = plain.copy()
        for x, y in r["points"]:
            cv2.circle(marked, (int(x / mm), int(y / mm) - y0), 2, (0, 0, 255), -1)
        strips += [plain, marked]
    if strips:
        cv2.imwrite(out, np.vstack(strips))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--captures", required=True)
    ap.add_argument("--cases")
    ap.add_argument("--draw", metavar="DIR")
    ap.add_argument("--json", metavar="FILE")
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("runs", nargs="+", metavar="NAME=RUNS")
    a = ap.parse_args()
    sys.path.insert(0, HERE)
    import eval_loop
    cases = [c for c, v in eval_loop.pick(eval_loop.manifest(a.captures), "dev", a.cases).items() if v["group"] == "book"]
    runs = dict(r.split("=", 1) for r in a.runs)
    jobs = [(n, c) for n in runs for c in cases]
    with concurrent.futures.ProcessPoolExecutor(a.jobs) as ex:
        got = dict(zip(jobs, ex.map(book_rules, [os.path.join(runs[n], c) for n, c in jobs])))
    if a.json:
        json.dump({f"{n} {c}": v for (n, c), v in got.items()}, open(a.json, "w"))
    say = lambda r: f"bow {r['bow']:.2f}  spine {mm2(r['spine'])}  at {r['at']:.0f}, {r['length']:.0f} long, to {r['to']:.0f}"
    for c in sorted(cases, key=lambda c: c[-15:]):
        for n in runs:
            v = got[(n, c)]
            if isinstance(v, str):
                print(f"{c[-6:]}    {n:6} {v}")
                continue
            for i, page in enumerate(v, 1):
                r = headline(page)
                print(f"{c[-6:]} p{i} {n:6} " + (say(r) + (f"  ({len(page['rules'])} rules)" if len(page["rules"]) > 1 else "") if r else f"no rule: {page['why']}"))
                if a.draw and r:
                    os.makedirs(a.draw, exist_ok=True)
                    draw(os.path.join(runs[n], c), page, i, os.path.join(a.draw, f"{c[-6:]}-p{i}-{n}.jpg"))
    for n in runs:
        print(summary_line([v for (m, _), v in got.items() if m == n], n))
    if len(runs) == 2:
        old, new = runs
        both = [(c, i, x, y) for c in cases if not isinstance(got[(old, c)], str) and not isinstance(got[(new, c)], str)
                for i in (0, 1) for x, y in pairs(got[(old, c)][i], got[(new, c)][i])]
        moved = sorted(both, key=lambda q: q[3]["bow"] - q[2]["bow"])
        print(f"{len(both)} rules on both; bow, mm, middle {np.median([q[2]['bow'] for q in both]):.2f} -> {np.median([q[3]['bow'] for q in both]):.2f}" if both else "no rule on both")
        for title, some in ((f"worse on {new}", [q for q in moved[::-1] if q[3]["bow"] - q[2]["bow"] > NOISE_MM]),
                            (f"better on {new}", [q for q in moved if q[2]["bow"] - q[3]["bow"] > NOISE_MM])):
            print(f"  {title}: " + (", ".join(f"{c[-6:]} p{i + 1} at {x['at']:.0f}: {x['bow']:.2f} -> {y['bow']:.2f} (spine {mm2(x['spine'])} -> {mm2(y['spine'])})"
                                              for c, i, x, y in some) or "none"))


NOISE_MM = 0.1           # a rule's bow is read to about this


def summary_line(books, name=""):
    """One line for a set of books: `books` as `book_rules` gives them."""
    pages = [p for v in books if not isinstance(v, str) for p in v]
    top = [headline(p) for p in pages if p["rules"]]
    if not top:
        return f"{name} no printed rule on {len(pages)} pages"
    bows, spines = [r["bow"] for r in top], [r["spine"] for r in top if r["spine"] is not None]
    return (f"{name} printed rules: found on {len(top)} of {len(pages)} pages; bow median {np.median(bows):.2f}, worst {max(bows):.2f} mm"
            f" (over 1 mm on {sum(b > 1 for b in bows)})" + (f"; by the spine {np.median(spines):.2f}, {max(spines):.2f}" if spines else "")).strip()


if __name__ == "__main__":
    main()
