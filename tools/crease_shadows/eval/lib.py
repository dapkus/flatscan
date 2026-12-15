"""Measures for the crease-shadow work. Evaluation only.

All measures are taken at places fixed once per page on the untouched picture
(the variants change levels, never geometry), so before and after are read at
the very same pixels.
"""
import json, os
import cv2, numpy as np

# The flattened test pages (p-000.jpg ...) and the sheets rendered from their PDF
# (t-1.png ... t-4.png at 300 dpi) are not kept in the repository: say where they are.
PAGES = os.environ.get("PAGES", "pages")
TRUTH = os.environ.get("TRUTH", "truth")
REPO = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", ".."))
SHEET = {0: "A", 1: "B", 2: "C", 3: "D", 4: "A", 5: "A", 6: "B", 7: "C", 8: "C",
         9: "C", 10: "C", 11: "C", 12: "D", 13: "D"}
CRUMPLED = {4, 5, 6, 7, 8, 9, 10, 11, 12, 13}
PXMM = 11.3


def load(p, folder=PAGES):
    return cv2.imread(os.path.join(folder, "p-%03d.jpg" % p))


def lum(im):
    return im.astype(np.float32) @ np.array([0.114, 0.587, 0.299], np.float32)


def page_mask(im):
    """The page: everything but the white painted round it."""
    g = cv2.cvtColor(im, cv2.COLOR_BGR2GRAY)
    g = cv2.copyMakeBorder(g, 20, 20, 20, 20, cv2.BORDER_CONSTANT, value=255)
    m = (cv2.GaussianBlur(g, (0, 0), 3) < 250).astype(np.uint8)
    m = cv2.morphologyEx(m, cv2.MORPH_CLOSE, np.ones((25, 25), np.uint8))
    cs, _ = cv2.findContours(m, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_NONE)
    out = np.zeros_like(m)
    cv2.drawContours(out, [max(cs, key=cv2.contourArea)], -1, 1, -1)
    out = cv2.erode(out, np.ones((35, 35), np.uint8))      # 1.5 mm in from the edge
    return out[20:-20, 20:-20].astype(bool)


# ---------------------------------------------------------------- sheet D places

class Register:
    """Nominal mm on sheet D -> pixels of a page, by matched features, locally."""

    def __init__(self, im):
        truth = cv2.imread(os.path.join(TRUTH, "t-4.png"), 0)
        self.k = truth.shape[1] / 215.9
        sift = cv2.SIFT_create(nfeatures=20000, contrastThreshold=0.02)
        ka, da = sift.detectAndCompute(truth, None)
        kb, db = sift.detectAndCompute(cv2.cvtColor(im, cv2.COLOR_BGR2GRAY), None)
        m = cv2.FlannBasedMatcher(dict(algorithm=1, trees=5), dict(checks=64)).knnMatch(da, db, k=2)
        good = [a for a, b in m if a.distance < 0.75 * b.distance]
        src = np.float64([ka[g.queryIdx].pt for g in good]) / self.k
        dst = np.float64([kb[g.trainIdx].pt for g in good])
        H, inl = cv2.findHomography(src, dst, cv2.RANSAC, 60)
        inl = inl.ravel().astype(bool)
        self.src, self.dst, self.H = src[inl], dst[inl], H

    def at(self, pts):
        """The points by one turn-shift-scale fitted to the matches nearest their middle."""
        pts = np.atleast_2d(np.float64(pts))
        out = cv2.perspectiveTransform(pts.reshape(-1, 1, 2), self.H).reshape(-1, 2)
        d = np.hypot(*(self.src - pts.mean(0)).T)
        for reach in (20, 30, 45, 60):
            near = d < reach
            if near.sum() >= 16:
                M, inl = cv2.estimateAffinePartial2D(self.src[near], self.dst[near], method=cv2.RANSAC,
                                                     ransacReprojThreshold=10)
                if M is not None and inl.sum() >= 10:
                    return pts @ M[:, :2].T + M[:, 2]
        return out


