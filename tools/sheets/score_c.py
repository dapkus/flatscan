"""Sheet C: displacement map of a flattened speckle page against the printed truth.

Rough alignment (turn, shift, scale) from the corner markers 900-903, then
patch matching on a 5 mm grid against the rendered sheet. Errors are in real
mm (nominal mm x print scale). Writes a colour map of the error.
usage: score_c.py layout.json truth.png print_scale out_prefix page.jpg [...]
"""
import sys, json
import cv2, numpy as np

layout = json.load(open(sys.argv[1]))
truth = cv2.imread(sys.argv[2], cv2.IMREAD_GRAYSCALE)
PS = float(sys.argv[3]); out = sys.argv[4]
PXMM = truth.shape[1] / layout["page_mm"][0]          # truth px per nominal mm
C = layout["C"]
d = cv2.aruco.getPredefinedDictionary(cv2.aruco.DICT_4X4_1000)
det = cv2.aruco.ArucoDetector(d, cv2.aruco.DetectorParameters())

# marker corners in truth px (clockwise from top-left, as ArUco reports them)
tcorners = {}
for k, (x, y, s) in C["markers"].items():
    tcorners[int(k)] = np.array([[x, y], [x + s, y], [x + s, y + s], [x, y + s]]) * PXMM

x0, y0, x1, y1 = [v * PXMM for v in (C["area_mm"][0], C["area_mm"][1],
                                     C["area_mm"][0] + C["area_mm"][2], C["area_mm"][1] + C["area_mm"][3])]
P = int(round(5 * PXMM)); STEP = int(round(5 * PXMM)); R = int(round(9 * PXMM))
truth_blur = cv2.GaussianBlur(truth, (0, 0), 1.5)
rows = []
for path in sys.argv[5:]:
    im = cv2.imread(path); g = cv2.cvtColor(im, cv2.COLOR_BGR2GRAY)
    cs, ids, _ = det.detectMarkers(g)
    src, dst = [], []
    if ids is not None:
        for c, i in zip(cs, ids.ravel()):
            if int(i) in tcorners:
                src.append(c.reshape(4, 2)); dst.append(tcorners[int(i)])
    name = path.split("/")[-1].split(".")[0]
    if len(src) < 2:
        print(path, "markers found:", len(src), "- cannot align"); continue
    src = np.concatenate(src).astype(np.float32); dst = np.concatenate(dst).astype(np.float32)
    M, _ = cv2.estimateAffinePartial2D(src, dst)
    w = cv2.warpAffine(g, M, (truth.shape[1], truth.shape[0]), flags=cv2.INTER_AREA, borderValue=255)
    w = cv2.GaussianBlur(w, (0, 0), 1.5)
    pts, disp, score = [], [], []
    for cy in range(int(y0) + P, int(y1) - P, STEP):
        for cx in range(int(x0) + P, int(x1) - P, STEP):
            # skip the marker corners
            if any(abs(cx - t[:, 0].mean()) < 9 * PXMM and abs(cy - t[:, 1].mean()) < 9 * PXMM for t in tcorners.values()):
                continue
            t = truth_blur[cy - P // 2: cy + P // 2, cx - P // 2: cx + P // 2]
            ax0, ay0 = max(cx - R, 0), max(cy - R, 0)
            win = w[ay0: cy + R, ax0: cx + R]
            if win.shape[0] <= t.shape[0] or win.shape[1] <= t.shape[1]:
                continue
            res = cv2.matchTemplate(win, t, cv2.TM_CCOEFF_NORMED)
            _, mx, _, loc = cv2.minMaxLoc(res)
            fx = ax0 + loc[0] + P // 2; fy = ay0 + loc[1] + P // 2
            pts.append((cx, cy)); disp.append((fx - cx, fy - cy)); score.append(mx)
    pts = np.array(pts, np.float64); disp = np.array(disp, np.float64); score = np.array(score)
    ok = score > 0.35
    mm = PS / PXMM
    # best similarity over all matched patches (not only the four corners)
    found = pts + disp
    M2, _ = cv2.estimateAffinePartial2D(found[ok].astype(np.float32), pts[ok].astype(np.float32), method=cv2.LMEDS)
    r = (found @ M2[:, :2].T + M2[:, 2]) - pts
    e = np.hypot(*r.T) * mm
    # wrinkle part: residual after a local similarity over 30 mm
    el = np.full(len(pts), np.nan)
    for k in np.flatnonzero(ok):
        nb = ok & (np.hypot(*(pts - pts[k]).T) <= 15.01 * PXMM)
        if nb.sum() >= 6:
            Mk, _ = cv2.estimateAffinePartial2D(found[nb].astype(np.float32), pts[nb].astype(np.float32))
            if Mk is not None:
                el[k] = np.hypot(*((found[k] @ Mk[:, :2].T + Mk[:, 2]) - pts[k])) * mm
    rows.append(dict(page=path, markers=len(src) // 4, patches=int(len(pts)), matched=float(ok.mean()),
                     rms=float(np.sqrt((e[ok]**2).mean())), p95=float(np.percentile(e[ok], 95)), max=float(e[ok].max()),
                     local_rms=float(np.sqrt(np.nanmean(el**2))), local_p95=float(np.nanpercentile(el, 95))))
    # map: colour by error, grey where no match
    vis = cv2.cvtColor(cv2.warpAffine(g, M, (truth.shape[1], truth.shape[0]), borderValue=255), cv2.COLOR_GRAY2BGR)
    for (cx, cy), ek, o, rr in zip(pts.astype(int), e, ok, r):
        if not o:
            col = (160, 160, 160)
        else:
            v = min(ek / 3.0, 1.0)
            col = (0, int(255 * (1 - v)), int(255 * v))
        cv2.circle(vis, (cx, cy), P // 3, col, -1)
        if o:
            cv2.line(vis, (cx, cy), (int(cx + rr[0] * 4), int(cy + rr[1] * 4)), (255, 0, 0), 3)
    cv2.imwrite(f"{out}_{name}.jpg", cv2.resize(vis, None, fx=0.33, fy=0.33, interpolation=cv2.INTER_AREA))

json.dump(rows, open(out + ".json", "w"), indent=1)
for r in rows:
    print("{page}: {markers}/4 markers, {patches} patches, {matched:.0%} matched | RMS {rms:.2f} mm, p95 {p95:.2f}, max {max:.2f} | "
          "local(30mm) RMS {local_rms:.2f}, p95 {local_p95:.2f}".format(**r))
