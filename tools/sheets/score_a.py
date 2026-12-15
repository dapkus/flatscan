"""Sheet A: find ChArUco corners, compare with layout-v2.json in real mm.

Reports corners found, RMS/max error after a similarity fit (turn, shift,
scale) and after a homography, and the wrinkle part: residual after a local
similarity fit over 30 mm neighbourhoods. Writes an error map picture.
usage: score_a.py layout.json print_scale out_prefix page.jpg [...]
"""
import sys, json
import cv2, numpy as np

layout = json.load(open(sys.argv[1]))
PS = float(sys.argv[2])
out = sys.argv[3]
A = layout["A"]
truth_all = np.array(A["corners_mm"], np.float64) * PS
d = cv2.aruco.getPredefinedDictionary(cv2.aruco.DICT_4X4_1000)
board = cv2.aruco.CharucoBoard(tuple(A["squares"]), A["square_mm"], A["marker_mm"], d)
params = cv2.aruco.DetectorParameters()
params.cornerRefinementMethod = cv2.aruco.CORNER_REFINE_SUBPIX
cp = cv2.aruco.CharucoParameters()
cp.minMarkers = 1
det = cv2.aruco.CharucoDetector(board, cp, params)


def sim_fit(src, dst):
    M, _ = cv2.estimateAffinePartial2D(src, dst, method=cv2.LMEDS)
    return M


def apply(M, p):
    return p @ M[:, :2].T + M[:, 2]


rows = []
for path in sys.argv[4:]:
    im = cv2.imread(path)
    g = cv2.cvtColor(im, cv2.COLOR_BGR2GRAY)
    cc, ids, _, _ = det.detectBoard(g)
    if ids is None or len(ids) < 10:
        print(path, "too few corners", 0 if ids is None else len(ids)); continue
    ids = ids.ravel(); px = cc.reshape(-1, 2).astype(np.float64)
    tr = truth_all[ids]
    # image px -> paper mm
    M = sim_fit(px, tr)
    r = apply(M, px) - tr
    e = np.hypot(*r.T)
    scale_px_per_mm = 1 / np.hypot(M[0, 0], M[0, 1])
    H, _ = cv2.findHomography(px, tr, cv2.LMEDS)
    ph = cv2.perspectiveTransform(px.reshape(-1, 1, 2), H).reshape(-1, 2)
    eh = np.hypot(*(ph - tr).T)
    # local: similarity over neighbours within 15 mm (30 mm across)
    el = np.full(len(px), np.nan)
    for k in range(len(px)):
        nb = np.hypot(*(tr - tr[k]).T) <= 15.01
        if nb.sum() >= 6:
            Mk = sim_fit(px[nb], tr[nb])
            el[k] = np.hypot(*(apply(Mk, px[k:k+1]) - tr[k:k+1]).T)[0]
    # local scale spread: distance between neighbouring corners vs 10 mm
    rows.append(dict(page=path, found=len(ids), of=len(truth_all),
                     sim_rms=float(np.sqrt((e**2).mean())), sim_max=float(e.max()),
                     sim_p95=float(np.percentile(e, 95)),
                     homog_rms=float(np.sqrt((eh**2).mean())),
                     local_rms=float(np.sqrt(np.nanmean(el**2))), local_p95=float(np.nanpercentile(el, 95)),
                     px_per_mm=float(scale_px_per_mm)))
    # error map: arrows x10 on the image
    vis = im.copy()
    pred_px = apply(cv2.invertAffineTransform(M), tr)  # where truth says each corner should be
    for p, q, ek in zip(px, pred_px, e):
        col = (0, 200, 0) if ek < 0.5 else (0, 200, 255) if ek < 1.5 else (0, 0, 255)
        cv2.arrowedLine(vis, tuple(np.int32(q)), tuple(np.int32(q + (p - q) * 5)), col, 4, tipLength=0.3)
    name = path.split("/")[-1].split(".")[0]
    cv2.imwrite(f"{out}_{name}.jpg", cv2.resize(vis, None, fx=0.35, fy=0.35, interpolation=cv2.INTER_AREA))

json.dump(rows, open(out + ".json", "w"), indent=1)
for r in rows:
    print("{page}: {found}/{of} corners | similarity RMS {sim_rms:.2f} mm, p95 {sim_p95:.2f}, max {sim_max:.2f} | "
          "homography RMS {homog_rms:.2f} | local(30mm) RMS {local_rms:.2f}, p95 {local_p95:.2f} | {px_per_mm:.2f} px/mm".format(**r))
