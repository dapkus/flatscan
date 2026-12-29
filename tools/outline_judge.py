#!/usr/bin/env python3
"""The outline's one score against the rules' choice, and the fit of its weights.

  tools/eval_loop.py --captures DIR --variant "--outline-pool"       # leaves outline-pool.json in every run folder
  tools/outline_judge.py report RUNS [--results RESULTS.json]        # the three tables below
  tools/outline_judge.py fit RUNS                                    # weights fitted to the outlines chosen
  tools/outline_judge.py truth RUNS --captures DIR [--without TERMS] [--weights W.json] [--weights-out W.json]
                                                                     # against the outlines marked by eye

RUNS is the folder of that run (OUT/runs/<kit>-outline_pool-<hash>): one folder per case, each
with outline-pool.json (every candidate outline the page search weighed, as the judge measured
it: FlattenKit's OutlineJudge.swift) and flatten.json.

report prints: (a) on how many scans the judge's best candidate is the outline the rules chose;
(b) each scan where it is not, with the terms of the score that differ; (c) every scan by its
margin, thinnest first, beside what RESULTS (an eval_loop results file) says of it, so that one
can see whether a thin margin goes with a wrong outline.

fit finds weights that put the chosen outline above every different candidate (a logistic loss
on score differences, a little shrinkage), on all scans and leaving a fifth out in turn. It
fits to the rules' choices, which are sometimes wrong: it shows what the terms can express, and
is no proof that a weight is right. The terms and weights here must be those of OutlineWeight
and OutlineEvidence.terms in OutlineJudge.swift; `report` checks them against the scores in the
files and says so if they differ.

truth compares every outline with the one marked by eye on the main still (cases/<case>/outline_truth.json in the
captures repository; FlattenKit never reads it). Each pool's photoMap carries a candidate's corners into the photo,
where overlap and the worst corner (mm, by the picture's own scale over the marked page) are measured. It prints:
(1) how many of the outlines chosen (the rules', or the judge's own where it chose: a spread, or where the rules are not sure) are right (overlap 0.95 or more), by group, and the wrong ones; (2) how often the
pool holds a right outline, and (2b) by proposer (the line search's attempts, `first-search`, `rules`: the rules' own
choice, `edges`: the outlines of every edge direction, `paper-region`) who puts one up and whose the judge puts first; (3) how often the judge's best is right, with the kit's weights and refitted to the marks
(five folds within dev, and on all), the scans where a take-the-other rule fired; (4) the mark "to check" by the margin
against today's (confidence under 0.7), counting wrong and right outlines flagged at each limit.
The refit puts each pool's best right candidate above its hardest clearly wrong one (overlap lower by FIT_OVERLAP_GAP
or more), by a smooth count of the pools where it does (a sigmoid of the score difference), held near the kit's weights.

The captures are private. This prints case numbers, sizes and scores only.
"""
import argparse, json, math, os, sys

# The same names, values and order as OutlineWeight in OutlineJudge.swift.
WEIGHTS = {"meanSideSupport": 0.90, "worstSideSupport": 0.10, "rimOneColour": 0.20, "outsideDiffers": 0.35,
           "paperGoesOn": -0.10, "stepsInside": -0.15, "sideStepsUp": -0.05,
           "offSquare": -0.05, "size": 0.70, "agreement": 0.30,
           "sheetRunsOn": -0.25, "holdsASheet": -0.15, "endsAtAGutter": -0.15}
STEPS_INSIDE_FULL, SQUARE_SLACK_DEG, FULL_SIZE_MM = 0.1, 1.5, 250.0
SUPPORT_BY_DEPTH_ALONE, STEP_DOWN_MM, STEP_UP_MM, PAPER_BEYOND_DISCOUNT = 0.75, 3.0, 5.0, 0.6
# In the fit, a wrong candidate is set against a right one only when its overlap with the mark is this much lower:
# the marks carry a few mm of doubt, and two outlines either side of the line by less are not told apart by them.
FIT_OVERLAP_GAP = 0.02
SAME_OUTLINE_OVERLAP = 0.9


