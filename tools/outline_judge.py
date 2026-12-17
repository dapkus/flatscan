#!/usr/bin/env python3
"""The outline's one score against the rules' choice, and the fit of its weights.

  tools/eval_loop.py --captures DIR --variant "--outline-pool"       # leaves outline-pool.json in every run folder
  tools/outline_judge.py report RUNS [--results RESULTS.json]        # the three tables below
  tools/outline_judge.py fit RUNS                                    # weights fitted to the outlines chosen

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

The captures are private. This prints case numbers, sizes and scores only.
"""
import argparse, json, math, os, sys

# The same names, values and order as OutlineWeight in OutlineJudge.swift.
WEIGHTS = {"meanSideSupport": 0.60, "worstSideSupport": 0.30, "rimOneColour": 0.25, "outsideDiffers": 0.15,
           "paperGoesOn": -0.40, "tableInside": -0.30, "stepsInside": -0.20, "sideStepsUp": -0.05,
           "offSquare": -0.05, "size": 0.35, "agreement": 0.40}
STEPS_INSIDE_FULL, SQUARE_SLACK_DEG, FULL_SIZE_MM = 0.1, 1.5, 250.0
SUPPORT_BY_DEPTH_ALONE, STEP_DOWN_MM, STEP_UP_MM, PAPER_BEYOND_DISCOUNT = 0.75, 3.0, 5.0, 0.6
SAME_OUTLINE_OVERLAP = 0.9


def terms(e):
    """The value of each term, as OutlineEvidence.terms has it."""
    support, goes_on, steps_up = [], 0.0, 0.0
    for i in range(4):
        step = e["stepDownMM"][i] or 0
        photo = e["edgeShare"][i] * (1 - PAPER_BEYOND_DISCOUNT * e["paperBeyond"][i])
        down = step >= STEP_DOWN_MM
        support.append(max(photo, SUPPORT_BY_DEPTH_ALONE) if down else photo)
        if not down:
            goes_on += e["paperBeyondFar"][i] / 4
        if step <= -STEP_UP_MM:
            steps_up += 1
    ag = e.get("agreement") or []
    return {"meanSideSupport": sum(support) / 4, "worstSideSupport": min(support), "rimOneColour": e["rimOneColour"],
            "outsideDiffers": 1 - sum(e["paperBeyond"]) / 4, "paperGoesOn": goes_on, "tableInside": e["tableInside"],
            "stepsInside": min(1, e["stepsInside"] / STEPS_INSIDE_FULL), "sideStepsUp": steps_up,
            "offSquare": max(0, e["offSquareDeg"] - SQUARE_SLACK_DEG),
            "size": min(1, math.sqrt(e["sidesMM"][0] * e["sidesMM"][1]) / FULL_SIZE_MM),
            "agreement": sum(ag) / len(ag) if ag else 0}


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


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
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
