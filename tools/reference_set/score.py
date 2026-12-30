#!/usr/bin/env python3
"""Scores one flattened picture of a reference page, or a folder of them, against the page itself.

  score.py picture.jpg --flatbed R02a_flatbed.png [--map map.png] [--json row.json]
  score.py picture.jpg --source R02 [--print-scale 0.954]     against the page as drawn, no flatbed needed
  score.py --set FOLDER [--json rows.json] [--maps FOLDER]    every picture in it, named as docs/REFERENCE_SET.md says
  score.py picture.jpg --flatbed page.png --text page.txt     a page without markers (a book)

The truth is the flatbed twin, or the page as drawn. Neither comes from the app.

How: the four corner markers (or, without them, SIFT features) give one homography. Then the page is
matched patch by patch, from 40 mm patches down to 8 mm ones, which gives where each point of the page
landed. On the dot grid (R07) the dots themselves are found instead. What is left after the best whole-page fit is
the distortion, in real mm.

  sim      after the best turn, shift and scale of the whole page: mean, 95th percentile, worst
  hom      after the best homography, so a tilt of the whole page is forgiven. "Local distortion" is this one.
  local30  after the best turn, shift and scale within 15 mm of each point: ripples and steps alone
  bend     straight rows and columns of the page: how far they stray from straight, RMS of the
           typical one and the worst point of any (after `hom`, which keeps straight lines straight)
  matched  share of the patches with print on them that were found. The numbers above speak only for these:
           under 90 %, look at the map before believing them.
  missing  share of the 3 mm squares with ink whose ink is gone or cannot be found; `faint` is the same for
           pale ink alone
  cer      share of the page's characters misread (tools/read_score.py: each printed line is looked for in the reading;
           order and extra text are not charged), with `key` (numbers read right) and `ocer` (paragraphs in order)
  strict   the plain character error rate: edits between the whole reading and the whole text, so order and
           extra text do count

Reading is by Tesseract, for a comparison that runs anywhere. The app's own reader is Apple's Vision,
which runs only on the Mac: tools/app_reader there. Compare only readings by the same reader.

Evaluation only: nothing here is linked into the app or FlattenKit, and neither may look for the markers.
Needs numpy and opencv-python 4.7+, Pillow; pypdfium2 for PDFs and --source; tesseract for reading.
"""
import argparse, json, os, re, shutil, sys

import cv2
import numpy as np
from PIL import Image, ImageOps

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import read_score  # noqa: E402

RES = 8                     # working pixels per real mm
MARGIN = 20                 # mm kept round the page while matching
# patch, search each way, step (mm), pixels per mm. The last is the one measured: it repeats the one before it, so
# that a patch with print on one side only is not misplaced by a field still rough there.
LEVELS = ((40, 14, 20, 2), (24, 6, 12, 2), (14, 2.5, 7, 4), (8, 1.25, 4, 8), (8, 0.8, 4, 8))
MATCHED = 0.5               # least correlation of a patch that counts as found
CELL = 3.0                  # mm, squares for missing ink
GONE = 0.25                 # ink with less than this share of its true contrast is gone
FAINT = 0.35                # a square whose darkest ink, a little blurred, is paler than this is faint (R08's 45 % ink is, its 60 % is not)
PICTURES = (".jpg", ".jpeg", ".png", ".tif", ".tiff", ".pdf")
NAME = re.compile(r"^(R\d\d|B\d\d[LR]?)([a-z]?)_([a-z0-9-]+)(?:_([a-z0-9-]+))?(?:_(\d+))?$", re.I)
_DICT = cv2.aruco.getPredefinedDictionary(cv2.aruco.DICT_4X4_1000)


class CannotScore(Exception):
    pass


def layout():
    with open(os.path.join(HERE, "layout.json")) as f:
        return json.load(f)["pages"]


# ---------------------------------------------------------------- pictures

def pdf_page(path, index=0, dpi=300, whole=False):
    """A PDF's page as a PIL image: the picture in it if one fills the page (as scanner apps write), else drawn."""
    import pypdfium2 as pdfium
    import pypdfium2.raw as raw
    page = pdfium.PdfDocument(path)[index]
    if not whole:
        w, h = page.get_size()
        for o in page.get_objects(filter=(raw.FPDF_PAGEOBJ_IMAGE,)):
            x0, y0, x1, y1 = getattr(o, "get_bounds", getattr(o, "get_pos", None))()
            if (x1 - x0) * (y1 - y0) > 0.9 * w * h:
                return o.get_bitmap().to_pil()
    return page.render(scale=dpi / 72).to_pil()


def load(path):
    """(grey picture, its stated dpi or None)."""
    if path.lower().endswith(".pdf"):
        return np.array(pdf_page(path).convert("L")), None
    im = Image.open(path)
    dpi = im.info.get("dpi")
    im = ImageOps.exif_transpose(im)
    if im.mode in ("RGBA", "LA", "P"):
        im = im.convert("RGBA")
        im = Image.alpha_composite(Image.new("RGBA", im.size, "white"), im)
    return np.array(im.convert("L")), (float(dpi[0]) if dpi and float(dpi[0]) > 80 else None)


