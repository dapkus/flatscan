"""Pictures of a reference page bent in a way that is known exactly, to test score.py with.

A shape is a function from places on the page (mm) to places in a camera's picture (mm, near enough the same
size). `photograph` draws what it would look like; `place` says where any point of the page went. The scorer never
sees either."""
import cv2
import numpy as np

EYE = 300.0                 # the camera's height over the page, mm


def seen_from_above(x, y, z, w, h):
    """A pinhole camera over the page's middle."""
    k = EYE / (EYE - z)
    return np.stack([(x - w / 2) * k + w / 2, (y - h / 2) * k + h / 2], -1)


def flat(p, w, h):
    return np.array(p, float)


def fold(p, w, h, tilt=9.0, at=0.45):
    """One crease across: the part above lies flat, the part below rises at `tilt` degrees, nothing undone."""
    y0, t = at * h, np.radians(tilt)
    over = np.maximum(p[..., 1] - y0, 0)
    return seen_from_above(p[..., 0], np.minimum(p[..., 1], y0) + over * np.cos(t), over * np.sin(t), w, h)


def curl(p, w, h, radius=330.0):
    """Part of a cylinder with its axis down the page: the middle touches the table, both sides rise."""
    a = (p[..., 0] - w / 2) / radius
    return seen_from_above(w / 2 + radius * np.sin(a), p[..., 1], radius * (1 - np.cos(a)), w, h)


def crumple(p, w, h, size=0.9, seed=5):
    """Many small shifts, each `size` mm (one sigma) over 10 to 25 mm."""
    rng = np.random.default_rng(seed)
    out = np.array(p, float)
    for _ in range(int(w * h / 900)):
        c, s = rng.uniform((0, 0), (w, h)), rng.uniform(10, 25)
        out += rng.normal(0, size, 2) * np.exp(-((p - c) ** 2).sum(-1) / (2 * s * s))[..., None]
    return out


SHAPES = {"flat": flat, "fold": fold, "curl": curl, "crumple": crumple}


class Shot:
    def __init__(self, shape, size_mm, px_mm=10.3, turn=0.0, border=6.0):
        self.shape, self.size, self.px = shape, size_mm, px_mm
        w, h = size_mm
        edge = np.array([[x, y] for x in np.linspace(0, w, 60) for y in np.linspace(0, h, 60)])
        a = np.radians(turn)
        self.r = np.array([[np.cos(a), -np.sin(a)], [np.sin(a), np.cos(a)]])
        q = shape(edge, w, h) @ self.r.T
        self.low = q.min(0) - border
        self.out = np.ceil((q.max(0) + border - self.low) * px_mm).astype(int)

    def place(self, p):
        """Page mm -> picture px."""
        return (self.shape(np.asarray(p, float), *self.size) @ self.r.T - self.low) * self.px - 0.5

    def photograph(self, page, page_px_mm, blur=0.0, shade=0.0, noise=0.0, jpeg=None, seed=1):
        """`page`: grey picture of the page. blur in mm; shade: how much darker the far corner is."""
        w, h = self.out
        k = 8                                       # solved at every eighth pixel; the map between is smooth
        gx, gy = np.meshgrid(np.arange(0, w + k, k), np.arange(0, h + k, k))
        q = ((np.stack([gx, gy], -1) + 0.5) / self.px + self.low) @ self.r
        p = q.copy()
        for _ in range(25):
            p -= self.shape(p, *self.size) - q
        m = cv2.warpAffine((p * page_px_mm - 0.5).astype(np.float32), np.float32([[1 / k, 0, 0], [0, 1 / k, 0]]),
                           (int(w), int(h)), flags=cv2.INTER_LINEAR | cv2.WARP_INVERSE_MAP, borderMode=cv2.BORDER_REPLICATE)
        soft = cv2.GaussianBlur(page, (0, 0), max(0.35 * page_px_mm / self.px, 0.3))
        out = cv2.remap(soft, m[..., 0], m[..., 1], cv2.INTER_LINEAR, borderValue=90).astype(np.float32)
        if blur:
            out = cv2.GaussianBlur(out, (0, 0), blur * self.px)
        if shade:
            yy, xx = np.mgrid[:h, :w]
            out *= 0.93 - shade * (0.6 * xx / w + 0.4 * yy / h)
        if noise:
            out += np.random.default_rng(seed).normal(0, noise, out.shape)
        out = out.clip(0, 255).astype(np.uint8)
        if jpeg:
            out = cv2.imdecode(cv2.imencode(".jpg", out, [cv2.IMWRITE_JPEG_QUALITY, jpeg])[1], cv2.IMREAD_GRAYSCALE)
        return out
