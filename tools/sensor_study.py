#!/usr/bin/env python3
"""What the phone's depth can and cannot resolve on paper (docs/SENSOR.md).

    tools/sensor_study.py --captures ~/flatscan-captures --cache DIR

Works on the raw depth and confidence maps, never on FlattenKit's surfaces. Dev cases only: names
come from the rows of cases/INDEX.md, the cases folder is never listed, and a held-out case is
refused. Prints numbers and case numbers only. Needs numpy and OpenCV.
"""
import argparse, contextlib, io, json, os, re, sys, types

import cv2
import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import eval_loop

# One sheet or card lying flat, no fold: chosen by eye from the dev scans. (The dev group "mail-flat"
# is mostly letters with folds that stand up, so it cannot serve as a flat reference.)
FLAT = "141413 141454 141517 141537 094807 094826 20261216-123917 20261216-123938".split()
BORDER = 24             # depth pixels at the frame's border where the map itself bends
ESF_MM = np.arange(-40, 40.01, .5)


def dev_cases(captures):
    """The dev cases by name, without listing the cases folder."""
    text = open(os.path.join(captures, "cases", "INDEX.md"), encoding="utf-8").read()
    names = sorted(set(re.findall(r"`([\w-]+-\d{8}-\d{6})`", text)))
    real, eval_loop.os = eval_loop.os, types.SimpleNamespace(path=os.path, listdir=lambda _: names)
    try:
        with contextlib.redirect_stderr(io.StringIO()):
            return eval_loop.pick(eval_loop.manifest(captures), "dev", None)
    finally:
        eval_loop.os = real


def read_depth(folder, man, frame):
    shape = frame["depthHeight"], frame["depthWidth"]
    path = os.path.join(folder, frame["depthFile"])
    if man.get("depthEncoding") == "uint16_0.05mm":
        return np.fromfile(path, "<u2").reshape(shape) / 20.0
    return np.fromfile(path, "<f4").reshape(shape) * 1000.0


class Scan:
    """One capture, in millimeters and depth pixels. `i` is the depth frame nearest the best photo."""

    def __init__(self, captures, case, cache):
        folder = eval_loop.prepare(captures, case, cache)
        man = json.load(open(os.path.join(folder, "capture.json")))
        frames = man["depthFrames"]
        self.case, self.tail = case, case[-6:]
        self.Z = np.array([read_depth(folder, man, f) for f in frames])
        self.C = np.array([np.fromfile(os.path.join(folder, f["confidenceFile"]), np.uint8).reshape(self.Z[0].shape)
                           for f in frames])
        self.H, self.W = self.Z[0].shape
        self.K = np.array([np.array(f["intrinsics"], float).reshape(3, 3) *
                           [[self.W / f["intrinsicsReferenceWidth"]], [self.H / f["intrinsicsReferenceHeight"]], [1]]
                           for f in frames])
        self.P = np.array([f["cameraToWorld"] for f in frames], float).reshape(-1, 4, 4)
        self.P[:, :3, 3] *= 1000
        still = man["stills"][0]
        self.photo = os.path.join(folder, still["imageFile"])
        self.i = int(np.argmin([abs(f["timestamp"] - still["timestamp"]) for f in frames]))
        mark = json.load(open(os.path.join(captures, "cases", case, "outline_truth.json")))
        self.poly = np.array(mark["corners"], float) * self.W / mark["width"]
        self.inside = signed_distance(self.poly, self.W, self.H)
        self.mm = float(np.median(self.Z[self.i][self.inside > 3]) / self.K[self.i][0, 0])  # between samples
        self.inside_mm = self.inside * self.mm
        v, u = np.mgrid[:self.H, :self.W]
        self.clear = (u >= BORDER) & (v >= BORDER) & (u < self.W - BORDER) & (v < self.H - BORDER)

    def still_frames(self, mm=1.5, deg=0.25):
        """Frames taken with the phone where it was for frame i."""
        R, t = self.P[:, :3, :3], self.P[:, :3, 3]
        turn = np.degrees(np.arccos(np.clip((np.einsum("nij,ij->n", R, R[self.i]) - 1) / 2, -1, 1)))
        return np.where((np.linalg.norm(t - t[self.i], axis=1) < mm) & (turn < deg))[0]


