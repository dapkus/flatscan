"""What the straightening does to print, measured without matching again.

Evaluation only; it knows the printed test sheets (docs/target/v2), the app does not.
Sheet C's speckle patches and corner markers and sheet A's board corners are found
once in each page as it is.  The straightening's own map then says where each lands
afterwards.  Errors are against one fit (turn, shift, scale) per page.  Scoring the
straightened pictures afresh is noisier on crumpled pages: the sheet C scorer lines a
page up by four corner markers that lie in the band the straightening moves.

usage: print_check.py LAYOUT.json SHEET_C_TRUTH.png PAGES_DIR [opt=value ...]
  PAGES_DIR holds p-000.jpg (sheet A) and p-002, p-007 ... p-011.jpg (sheet C);
  the truth picture is sheet C as rendered by docs/target/v2/make_targets.py.
  Options are straighten.py's (max_move_mm, falloff_mm, tail, ...).
"""
import sys, os, json
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cv2, numpy as np
import straighten as S

LAYOUT, TRUTH, PAGES = sys.argv[1:4]
kw = {a.split('=')[0]: float(a.split('=')[1]) for a in sys.argv[4:]}
PS = 0.954            # the test prints came out at this scale
PPM = 11.3            # page pixels per real mm
layout = json.load(open(LAYOUT))
truth = cv2.imread(TRUTH, cv2.IMREAD_GRAYSCALE)
PXMM = truth.shape[1] / layout["page_mm"][0]
C = layout["C"]
adict = cv2.aruco.getPredefinedDictionary(cv2.aruco.DICT_4X4_1000)
det = cv2.aruco.ArucoDetector(adict, cv2.aruco.DetectorParameters())
tcorners = {int(k): np.array([[x, y], [x + s, y], [x + s, y + s], [x, y + s]]) * PXMM for k, (x, y, s) in C["markers"].items()}
x0, y0, x1, y1 = [v * PXMM for v in (C["area_mm"][0], C["area_mm"][1], C["area_mm"][0] + C["area_mm"][2], C["area_mm"][1] + C["area_mm"][3])]
P = int(round(5 * PXMM)); STEP = int(round(5 * PXMM)); R = int(round(9 * PXMM))
truth_blur = cv2.GaussianBlur(truth, (0, 0), 1.5)