def d_places(p, cache="places"):
    """Pixel places of sheet D's faint lines, wedge steps, grey bars; kept on disk."""
    os.makedirs(cache, exist_ok=True)
    f = os.path.join(cache, "p%03d.json" % p)
    if os.path.exists(f):
        return json.load(open(f))
    lay = json.load(open(os.path.join(REPO, "docs/target/v2/layout-sheetD.json")))
    blocks = {b["id"]: b for b in lay["blocks"]}
    reg = Register(load(p))
    out = {"matches": int(len(reg.src)), "faint": [], "wedge": [], "ongrey": [], "exclude": []}

    def quad(x, y, w, h):
        return reg.at([[x, y], [x + w, y], [x + w, y + h], [x, y + h]]).tolist()

    def text_quads(l):
        # 9 pt Helvetica: about 0.5 em a character wide; cap height 0.72 em above the
        # baseline. In pieces 15 mm long, each placed on its own, a little tall.
        em = l["size_pt"] * 25.4 / 72
        width = 0.5 * em * len(l["text"])
        n = max(1, int(width // 15))
        out = []
        for k in range(n):
            q = np.array(quad(l["x"] + width * k / n, l["y"] - 1.0 * em, width / n, 1.3 * em))
            for j in range(5):       # windows about 3 mm long: a letter or two
                a, b = j / 5, (j + 1) / 5
                out.append([(q[0] + (q[1] - q[0]) * a).tolist(), (q[0] + (q[1] - q[0]) * b).tolist(),
                            (q[3] + (q[2] - q[3]) * b).tolist(), (q[3] + (q[2] - q[3]) * a).tolist()])
        return out

    for l in blocks["faint-ink"]["lines"]:
        out["faint"].append({"ink": l["ink"], "quads": text_quads(l)})
    for s in blocks["wedge"]["steps"]:
        x, y, w, h = s["box_mm"]
        out["wedge"].append({"ink": s["ink"], "quad": quad(x + 0.25 * w, y + 0.25 * h, 0.5 * w, 0.5 * h)})
    for l in blocks["on-grey"]["lines"]:
        em = l["size_pt"] * 25.4 / 72
        width = 0.5 * em * len(l["text"])
        out["ongrey"].append({"ground": l["ground"], "ink": l["ink"], "quads": text_quads(l),
                              # bare ground right of the text, inside the bar
                              "bare": quad(l["x"] + width + 4, l["y"] - 0.8 * em, 8, 1.05 * em)})
    x, y, w, h = blocks["ramp"]["box_mm"]
    out["ramp"] = [quad(x + w * (k + 0.2) / 22, y + 0.25 * h, w * 0.6 / 22, 0.5 * h) for k in range(22)]
    for b in ("wedge", "ramp", "on-grey", "line-pairs"):
        x, y, w, h = blocks[b]["box_mm"]
        out["exclude"].append(quad(x - 2, y - 2, w + 4, h + 4))
    json.dump(out, open(f, "w"))
    return out


def quad_mask(shape, q):
    m = np.zeros(shape[:2], np.uint8)
    cv2.fillPoly(m, [np.int32(np.round(q))], 1)
    return m.astype(bool)


def quad_box(q, shape, pad=0):
    q = np.array(q)
    x0, y0 = np.floor(q.min(0)).astype(int) - pad
    x1, y1 = np.ceil(q.max(0)).astype(int) + pad
    return max(0, y0), min(shape[0], y1), max(0, x0), min(shape[1], x1)


# ---------------------------------------------------------------- measures

def paper_cells(im, mask, exclude=(), cell_mm=2.0):
    """Cells of bare paper, chosen on the untouched picture: (rows, cols, cell)."""
    c = int(round(cell_mm * PXMM))
    L = lum(im)
    h, w = L.shape
    gh, gw = h // c, w // c
    blocks = L[:gh * c, :gw * c].reshape(gh, c, gw, c).transpose(0, 2, 1, 3).reshape(gh, gw, -1)
    p10, p50, p90 = np.percentile(blocks, [10, 50, 90], axis=2)
    ok = mask[:gh * c, :gw * c].reshape(gh, c, gw, c).all(axis=(1, 3))
    for q in exclude:
        qm = quad_mask(im.shape, q)[:gh * c, :gw * c].reshape(gh, c, gw, c).any(axis=(1, 3))
        ok &= ~qm
    # Bare: nearly all of the cell at one level, and that level is not ink.
    bare = ok & ((p90 - p10) < 0.06 * p90) & (p90 > 110)
    return bare, c


def paper_levels(im, bare, c):
    L = lum(im)
    gh, gw = bare.shape
    blocks = L[:gh * c, :gw * c].reshape(gh, c, gw, c).transpose(0, 2, 1, 3).reshape(gh, gw, -1)
    return np.percentile(blocks, 90, axis=2)[bare]


def evenness(im, bare, c):
    """5th, 50th, 95th percentile of the bare paper's level, and the clipped share."""
    v = paper_levels(im, bare, c)
    p5, p50, p95 = np.percentile(v, [5, 50, 95])
    return dict(p5=float(p5), p50=float(p50), p95=float(p95), clipped=float((v >= 254.5).mean()),
                tint=tint(im, bare, c))


def tint(im, bare, c):
    """How far bare paper is from neutral: mean of |blue/red - 1| over the cells."""
    gh, gw = bare.shape
    f = im[:gh * c, :gw * c].astype(np.float32).reshape(gh, c, gw, c, 3).mean(axis=(1, 3))
    return float(np.abs(f[..., 0] / np.maximum(1, f[..., 2]) - 1)[bare].mean())


def stroke_depth(im):
    """How far each pixel lies below the paper right beside it, as a share of that paper.

    The paper beside a stroke is the picture closed over 1.2 mm (a running maximum, then
    a running minimum): strokes of small print are filled, light and shadow are not.
    """
    L = cv2.GaussianBlur(lum(im), (0, 0), 0.7)
    k = np.ones((13, 13), np.uint8)
    closed = cv2.morphologyEx(L, cv2.MORPH_CLOSE, k)
    return 1 - L / np.maximum(1, closed), closed - L


def line_contrast(depth, steps, quads, shape):
    """A line of print, piece by piece: the strokes' depth (97th percentile in the piece)
    over the piece's floor (its median), as a share of the paper and in grey levels.
    Returns the middle window, the 10th-percentile window, and the share of windows wiped (< 3%)."""
    d, s = [], []
    for q in quads:
        m = quad_mask(shape, q)
        if m.sum() < 100:
            continue
        d.append(np.percentile(depth[m], 97) - np.percentile(depth[m], 50))
        s.append(np.percentile(steps[m], 97) - np.percentile(steps[m], 50))
    d, s = np.array(d), np.array(s)
    return dict(depth=float(np.median(d)), low=float(np.percentile(d, 10)), levels=float(np.median(s)),
                low_levels=float(np.percentile(s, 10)), wiped=float((d < 0.03).mean()), pieces=len(d))


def wedge_levels(im, places):
    L = lum(im)
    return [float(np.median(L[quad_mask(im.shape, s["quad"])])) for s in places["wedge"]]


def ramp_levels(im, places):
    L = lum(im)
    return [float(np.median(L[quad_mask(im.shape, q)])) for q in places["ramp"]]