def terms(e):
    """The value of each term, as OutlineEvidence.terms has it. (The kit measures each side along its path: the
    line between its corners where the sheet is flat, a bowed path where the heights say it is not. `offSquare`
    reads the worst corner beyond the bow of its sides; a pool written before that has `offSquareDeg` only.)"""
    support, goes_on, steps_up, runs_on = [], 0.0, 0.0, 0.0
    unseen = list(e.get("sideUnseen") or [0] * 4)   # not in a pool written before 0.52
    for i in range(4):
        step = e["stepDownMM"][i] or 0
        photo = e["edgeShare"][i] * (1 - PAPER_BEYOND_DISCOUNT * e["paperBeyond"][i])
        down = step >= STEP_DOWN_MM
        support.append(max(photo, SUPPORT_BY_DEPTH_ALONE) if down else photo)
        if not down:
            goes_on += e["paperBeyondFar"][i] / 4
            runs_on += e.get("sidesRunOn", [0] * 4)[i] / 4
        else:
            unseen[i] = 0
        if step <= -STEP_UP_MM:
            steps_up += 1
    # Where the photo ends at a side it says nothing of it: such a stretch counts as what is seen of the four sides does.
    told = 4 - sum(unseen)
    seen = sum(support) / told if told > 0 else 0
    support = [s + u * seen for s, u in zip(support, unseen)]
    ag = e.get("agreement") or []
    return {"meanSideSupport": sum(support) / 4, "worstSideSupport": min(support), "rimOneColour": e["rimOneColour"],
            "outsideDiffers": 1 - sum(e["paperBeyond"]) / 4, "paperGoesOn": goes_on,
            "stepsInside": min(1, max(0, e["stepsInside"] - e.get("stepsAtAGutter", 0)) / STEPS_INSIDE_FULL), "sideStepsUp": steps_up,
            "offSquare": max(0, e.get("offSquareBeyondBowDeg", e["offSquareDeg"]) - SQUARE_SLACK_DEG),
            "size": min(1, math.sqrt(e["sidesMM"][0] * e["sidesMM"][1]) / FULL_SIZE_MM),
            "agreement": sum(ag) / len(ag) if ag else 0,
            "sheetRunsOn": runs_on, "holdsASheet": e.get("holdsASheet", 0),
            "endsAtAGutter": max(e.get("sideAtAGutter") or [0])}


def score(e, w=WEIGHTS):
    t = terms(e)
    return sum(w[k] * t[k] for k in w)


def overlap(a, b):
    """Area shared by two convex outlines over the area covered by either (outlineOverlap in the kit)."""
    def area(r):
        return sum(r[i][0] * r[(i + 1) % len(r)][1] - r[(i + 1) % len(r)][0] * r[i][1] for i in range(len(r))) / 2
    clip = b if area(b) >= 0 else b[::-1]
    out = a
    for i in range(len(clip)):
        p, q = clip[i], clip[(i + 1) % len(clip)]
        side = lambda v: (q[0] - p[0]) * (v[1] - p[1]) - (q[1] - p[1]) * (v[0] - p[0])
        src, out = out, []
        for j in range(len(src)):
            cur, prev = src[j], src[j - 1]
            dc, dp = side(cur), side(prev)
            if (dc >= 0) != (dp >= 0):
                t = dp / (dp - dc)
                out.append([prev[0] + (cur[0] - prev[0]) * t, prev[1] + (cur[1] - prev[1]) * t])
            if dc >= 0:
                out.append(cur)
        if len(out) < 3:
            return 0.0
    shared = abs(area(out))
    either = abs(area(a)) + abs(area(b)) - shared
    return shared / either if either > 0 else 0.0


def load(runs):
    """One entry per case: the pool of the search that gave the outline (else of the last search)."""
    scans = []
    for case in sorted(os.listdir(runs)):
        f = os.path.join(runs, case, "outline-pool.json")
        if not os.path.exists(f):
            continue
        pools = json.load(open(f))
        summary = json.load(open(os.path.join(runs, case, "flatten.json")))
        used = [p for p in pools if p["gaveTheOutline"]]
        scans.append({"case": case, "pool": used[0] if used else (pools[-1] if pools else None),
                      "found": bool(summary.get("pageFound")), "summary": summary})
    return scans


def short(case):
    return case.split("-", 2)[-1]


