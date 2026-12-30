#!/usr/bin/env python3
"""Score Apple's subject mask as an outline proposer against the outline marks (a trial; evaluation only).

    python3 tools/subject_mask_score.py --captures DIR --results RESULTS.json --cache DIR --masks DIR --out FILE

--results is an eval run's latest.json (its cases are the set, and `ovl` is today's outline); --cache is that run's
cache-jpeg folder; --masks is what subject_mask wrote for the photos in the order this script lists them with
--list (one path per line). Each instance's largest piece becomes a quad (its hull cut to four corners, else the
smallest rectangle round it) in photo pixels, scored with page_scores.outline_scores; a mark with "any_turn" is
met at its best turn. Prints counts and case numbers only."""
import argparse, json, math, os, sys
from collections import Counter

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import page_scores as ps                      # noqa: E402
from outline_judge import RIGHT_OVERLAP       # noqa: E402


def cases(a):
    rows = []
    for k, r in json.load(open(a.results))["cases"].items():
        t = os.path.join(a.captures, "cases", k, "outline_truth.json")
        if os.path.exists(t):
            t = json.load(open(t))
            if t.get("kind") != "none":
                rows.append((k, r, t, os.path.join(a.cache, k, t["photo"])))
    return rows


def quad(hull, cv2, np):
    peri = cv2.arcLength(hull, True)
    for f in np.linspace(0.005, 0.1, 40):
        q = cv2.approxPolyDP(hull, f * peri, True)
        if len(q) == 4:
            return q.reshape(4, 2).astype(float)
        if len(q) < 4:
            break
    return cv2.boxPoints(cv2.minAreaRect(hull)).astype(float)


def turned(c, deg):
    cx, cy = sum(p[0] for p in c) / 4, sum(p[1] for p in c) / 4
    a = math.radians(deg)
    return [[cx + (x - cx) * math.cos(a) - (y - cy) * math.sin(a), cy + (x - cx) * math.sin(a) + (y - cy) * math.cos(a)] for x, y in c]


def score(q, size, t):
    if not t.get("any_turn"):
        return ps.outline_scores(q, size, t)
    best = None
    for d in range(90):
        o = ps.outline_scores(q, size, dict(t, corners=turned(t["corners"], d)))
        if o and (best is None or o["overlap"] > best["overlap"]):
            best = o
    return best


def main():
    p = argparse.ArgumentParser()
    for f in ("--captures", "--results", "--cache"):
        p.add_argument(f, required=True)
    p.add_argument("--masks"); p.add_argument("--out"); p.add_argument("--list", action="store_true")
    a = p.parse_args()
    rows = cases(a)
    if a.list:
        print("\n".join(r[3] for r in rows)); return
    import cv2, numpy as np
    info = [json.loads(line) for line in open(os.path.join(a.masks, "masks.jsonl"))]
    out, right = [], 100 * RIGHT_OVERLAP
    for n, ((case, r, t, _), m) in enumerate(zip(rows, info)):
        W, H = m["w"], m["h"]
        cands = []
        for k in range(m["instances"]):
            mk = cv2.imread(os.path.join(a.masks, str(n), f"{k}.png"), 0)
            s = W / mk.shape[1]
            cnt, lab, st, _ = cv2.connectedComponentsWithStats((mk > 127).astype(np.uint8), 8)
            if cnt < 2:
                continue
            comp = (lab == 1 + int(np.argmax(st[1:, cv2.CC_STAT_AREA]))).astype(np.uint8)
            cs, _ = cv2.findContours(comp, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_NONE)
            q = (quad(cv2.convexHull(max(cs, key=cv2.contourArea)), cv2, np) * s).tolist()
            o = score(q, (W, H), t) or {}
            cands.append({"area": float(comp.sum()) * s * s / (W * H), "corners": [[round(x) for x in c] for c in q], **o})
        out.append({"case": case, "ovl": r.get("ovl"), "instances": m["instances"], "mask_s": m["mask_s"], "candidates": cands})
    if a.out:
        json.dump(out, open(a.out, "w"), indent=1)
    ok = lambda v: (v or 0) >= right
    short = lambda c: c.split("-", 2)[-1]
    wrong = [x for x in out if not ok(x["ovl"])]
    fixed = [x for x in wrong if any(ok(c.get("overlap")) for c in x["candidates"])]
    big = lambda x: max(x["candidates"], key=lambda c: c["area"]) if x["candidates"] else {}
    lost = [x for x in out if ok(x["ovl"]) and not ok(big(x).get("overlap"))]
    print(f"scans {len(out)}; outline right today {len(out) - len(wrong)}")
    print(f"wrong today {len(wrong)}, a mask candidate right on {len(fixed)}: {' '.join(short(x['case']) for x in fixed)}")
    print(f"right today, wrong on the largest mask alone: {len(lost)}")
    print(f"largest mask right on {sum(ok(big(x).get('overlap')) for x in out)}")
    print("instances per photo:", dict(sorted(Counter(x['instances'] for x in out).items())))
    print(f"no mask {sum(not x['candidates'] for x in out)}; whole photo (over 90 %) {sum(any(c['area'] > 0.9 for c in x['candidates']) for x in out)}")
    ts = sorted(x["mask_s"] for x in out[1:])
    if ts:
        print(f"mask time per photo: median {ts[len(ts) // 2]:.3f} s, worst {ts[-1]:.3f} s (first, with loading, {out[0]['mask_s']:.3f} s)")


if __name__ == "__main__":
    main()