def darkness(grey, px_mm):
    """Ink from 0 (the paper round it) to 1 (black), so that shade and paper tone fall away."""
    small = cv2.resize(grey, None, fx=1 / px_mm, fy=1 / px_mm, interpolation=cv2.INTER_AREA)      # 1 px per mm
    f = max(1, int(px_mm / 4))
    fine = cv2.resize(grey, (grey.shape[1] // f, grey.shape[0] // f), interpolation=cv2.INTER_AREA)
    k = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (int(6 * px_mm / f) | 1,) * 2)
    paper = cv2.resize(cv2.dilate(cv2.GaussianBlur(fine, (0, 0), 0.8), k), small.shape[::-1], interpolation=cv2.INTER_AREA)
    paper = cv2.GaussianBlur(paper.astype(np.float32), (0, 0), 4)
    paper = cv2.resize(paper, grey.shape[::-1], interpolation=cv2.INTER_LINEAR)
    return np.clip(1 - grey.astype(np.float32) / np.maximum(paper, 8), 0, 1)


def markers(grey):
    p = cv2.aruco.DetectorParameters()
    p.cornerRefinementMethod = cv2.aruco.CORNER_REFINE_SUBPIX
    found = {}
    big = max(grey.shape)
    for f in ((1.0,) if big < 3000 else (2200 / big, 1.0)):     # small first: a 600 dpi scan is slow and speckled
        g = grey if f == 1 else cv2.resize(grey, None, fx=f, fy=f, interpolation=cv2.INTER_AREA)
        corners, ids, _ = cv2.aruco.ArucoDetector(_DICT, p).detectMarkers(g)
        for c, i in zip(corners, [] if ids is None else ids.ravel()):
            found.setdefault(int(i), (c.reshape(4, 2) + 0.5) / f - 0.5)
    return found


def marker_mm(info):
    return {int(i): np.array([[x, y], [x + s, y], [x + s, y + s], [x, y + s]], float)
            for i, (x, y, s) in info["markers"].items()}


def page_of(found):
    """Which page the corner markers name, or None."""
    pages = [(i - 500) // 4 for i in found if 504 <= i < 540]
    return f"R{max(set(pages), key=pages.count):02d}" if pages else None


# ---------------------------------------------------------------- fits

def similarity(src, dst):
    """Least-squares turn, shift and scale, as a 3 x 3 matrix."""
    a, b = src - src.mean(0), dst - dst.mean(0)
    u, s, vt = np.linalg.svd(b.T @ a)
    d = np.array([1, np.sign(np.linalg.det(u @ vt)) or 1])
    r = u @ np.diag(d) @ vt * (s * d).sum() / max((a ** 2).sum(), 1e-12)
    m = np.eye(3)
    m[:2, :2], m[:2, 2] = r, dst.mean(0) - r @ src.mean(0)
    return m


def homography(src, dst):
    m, _ = cv2.findHomography(src.astype(np.float64), dst.astype(np.float64), 0)
    if m is None:
        raise CannotScore("no homography fits the matched points")
    return m


def apply(m, p):
    q = np.asarray(p, float) @ m[:, :2].T + m[:, 2]
    return q[..., :2] / q[..., 2:]


# ---------------------------------------------------------------- the truth

class Reference:
    """The true page at RES pixels per real mm, upright, its top left corner at 0, 0."""

    def __init__(self, grey, name=None, print_scale=1.0, note=""):
        self.grey, self.name, self.print_scale, self.note = grey, name, print_scale, note
        self.info = layout().get(name) if name else None
        self.mm = np.array(grey.shape[::-1]) / RES
        self.dark = darkness(grey, RES)

    @staticmethod
    def source(name, print_scale=1.0, pdf=None):
        info = layout()[name]
        k = 4                                       # drawn finer, then averaged
        im = np.array(pdf_page(pdf or os.path.join(HERE, "reference_pack.pdf"), info["pdf_page"] - 1,
                               RES * k * 25.4 * print_scale, whole=True).convert("L"))
        (x, y), (w, h) = info["at_mm"], info["size_mm"]
        s = RES * k * print_scale
        im = im[round(y * s):round((y + h) * s), round(x * s):round((x + w) * s)]
        size = (round(w * print_scale * RES), round(h * print_scale * RES))
        return Reference(cv2.resize(im, size, interpolation=cv2.INTER_AREA), name, print_scale, "page as drawn")

    @staticmethod
    def flatbed(path, dpi=None):
        grey, stated = load(path)
        dpi = dpi or stated
        if not dpi:
            raise CannotScore(f"{path} does not state its dpi: give --dpi")
        px = dpi / 25.4
        found = markers(grey)
        name = page_of(found)
        if not name:                                # a book page: as it lies on the glass
            f = RES / px
            return Reference(cv2.resize(grey, None, fx=f, fy=f, interpolation=cv2.INTER_AREA), None, 1.0, "flatbed")
        info = layout()[name]
        want = marker_mm(info)
        ids = [i for i in found if i in want]
        if len(ids) < 2:
            raise CannotScore(f"{path}: {len(ids)} markers seen, 2 needed to lay the flatbed picture straight")
        nominal, seen = np.concatenate([want[i] for i in ids]), np.concatenate([found[i] for i in ids])
        m = similarity(nominal, seen)               # nominal mm -> flatbed px
        scale = np.hypot(m[0, 0], m[1, 0]) / px
        size = np.round(np.array(info["size_mm"]) * scale * RES).astype(int)
        to = m @ np.diag([1 / (RES * scale), 1 / (RES * scale), 1])     # canvas px -> nominal mm -> flatbed px
        soft = cv2.GaussianBlur(grey, (0, 0), 0.4 * px / RES) if px > RES * 1.3 else grey
        half = np.array([[1, 0, 0.5], [0, 1, 0.5], [0, 0, 1]])
        flat = cv2.warpPerspective(soft, to @ half, tuple(int(v) for v in size),
                                   flags=cv2.INTER_LINEAR | cv2.WARP_INVERSE_MAP, borderValue=255)
        off = np.hypot(*(apply(m, nominal) - seen).T).max() / px
        return Reference(flat, name, scale, f"flatbed, {dpi:.0f} dpi, markers within {off:.2f} mm of the layout")


# ---------------------------------------------------------------- where each point of the page landed

def first_fit(grey, ref, found):
    """Homography from the true page (mm) to the picture (px)."""
    if ref.info:
        want = marker_mm(ref.info)
        ids = [i for i in found if i in want]
        if len(ids) >= 3:
            return homography(np.concatenate([want[i] for i in ids]) * ref.print_scale,
                              np.concatenate([found[i] for i in ids]))
    f, g = min(1.0, 2000 / max(grey.shape)), min(1.0, 2000 / max(ref.grey.shape))
    a = cv2.resize(grey, None, fx=f, fy=f, interpolation=cv2.INTER_AREA)
    b = cv2.resize(ref.grey, None, fx=g, fy=g, interpolation=cv2.INTER_AREA)
    sift = cv2.SIFT_create(12000)
    (ka, da), (kb, db) = sift.detectAndCompute(a, None), sift.detectAndCompute(b, None)
    if da is None or db is None or min(len(ka), len(kb)) < 30:
        raise CannotScore("too little print to lay the two pictures together")
    good = [m for m, n in (p for p in cv2.BFMatcher().knnMatch(db, da, k=2) if len(p) == 2) if m.distance < 0.75 * n.distance]
    if len(good) < 30:
        raise CannotScore(f"only {len(good)} features agree: not the same page, or unreadable")
    src = np.array([kb[m.queryIdx].pt for m in good]) / g / RES
    dst = np.array([ka[m.trainIdx].pt for m in good]) / f
    back, inside = cv2.findHomography(dst, src, cv2.RANSAC, 4.0)        # within 4 mm on the page
    if back is None or inside.sum() < 30:
        raise CannotScore("the features do not agree on one page")
    return np.linalg.inv(back)


class Field:
    """Displacement in mm at nodes on a regular grid, and between them."""

    def __init__(self, x0, y0, step, shape):
        self.x0, self.y0, self.step = x0, y0, step
        self.d = np.zeros(shape + (2,), np.float32)

    def nodes(self):
        gy, gx = np.mgrid[:self.d.shape[0], :self.d.shape[1]]
        return np.stack([self.x0 + gx * self.step, self.y0 + gy * self.step], -1).astype(np.float64)

    def at(self, p):
        p = np.asarray(p, np.float32)
        q = p if p.ndim == 3 else p.reshape(-1, 1, 2)       # OpenCV takes no picture with a side over 32767
        out = cv2.remap(self.d, (q[..., 0] - float(self.x0)) / float(self.step),
                        (q[..., 1] - float(self.y0)) / float(self.step),
                        cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE)
        return out.reshape(p.shape)

    def set(self, d, ok, smooth):
        """Known nodes, lightly smoothed; the gaps filled from what lies round them."""
        w = ok.astype(np.float32)
        v = np.where(ok[..., None], d, 0).astype(np.float32)
        out, have = np.zeros_like(v), np.zeros_like(w)
        for s in (smooth, 1, 2, 4, 8, 16, 32):
            k = cv2.GaussianBlur(w, (0, 0), s)
            m = cv2.GaussianBlur(v, (0, 0), s) / np.maximum(k, 1e-9)[..., None]
            new = (have == 0) & (k > 0.02)
            out[new], have[new] = m[new], 1
        self.d = out


def pull(dark, field, size_mm, res):
    """The picture (already laid on the page by the first fit, with MARGIN) seen at the page's own places."""
    w, h = (np.round(np.array(size_mm) * res)).astype(int)
    gx, gy = np.meshgrid((np.arange(w) + 0.5) / res, (np.arange(h) + 0.5) / res)
    p = np.stack([gx, gy], -1)
    q = ((p + field.at(p) + MARGIN) * res - 0.5).astype(np.float32)
    return cv2.remap(dark, q[..., 0], q[..., 1], cv2.INTER_LINEAR, borderValue=0)


def patterned(ref, patch, res):
    """At each pixel: does the patch round it hold print that pins it down both ways (not blank, not only a rule)?"""
    gx, gy = cv2.Sobel(ref, cv2.CV_32F, 1, 0, scale=0.25), cv2.Sobel(ref, cv2.CV_32F, 0, 1, scale=0.25)
    k = (int(patch * res),) * 2
    xx, yy, xy = (cv2.boxFilter(v, -1, k) for v in (gx * gx, gy * gy, gx * gy))
    root = np.sqrt((xx - yy) ** 2 / 4 + xy ** 2)
    low, high = (xx + yy) / 2 - root, (xx + yy) / 2 + root
    var = cv2.boxFilter(ref * ref, -1, k) - cv2.boxFilter(ref, -1, k) ** 2
    return (np.sqrt(np.maximum(var, 0)) > 0.012) & (low > 0.08 * high)


def peak(r):
    """Best place in a correlation map, between pixels, and its height."""
    _, top, _, (x, y) = cv2.minMaxLoc(r)
    out = [float(x), float(y)]
    edge = x in (0, r.shape[1] - 1) or y in (0, r.shape[0] - 1)
    if not edge:
        for a, (lo, hi) in enumerate(((r[y, x - 1], r[y, x + 1]), (r[y - 1, x], r[y + 1, x]))):
            bend = lo - 2 * top + hi
            if bend < 0:
                out[a] += float(np.clip(0.5 * (lo - hi) / bend, -0.5, 0.5))
    return out, float(top), edge


def joined(d, ok, jump=1.0, least=8):
    """Nodes that hang together with at least `least` in all, going from one to the next only where the displacement
    changes by under `jump` mm. A few patches that agree with each other but not with the page are a false match."""
    keep, seen = np.zeros_like(ok), ~ok
    for start in map(tuple, np.argwhere(ok)):
        if seen[start]:
            continue
        seen[start], group = True, [start]
        for j, i in group:                          # grows as it goes
            for v, u in ((j - 1, i), (j + 1, i), (j, i - 1), (j, i + 1)):
                if 0 <= v < ok.shape[0] and 0 <= u < ok.shape[1] and not seen[v, u] and np.hypot(*(d[v, u] - d[j, i])) < jump:
                    seen[v, u] = True
                    group.append((v, u))
        if len(group) >= least:
            keep[tuple(np.array(group).T)] = True
    return keep


def match(dark, ref):
    """Patch matching from coarse to fine. Returns (nodes mm, displacement mm, found, patterned, field)."""
    field = Field(0, 0, 10, (2, 2))
    for patch, search, step, res in LEVELS:
        f = res / RES
        a = pull(cv2.resize(dark, None, fx=f, fy=f, interpolation=cv2.INTER_AREA) if f < 1 else dark, field, ref.mm, res)
        b = cv2.resize(ref.dark, a.shape[::-1], interpolation=cv2.INTER_AREA) if f < 1 else ref.dark[:a.shape[0], :a.shape[1]]
        a, b = cv2.GaussianBlur(a, (0, 0), 0.8), cv2.GaussianBlur(b, (0, 0), 0.8)
        can = patterned(b, patch, res)
        inside = patch if res == RES else patch / 2             # when measuring, no patch hangs over the page's edge
        n = np.maximum(1, ((ref.mm - inside) // step).astype(int) + 1)
        first = np.round((ref.mm - (n - 1) * step) / 2 * res) / res         # nodes on whole pixels, as the patches are
        new = Field(first[0], first[1], step, (int(n[1]), int(n[0])))
        nodes = new.nodes()
        half, reach = int(patch * res / 2), int(np.ceil(search * res))
        pad = cv2.copyMakeBorder(a, reach + half, reach + half, reach + half, reach + half, cv2.BORDER_CONSTANT, value=0)
        shift, height = np.zeros(nodes.shape), np.zeros(nodes.shape[:2])
        ok, useful = np.zeros(nodes.shape[:2], bool), np.zeros(nodes.shape[:2], bool)
        for j, i in np.ndindex(ok.shape):
            cx, cy = (np.round(nodes[j, i] * res)).astype(int)
            t = b[max(cy - half, 0):cy + half, max(cx - half, 0):cx + half]
            if not can[min(cy, can.shape[0] - 1), min(cx, can.shape[1] - 1)] or min(t.shape) < half:
                continue
            useful[j, i] = True
            x0, y0 = max(cx - half, 0) + half, max(cy - half, 0) + half     # the window's corner, in `pad`
            r = cv2.matchTemplate(pad[y0:y0 + t.shape[0] + 2 * reach, x0:x0 + t.shape[1] + 2 * reach], t, cv2.TM_CCOEFF_NORMED)
            (px, py), top, edge = peak(r)
            shift[j, i], height[j, i] = ((px - reach) / res, (py - reach) / res), top
            ok[j, i] = top > (MATCHED if res == RES else 0.35) and not edge
        moved = nodes + shift
        d = shift + field.at(moved)
        # a patch that disagrees with all round it has matched the wrong words; one that stands alone must be a sure match
        for j, i in np.argwhere(ok):
            for reach_n, limit in ((1, max(1.0, search / 3)), (2, max(1.5, search / 2))):
                near = (slice(max(j - reach_n, 0), j + reach_n + 1), slice(max(i - reach_n, 0), i + reach_n + 1))
                others = d[near][ok[near]]
                if len(others) >= 4:
                    ok[j, i] = np.hypot(*(d[j, i] - np.median(others, 0))) <= limit
                    break
            else:
                ok[j, i] = height[j, i] > 0.8
        if res == RES:
            ok &= joined(d, ok) | (height > 0.8)
        if ok.sum() < 6:
            if res == RES:
                raise CannotScore("hardly any patch of the page can be found in the picture")
            continue
        new.set(d, ok, 0.5)
        field = new
    return nodes, d, ok, useful, field


def dots(dark, ref, found, fit):
    """The dot grid: each dot's own place, reached step by step from the nearest anchor marker."""
    g, s = ref.info["grid"], ref.print_scale
    field = Field(g["origin_mm"][0] * s, g["origin_mm"][1] * s, g["pitch_mm"] * s, (g["rows"], g["columns"]))
    nodes = field.nodes()
    _, label, stats, _ = cv2.connectedComponentsWithStats((dark > 0.35).astype(np.uint8), connectivity=8)
    want = np.pi * (g["dot_mm"] * s * RES / 2) ** 2
    spots = []
    for k in np.flatnonzero((stats[:, 4] > 0.3 * want) & (stats[:, 4] < 2.5 * want)):
        x, y, w, h = stats[k, :4]
        if k and max(w, h) < 2.2 * min(w, h):
            x0, y0 = max(x - 2, 0), max(y - 2, 0)
            v = dark[y0:y + h + 2, x0:x + w + 2]
            yy, xx = np.mgrid[:v.shape[0], :v.shape[1]]
            spots.append(((v * xx).sum() / v.sum() + x0, (v * yy).sum() / v.sum() + y0))
    spots = (np.array(spots).reshape(-1, 2) + 0.5) / RES - MARGIN
    d, ok = np.zeros(nodes.shape), np.zeros(nodes.shape[:2], bool)
    back = np.linalg.inv(fit)
    anchors = np.zeros_like(ok)
    for i, c in marker_mm(ref.info).items():
        if i >= 600:
            col, row = np.round((c.mean(0) - g["origin_mm"]) / g["pitch_mm"]).astype(int)
            anchors[row, col] = True
            if i in found:
                d[row, col] = apply(back, found[i]).mean(0) - nodes[row, col]
                ok[row, col] = True
    front, tried = list(map(tuple, np.argwhere(ok))), ok.copy()
    while front and len(spots):
        ring = []
        for j, i in front:
            for v, u in ((j - 1, i), (j + 1, i), (j, i - 1), (j, i + 1)):
                if not (0 <= v < ok.shape[0] and 0 <= u < ok.shape[1]) or tried[v, u] or anchors[v, u]:
                    continue
                near = (slice(max(v - 1, 0), v + 2), slice(max(u - 1, 0), u + 2))
                guess = nodes[v, u] + d[near][ok[near]].mean(0)
                off = np.hypot(*(spots - guess).T)
                k = int(off.argmin())
                if off[k] < 0.36 * g["pitch_mm"]:
                    d[v, u], ok[v, u], tried[v, u] = spots[k] - nodes[v, u], True, True
                    ring.append((v, u))
        front = ring
    if ok.sum() < 20:
        raise CannotScore("the dots of the grid cannot be found")
    field.set(d, ok, 0.3)
    return nodes, d, ok, np.ones_like(ok), field


# ---------------------------------------------------------------- the numbers

def three(e):
    return {"mean": float(e.mean()), "p95": float(np.percentile(e, 95)), "worst": float(e.max())}


def distortion(page, seen, ok):
    """Page points in true mm and where each was seen in the picture (px), as grids; `ok` says which were found.
    Returns the numbers, and the leftover (grid of dx, dy in mm) after the homography."""
    p, q = page[ok], seen[ok]
    sim, hom = similarity(q, p), homography(q, p)
    res = {"sim": three(np.hypot(*(apply(sim, q) - p).T)), "hom": three(np.hypot(*(apply(hom, q) - p).T)),
           "px_per_mm": float(1 / np.hypot(sim[0, 0], sim[1, 0]))}
    local = []
    for k in range(len(p)):
        near = np.hypot(*(p - p[k]).T) <= 15.01
        if near.sum() >= 6:
            local.append(np.hypot(*(apply(similarity(q[near], p[near]), q[k]) - p[k])))
    res["local30"] = three(np.array(local)) if local else None
    flat = np.full(page.shape, np.nan)
    flat[ok] = apply(hom, q)
    rms, worst = [], []
    for grid in (flat, flat[..., ::-1].transpose(1, 0, 2)):         # rows, then columns with x and y changed round
        for line in grid:
            line = line[~np.isnan(line[:, 0])]
            if len(line) < max(6, 0.6 * grid.shape[1]):
                continue
            stray = line[:, 1] - np.polyval(np.polyfit(line[:, 0], line[:, 1], 1), line[:, 0])
            rms.append(np.sqrt((stray ** 2).mean()))
            worst.append(np.abs(stray).max())
    res["bend"] = {"typical": float(np.median(rms)), "worst": float(max(worst)), "lines": len(rms)} if rms else None
    return res, flat - page


def missing_ink(dark, ref, nodes, ok, field):
    """Squares of the page with ink, and which of them have lost it. A square is looked for within 0.6 mm of where the
    field puts it, or within 2.5 mm where no patch near it was found (along a bare rule, say). The page's outermost
    3 mm are left out: there a flatbed shows the lid or a shadow."""
    a = cv2.GaussianBlur(pull(dark, field, ref.mm, RES), (0, 0), 0.15 * RES)
    b = cv2.GaussianBlur(ref.dark, (0, 0), 0.15 * RES)[:a.shape[0], :a.shape[1]]
    c, s = int(CELL * RES), int(2.5 * RES)
    known = nodes[ok]
    pad = cv2.copyMakeBorder(a, s, s, s, s, cv2.BORDER_CONSTANT, value=0)
    n = (a.shape[0] // c, a.shape[1] // c)
    ink, gone, faint = (np.zeros(n, bool) for _ in range(3))
    for j, i in ((j, i) for j in range(1, n[0] - 1) for i in range(1, n[1] - 1)):
        t = b[j * c:(j + 1) * c, i * c:(i + 1) * c]
        top = np.percentile(t, 99)
        if top < 0.03 or t.std() < 0.006:
            continue
        ink[j, i], faint[j, i] = True, top < FAINT
        near = np.abs(known - (np.array([i, j]) + 0.5) * CELL).max(1).min() < 6
        k = s - int(0.6 * RES) if near else 0
        r = cv2.matchTemplate(pad[j * c + k:(j + 1) * c + 2 * s - k, i * c + k:(i + 1) * c + 2 * s - k], t, cv2.TM_CCOEFF)
        gone[j, i] = r.max() / ((t - t.mean()) ** 2).sum() < GONE
    share = lambda m: float((gone & m).sum() / m.sum()) if m.sum() >= 5 else None      # noqa: E731
    return {"all": share(ink), "faint": share(ink & faint), "dark": share(ink & ~faint), "squares": int(ink.sum())}, ink & gone


def edits(a, b):
    """Levenshtein distance of two strings."""
    h = np.frombuffer(b.encode("utf-32-le"), np.uint32)
    idx = np.arange(len(h) + 1)
    prev = idx.copy()
    for n, ch in enumerate(a, 1):
        e = np.empty_like(prev)
        e[0] = n
        e[1:] = np.minimum(prev[1:] + 1, prev[:-1] + (h != ord(ch)))
        prev = np.minimum.accumulate(e - idx) + idx
    return int(prev[-1])


def misread(words, lines, paras=None):
    """Error of one reading: `words` are (text, confidence, line key) in reading order, `lines` the printed ones."""
    r = read_score.score(words, lines, paras)
    by_line = {}
    for t, _, key in words:
        by_line.setdefault(key, []).append(t)
    whole, got = read_score.join_lines(lines), read_score.join_lines([" ".join(v) for v in by_line.values()])
    r["strict"] = 100 * edits(whole, got) / len(whole)
    return r


def reading(grey, truth, readings=3):
    """Character error of an upright picture against a truth file; None without Tesseract."""
    if not shutil.which("tesseract"):
        return None
    lines, paras = read_score.load_truth(truth)
    image, rows = Image.fromarray(grey), []
    for k in range(readings):                       # slightly smaller each time, as read_score does: one reading is noisy
        f = 1 - 0.2 * k / max(1, readings - 1)
        im = image if f == 1 else image.resize((round(image.width * f), round(image.height * f)), Image.LANCZOS)
        rows.append(misread(read_score.tesseract(im), lines, paras))
    out = {k: float(np.mean([r[k] for r in rows])) for k in ("cer", "key", "ocer", "strict") if k in rows[0]}
    out["cer_spread"] = float(np.std([r["cer"] for r in rows]))
    return out


def draw(ref, page, left, ok, useful, gone):
    """The true page with the leftover on it: green 0 mm to red 3 mm, arrows four times their length, grey rings where
    nothing was found, blue squares where ink is missing."""
    f = 5 / RES
    vis = cv2.cvtColor(cv2.resize(ref.grey, None, fx=f, fy=f, interpolation=cv2.INTER_AREA), cv2.COLOR_GRAY2BGR)
    vis = (255 - (255 - vis.astype(np.float32)) * 0.45).astype(np.uint8)
    for j, i in np.argwhere(gone):
        a = (np.array([i, j]) * CELL * 5).astype(int)
        cv2.rectangle(vis, tuple(map(int, a)), tuple(map(int, a + int(CELL * 5))), (230, 120, 30), 2)
    for j, i in np.argwhere(useful | ok):
        at = page[j, i] * 5
        c = tuple(int(v) for v in at)
        if not ok[j, i]:
            cv2.circle(vis, c, 4, (150, 150, 150), 1, cv2.LINE_AA)
            continue
        v = min(np.hypot(*left[j, i]) / 3, 1)
        colour = (0, int(200 * (1 - v)), int(230 * v))
        cv2.arrowedLine(vis, c, tuple(int(x) for x in at + left[j, i] * 20), colour, 2, cv2.LINE_AA, tipLength=0.25)
        cv2.circle(vis, c, 3, colour, -1, cv2.LINE_AA)
    return vis


def score(grey, ref, truth=None, readings=3, map_path=None, full=False):
    """Everything about one picture. `full` adds the points themselves under "points"."""
    found = markers(grey)
    page = page_of(found)
    if ref.name and page and page != ref.name:
        raise CannotScore(f"the picture is of {page}, the truth is {ref.name}")
    fit = first_fit(grey, ref, found)
    px = float(np.sqrt(abs(np.linalg.det(fit[:2, :2]))))            # picture px per mm, near enough
    ink = darkness(grey, px)
    if px > RES * 1.3:
        ink = cv2.GaussianBlur(ink, (0, 0), 0.4 * px / RES)
    to = fit @ np.array([[1 / RES, 0, 0.5 / RES - MARGIN], [0, 1 / RES, 0.5 / RES - MARGIN], [0, 0, 1]])
    size = tuple(int(v) for v in np.round((ref.mm + 2 * MARGIN) * RES))
    dark = cv2.warpPerspective(ink, to, size, flags=cv2.INTER_LINEAR | cv2.WARP_INVERSE_MAP, borderValue=0)
    is_grid = bool(ref.info and "grid" in ref.info)
    nodes, d, ok, useful, field = dots(dark, ref, found, fit) if is_grid else match(dark, ref)
    seen = apply(fit, nodes + d)
    res, left = distortion(nodes, seen, ok)
    row = {"page": ref.name, "truth": ref.note, "print_scale": round(float(ref.print_scale), 4), **res,
           "matched": float((ok & useful).sum() / useful.sum()), "points": int(ok.sum())}
    row["missing"], gone = missing_ink(dark, ref, nodes, ok, field)
    if truth is None and ref.name and not is_grid:
        truth = os.path.join(HERE, "truth", ref.name + ".txt")
    row["reading"] = None
    if truth and readings:
        across = fit[:2, :2] @ [1, 0]
        turns = int(round(np.degrees(np.arctan2(across[1], across[0])) / 90)) % 4
        row["reading"] = reading(np.ascontiguousarray(np.rot90(grey, turns)), truth, readings)
    if map_path:
        cv2.imwrite(map_path, draw(ref, nodes, left, ok, useful, gone))
    if full:
        row["grids"] = {"page": nodes, "seen": seen, "ok": ok, "left": left, "gone": gone}
    return row


# ---------------------------------------------------------------- output

def show(name, r):
    pc = lambda v: "-" if v is None else f"{100 * v:.1f} %"        # noqa: E731
    lines = [f"{name}: {r['page'] or 'page without markers'}, against {r['truth']}, print scale {r['print_scale']:.3f}"]
    for k, what in (("hom", "local distortion"), ("sim", "with tilt counted"), ("local30", "within 30 mm")):
        if r[k]:
            lines.append(f"  {what:18s} mean {r[k]['mean']:.2f}  p95 {r[k]['p95']:.2f}  worst {r[k]['worst']:.2f} mm")
    if r["bend"]:
        lines.append(f"  lines off straight  typical {r['bend']['typical']:.2f}  worst {r['bend']['worst']:.2f} mm ({r['bend']['lines']} lines)")
    m = r["missing"]
    lines.append(f"  matched {pc(r['matched'])} of {'dots' if r['page'] == 'R07' else 'patches'}; ink missing {pc(m['all'])} "
                 f"(faint {pc(m['faint'])}, dark {pc(m['dark'])})")
    t = r["reading"]
    if t:
        lines.append(f"  misread (Tesseract) {t['cer']:.2f} % ± {t['cer_spread']:.2f}, strict {t['strict']:.2f} %"
                     + (f", numbers right {t['key']:.0f} %" if "key" in t else ""))
    return "\n".join(lines)


def run_set(folder, readings, maps, dpi):
    """Every named picture of a folder. Each flatbed twin is also scored against the page as drawn: that is the floor."""
    files = {}
    for f in sorted(os.listdir(folder)):
        stem, ext = os.path.splitext(f)
        if ext.lower() in PICTURES:
            m = NAME.match(stem)
            if m:
                files[f] = m.groups()
            else:
                print(f"{f}: name not understood, left out", file=sys.stderr)
    twins = {(p + c).upper(): f for f, (p, c, shape, _, _) in files.items() if shape.lower() == "flatbed"}
    refs, rows = {}, []

    def ref_for(key, page):
        if key not in refs:
            refs[key] = Reference.flatbed(os.path.join(folder, twins[key]), dpi) if key in twins else Reference.source(page)
        return refs[key]

    for f, (page, copy, shape, app, take) in files.items():
        page, shape = page.upper(), shape.lower()
        book = page.startswith("B")
        if book and shape == "flatbed":
            continue
        for p in ([page + "L", page + "R"] if book and len(page) == 3 else [page]):       # a whole opening: each page of it
            row = {"file": f, "page": p, "copy": copy, "shape": shape, "app": (app or "-").lower(), "take": take}
            try:
                key = (p + copy).upper()
                if book and key not in twins:
                    raise CannotScore(f"no {key}_flatbed picture")
                ref = Reference.source(p) if shape == "flatbed" else ref_for(key, p)
                if ref.name and ref.name != p:
                    raise CannotScore(f"{twins[key]} shows {ref.name}")
                text = os.path.join(folder, p + ".txt") if book else None
                got = score(load(os.path.join(folder, f))[0], ref, text if text and os.path.exists(text) else None, readings,
                            os.path.join(maps, f"{os.path.splitext(f)[0]}{p[3:]}_map.png") if maps else None)
                row.update(got, page=p)
                print(show(f, got), flush=True)
            except (CannotScore, OSError, ValueError, cv2.error) as e:      # one bad file does not lose the rest
                row["error"] = str(e)
                print(f"{f}: NOT SCORED: {e}", flush=True)
            rows.append(row)
    print("\n" + table(rows))
    return rows


def table(rows):
    """Means by app over the page shapes that every app has a score for, so that no app is flattered by an easier set."""
    apps = sorted({r["app"] for r in rows if r["shape"] != "flatbed"})
    by = {}
    for r in rows:
        if r["shape"] != "flatbed":
            by.setdefault((r["page"], r["copy"], r["shape"]), {}).setdefault(r["app"], []).append(r)
    fair = [v for v in by.values() if all(any("error" not in r for r in v.get(a, [])) for a in apps)]
    out = [f"{len(fair)} of {len(by)} page shapes were scored for every app; the means are over those.",
           f"{'app':12s} {'mean':>6s} {'p95':>6s} {'worst':>6s} {'bend':>6s} {'missing':>8s} {'misread':>8s}  not scored"]

    def mean(v):
        v = [x for x in v if x is not None]
        return float(np.mean(v)) if v else float("nan")
    for a in apps:
        good = [[r for r in v[a] if "error" not in r] for v in fair]
        cols = [mean([mean([f(r) for r in g]) for g in good]) for f in (
            lambda r: r["hom"]["mean"], lambda r: r["hom"]["p95"], lambda r: r["hom"]["worst"],
            lambda r: r["bend"] and r["bend"]["typical"], lambda r: r["missing"]["all"] and 100 * r["missing"]["all"],
            lambda r: r["reading"] and r["reading"]["cer"])] if fair else [float("nan")] * 6
        bad = sum("error" in r for r in rows if r["app"] == a)
        out.append(f"{a:12s} {cols[0]:6.2f} {cols[1]:6.2f} {cols[2]:6.2f} {cols[3]:6.2f} {cols[4]:7.1f}% {cols[5]:7.2f}%  {bad}")
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("picture", nargs="?")
    ap.add_argument("--flatbed", help="the flatbed scan of the same sheet")
    ap.add_argument("--source", metavar="R02", help="score against the page as drawn instead")
    ap.add_argument("--print-scale", type=float, default=1.0, help="with --source: measured bar / nominal bar")
    ap.add_argument("--dpi", type=float, help="the flatbed's dpi, when the file does not state it")
    ap.add_argument("--text", help="truth text, for a page that is not in the pack")
    ap.add_argument("--set", help="score every picture in this folder")
    ap.add_argument("--readings", type=int, default=3, help="Tesseract readings per picture; 0 for none")
    ap.add_argument("--map", help="write the distortion map here")
    ap.add_argument("--maps", help="with --set: folder for the maps")
    ap.add_argument("--json", help="write the numbers here")
    a = ap.parse_args()
    if bool(a.set) == bool(a.picture) or (a.picture and bool(a.flatbed) == bool(a.source)):
        ap.error("give a picture with --flatbed or --source, or give --set")
    if a.readings and not shutil.which("tesseract"):
        print("tesseract is not installed: no reading scores", file=sys.stderr)
    if a.set:
        if a.maps:
            os.makedirs(a.maps, exist_ok=True)
        out = run_set(a.set, a.readings, a.maps, a.dpi)
    else:
        try:
            ref = Reference.flatbed(a.flatbed, a.dpi) if a.flatbed else Reference.source(a.source, a.print_scale)
            out = score(load(a.picture)[0], ref, a.text, a.readings, a.map)
        except CannotScore as e:
            sys.exit(f"{a.picture}: NOT SCORED: {e}")
        print(show(a.picture, out))
    if a.json:
        with open(a.json, "w") as f:
            json.dump(out, f, indent=1)


if __name__ == "__main__":
    main()