def report(a):
    scans = load(a.runs)
    results = json.load(open(a.results))["cases"] if a.results else {}
    worst = 0.0
    rows, differ = [], []
    for s in scans:
        p = s["pool"]
        if not p or not p.get("chosen"):
            continue
        for c in p["candidates"] + [p["chosen"]]:
            worst = max(worst, abs(score(c["evidence"]) - c["score"]))
        same = p.get("best") is not None and p.get("bestOther") != p["best"]
        rows.append((p.get("margin"), s, same))
        if not same:
            differ.append(s)
    if worst > 1e-9:
        print(f"WARNING: the terms here are not those of the kit (scores differ by up to {worst:.4f}); bring them in step")
    found = [r for r in rows if r[1]["found"]]
    print(f"(a) scans: {len(scans)}; a search chose an outline on {len(rows)}; the page was found on {sum(s['found'] for s in scans)}")
    print(f"    the judge's best candidate is the outline chosen: {sum(r[2] for r in rows)} of {len(rows)} searches, "
          f"{sum(r[2] for r in found)} of {len(found)} pages found")
    print("\n(b) where the judge would take another outline (chosen -> the judge's; then each term that differs, weighted):")
    for s in differ:
        p = s["pool"]
        c, o = p["chosen"], p["candidates"][p["best"]]
        d = {k: (o["terms"][k] - c["terms"][k]) for k in WEIGHTS if abs(o["terms"][k] - c["terms"][k]) >= 0.005}
        print(f"  {short(s['case'])}  {c['evidence']['sidesMM'][0]:.0f}x{c['evidence']['sidesMM'][1]:.0f} -> "
              f"{o['evidence']['sidesMM'][0]:.0f}x{o['evidence']['sidesMM'][1]:.0f} mm, margin {p['margin']:+.3f}"
              f"{'' if s['found'] else ' (no page in the end)'}: "
              + ", ".join(f"{k} {v:+.3f}" for k, v in sorted(d.items(), key=lambda kv: -abs(kv[1]))))
    print("\n(c) by margin, thinnest first (margin, score, judge's best is the choice, page mm | eval_loop: group, sheet, flags, cer, confidence):")
    for m, s, same in sorted(rows, key=lambda r: (r[0] is None, r[0] or 0))[: a.rows]:
        e = s["pool"]["chosen"]["evidence"]
        r = results.get(s["case"], {})
        said = f" | {r.get('group')} {r.get('sheet')} {' '.join(r.get('flags') or []) or '-'} cer {r.get('cer')} conf {r.get('confidence')}" if r else ""
        print(f"  {short(s['case'])}  {m if m is None else format(m, '+.3f')}  {s['pool']['chosen']['score']:.3f}  "
              f"{'same' if same else 'OTHER'}  {e['sidesMM'][0]:.0f}x{e['sidesMM'][1]:.0f}{'' if s['found'] else ' (no page in the end)'}{said}")
    margins = [r[0] for r in found if r[0] is not None]
    for limit in (0.0, 0.05, 0.1):
        print(f"    pages found with a margin under {limit}: {sum(m < limit for m in margins)} of {len(margins)}")


def fit(a):
    import numpy as np
    keys = list(WEIGHTS)
    data = []
    for s in load(a.runs):
        p = s["pool"]
        if not p or not p.get("chosen"):
            continue
        ring = p["chosen"]["corners"]
        x = np.array([[terms(c["evidence"])[k] for k in keys] for c in p["candidates"] + [p["chosen"]]])
        same = np.array([overlap(c["corners"], ring) >= SAME_OUTLINE_OVERLAP for c in p["candidates"]])
        data.append((x, same))

    def train(idx):
        w = np.array([WEIGHTS[k] for k in keys])
        for _ in range(4):                                   # hard negatives by the present weights, then refit
            diffs = []
            for i in idx:
                x, same = data[i]
                s = x[:-1] @ w
                s[same] = -1e9
                neg = [j for j in np.argsort(-s)[:40] if not same[j]]
                diffs.append(x[-1][None] - x[neg])
            d = np.concatenate(diffs)
            for _ in range(3000):
                g = -(d * (1 / (1 + np.exp(20 * (d @ w))))[:, None]).mean(0) * 20 + 0.02 * w
                w -= 0.02 * g
        return w

    def agree(w, idx):
        n = 0
        for i in idx:
            x, same = data[i]
            n += bool(same[int(np.argmax(x[:-1] @ w))])
        return n

    idx = list(range(len(data)))
    now = np.array([WEIGHTS[k] for k in keys])
    w = train(idx)
    print(f"scans with a chosen outline: {len(data)}")
    print(f"the kit's weights: the judge's best is the choice on {agree(now, idx)}")
    print(f"fitted on all: {agree(w, idx)}; " + ", ".join(f"{k} {v:+.3f}" for k, v in zip(keys, w)))
    held = sum(agree(train([i for i in idx if i % 5 != f]), [i for i in idx if i % 5 == f]) for f in range(5))
    print(f"fitted on four fifths, counted on the fifth left out: {held} of {len(data)}")
    print("(the agreement term is taken as written in the files, with the kit's weights; refit and run again to settle it)")


