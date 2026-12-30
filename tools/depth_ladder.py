#!/usr/bin/env python3
"""The lowest rung of the depth ladder: a page flattened with no depth at all.

  tools/depth_ladder.py --captures DIR --out OUT --like GIVEN.json --result NODEPTH.json [--jobs 3]

What does depth buy, and at which job? Three ways to flatten the same captures from the same outline (the marked one,
so that finding the page is not what is compared):

  no depth   this tool: the photo's four marked corners warped to a rectangle (a plain perspective warp). The
             rectangle's shape comes from the corners and the camera's focal length, as a scanner app without depth
             has it. There is no size: millimetres are lent from the run named by --like, so that bends can be given
             in mm at all. What is the tool's own is `aspect_off_pct`, the shape of the rectangle against Letter on the
             test sheets.
  plane      tools/eval_loop.py --given-outline --no-net --variant "--max-panels 1": depth gives the plane's tilt and
             the true size; no fold, no curl.
  full       tools/eval_loop.py --given-outline: the surface as shipped.

The result is a result of the evaluation loop in form (the same scorers: points on sheets A and C, lines of print,
Tesseract against the dev transcripts), for tools/error_budget.py compare. GIVEN.json names the cases; none is looked
for on disk, and a held-out case is refused.

Evaluation only: FlattenKit is not run and never sees a mark. docs/ERROR_BUDGET.md, "What depth buys".
"""
import argparse, concurrent.futures as cf, json, math, os, shutil, sys, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import eval_loop as ev  # noqa: E402

MAX_PIXELS = 10_000_000


def clockwise(corners):
    """The four corners in order round the page, clockwise as the picture shows them (y down)."""
    area = sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(corners, corners[1:] + corners[:1]))
    return list(corners) if area > 0 else [corners[0]] + list(reversed(corners[1:]))


def aspect(corners, focal, centre):
    """Width over height of the rectangle whose corners (in order round it, from the top left) the camera saw at these
    pixels, from the focal length alone (Zhang and He, whiteboard scanning). None where the corners do not say:
    a rectangle seen square on leaves the sum undefined, and then the picture's own sides are the answer."""
    m = [((x - centre[0]) / focal, (y - centre[1]) / focal, 1.0) for x, y in corners]
    m1, m2, m4, m3 = m                                       # round the page: top left, top right, bottom right, bottom left

    def cross(a, b):
        return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])

    def dot(a, b):
        return sum(x * y for x, y in zip(a, b))
    d2, d3 = dot(cross(m2, m4), m3), dot(cross(m3, m4), m2)
    if abs(d2) < 1e-12 or abs(d3) < 1e-12:
        return None
    k2, k3 = dot(cross(m1, m4), m3) / d2, dot(cross(m1, m4), m2) / d3
    n2 = tuple(k2 * b - a for a, b in zip(m1, m2))
    n3 = tuple(k3 * b - a for a, b in zip(m1, m3))
    h = dot(n3, n3)
    return math.sqrt(dot(n2, n2) / h) if h > 1e-18 else None


def flatten(photo, corners, focal, centre):
    """(picture, width over height): the photo's quadrilateral warped to a rectangle."""
    import cv2, numpy as np
    c = clockwise(corners)
    side = [math.dist(c[i], c[(i + 1) % 4]) for i in range(4)]
    wide, high = max(side[0], side[2]), max(side[1], side[3])
    ratio = aspect(c, focal, centre) or wide / high
    area = min(wide * high, MAX_PIXELS)
    w, h = round(math.sqrt(area * ratio)), round(math.sqrt(area / ratio))
    H = cv2.getPerspectiveTransform(np.float32(c), np.float32([[0, 0], [w, 0], [w, h], [0, h]]))
    return cv2.warpPerspective(photo, H, (w, h), flags=cv2.INTER_CUBIC), ratio