def field(path):
    """Returns pts (truth nominal mm), found position in page px, score, and the rough map M."""
    g = cv2.imread(path, 0)
    cs, ids, _ = det.detectMarkers(g)
    src, dst = [], []
    for c, i in zip(cs, ids.ravel()):
        if int(i) in tcorners: src.append(c.reshape(4, 2)); dst.append(tcorners[int(i)])
    src = np.concatenate(src).astype(np.float32); dst = np.concatenate(dst).astype(np.float32)
    M, _ = cv2.estimateAffinePartial2D(src, dst)
    w = cv2.GaussianBlur(cv2.warpAffine(g, M, (truth.shape[1], truth.shape[0]), flags=cv2.INTER_AREA, borderValue=255), (0, 0), 1.5)
    pts, found, score = [], [], []
    for cy in range(int(y0) + P, int(y1) - P, STEP):
        for cx in range(int(x0) + P, int(x1) - P, STEP):
            if any(abs(cx - t[:, 0].mean()) < 9 * PXMM and abs(cy - t[:, 1].mean()) < 9 * PXMM for t in tcorners.values()): continue
            t = truth_blur[cy - P // 2: cy + P // 2, cx - P // 2: cx + P // 2]
            ax0, ay0 = max(cx - R, 0), max(cy - R, 0)
            win = w[ay0: cy + R, ax0: cx + R]
            res = cv2.matchTemplate(win, t, cv2.TM_CCOEFF_NORMED)
            _, mx, _, loc = cv2.minMaxLoc(res)
            pts.append((cx, cy)); found.append((ax0 + loc[0] + P // 2, ay0 + loc[1] + P // 2)); score.append(mx)
    pts = np.array(pts, float); found = np.array(found, float); score = np.array(score)
    ok = score > 0.35
    M2, _ = cv2.estimateAffinePartial2D(found[ok].astype(np.float32), pts[ok].astype(np.float32), method=cv2.LMEDS)
    r = ((found @ M2[:, :2].T + M2[:, 2]) - pts) * PS / PXMM
    # found place in the page picture's own pixels
    Mi = cv2.invertAffineTransform(M)
    page_px = found @ Mi[:, :2].T + Mi[:, 2]
    return dict(pts_mm=pts / PXMM, r=r, ok=ok, score=score, page_px=page_px, shape=g.shape)


def forward(pts, mx, my):
    """Where points of the page land in the straightened picture (the map goes the other way)."""
    q = pts.astype(np.float32).copy()
    for _ in range(30):
        sx = cv2.remap(mx, q[:, 0].reshape(-1, 1), q[:, 1].reshape(-1, 1), cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE).ravel()
        sy = cv2.remap(my, q[:, 0].reshape(-1, 1), q[:, 1].reshape(-1, 1), cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE).ravel()
        q[:, 0] += pts[:, 0] - sx; q[:, 1] += pts[:, 1] - sy
    return q.astype(np.float64)


def rms(e, m):
    return float(np.sqrt((e[m] ** 2).mean())) if m.any() else float('nan')


def check(name, kind, im, px, tr, keep, extra=None):
    """px: points in the page; tr: where they are on the sheet, real mm."""
    h, w = im.shape[:2]
    out, rep = S.straighten(im, px_per_mm=PPM, **kw)
    if not rep['applied']:
        print(f'{name} sheet {kind}: left alone ({rep.get("why", "")})'); return
    mx, my = rep['map']
    M, _ = cv2.estimateAffinePartial2D(px[keep].astype(np.float32), tr[keep].astype(np.float32), method=cv2.LMEDS)
    err = lambda p: np.hypot(*((p @ M[:, :2].T + M[:, 2]) - tr).T)
    px1 = forward(px, mx, my)
    e0, e1 = err(px), err(px1)
    depth = np.minimum.reduce([px[:, 0], w - px[:, 0], px[:, 1], h - px[:, 1]]) / PPM
    near = keep & (depth < 30)
    line = (f'{name} sheet {kind}: print off by RMS {rms(e0, keep):.3f} > {rms(e1, keep):.3f} mm '
            f'(within 30 mm of a side: {rms(e0, near):.3f} > {rms(e1, near):.3f}; moved up to {np.hypot(*(px1 - px).T)[keep].max() / PPM:.2f} mm)')
    if extra is not None:
        src, mtr = extra
        f = lambda p: np.hypot(*((p @ M[:, :2].T + M[:, 2]) - mtr).T)
        dst = forward(src, mx, my)
        m0, m1 = f(src), f(dst)
        cs, ids, _ = det.detectMarkers(cv2.cvtColor(out, cv2.COLOR_BGR2GRAY))
        read = 0 if ids is None else sum(1 for i in ids.ravel() if int(i) in tcorners)
        line += (f' | corner markers, 12-24 mm in: {np.sqrt((m0 ** 2).mean()):.2f} > {np.sqrt((m1 ** 2).mean()):.2f} mm, '
                 f'worst {m0.max():.2f} > {m1.max():.2f}, moved up to {np.hypot(*(dst - src).T).max() / PPM:.2f} mm, read after: {read}/4')
    print(line)


A = layout['A']
board = cv2.aruco.CharucoBoard(tuple(A['squares']), A['square_mm'], A['marker_mm'], adict)
params = cv2.aruco.DetectorParameters(); params.cornerRefinementMethod = cv2.aruco.CORNER_REFINE_SUBPIX
cp = cv2.aruco.CharucoParameters(); cp.minMarkers = 1
bdet = cv2.aruco.CharucoDetector(board, cp, params)
path = os.path.join(PAGES, 'p-000.jpg')
if os.path.exists(path):
    im = cv2.imread(path)
    cc, ids, _, _ = bdet.detectBoard(cv2.cvtColor(im, cv2.COLOR_BGR2GRAY))
    check('p-000', 'A', im, cc.reshape(-1, 2).astype(np.float64), np.array(A['corners_mm'])[ids.ravel()] * PS, np.ones(len(ids), bool))
for p in (2, 7, 8, 9, 10, 11):
    path = os.path.join(PAGES, f'p-{p:03d}.jpg')
    if not os.path.exists(path): continue
    im = cv2.imread(path)
    F = field(path)
    keep = F['ok'] & (np.hypot(*F['r'].T) < 6)
    cs, ids, _ = det.detectMarkers(cv2.cvtColor(im, cv2.COLOR_BGR2GRAY))
    src = np.concatenate([c.reshape(4, 2) for c, i in zip(cs, ids.ravel()) if int(i) in tcorners]).astype(np.float64)
    mtr = np.concatenate([tcorners[int(i)] for c, i in zip(cs, ids.ravel()) if int(i) in tcorners]) / PXMM * PS
    check(f'p-{p:03d}', 'C', im, F['page_px'], F['pts_mm'] * PS, keep, (src, mtr))
