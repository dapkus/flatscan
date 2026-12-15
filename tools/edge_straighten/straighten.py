"""Prototype: pin a flattened page's wavy outline to straight sides.

Evaluation only. Works on a finished page picture (white outside the paper).
  1. The paper's edge is read along each side of the picture: how deep the
     first paper lies at each place along the side.
  2. A straight line is laid through the middle of each side's readings; the
     four lines give the page's corners, which go to a rectangle (homography).
  3. What is left over on each side (the edge's wander about its line) is
     taken out by a shift across that side, which fades away into the page.
     Broad wander reaches further in than fine wander.
A picture in which print runs into a border is left alone: the sheet goes on
past the picture, so its outline is not the paper's.

usage: straighten.py out_dir page.jpg [...]   (options: see OPTS)
"""
import sys, os, json
import cv2, numpy as np

OPTS = dict(
    px_per_mm=11.3,
    reach_mm=22.0,      # an edge deeper in than this was not read
    max_move_mm=2.5,    # no place on the edge is moved further than this
    falloff_mm=12.0,    # the shift is gone this far into the page ...
    tail=0.0,           # ... but for this share of it, which reaches further:
    tail_mm=100.0,
    smooth_mm=2.0,      # the edge's wander is smoothed over this before use
    spread=0.5,         # how fast the smoothing grows with depth (per mm of depth)
    min_found=0.75,     # a side read at fewer places than this share is left alone
    min_gain_mm=0.25,   # a side whose wander is under this RMS is left alone
    square=False,       # lay lines through the sides and square them first
    ink_border=0.10,    # more print than this share in the band by a border: the sheet runs off the picture
)



def paper_mask(im):
    g = cv2.cvtColor(im, cv2.COLOR_BGR2GRAY)
    g = cv2.copyMakeBorder(g, 30, 30, 30, 30, cv2.BORDER_CONSTANT, value=255)
    m = (cv2.GaussianBlur(g, (0, 0), 3) < 250).astype(np.uint8)
    m = cv2.morphologyEx(m, cv2.MORPH_CLOSE, np.ones((25, 25), np.uint8))
    # the largest piece only
    n, lab, st, _ = cv2.connectedComponentsWithStats(m)
    if n > 1:
        k = 1 + int(np.argmax(st[1:, cv2.CC_STAT_AREA]))
        m = (lab == k).astype(np.uint8)
    return m[30:-30, 30:-30]


def side_depths(m):
    """Depth of the first paper pixel from each border: top, right, bottom, left.
    Each runs clockwise along its side. -1 where there is none."""
    h, w = m.shape
    def first(a):                      # along axis 0
        d = np.argmax(a, axis=0).astype(np.float64)
        d[a.max(axis=0) == 0] = -1
        return d
    top = first(m)
    bottom = first(m[::-1])[::-1]
    left = first(m.T)[::-1]
    right = first(m.T[::-1])
    return [top, right, bottom, left]


def fit_line(d, ok):
    """Median slope and median level through the readings (ends left out)."""
    n = len(d)
    idx = np.flatnonzero(ok)
    idx = idx[(idx > n * 0.05) & (idx < n * 0.95)]
    if len(idx) < 20:
        return 0.0, 0.0
    g = len(idx) // 2
    slopes = (d[idx[g:]] - d[idx[:len(idx) - g]]) / (idx[g:] - idx[:len(idx) - g])
    s = float(np.median(slopes))
    return s, float(np.median(d[idx] - s * idx))


def blur1(v, sigma):
    if sigma <= 0.3:
        return v.copy()
    k = int(max(3, round(sigma * 3))) | 1
    r = int(sigma * 3) + 1
    x = np.arange(-r, r + 1)
    ker = np.exp(-0.5 * (x / sigma) ** 2); ker /= ker.sum()
    return np.convolve(np.pad(v, r, mode='edge'), ker, mode='valid')