# ---------------------------------------------------------------- against the outlines marked by eye

# An outline is right when it shares this much with the marked one (area shared over area covered by either).
RIGHT_OVERLAP = 0.50
KINDS = ("sheets A and C", "sheet B", "sheet D", "real documents")


# The proposers of the kit (OutlineCandidate.proposer), in the order the tables give them. An attempt of the line
# search along another direction carries that direction in its name ("lines-straight-17"): one family here.
PROPOSERS = ["lines-straight", "lines-kinked", "first-search", "rules", "edges", "paper-region"]


def proposer_family(name):
    for known in ("lines-straight", "lines-kinked"):
        if name.startswith(known):
            return known
    return name


def kind_of(sheet):
    return {"A": KINDS[0], "C": KINDS[0], "B": KINDS[1], "D": KINDS[2]}.get(sheet, KINDS[3])


class PhotoFrame:
    """One search's picture laid on the photo, by the pool's photo map (FlattenKit's PhotoMap: the photo pixel
    shown at every step-th pixel of the picture, the surface lifted off the plane as the search saw it). Outlines
    are compared in the photo, where the mark was made: a candidate's corners are carried there (a point of the
    picture shows one point of the photo; the way back is not single-valued where the surface steps), and
    distances come back to mm by the picture's own scale over the marked page."""

    def __init__(self, pool, truth):
        import numpy as np
        m = pool["photoMap"]
        self.step, self.nc, self.nr = m["step"], m["columns"], m["rows"]
        self.X = np.array([np.nan if a is None else a for a in m["x"]], float).reshape(self.nr, self.nc)
        self.Y = np.array([np.nan if a is None else a for a in m["y"]], float).reshape(self.nr, self.nc)
        sx, sy = m["photoWidth"] / truth["width"], m["photoHeight"] / truth["height"]
        self.truth = [[c[0] * sx, c[1] * sy] for c in truth["corners"]]
        # Photo pixels per picture pixel over the marked page: the median of the cells' own scales.
        X, Y = self.X, self.Y
        ax, ay = X[1:, 1:] - X[:-1, :-1], Y[1:, 1:] - Y[:-1, :-1]
        bx, by = X[1:, :-1] - X[:-1, 1:], Y[1:, :-1] - Y[:-1, 1:]
        cell = np.abs(ax * by - ay * bx) / 2 / self.step ** 2
        mx, my = (X[1:, 1:] + X[:-1, :-1]) / 2, (Y[1:, 1:] + Y[:-1, :-1]) / 2
        inside = np.ones(mx.shape, bool)
        t = self.truth
        turn = sum(t[i][0] * t[(i + 1) % 4][1] - t[(i + 1) % 4][0] * t[i][1] for i in range(4))
        for i in range(4):
            p, q = t[i], t[(i + 1) % 4]
            side = (q[0] - p[0]) * (my - p[1]) - (q[1] - p[1]) * (mx - p[0])
            inside &= (side >= 0) if turn > 0 else (side <= 0)
        inside &= ~np.isnan(cell)
        self.photo_per_mm = math.sqrt(float(np.median(cell[inside]))) * pool["pixelsPerMM"] if inside.any() else None

    def to_photo(self, ring):
        out = []
        for x, y in ring:
            gx, gy = x / self.step, y / self.step
            i = min(max(int(math.floor(gx)), 0), self.nc - 2)
            j = min(max(int(math.floor(gy)), 0), self.nr - 2)
            fx, fy = gx - i, gy - j
            p = []
            for A in (self.X, self.Y):
                v = (A[j, i] * (1 - fx) + A[j, i + 1] * fx) * (1 - fy) + (A[j + 1, i] * (1 - fx) + A[j + 1, i + 1] * fx) * fy
                if math.isnan(v):
                    return None
                p.append(float(v))
            out.append(p)
        return out

    def against(self, ring):
        """Overlap with the mark and the worst corner distance, mm; nil when the outline is off the map."""
        r = self.to_photo(ring)
        if r is None or not self.photo_per_mm:
            return None
        return {"overlap": overlap(r, self.truth), "worst_mm": worst_corner_mm(r, self.truth, self.photo_per_mm)}