def signed_distance(poly, w, h):
    m = np.zeros((h, w), np.uint8)
    cv2.fillPoly(m, [np.round(poly).astype(np.int32)], 1)
    return cv2.distanceTransform(m, cv2.DIST_L2, 5) - cv2.distanceTransform(1 - m, cv2.DIST_L2, 5)


def lift(Z, K):
    v, u = np.mgrid[:Z.shape[0], :Z.shape[1]]
    return np.stack([(u - K[0, 2]) * Z / K[0, 0], (v - K[1, 2]) * Z / K[1, 1], Z], -1)


def plane(X, rounds=12):
    """Robust plane (Tukey weights): unit normal pointing away from the camera, and a point on it."""
    w = np.ones(len(X))
    for _ in range(rounds):
        c = (w[:, None] * X).sum(0) / w.sum()
        Y = (X - c) * np.sqrt(w)[:, None]
        n = np.linalg.svd(Y.T @ Y)[0][:, 2]
        n = n if n[2] > 0 else -n
        r = (X - c) @ n
        s = max(1.4826 * np.median(np.abs(r - np.median(r))), .02)
        w = np.clip(1 - (r / (4.7 * s)) ** 2, 0, None) ** 2
    return n, c


def heights(Z, K, mask):
    """Every reading's height over the plane through `mask`, mm, positive toward the camera."""
    X = lift(Z, K)
    n, c = plane(X[mask])
    return -(X - c) @ n


def sample(a, y, x):
    """The raster between its pixels, bilinear; the border's value beyond it."""
    y, x = np.clip(y, 0, a.shape[0] - 1), np.clip(x, 0, a.shape[1] - 1)
    v, u = np.minimum(y.astype(int), a.shape[0] - 2), np.minimum(x.astype(int), a.shape[1] - 2)
    y, x = y - v, x - u
    return (a[v, u] * (1 - x) + a[v, u + 1] * x) * (1 - y) + (a[v + 1, u] * (1 - x) + a[v + 1, u + 1] * x) * y


def rms_p95(a):
    return (float(np.sqrt(np.mean(a ** 2))), float(np.percentile(np.abs(a), 95))) if len(a) else (np.nan, np.nan)