def one(job):
    import cv2
    case, info, folder, like, a = job["case"], job["info"], job["folder"], job["like"], job["a"]
    rundir = os.path.join(a.out, "runs", "nodepth", case)
    saved = os.path.join(rundir, "result.json")
    if os.path.exists(saved) and not a.fresh:
        return json.load(open(saved))
    os.makedirs(rundir, exist_ok=True)
    row = {"case": case, **info, "flags": [], "document": like.get("document"), "page_found": True, "rung": "no depth"}
    flag = ev.marked_outline(a.captures, case)
    man = json.load(open(os.path.join(folder, "capture.json")))
    still = next((s for s in man["stills"] if s["index"] == man.get("evalStillIndex", 0)), man["stills"][0])
    photo = cv2.imread(os.path.join(folder, still["imageFile"]))
    if not flag or photo is None or not all(like.get("page_mm") or [None]):
        row["flags"].append("no-picture")
        json.dump(row, open(saved, "w"), indent=1)
        return row
    v = [float(x) for x in flag[1].split(",")]
    corners = [(v[i], v[i + 1]) for i in range(0, 8, 2)]
    k = photo.shape[1] / (still.get("intrinsicsReferenceWidth") or photo.shape[1])
    K = still["intrinsics"]
    picture, ratio = flatten(photo, corners, K[0] * k, (K[2] * k, K[5] * k))
    path = os.path.join(rundir, "flattened.ppm")
    cv2.imwrite(path, picture)
    long_mm, short_mm = max(like["page_mm"]), min(like["page_mm"])
    dpi = max(picture.shape[:2]) / (long_mm / 25.4)          # millimetres lent by the run with depth
    row.update({"dpi": round(dpi), "out_px": [picture.shape[1], picture.shape[0]], "aspect": round(max(ratio, 1 / ratio), 4)})
    if info["sheet"] in "ABCD":
        row["aspect_off_pct"] = round(100 * abs(row["aspect"] / (ev.LETTER[0] / ev.LETTER[1]) - 1), 2)
    t = time.time()
    if info["sheet"] in "AC":
        ev.score_geometry(row, path, dpi, info["sheet"], a.captures, rundir)
    else:
        truth = order = None
        if info["sheet"] == "B":
            truth = os.path.join(a.captures, "targets", "v2", "sheetB-text.txt")
            order = os.path.join(ev.REPO, "docs", "target", "v2", "sheetB-order.txt")
        elif info["sheet"] == "mail":
            truth = os.path.join(a.captures, "experiments", "ocr", "truth", case + ".txt")
        if truth and os.path.exists(truth) and shutil.which("tesseract"):
            ev.score_reading(row, path, truth, None, order)
        ev.score_lines(row, path, dpi, a.binary, rundir)
    row["wall_score"] = round(time.time() - t, 1)
    cv2.imwrite(os.path.join(rundir, "flattened.jpg"), picture, [cv2.IMWRITE_JPEG_QUALITY, 90])
    os.remove(path)
    json.dump(row, open(saved, "w"), indent=1)
    return row


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--captures", required=True)
    ap.add_argument("--out", required=True, help="the evaluation loop's --out: its unpacked captures and its build are used")
    ap.add_argument("--like", required=True, help="a result of eval_loop.py --given-outline: the cases, and the millimetres lent")
    ap.add_argument("--result", required=True)
    ap.add_argument("--jobs", type=int, default=3)
    ap.add_argument("--fresh", action="store_true")
    a = ap.parse_args()
    like = json.load(open(a.like))
    a.binary = os.path.join(a.out, "bin", like["meta"]["kit"], "flatscan-analyze")
    known = ev.manifest(a.captures)
    jobs = []
    for case, r in like["cases"].items():
        if known[case]["heldout"]:
            sys.exit(f"{case} is held out: not for this")
        folder = ev.prepare(a.captures, case, os.path.join(a.out, "cache-jpeg-best"))
        jobs.append(dict(case=case, info=known[case], folder=folder, like=r, a=a))
    rows = {}
    with cf.ThreadPoolExecutor(a.jobs) as ex:
        for i, row in enumerate(ex.map(one, jobs), 1):
            rows[row["case"]] = row
            print(f"\r{i}/{len(jobs)} cases", end="", flush=True)
    json.dump({"rung": "no depth", "like": os.path.basename(a.like), "cases": rows}, open(a.result, "w"), indent=1)
    print(f"\nresult: {a.result}")


if __name__ == "__main__":
    main()