def worst_corner_mm(a, b, per_mm):
    """The worst of the four corner distances, mm, with the corners paired the best way round."""
    best = float("inf")
    for ring in (b, b[::-1]):
        for r in range(4):
            d = max(math.dist(a[i], ring[(i + r) % 4]) for i in range(4))
            best = min(best, d)
    return best / per_mm


def frame_of(pool, truth):
    if not pool or not pool.get("photoMap") or truth["kind"] == "none":
        return None
    f = PhotoFrame(pool, truth)
    return f if f.photo_per_mm else None


def load_truth(a):
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    from eval_loop import manifest
    man = manifest(a.captures)
    scans = []
    for s in load_all(a.runs):
        f = os.path.join(a.captures, "cases", s["case"], "outline_truth.json")
        if not os.path.exists(f):
            continue
        s["truth"] = json.load(open(f))
        s["kind"] = kind_of(man.get(s["case"], {}).get("sheet"))
        s["book"] = man.get(s["case"], {}).get("group") == "book"
        p = s["pool"]
        s["t"] = frame_of(p, s["truth"])
        # The outline the scan came out with: the choice of the search that gave it (the rules', or the judge's own
        # where it chose: a spread, `judgeChose` in the pool), if the page was found.
        s["rules"] = s["t"].against(p["chosen"]["corners"]) \
            if s["found"] and p.get("chosen") and p.get("gaveTheOutline") and s["t"] else None
        for q in s["pools"]:
            fq = frame_of(q, s["truth"])
            q["_vs"] = [fq.against(c["corners"]) if fq else None for c in q["candidates"]]
        scans.append(s)
    return scans


def load_all(runs):
    """As `load`, with every pool of the scan kept in `pools` (the same objects as `pool`)."""
    scans = load(runs)
    for s in scans:
        s["pools"] = json.load(open(os.path.join(runs, s["case"], "outline-pool.json")))
        used = [q for q in s["pools"] if q["gaveTheOutline"]]
        s["pool"] = used[0] if used else (s["pools"][-1] if s["pools"] else None)
    return scans


def is_right(v):
    return v is not None and v["overlap"] >= RIGHT_OVERLAP


def by_kind(scans, right, label):
    line = []
    for k in KINDS:
        g = [s for s in scans if s["kind"] == k]
        line.append(f"{k} {sum(right(s) for s in g)}/{len(g)}")
    books = [s for s in scans if s.get("book")]                 # open books, a part of the real documents
    if books:
        line.append(f"of which books {sum(right(s) for s in books)}/{len(books)}")
    print(f"  {label}: {sum(right(s) for s in scans)}/{len(scans)}  (" + ", ".join(line) + ")")


def terms_matrix(pool, keys, w=None):
    import numpy as np
    return np.array([[terms(c["evidence"])[k] for k in keys] for c in pool["candidates"]])