def block_sd(a, mask, sizes=(1, 2, 4, 8, 16, 24)):
    """Spread of the means of b x b blocks. White noise falls as 1/b."""
    out = []
    for b in sizes:
        h, w = a.shape[0] // b * b, a.shape[1] // b * b
        A = np.where(mask, a, np.nan)[:h, :w].reshape(h // b, b, w // b, b).mean((1, 3))
        out.append(float(np.nanstd(A)))
    return out


def independent_spacing(sd1, sdb, b, mm):
    """Spacing of independent readings, mm, that would make a b-pixel block average this well."""
    return b * mm * sdb / sd1


# ---------------------------------------------------------------- shapes against the real error

def windows(field, mask, mm, along, across, step=6):
    """Rectangles of the page, both ways round, `along` x `across` mm; yields (values, x from the middle, y)."""
    for F, M in ((field, mask), (field.T, mask.T)):
        nx, ny = int(round(along / mm)), int(round(across / mm))
        y, x = np.mgrid[:ny, :nx]
        x, y = (x - (nx - 1) / 2) * mm, (y - (ny - 1) / 2) * mm
        for v in range(0, F.shape[0] - ny + 1, step):
            for u in range(0, F.shape[1] - nx + 1, step):
                if M[v:v + ny, u:u + nx].all():
                    yield F[v:v + ny, u:u + nx], x, y


def shape_basis(kind, x, blur=0.0):
    """Height of a unit fold (1 rad between the arms), curve (1/mm) or step (1 mm) at distance x."""
    if kind == "fold":
        one = lambda q: np.abs(q) / 2
    elif kind == "curve":
        one = lambda q: q * q / 2
    else:
        one = lambda q: (q > 0) * 1.0
    if not blur:
        return one(x)
    o = np.linspace(-3, 3, 61)
    g = np.exp(-o * o / 2)
    return sum(w * one(x - q * blur) for w, q in zip(g / g.sum(), o))


def fitted(kind, h, x, y, shift=0.0):
    """Least-squares size of the shape in a window, a free plane allowed."""
    A = np.stack([np.ones(x.size), x.ravel(), y.ravel(), shape_basis(kind, x.ravel() - shift)], 1)
    return np.linalg.lstsq(A, h.ravel(), rcond=None)[0][3]


def false_folds(fields, arm, across, reach):
    """The fold that flat paper shows one time in twenty when the crease may lie anywhere within `reach` mm."""
    top = []
    for f, m, mm in fields:
        got = [max(abs(fitted("fold", h, x, y, q)) for q in np.arange(-reach, reach + .1, 5))
               for h, x, y in windows(f, m, mm, 2 * arm, across, 10)]
        if got:
            top.append(np.quantile(got, np.linspace(.01, .99, 99)))
    return float(np.degrees(np.quantile(np.concatenate(top), .95)))


def smallest(kind, fields, along, across, blur):
    """The smallest size told from flat: 5 % false alarms on real flat paper, found 95 times in 100.
    `fields` is a list of (heights, mask, mm). None when under 3 sheets hold such a window."""
    null, sheets = [], 0
    for f, m, mm in fields:
        got = [fitted(kind, h, x, y) for h, x, y in windows(f, m, mm, along, across)]
        sheets += bool(got)
        # each sheet weighs the same, however many windows it holds
        if got:
            null.append(np.quantile(got, np.linspace(.01, .99, 99)))
    if sheets < 3:
        return None
    null = np.concatenate(null)
    seen = 1.0
    if blur:
        x = np.arange(-along / 2, along / 2 + .01, 1.5)
        seen = fitted(kind, shape_basis(kind, x, blur), x, x * 0)
    alarm = np.quantile(np.abs(null), .95)
    return float((alarm + np.quantile(np.abs(null - np.median(null)), .90)) / seen), sheets


# ---------------------------------------------------------------- steps

def crossing(x, y, level):
    k = np.where((y[:-1] < level) & (y[1:] >= level))[0]
    return float(x[k[0]] + (level - y[k[0]]) / (y[k[0] + 1] - y[k[0]]) * (x[1] - x[0])) if len(k) else np.nan


def edge_profile(height, a, b, inward, mm, photo=None, scale=1.0, least=5.0):
    """The depth's edge spread across the side a-b (depth pixels): the median of up to 60 cuts, each
    scaled 0 (outside) to 1 (inside) and set on the edge the photo shows. Returns (profile, step mm, cuts)."""
    x, cuts, steps = ESF_MM, [], []
    H, W = height.shape
    for t in np.linspace(.12, .88, 60):
        q = a + (b - a) * t + inward * (x[:, None] / mm)
        if q.min() < 4 or q[:, 0].max() > W - 5 or q[:, 1].max() > H - 5:
            continue
        h = sample(height, q[:, 1], q[:, 0])
        at = 0.0
        if photo is not None:
            I = sample(photo, (q[:, 1] + .5) * scale - .5, (q[:, 0] + .5) * scale - .5)
            g, near = np.gradient(np.convolve(I, np.ones(3) / 3, "same")), np.abs(x) < 9
            if g[near].max() < 6:
                continue
            at = x[near][np.argmax(g[near])]
        lo, hi = np.median(h[(x > -38) & (x < -28)]), np.median(h[(x > 25) & (x < 35)])
        if hi - lo < least:
            continue
        cuts.append(np.interp(x, x - at, (h - lo) / (hi - lo), left=np.nan, right=np.nan))
        steps.append((hi - lo, at))
    if len(cuts) < 15 or np.std([s[1] for s in steps]) > 4:
        return None
    middle = np.abs(x) < 31
    out = np.full(len(x), np.nan)
    out[middle] = np.nanmedian(np.array(cuts)[:, middle], 0)
    return out, float(np.median([s[0] for s in steps])), len(cuts)


def false_steps(s, r):
    """The step depth shows at each side of one sheet lying on something flat (true: about 0.1 mm), from
    bands 6 to 26 mm either side that share one slope. A side with too little seen beyond it is left out."""
    v, u = np.mgrid[:s.H, :s.W]
    for k in range(4):
        a, b = s.poly[k], s.poly[(k + 1) % 4]
        length = np.linalg.norm(b - a)
        d = (b - a) / length
        inward = np.array([-d[1], d[0]])
        inward = inward if inward @ (s.poly.mean(0) - a) > 0 else -inward
        t = ((u - a[0]) * d[0] + (v - a[1]) * d[1]) / length
        x = ((u - a[0]) * inward[0] + (v - a[1]) * inward[1]) * s.mm
        q = (t > .15) & (t < .85) & (s.C[s.i] == 2) & (np.abs(x) > 6) & (np.abs(x) < 26)
        q &= (u > 8) & (v > 8) & (u < s.W - 9) & (v < s.H - 9)
        if (q & (x < 0)).sum() >= 300 and (q & (x > 0)).sum() >= 300:
            A = np.stack([np.ones(q.sum()), x[q], t[q], x[q] > 0], 1)
            yield float(np.linalg.lstsq(A, r[q], rcond=None)[0][3])


def book_steps(s):
    """Edge spreads at the head and tail of an open book, where the block's cut side faces away from the lens."""
    K, X = s.K[s.i], lift(s.Z[s.i], s.K[s.i])
    n0, c0 = plane(X[s.inside_mm > 10])
    table = (s.inside_mm < -25) & s.clear & (np.abs((X - c0) @ n0) < 70)
    if table.sum() < 1000:
        return
    n, c = plane(X[table])
    height = -(X - c) @ n
    if np.median(np.abs(height[table])) > 2.5:
        return
    photo = cv2.imread(s.photo, cv2.IMREAD_REDUCED_GRAYSCALE_4).astype(np.float32)
    sides = [np.linalg.norm(s.poly[(k + 1) % 4] - s.poly[k]) for k in range(4)]
    for k in range(4):
        if sides[k] < .75 * max(sides):
            continue
        a, b = s.poly[k], s.poly[(k + 1) % 4]
        d = (b - a) / np.linalg.norm(b - a)
        inward = np.array([-d[1], d[0]])
        inward = inward if inward @ (s.poly.mean(0) - a) > 0 else -inward
        mid = (a + b) / 2
        ray = np.array([(mid[0] - K[0, 2]) / K[0, 0], (mid[1] - K[1, 2]) / K[1, 1], 1])
        flat_in = np.array([*inward, 0]) - n * (np.array([*inward, 0]) @ n)
        if ray @ flat_in > -.05:      # the cut side can be seen: a true ramp in the depth map
            continue
        got = edge_profile(height, a, b, inward, s.mm, photo, photo.shape[1] / s.W)
        if got:
            yield got


# ---------------------------------------------------------------- the report

def flat_report(scans):
    single, mean, by_conf, by_zone, false = [], [], {}, {}, []
    print("\n1-2. Flat sheets: height over one plane, mm, RMS / 95th percentile")
    print("case    dist  spacing  one frame    mean of n      no bow      in time  indep.mm  share conf 2")
    for s in scans:
        page = s.inside_mm > 10
        frames = s.still_frames()
        R = np.array([heights(s.Z[j], s.K[j], page) for j in frames])
        r, M = heights(s.Z[s.i], s.K[s.i], page), np.median(R, 0) if len(R) < 3 else R.mean(0)
        good = page & (cv2.erode((s.C[frames].min(0) == 2).astype(np.uint8), np.ones((5, 5))) > 0)
        y, x = np.mgrid[:s.H, :s.W] / 100.0
        B = np.stack([x * 0 + 1, x, y, x * x, x * y, y * y], -1)
        bow = r - B @ np.linalg.lstsq(B[good], r[good], rcond=None)[0]
        sd = block_sd(r - M, good)
        print("%s  %3.0f   %.2f   %5.2f /%5.2f  %5.2f /%5.2f n%-3d %.2f /%.2f   %.2f     %3.0f      %.2f" % (
            s.tail, np.median(s.Z[s.i][page]), s.mm, *rms_p95(r[page]), *rms_p95(M[page]), len(frames),
            *rms_p95(bow[good]), sd[0], independent_spacing(sd[0], sd[4], 16, s.mm), (s.C[s.i][page] == 2).mean()))
        if s.tail[:3] != "123":              # those two lie on a laptop's lid, whose edge is near
            false += false_steps(s, r)
        single.append((r, good, s.mm))
        mean.append((M, good, s.mm))
        for k in (0, 1, 2):
            by_conf.setdefault(k, []).append(r[(s.inside_mm > 3) & (s.C[s.i] == k)])
        for a, b in ((0, 5), (5, 10), (10, 20), (20, 40), (40, 200)):
            z = (s.inside_mm > a) & (s.inside_mm <= b) & (s.C[s.i] == 2) & (np.abs(r) < 15)
            by_zone.setdefault("%d-%d" % (a, b), []).append(rms_p95(r[z]))
    print("by confidence (pooled, 3 mm inside):", {k: "%.2f / %.2f n%d in %d scans" % (
        *rms_p95(np.concatenate(v)), sum(map(len, v)), sum(len(a) > 30 for a in v)) for k, v in by_conf.items()})
    print("by distance inside the paper's edge, mm (median of scans, confidence 2):",
          {k: "%.2f / %.2f" % tuple(np.median(v, 0)) for k, v in by_zone.items()})
    q = np.abs(false)
    print("step shown at the side of one sheet (true: 0.1 mm), %d sides: median %.2f, RMS %.2f, largest %.2f mm" % (
        len(q), np.median(q), np.sqrt(np.mean(q ** 2)), q.max()))
    return single, mean


def limits_report(single, mean):
    print("\n4. Smallest shape told from flat (5 % false alarms, 95 % found; width along the crease 100 mm)")
    for width in (100, 170):
        print("  fold, arms 50 mm, %d mm along the crease, one frame, blur 5: %.1f deg" % (
            width, np.degrees(smallest("fold", single, 100, width, 5)[0])))
    for name, fields in (("one frame", single), ("mean, phone held still", mean)):
        for blur in (5, 12):
            print(" ", name, "blur sigma", blur, "mm")
            for arm in (20, 30, 50, 70, 90):
                got = smallest("fold", fields, 2 * arm, 100, blur)
                print("    fold, arms %d mm: %s" % (arm, got and "%.1f deg (%d sheets)" % (np.degrees(got[0]), got[1])))
        print("    one in twenty flat windows shows, crease place unknown:",
              {arm: "%.1f deg" % false_folds(fields, arm, 100, arm // 10 * 5) for arm in (30, 50, 70)})
        for length in (40, 60, 100, 140, 180):
            got = smallest("curve", fields, length, 100, 0)
            print("    curl over %d mm: %s" % (length, got and "radius %.0f mm, rise at the middle %.2f mm (%d sheets)" % (
                1 / got[0], length ** 2 / 8 * got[0], got[1])))
        for reach in (40, 60, 100):
            got = smallest("step", fields, reach, 100, 0)
            print("    step, seen over %d mm: %s" % (reach, got and "%.2f mm (%d sheets)" % got))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--captures", required=True)
    ap.add_argument("--cache", required=True, help="where captures are unpacked (private: keep it out of the repository)")
    a = ap.parse_args()
    cv2.setNumThreads(1)
    os.makedirs(a.cache, exist_ok=True)
    dev = dev_cases(a.captures)
    named = {t: [c for c in dev if c.endswith(t)] for t in FLAT}
    if any(len(v) != 1 for v in named.values()):
        sys.exit("a flat case is not a dev case: %s" % [t for t, v in named.items() if len(v) != 1])
    print(len(dev), "dev cases")
    single, mean = flat_report([Scan(a.captures, v[0], a.cache) for v in named.values()])

    in_time, patches, borders, steps = [], [], [], []
    for case, about in dev.items():
        s = Scan(a.captures, case, a.cache)
        z = float(np.median(s.Z[s.i][s.inside_mm > 10]))
        sure = s.C[s.i] == 2
        page = (s.inside_mm > 10) & sure
        near = [j for j in s.still_frames(1.0, .2) if abs(j - s.i) <= 12]
        v, u = np.mgrid[:s.H, :s.W]
        if len(near) >= 6 and page.sum() > 1000:
            A = np.stack([u[page] / 100, v[page] / 100, np.ones(page.sum())], 1)
            D = []
            for j in near:                      # what changed since frame i, the phone's own small move taken out
                d = (s.Z[j] - s.Z[s.i])[page]
                w = np.abs(d - np.median(d)) < 4
                D.append(d - A @ np.linalg.lstsq(A[w], d[w], rcond=None)[0])
            in_time.append((z, 1.4826 * np.median(np.abs(D - np.median(D, 0)))))
        X, b = lift(s.Z[s.i], s.K[s.i]), int(round(60 / s.mm))
        table, got = (s.inside_mm < -15) & sure & s.clear, []
        for y0 in range(0, s.H - b, 8):
            for x0 in range(0, s.W - b, 8):
                if table[y0:y0 + b, x0:x0 + b].all():
                    Q = X[y0:y0 + b, x0:x0 + b].reshape(-1, 3)
                    n, c = plane(Q, 4)
                    got.append((rms_p95((Q - c) @ n)[0], np.median(Q[:, 2])))
        if len(got) >= 4:
            got = sorted(got)[:max(1, len(got) // 4)]        # the flattest quarter: tables carry other things
            patches.append(np.median(got, 0)[::-1])
        if about["group"] in ("flat", "small", "receipts"):
            r = heights(s.Z[s.i], s.K[s.i], s.clear & sure)
            ok = (np.abs(r) < 10) & sure
            borders.append([[np.median(r[q & ok]) if (q & ok).sum() > 40 else np.nan for q in (
                (v == d) & (abs(u - s.W / 2) < 80), (v == s.H - 1 - d) & (abs(u - s.W / 2) < 80),
                (u == d) & (abs(v - s.H / 2) < 60), (u == s.W - 1 - d) & (abs(v - s.H / 2) < 60))] for d in (2, 6, 10, 16, 24)])
        if about["group"] == "book":
            steps += [(s.tail, *g) for g in book_steps(s)]

    print("\nby distance: median (n scans)")
    for name, rows in (("in time, same spot", in_time), ("60 mm patches of table, one plane", patches)):
        q = np.array(rows)
        print("  %s:" % name, {"%d-%d" % (lo, hi): "%.2f (%d)" % (np.median(q[k, 1]), k.sum()) for lo, hi in (
            (200, 260), (260, 280), (280, 300), (300, 330), (330, 370), (370, 600)) if (k := (q[:, 0] >= lo) & (q[:, 0] < hi)).any()})
    print("\nframe border: height over the middle's plane, mm, 2, 6, 10, 16, 24 pixels in (rows); top, bottom, left, right of the sensor;",
          len(borders), "scans")
    print(np.round(np.nanmedian(borders, 0), 1))

    print("\n3. Steps: %d sides of %d books" % (len(steps), len({g[0] for g in steps})))
    for lo, hi in ((5, 20), (20, 30), (30, 60)):
        q = [g for g in steps if lo <= g[2] < hi]
        if q:
            w = np.array([[crossing(ESF_MM, g[1], l) for l in (.1, .5, .8, .9)] for g in q])
            at = np.nanmedian([[np.interp(d, ESF_MM, g[1]) for d in (-8, -4, 0, 4, 8, 12, 16)] for g in q], 0)
            print("  %d-%d mm (%d sides): 10-90 %% %.1f mm (quartiles %.1f, %.1f); 10-80 %% %.1f; half height %.1f mm inside the photo's edge; "
                  "share of the step at -8 -4 0 4 8 12 16 mm" % (lo, hi, len(q), np.nanmedian(w[:, 3] - w[:, 0]), *np.nanpercentile(w[:, 3] - w[:, 0], [25, 75]),
                                                              np.nanmedian(w[:, 2] - w[:, 0]), np.nanmedian(w[:, 1])), np.round(at, 2))
    limits_report(single, mean)


if __name__ == "__main__":
    main()
