"""The variants tried on the way, as they were run (see ../README.md for what each is
and how it did). The one that was kept is ../crease_shadows.py, not this file.

  variants.py NAME      writes out/NAME/p-000.png ... for the pages in $PAGES
"""
import cv2, numpy as np
from scipy import ndimage as ndi
from lib import PXMM, lum


def cell_grid(im, cell, pct, mask=None):
    """Per cell and channel, the level this share of its pixels lie below. -1: no page."""
    h, w = im.shape[:2]
    gh, gw = -(-h // cell), -(-w // cell)
    pad = cv2.copyMakeBorder(im, 0, gh * cell - h, 0, gw * cell - w, cv2.BORDER_REPLICATE)
    b = pad.reshape(gh, cell, gw, cell, 3).transpose(0, 2, 1, 3, 4).reshape(gh, gw, cell * cell, 3)
    g = np.percentile(b, pct, axis=2).astype(np.float32)
    if mask is not None:
        mp = cv2.copyMakeBorder(mask.astype(np.uint8), 0, gh * cell - h, 0, gw * cell - w, cv2.BORDER_CONSTANT)
        share = mp.reshape(gh, cell, gw, cell).mean(axis=(1, 3))
        g[share < 0.3] = -1
    return g


def close_known(g, r):
    """Closing over a square of radius r cells; unknown cells (-1) take no part."""
    if r <= 0:
        return g
    k = np.ones((2 * r + 1, 2 * r + 1), np.uint8)
    known = g[..., 0] >= 0
    up = cv2.dilate(np.where(known[..., None], g, -1), k, borderType=cv2.BORDER_CONSTANT, borderValue=-1)
    big = np.where(up >= 0, up, 1e6).astype(np.float32)
    dn = cv2.erode(big, k, borderType=cv2.BORDER_CONSTANT, borderValue=1e6)
    return np.where(dn < 1e5, dn, -1).astype(np.float32)


def mean_known(g, r):
    if r <= 0:
        return g
    known = (g[..., 0] >= 0).astype(np.float32)
    k = (2 * r + 1, 2 * r + 1)
    s = cv2.blur(np.where(known[..., None] > 0, g, 0), k, borderType=cv2.BORDER_CONSTANT)
    n = cv2.blur(known, k, borderType=cv2.BORDER_CONSTANT)
    return np.where(n[..., None] > 1e-6, s / np.maximum(n[..., None], 1e-6), -1).astype(np.float32)


def glum(g):
    return g @ np.array([0.114, 0.587, 0.299], np.float32)


def fill_holes(back, hole):
    """Holes take the paper round them: ring by ring inward, then relaxed."""
    back = back.copy()
    filled = ~hole
    k = np.ones((3, 3), np.float32)
    for _ in range(400):
        if filled.all():
            break
        s = cv2.filter2D(np.where(filled[..., None], back, 0), -1, k, borderType=cv2.BORDER_CONSTANT)
        n = cv2.filter2D(filled.astype(np.float32), -1, k, borderType=cv2.BORDER_CONSTANT)
        new = ~filled & (n > 0)
        back[new] = s[new] / n[new][:, None]
        filled |= new
    for _ in range(40):
        sm = cv2.blur(back, (3, 3), borderType=cv2.BORDER_REPLICATE)
        back[hole] = sm[hole]
    return back


def soft_white(v, white=240.0):
    room = 254.5 - white
    return np.where(v > white, white + room * (1 - np.exp((white - v) / room)), v)


def estimate(im, mask, cell_mm=2.0, pct=90, close_mm=8.0, wide_mm=0.0, content_share=0.5,
             content_tint=0.10, around_mm=50.0, smooth=1, pxmm=PXMM, known_print=None, follow=0.0, seed=0.93, tint_key=False):
    """The paper white at every cell: (grid of three channels, cell in pixels, share taken for pictures)."""
    cell = max(2, int(round(cell_mm * pxmm)))
    g = cell_grid(im, cell, pct, mask)
    r = max(1, int(np.ceil(close_mm / 2 * pxmm / cell)))
    back = close_known(g, r)
    if wide_mm > 0:
        back = close_known(back, int(np.ceil(wide_mm / 2 * pxmm / cell)))
    known = back[..., 0] >= 0
    # Pictures and blocks of colour: far darker than their surroundings, or of another tint.
    rw = max(r + 1, int(np.ceil(around_mm / 2 * pxmm / cell)))
    kw = np.ones((2 * rw + 1, 2 * rw + 1), np.uint8)
    up = cv2.dilate(np.where(known[..., None], back, -1), kw, borderType=cv2.BORDER_CONSTANT, borderValue=-1)
    around = mean_known(up, rw)
    l, la = glum(back), glum(around)
    with np.errstate(divide="ignore", invalid="ignore"):
        content = known & (la > 0) & ((l < content_share * la)
                                     | (np.abs(back[..., 2] / l - around[..., 2] / la) > content_tint)
                                     | (np.abs(back[..., 0] / l - around[..., 0] / la) > content_tint))
    if follow <= 0:
        content = cv2.dilate(content.astype(np.uint8), np.ones((3, 3), np.uint8)).astype(bool) & known
    if follow > 0:
        # Light changes gradually; print has an edge. Start from the cells as bright as the
        # paper round them and take in, step by step, the cells that differ only a little
        # (in every channel) from a neighbour already taken. The rest is not followed.
        taken = known & ~content & (l >= seed * la)
        lg = np.log(np.maximum(back, 1))
        lim = np.log(1 + follow)
        ok = known & ~content

        def grow(taken, kappa=None):
            for _ in range(4 * max(back.shape[:2])):
                new = np.zeros_like(taken)
                for dy, dx in ((0, 1), (0, -1), (1, 0), (-1, 0)):
                    nb = np.roll(taken, (dy, dx), axis=(0, 1))
                    nl = np.roll(lg, (dy, dx), axis=(0, 1))
                    if dy == 1: nb[0] = False
                    if dy == -1: nb[-1] = False
                    if dx == 1: nb[:, 0] = False
                    if dx == -1: nb[:, -1] = False
                    d = lg - nl                                   # this cell against that neighbour
                    step = nb & (np.abs(d).max(axis=2) <= lim)
                    if kappa is not None:
                        # A sharp change of level that brings the change of tint this page's
                        # light brings with it is light too (a facet turned from the lamp).
                        dl = d @ np.array([0.114, 0.587, 0.299], np.float32)
                        q = np.stack([d[..., 0] - d[..., 1], d[..., 2] - d[..., 1]], axis=2)   # blue, red against green
                        want = kappa[None, None, :] * dl[..., None]
                        n2 = (want ** 2).sum(axis=2)
                        along = (q * want).sum(axis=2) / np.maximum(n2, 1e-9)
                        across = np.sqrt(np.maximum((q ** 2).sum(axis=2) - along ** 2 * n2, 0))
                        step |= nb & (np.sqrt(n2) >= 0.06) & (along >= 0.5) & (along <= 2.0) & (across <= 0.5 * np.sqrt(n2))
                    new |= step
                new &= ok & ~taken
                if not new.any():
                    break
                taken = taken | new
            return taken

        taken = grow(taken)
        estimate.kappa = None
        if tint_key:
            # How this page's light changes the paper's tint as it dims: from the paper
            # already followed, the middle of (change of tint) / (change of level).
            with np.errstate(divide="ignore", invalid="ignore"):
                x = np.log(np.maximum(l, 1) / np.maximum(la, 1))
                la3 = np.log(np.maximum(around, 1))
                sh = np.stack([(lg[..., 0] - lg[..., 1]) - (la3[..., 0] - la3[..., 1]),
                               (lg[..., 2] - lg[..., 1]) - (la3[..., 2] - la3[..., 1])], axis=2)
            use = taken & (x <= -0.05)
            if use.sum() >= 200:
                kappa = np.median(sh[use] / x[use][:, None], axis=0)
                resid = np.abs(sh[use] - kappa[None] * x[use][:, None]).sum(axis=1)
                size = np.abs(kappa[None] * x[use][:, None]).sum(axis=1)
                estimate.kappa = (kappa.tolist(), int(use.sum()), float(np.median(resid) / max(1e-9, np.median(size))))
                if np.hypot(*kappa) >= 0.25 and np.median(resid) <= 0.5 * np.median(size):
                    taken = grow(taken, kappa.astype(np.float32))
        content = known & ~taken
        estimate.last_taken = taken
    if known_print is not None:      # the answer key's printed blocks (the oracle only)
        kp = cv2.dilate(cv2.resize(known_print.astype(np.uint8), (g.shape[1], g.shape[0]), interpolation=cv2.INTER_AREA + 0), np.ones((3, 3), np.uint8)) > 0
        content |= kp & known
    hole = content | ~known
    back = fill_holes(np.where(hole[..., None], 0, back), hole)
    if smooth:
        back = cv2.blur(back, (2 * smooth + 1, 2 * smooth + 1), borderType=cv2.BORDER_REPLICATE)
    return back, cell, float(content.sum() / max(1, known.sum()))


def upsample(back, cell, shape):
    h, w = shape[:2]
    gh, gw = back.shape[:2]
    # cell centres at (i + 0.5) * cell
    M = np.float32([[cell, 0, cell / 2 - 0.5], [0, cell, cell / 2 - 0.5]])
    return cv2.warpAffine(back, M, (w, h), flags=cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE)


def divide(im, light, mask, white=240.0, per_channel=True, min_gain=0.5, max_gain=3.0, strength=1.0):
    f = im.astype(np.float32)
    if per_channel:
        gain = white / np.maximum(light, 1)
    else:
        gain = (white / np.maximum(lum(light), 1))[..., None]
    gain = np.clip(gain, min_gain, max_gain) ** strength
    out = soft_white(f * gain, white)
    out = np.clip(np.rint(out), 0, 255).astype(np.uint8)
    out[~mask] = im[~mask]
    return out


def full_mask(im):
    """The page as the flattener knows it: all but the white painted outside."""
    return ~(im == 255).all(axis=2) | interior(im)


def interior(im):
    # pure white inside the page (blown paper) is page too: outside is what touches the border
    white = (im == 255).all(axis=2).astype(np.uint8)
    n, lab = cv2.connectedComponents(white, connectivity=4)
    edge = np.unique(np.concatenate([lab[0], lab[-1], lab[:, 0], lab[:, -1]]))
    return (white > 0) & ~np.isin(lab, edge)


def unsqueeze(im, white=240.0, top=253.0):
    """Undo Shading.swift's squeeze of levels above paper white, as far as 8 bits allow."""
    room = 254.5 - white
    f = np.minimum(im.astype(np.float32), top)
    return np.where(f > white, white - room * np.log(1 - (f - white) / room), f)


def run(im, name, p=None):
    mask = full_mask(im)
    if name.startswith("unsq"):     # unsq4-07: follow4-07 on levels with the squeeze undone
        c, f = name[4:].split("-")
        back, cell, _ = estimate(im, mask, close_mm=float(c), content_tint=9.0, follow=float(f) / 100)
        light = upsample(back, cell, im.shape)
        # the light is measured on the squeezed picture; undo the squeeze in both
        lf = np.where(light > 240, 240 - 14.5 * np.log(np.maximum(1 - (np.minimum(light, 253.0) - 240) / 14.5, 1e-3)), light)
        f = unsqueeze(im)
        out = soft_white(f * (240.0 / np.maximum(lf, 1)))
        out = np.clip(np.rint(out), 0, 255).astype(np.uint8)
        out[~mask] = im[~mask]
        return out
    if name == "oracle":          # fine, but told by the answer key where sheet D's grey blocks are
        from lib import SHEET, d_places, quad_mask
        kp = None
        if SHEET[p] == "D":
            kp = np.zeros(im.shape[:2], bool)
            for q in d_places(p)["exclude"][:3]:
                kp |= quad_mask(im.shape, q)
        back, cell, _ = estimate(im, mask, known_print=kp, content_tint=9.0)
        return divide(im, upsample(back, cell, im.shape), mask)
    if name.startswith("tint"):     # tint8-07: follow8-07, and sharp steps that carry the light's change of tint
        c, f = name[4:].split("-")
        back, cell, _ = estimate(im, mask, close_mm=float(c), content_tint=9.0, follow=float(f) / 100, tint_key=True)
        print(name, p, "kappa", estimate.kappa, flush=True)
        return divide(im, upsample(back, cell, im.shape), mask)
    if name.startswith("follow"):   # follow4-07: closing 4 mm, steps up to 7% a cell
        c, f = name[6:].split("-")
        back, cell, _ = estimate(im, mask, close_mm=float(c), content_tint=9.0, follow=float(f) / 100)
        return divide(im, upsample(back, cell, im.shape), mask)
    if name.startswith("free"):     # free4: closing 4 mm, everything lighter than half its surroundings followed
        back, cell, _ = estimate(im, mask, close_mm=float(name[4:]), content_tint=9.0)
        return divide(im, upsample(back, cell, im.shape), mask)
    if name == "fine-notint":     # fine, but a change of tint does not make a cell a picture
        back, cell, _ = estimate(im, mask, content_tint=9.0)
        return divide(im, upsample(back, cell, im.shape), mask)
    if name == "fine":            # as EvenLight.swift does it
        back, cell, _ = estimate(im, mask)
    elif name == "coarse":        # light and shade broader than 25 mm only
        back, cell, _ = estimate(im, mask, wide_mm=25.0, smooth=2)
    elif name == "coarse40":
        back, cell, _ = estimate(im, mask, wide_mm=40.0, smooth=2)
    elif name == "half":          # the fine estimate at half strength
        back, cell, _ = estimate(im, mask)
        return divide(im, upsample(back, cell, im.shape), mask, strength=0.5)
    else:
        raise SystemExit("unknown variant " + name)
    return divide(im, upsample(back, cell, im.shape), mask)


if __name__ == "__main__":
    import sys, os
    from lib import load
    name = sys.argv[1]
    os.makedirs("out/" + name, exist_ok=True)
    for p in range(14):
        cv2.imwrite("out/%s/p-%03d.png" % (name, p), run(load(p), name, p))