def looks_whole(im, o):
    """False when print runs into a border of the picture: the sheet goes on past it,
    so the picture's outline is not the paper's."""
    g = cv2.cvtColor(im, cv2.COLOR_BGR2GRAY)
    a, b = int(2 * o['px_per_mm']), int(4 * o['px_per_mm'])
    ink = [float((x < 110).mean()) for x in (g[a:b], g[:, -b:-a], g[-b:-a], g[:, a:b])]
    return max(ink) <= o['ink_border'], dict(print_at_border=[round(v, 2) for v in ink])


def straighten(im, **kw):
    o = dict(OPTS); o.update(kw)
    ppm = o['px_per_mm']
    h, w = im.shape[:2]
    rep = dict(applied=False, sides=[])
    whole, why = looks_whole(im, o)
    rep.update(why)
    if not whole:
        rep['why'] = 'print runs into a border: not the whole sheet'
        return im, rep
    m = paper_mask(im)
    deps = side_depths(m)
    reach = o['reach_mm'] * ppm
    # 1. lines
    lines = []          # per side: slope, level in depth px
    oks = []
    for d in deps:
        ok = (d >= 0) & (d <= reach)
        oks.append(ok)
        lines.append(fit_line(d, ok) if o['square'] else (0.0, 0.0))
    # side k as a line in picture coordinates: point + direction
    def side_line(k):
        s, l = lines[k]
        n = len(deps[k])
        if k == 0:   p0, p1 = (0, l), (n - 1, l + s * (n - 1))
        elif k == 1: p0, p1 = (w - 1 - l, 0), (w - 1 - (l + s * (n - 1)), n - 1)
        elif k == 2: p0, p1 = (n - 1, h - 1 - l), (0, h - 1 - (l + s * (n - 1)))
        else:        p0, p1 = (l, n - 1), (l + s * (n - 1), 0)
        return np.array(p0, float), np.array(p1, float)
    def meet(a, b):
        p, q = a; r, s_ = b
        d1 = q - p; d2 = s_ - r
        t = np.linalg.solve(np.array([d1, -d2]).T, r - p)[0]
        return p + d1 * t
    L = [side_line(k) for k in range(4)]
    quad = np.array([meet(L[3], L[0]), meet(L[0], L[1]), meet(L[1], L[2]), meet(L[2], L[3])])
    # the rectangle: mean side lengths, at the quad's centre
    wid = (np.linalg.norm(quad[1] - quad[0]) + np.linalg.norm(quad[2] - quad[3])) / 2
    hei = (np.linalg.norm(quad[3] - quad[0]) + np.linalg.norm(quad[2] - quad[1])) / 2
    c = quad.mean(axis=0)
    x0, y0 = c[0] - wid / 2, c[1] - hei / 2
    rect = np.array([[x0, y0], [x0 + wid, y0], [x0 + wid, y0 + hei], [x0, y0 + hei]])
    H = cv2.getPerspectiveTransform(rect.astype(np.float32), quad.astype(np.float32))  # rectangle -> picture
    # 2. each side's wander about its line, clockwise, sampled along the rectangle's side
    wander = []
    for k in range(4):
        d = deps[k]; ok = oks[k]
        s, l = lines[k]
        n = len(d)
        r = d - (l + s * np.arange(n))
        found = float(ok[int(n * 0.03): int(n * 0.97)].mean())
        # fill what was not read from the nearest reading
        if ok.any():
            idx = np.flatnonzero(ok)
            r = np.interp(np.arange(n), idx, r[idx])
        else:
            r[:] = 0
        rms = float(np.sqrt((r[ok] ** 2).mean())) / ppm if ok.any() else 0
        use = found >= o['min_found'] and rms >= o['min_gain_mm']
        M = o['max_move_mm'] * ppm
        r = np.clip(r, -M, M)
        wander.append(r if use else np.zeros(n))
        rep['sides'].append(dict(found=found, wander_rms_mm=rms, most_mm=float(np.abs(r).max() / ppm), used=bool(use)))
    if not any(s['used'] for s in rep['sides']) and not o['square']:
        rep['why'] = 'no side wanders enough'
        return im, rep
    # 3. the shift field, one small table per side on a 1 mm grid: rows are depths into
    #    the page, columns places along the side.  Each row is the side's wander,
    #    smoothed more the deeper the row, times a weight that falls to nothing.
    W, Hh = int(round(wid)), int(round(hei))
    ys, xs = np.mgrid[0:Hh, 0:W].astype(np.float32)
    sx = xs.copy(); sy = ys.copy()
    step = ppm                                   # 1 mm
    reach_px = max(o['falloff_mm'], o['tail_mm'] if o['tail'] > 0 else 0) * ppm
    rows = int(np.ceil(reach_px / step)) + 1
    def table(r):
        n = len(r)
        cols = int(np.ceil((n - 1) / step)) + 1
        prof = np.interp(np.arange(cols) * step, np.arange(n), r)
        tab = np.zeros((rows + 1, cols))
        for i in range(rows):
            depth = i * step
            sigma = np.hypot(o['smooth_mm'] * ppm, o['spread'] * depth) / step
            t = np.clip(1 - depth / (o['falloff_mm'] * ppm), 0, 1)
            wgt = (1 - o['tail']) * t * t * (3 - 2 * t)
            if o['tail'] > 0:
                t2 = np.clip(1 - depth / (o['tail_mm'] * ppm), 0, 1)
                wgt += o['tail'] * t2 * t2 * (3 - 2 * t2)
            tab[i] = blur1(prof, sigma) * wgt
        # never fold: where a pixel reads from must move inwards with depth
        for i in range(1, rows + 1):
            tab[i] = np.maximum(tab[i], tab[i - 1] - 0.7 * step)
        tab[rows] = 0
        return tab.astype(np.float32)
    def look(tab, along, depth):
        return cv2.remap(tab, (along / step).astype(np.float32), (np.maximum(depth, 0) / step).astype(np.float32),
                         cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE)
    # wander runs clockwise along each side; the tables run along x or y
    sy += look(table(wander[0]), xs, ys)
    sy -= look(table(wander[2][::-1]), xs, Hh - 1 - ys)
    sx += look(table(wander[3][::-1]), ys, xs)
    sx -= look(table(wander[1]), ys, W - 1 - xs)
    # rectangle frame -> picture
    px = sx + np.float32(x0); py = sy + np.float32(y0)
    den = H[2, 0] * px + H[2, 1] * py + H[2, 2]
    mx = ((H[0, 0] * px + H[0, 1] * py + H[0, 2]) / den).astype(np.float32)
    my = ((H[1, 0] * px + H[1, 1] * py + H[1, 2]) / den).astype(np.float32)
    out = cv2.remap(im, mx, my, cv2.INTER_CUBIC, borderMode=cv2.BORDER_CONSTANT, borderValue=(255, 255, 255))
    rep['applied'] = True
    rep['size'] = [W, Hh]
    rep['map'] = (mx, my)
    return out, rep


if __name__ == '__main__':
    out_dir = sys.argv[1]
    os.makedirs(out_dir, exist_ok=True)
    kw = {}
    paths = []
    for a in sys.argv[2:]:
        if '=' in a:
            k, v = a.split('='); kw[k] = float(v) if k != 'square' else v == '1'
        else:
            paths.append(a)
    for p in paths:
        im = cv2.imread(p)
        out, rep = straighten(im, **kw)
        rep.pop('map', None)
        dst = os.path.join(out_dir, os.path.basename(p))
        if rep['applied']:
            cv2.imwrite(dst, out, [cv2.IMWRITE_JPEG_QUALITY, 92])
        else:
            import shutil; shutil.copyfile(p, dst)
        print(os.path.basename(p), 'applied' if rep['applied'] else 'left alone: ' + rep.get('why', ''),
              ' '.join('%s%.1f/%.1f' % ('+' if s['used'] else '-', s['wander_rms_mm'], s['most_mm']) for s in rep['sides']))
