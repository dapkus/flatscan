"""usage: c_scores.py variant 002 007 ...

Sheet C patch scores (score_c.py's own matching), before and after, patch by patch.
Both pictures are laid on the truth by the untouched page's markers, so that a marker corner
found a pixel off does not move every patch."""
import sys, json, os, cv2, numpy as np
from lib import PAGES, TRUTH, REPO
layout = json.load(open(os.path.join(REPO, "docs/target/v2/layout-v2.json")))
truth = cv2.imread(os.path.join(TRUTH, "t-3.png"), 0)
PXMM = truth.shape[1] / layout["page_mm"][0]; C = layout["C"]
d = cv2.aruco.getPredefinedDictionary(cv2.aruco.DICT_4X4_1000)
det = cv2.aruco.ArucoDetector(d, cv2.aruco.DetectorParameters())
tc = {int(k): np.array([[x, y], [x + s, y], [x + s, y + s], [x, y + s]]) * PXMM for k, (x, y, s) in C["markers"].items()}
x0, y0, x1, y1 = [v * PXMM for v in (C["area_mm"][0], C["area_mm"][1], C["area_mm"][0] + C["area_mm"][2], C["area_mm"][1] + C["area_mm"][3])]
P = int(round(5 * PXMM)); STEP = P; R = int(round(9 * PXMM))
tb = cv2.GaussianBlur(truth, (0, 0), 1.5)
def scores(path, M=None):
    g = cv2.cvtColor(cv2.imread(path), cv2.COLOR_BGR2GRAY)
    cs, ids, _ = det.detectMarkers(g)
    src = np.concatenate([c.reshape(4, 2) for c, i in zip(cs, ids.ravel()) if int(i) in tc]).astype(np.float32)
    dst = np.concatenate([tc[int(i)] for c, i in zip(cs, ids.ravel()) if int(i) in tc]).astype(np.float32)
    if M is None: M, _ = cv2.estimateAffinePartial2D(src, dst)
    w = cv2.GaussianBlur(cv2.warpAffine(g, M, (truth.shape[1], truth.shape[0]), flags=cv2.INTER_AREA, borderValue=255), (0, 0), 1.5)
    out = []
    for cy in range(int(y0) + P, int(y1) - P, STEP):
        for cx in range(int(x0) + P, int(x1) - P, STEP):
            if any(abs(cx - t[:, 0].mean()) < 9 * PXMM and abs(cy - t[:, 1].mean()) < 9 * PXMM for t in tc.values()): continue
            t = tb[cy - P // 2: cy + P // 2, cx - P // 2: cx + P // 2]
            win = w[max(cy - R, 0): cy + R, max(cx - R, 0): cx + R]
            out.append(cv2.minMaxLoc(cv2.matchTemplate(win, t, cv2.TM_CCOEFF_NORMED))[1])
    return np.array(out), M
for p in sys.argv[2:]:
    a, M = scores(os.path.join(PAGES, "p-%s.jpg" % p)); b, _ = scores("out/%s/p-%s.png" % (sys.argv[1], p), M)
    print("p-%s: mean score %.4f -> %.4f; matched %d -> %d; lost %d (their scores before: %s, after: %s); gained %d; patches better %d, worse %d" % (
        p, a.mean(), b.mean(), (a > .35).sum(), (b > .35).sum(), ((a > .35) & (b <= .35)).sum(),
        np.round(a[(a > .35) & (b <= .35)], 2), np.round(b[(a > .35) & (b <= .35)], 2), ((a <= .35) & (b > .35)).sum(), (b > a + 0.01).sum(), (b < a - 0.01).sum()))