def truth(a):
    import numpy as np
    scans = load_truth(a)
    unmapped = [short(s["case"]) for s in scans if s["pool"] and s["t"] is None]
    print(f"scans with a mark: {len(scans)}; marks that could not be carried into the search's picture: {unmapped or 'none'}")
    if a.check:
        for s in scans:
            if any(s["case"].endswith(c) for c in a.check.split(",")) and s["t"]:
                t, ch = s["t"], s["pool"].get("chosen")
                sx = s["pool"]["photoMap"]["photoWidth"] / s["truth"]["width"]
                shown = [[round(v / sx) for v in p] for p in t.to_photo(ch["corners"])] if ch else None
                print(f"  check {short(s['case'])}: {t.photo_per_mm / sx:.2f} px of the marked photo a mm; mark {s['truth']['corners']}; "
                      f"the rules' outline in that photo {shown}; {s['rules']}")

    # Item 2: the outline each scan came out with.
    print(f"\n(1) The outline chosen today against the mark (right: overlap >= {RIGHT_OVERLAP}; no page counts as wrong)")
    by_kind(scans, lambda s: is_right(s["rules"]), "right")
    judged = [s for s in scans if s["rules"] and s["pool"].get("judgeChose")]
    print(f"    of the outlines chosen, the judge's own (not the rules' outline): {len(judged)}"
          + (f", right {sum(is_right(s['rules']) for s in judged)}: " + " ".join(s["case"][-6:] for s in judged) if judged else ""))
    for lim in (0.90, 0.95, 0.97):
        print(f"    overlap >= {lim}: {sum(1 for s in scans if s['rules'] and s['rules']['overlap'] >= lim)}")
    ov = sorted(s["rules"]["overlap"] for s in scans if s["rules"])
    if ov:
        q = lambda f: ov[min(len(ov) - 1, int(f * len(ov)))]
        print(f"    overlap of the {len(ov)} found: min {ov[0]:.3f}, 10% {q(0.1):.3f}, 25% {q(0.25):.3f}, median {q(0.5):.3f}")
    wm = sorted(s["rules"]["worst_mm"] for s in scans if s["rules"])
    if wm:
        print(f"    worst corner, mm: median {wm[len(wm) // 2]:.1f}, 75% {wm[int(0.75 * len(wm))]:.1f}, 90% {wm[int(0.9 * len(wm))]:.1f}, max {wm[-1]:.1f}")
    print("    wrong:")
    for s in scans:
        if not is_right(s["rules"]):
            r = s["rules"]
            print(f"      {short(s['case'])}  {s['kind']:15s} {s['truth']['kind']:6s}"
                  + (f" overlap {r['overlap']:.3f}, worst corner {r['worst_mm']:.0f} mm" if r else " no page")
                  + ("" if s["truth"].get("sure", True) else "  (mark not sure)"))

    # Item 3: the ceiling.
    print(f"\n(2) The pool holds a right outline (the ceiling for a judge)")
    by_kind(scans, lambda s: s["pool"] is not None and any(is_right(v) for v in s["pool"]["_vs"]), "in the search that gave the outline")
    by_kind(scans, lambda s: any(is_right(v) for q in s["pools"] for v in q["_vs"]), "in any search of the scan")
    best = lambda s: max([v["overlap"] for v in s["pool"]["_vs"] if v] or [0]) if s["pool"] else 0
    print("    no right outline in the search's pool (best overlap there):")
    print("      " + ", ".join(f"{short(s['case'])} {best(s):.2f}" for s in scans if not (s["pool"] and any(is_right(v) for v in s["pool"]["_vs"]))))

    # By proposer: who puts up a right outline, and whose outline the judge puts first.
    print("\n(2b) By proposer, in the search that gave the outline (scans): puts up an outline / a right one / "
          "the only one with a right one / the judge's first is its (and right)")
    tally = {}
    for s in scans:
        p = s["pool"]
        if not p or not p["candidates"]:
            continue
        has, right_by = set(), set()
        for c, v in zip(p["candidates"], p["_vs"]):
            has.add(proposer_family(c["proposer"]))
            if is_right(v):
                right_by.add(proposer_family(c["proposer"]))
        first = max(range(len(p["candidates"])), key=lambda i: p["candidates"][i]["score"])
        for name in has:
            t = tally.setdefault(name, [0, 0, 0, 0, 0])
            t[0] += 1
            t[1] += name in right_by
            t[2] += right_by == {name}
        t = tally[proposer_family(p["candidates"][first]["proposer"])]
        t[3] += 1
        t[4] += is_right(p["_vs"][first])
    for name in PROPOSERS + sorted(set(tally) - set(PROPOSERS)):
        if name in tally:
            t = tally[name]
            print(f"    {name:15s} {t[0]:4d} {t[1]:4d} {t[2]:4d} {t[3]:4d} ({t[4]})")

    # Item 4: the judge's own pick, with the kit's weights and refitted to the marks.
    keys = list(WEIGHTS)
    off = set((a.without or "").split(",")) - {""}
    data = []
    for s in scans:
        p = s["pool"]
        if not p or not p["candidates"]:
            data.append(None)
            continue
        x = terms_matrix(p, keys)
        ov = np.array([v["overlap"] if v else 0 for v in p["_vs"]])
        chosen = None
        if p.get("chosen"):
            ring = p["chosen"]["corners"]
            other = np.array([overlap(c["corners"], ring) < SAME_OUTLINE_OVERLAP for c in p["candidates"]])
            chosen = (np.array([terms(p["chosen"]["evidence"])[k] for k in keys]), other)
        data.append((x, ov, chosen))
    now = np.array([WEIGHTS[k] for k in keys])
    mask = np.array([k not in off for k in keys], float)

    def pick(w, i):
        """The judge's best candidate's overlap with the mark; nil without a pool."""
        if data[i] is None:
            return None
        x, ov, _ = data[i]
        return float(ov[int(np.argmax(x @ w))])

    def margin(w, i):
        if data[i] is None or data[i][2] is None or not data[i][2][1].any():
            return None
        x, _, (c, other) = data[i]
        return float(c @ w - (x[other] @ w).max())

    def train(idx):
        """Weights that put each pool's best right candidate above its hardest clearly wrong one. The loss is the
        count itself made smooth (a sigmoid of the score difference), not a logistic loss: a pool whose right outline
        the terms cannot reach (the four corners of a bowed sheet against the straight lines along its sides) then
        pulls no harder than one that is nearly right, and does not drag the rest. It starts at the kit's weights
        and is held near them."""
        w = now.copy() * mask
        rows = []
        for i in idx:
            if data[i] is None:
                continue
            x, ov, _ = data[i]
            good = ov >= RIGHT_OVERLAP
            bad = ov < min(RIGHT_OVERLAP, ov.max() - FIT_OVERLAP_GAP)
            if not good.any() or not bad.any():
                continue
            rows.append((x[good], x[bad]))
        for _ in range(6):                                   # the hardest wrong one by the present weights, then refit
            d = np.array([xg[np.argmax(xg @ w)] - xb[np.argmax(xb @ w)] for xg, xb in rows])
            for _ in range(2000):
                s = 1 / (1 + np.exp(np.clip(20 * (d @ w), -50, 50)))
                g = -(d * (s * (1 - s))[:, None]).mean(0) * 20 + 0.002 * (w - now * mask)
                w -= 0.05 * g * mask
        return w

    idx = list(range(len(scans)))
    held_w = {}
    for f in range(5):
        w = train([i for i in idx if i % 5 != f])
        for i in idx:
            if i % 5 == f:
                held_w[i] = w
    held = {i: pick(held_w[i], i) for i in idx}
    held_margin = {i: margin(held_w[i], i) for i in idx}
    wall = train(idx)
    if a.weights:
        given = json.load(open(a.weights))
        wall = np.array([given.get(k, 0.0) for k in keys])
    ok = lambda v: v is not None and v >= RIGHT_OVERLAP
    print(f"\n(3) The judge's top pick against the mark" + (f" (terms left out: {', '.join(sorted(off))})" if off else ""))
    by_kind(scans, lambda s: is_right(s["rules"]), "the outline chosen (as in (1))")
    by_kind(scans, lambda s: ok(pick(now, scans.index(s))), "the judge with the kit's weights")
    by_kind(scans, lambda s: ok(held[scans.index(s)]), "refitted, counted on the fifth left out (five folds)")
    by_kind(scans, lambda s: ok(pick(wall, scans.index(s))), "refitted on all" + (" (given)" if a.weights else " (not a fair count)"))
    print("    weights refitted on all: " + ", ".join(f"{k} {v:+.3f}" for k, v in zip(keys, wall)))
    for name, cmp in (("rules right, refitted judge wrong", lambda i: is_right(scans[i]["rules"]) and not ok(held[i])),
                      ("rules wrong, refitted judge right", lambda i: not is_right(scans[i]["rules"]) and ok(held[i]))):
        print(f"    {name}: " + (", ".join(short(scans[i]["case"]) for i in idx if cmp(i)) or "none"))
    print("    by case, the judge (fold left out) against the rules, overlap with the mark: better / worse by more than 0.02")
    for name, test in (("better", lambda r, j: j > r + 0.02), ("worse", lambda r, j: j < r - 0.02)):
        hit = []
        for i in idx:
            r = scans[i]["rules"]["overlap"] if scans[i]["rules"] else 0.0
            j = held[i] if held[i] is not None else 0.0
            if test(r, j):
                hit.append(f"{short(scans[i]['case'])} ({scans[i]['kind']}) {r:.2f}->{j:.2f}")
        print(f"      {name} {len(hit)}: " + ("; ".join(hit) or "none"))
    rules_at = [i for i in idx if scans[i]["pool"] and scans[i]["pool"].get("rulesTaken")]
    if rules_at:
        print("    scans where a rule took another outline than the first choice (rules; rules' overlap; judge's, fold left out):")
        for i in rules_at:
            r = scans[i]["rules"]["overlap"] if scans[i]["rules"] else None
            print(f"      {short(scans[i]['case'])}  {','.join(scans[i]['pool']['rulesTaken'])}; "
                  f"{'no page' if r is None else format(r, '.3f')}; {held[i] if held[i] is None else format(held[i], '.3f')}"
                  f"{'' if ok(held[i]) else '  JUDGE WRONG'}")
    if a.weights_out:
        json.dump({k: round(float(v), 4) for k, v in zip(keys, wall)}, open(a.weights_out, "w"))

    # Item 5: the mark "to check".
    found = [i for i in idx if scans[i]["found"] and scans[i]["summary"].get("pageConfidence") is not None]
    wrong = [i for i in found if not is_right(scans[i]["rules"])]
    right = [i for i in found if is_right(scans[i]["rules"])]
    conf = lambda i: scans[i]["summary"]["pageConfidence"]
    today = lambda i: conf(i) < 0.7
    for label, marg in (("the margin as written (the kit's weights)", lambda i: scans[i]["summary"].get("outlineMargin")),
                        ("the margin by the refitted weights, each scan by the fold that left it out", lambda i: held_margin[i]),
                        ("the margin by the weights refitted on all" + (" (given)" if a.weights else ""), lambda i: margin(wall, i))):
        print(f"\n(4) The mark 'to check', {label} (pages found only; a page not found is marked already)")
        print(f"    pages found {len(found)}: right {len(right)}, wrong {len(wrong)}; "
              f"today (confidence under 0.7) flags {sum(map(today, wrong))} wrong, {sum(map(today, right))} right")
        print("    wrong pages (margin, confidence): " + ", ".join(
            f"{short(scans[i]['case'])} {marg(i) if marg(i) is None else format(marg(i), '+.3f')} {conf(i):.2f}" for i in wrong))
        print("    right pages with the thinnest margins: " + ", ".join(
            f"{short(scans[i]['case'])} {marg(i):+.3f} {conf(i):.2f}" for i in sorted((i for i in right if marg(i) is not None), key=marg)[:10]))
        print("    limit  | margin under it, or confidence under 0.7: wrong, right flagged | margin alone: wrong, right")
        for lim in (-0.15, -0.1, -0.05, 0.0, 0.02, 0.05, 0.08, 0.1, 0.15):
            thin = lambda i: marg(i) is not None and marg(i) < lim
            both = lambda i: today(i) or thin(i)
            print(f"    {lim:+.2f}  | {sum(map(both, wrong)):3d} {sum(map(both, right)):3d} | {sum(map(thin, wrong)):3d} {sum(map(thin, right)):3d}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    t = sub.add_parser("truth")
    t.add_argument("runs")
    t.add_argument("--captures", required=True, help="the private captures repository, with cases/<case>/outline_truth.json")
    t.add_argument("--check", help="cases (endings) whose rules' outline is carried into the photo and printed beside the mark")
    t.add_argument("--weights-out", help="write the weights refitted on all scans here (JSON)")
    t.add_argument("--weights", help="use these weights (JSON) in place of the ones refitted on all")
    t.add_argument("--without", help="terms left out of the refit, by name, comma separated")
    t.set_defaults(run=truth)
    r = sub.add_parser("report")
    r.add_argument("runs")
    r.add_argument("--results", help="an eval_loop results JSON of the same cases, for the flags and reading scores")
    r.add_argument("--rows", type=int, default=40, help="rows of table (c) to print")
    r.set_defaults(run=report)
    f = sub.add_parser("fit")
    f.add_argument("runs")
    f.set_defaults(run=fit)
    a = ap.parse_args()
    a.run(a)


if __name__ == "__main__":
    main()
