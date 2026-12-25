"""The evaluation loop's measures of a page as a picture: what the app says of it, how its
outline and its edges came out, and how the numbers are gathered by document.

Used by tools/eval_loop.py; tested on made-up input by tools/test_page_scores.py. docs/EVAL_LOOP.md
says what each number means. Evaluation only: these read marks and truth, which FlattenKit and the
app never do.
"""
import datetime, json, os, re, sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from outline_judge import RIGHT_OVERLAP, overlap  # noqa: E402  (the one overlap measure; also names "right")

# ---------------------------------------------------------------- outline against the marked page

def ring_area(ring):
    return abs(sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(ring, ring[1:] + ring[:1]))) / 2


def outline_scores(corners, size, truth):
    """The outline taken against the page marked by eye, both as four corners in the photo.

    `corners`: flatten.json's pageCorners, in pixels of a photo of `size` (width, height).
    Percentages: `overlap` (shared over covered by either), `bg` (share of the outline's area that
    is not page), `cut` (share of the page's area outside the outline). None when there is no
    outline or no marked page. Areas are the photo's, so a part of the page further from the
    phone counts for a little less than its size on paper."""
    marked = truth.get("corners") or []
    if truth.get("kind") == "none" or len(marked) != 4 or not corners or len(corners) != 4:
        return None
    sx, sy = size[0] / truth["width"], size[1] / truth["height"]
    marked = [[x * sx, y * sy] for x, y in marked]
    mine, page = ring_area(corners), ring_area(marked)
    if mine <= 0 or page <= 0:
        return None
    o = overlap(corners, marked)
    shared = o * (mine + page) / (1 + o)              # from o = shared / (mine + page - shared)
    return {"overlap": round(100 * o, 2), "bg": round(max(0.0, 100 * (1 - shared / mine)), 2),
            "cut": round(max(0.0, 100 * (1 - shared / page)), 2)}


# ---------------------------------------------------------------- the picture's edges

RAG_LOOK_MM = 15.0          # how far in from the border paper is looked for
RAG_STATION_MM = 1.0        # one reading of the edge per this length of border
RAG_DARKER = 45             # levels darker than the page's paper, in any colour, that are not paper
RAG_SEEN = 0.75             # a side is measured when paper is met on this share of its stations


def turned_back(spread, quarters):
    """A spread's cut as it lies in the picture before `quarters` quarter turns clockwise (SpreadReport.turnedClockwise,
    undone)."""
    s = dict(spread)
    for _ in range(quarters % 4):
        a, b = s["gutter"]
        s["gutter"] = [b, a] if s.get("axis", "x") == "y" else [s["extent"] - a, s["extent"] - b]
        s["axis"] = "x" if s.get("axis", "x") == "y" else "y"
    return s


GUTTER_TOL_MM = 2.4         # a photo mark that gives no tol_mm: 0.6 % of a typical dev spread (docs/EVAL_LOOP.md)


MARK_PIXELS = 3.0           # how well a place on the crease can be marked on a photo 4032 pixels wide (0.4 mm of flat page)


def off_the_cut(cut, mark):
    """How far a place in the photo lies from a spread's cut, in millimetres on the page, straight across the
    cut; positive towards the second page. `cut`: cut-in-photo.json, which gives the photo's place of a grid on the
    page round the cut. For every twentieth of a millimetre across, the line that runs along the cut at that distance is
    drawn in the photo (past the grid's ends its last pieces are carried on), and the mark lies where that line passes
    through it. Where paper curls over the gutter, one place in the photo is several on the page, and just past the
    curl's edge it is another altogether: every distance at which the line comes nearest and within `MARK_PIXELS`
    counts, and the one closest to the cut is taken. None where no line comes so near."""
    places, across = np.asarray(cut["places"], float), np.asarray(cut["acrossMM"], float)
    fine = np.linspace(across[0], across[-1], int(round((across[-1] - across[0]) * 20)) + 1)
    k = np.clip(np.searchsorted(across, fine, side="right") - 1, 0, len(across) - 2)
    share = ((fine - across[k]) / (across[k + 1] - across[k]))[None, :, None]
    lines = places[:, k] * (1 - share) + places[:, k + 1] * share                   # row, distance across, x and y
    start, run = lines[:-1], lines[1:] - lines[:-1]
    to_mark = np.asarray(mark, float) - start
    t = (to_mark * run).sum(axis=2) / np.maximum((run ** 2).sum(axis=2), 1e-12)
    low, high = np.zeros((len(t), 1)), np.ones((len(t), 1))
    low[0], high[-1] = -np.inf, np.inf
    miss = to_mark - np.clip(t, low, high)[..., None] * run
    near = np.concatenate([[np.inf], np.hypot(miss[..., 0], miss[..., 1]).min(axis=0), [np.inf]])
    at = fine[(near[1:-1] <= near[:-2]) & (near[1:-1] <= near[2:]) & (near[1:-1] <= MARK_PIXELS * cut["width"] / 4032)]
    return float(at[np.abs(at).argmin()]) if len(at) else None


def photo_gutter_scores(spread, truth, cut):
    """As `gutter_scores`, for a mark made on the photo: `points`, two places on the crease in pixels of the
    untouched photo, and `tol_mm`. Each is set against the cut there, in millimetres on the page; "ends" gives
    both misses, "off" the larger (left out where a mark cannot be placed beside the cut: a miss). None where the
    cut was not taken back to this photo."""
    tol = truth.get("tol_mm", GUTTER_TOL_MM)
    if not spread or not spread.get("split"):
        return {"cut": False, "tol": tol, "unit": "mm", "right": False}
    if not cut or cut.get("photo") != truth.get("photo"):
        return None
    sx, sy = cut["width"] / truth["width"], cut["height"] / truth["height"]
    a, b = ([x * sx, y * sy] for x, y in truth["points"])
    # Cut along the other axis: the two lines are nearer to square than to parallel.
    middle = cut["acrossMM"].index(0)
    (x0, y0), (x1, y1) = cut["places"][0][middle], cut["places"][-1][middle]
    ux, uy, vx, vy = x1 - x0, y1 - y0, b[0] - a[0], b[1] - a[1]
    if abs(ux * vx + uy * vy) < abs(ux * vy - uy * vx):
        return {"cut": False, "tol": tol, "unit": "mm", "right": False}
    ends = [off_the_cut(cut, p) for p in (a, b)]
    if None in ends:
        return {"cut": True, "tol": tol, "unit": "mm", "right": False}      # too far from the cut to be measured
    off = max(abs(e) for e in ends)
    return {"cut": True, "off": round(off, 2), "ends": [round(e, 2) for e in ends], "tol": tol, "unit": "mm", "right": off <= tol + 1e-9}


def gutter_scores(spread, truth, stood=0, cut=None):
    """A spread's cut against the gutter marked by eye. `truth`: the case's gutter_truth.json. A mark made on the
    photo (`points`) is scored in millimetres on the page through `cut`, the run's cut-in-photo.json; where the
    build wrote none (a kit from before it), the percent mark kept under "previous" is scored, or nothing.
    A mark in percent of one build's picture is scored by `percent_gutter_scores`."""
    if truth and truth.get("points"):
        g = photo_gutter_scores(spread, truth, cut)
        return g if g is not None else percent_gutter_scores(spread, truth.get("previous"), stood)
    return percent_gutter_scores(spread, truth, stood)


def percent_gutter_scores(spread, truth, stood=0):
    """The older mark, in percent of a picture. `spread`: flatten.json's "spread" (axis, gutter at the
    picture's two ends in pixels, extent); `truth`: the case's gutter_truth.json, in percent of the picture's width
    at the top and bottom rows (top_pct, bottom_pct), or for a spread that lies sideways (axis "y") of its height
    at the left and right columns (left_pct, right_pct). `stood`: the quarter turns clockwise the scored picture was
    saved at, from the photo as the sensor has it. The mark was made on a picture saved at `truth["turns"]` of them;
    a mark that does not say (all of them before scorer 11) was made on the unturned picture, unless only the
    picture as saved has its axis. Gives {"off": the larger miss in percent, "tol",
    "right", "cut"}; "cut" False (and no "off") where the marked spread was not cut, or was cut along the other axis.
    None where there is no mark. The mark was made on one build's picture: where the outline moved, so did the
    percent, by up to the share of the picture the outline moved by."""
    if not truth:
        return None
    axis = truth.get("axis", "x")
    ends = [truth.get(k) for k in (("left_pct", "right_pct") if axis == "y" else ("top_pct", "bottom_pct"))]
    if any(e is None for e in ends):
        return None
    tol = truth.get("tol_pct", 0.6)
    if not spread or not spread.get("split") or not spread.get("extent"):
        return {"cut": False, "tol": tol, "right": False}
    as_marked = turned_back(spread, stood - truth.get("turns", 0))
    if "turns" not in truth and as_marked.get("axis", "x") != axis:
        as_marked = spread
    if as_marked.get("axis", "x") != axis:
        return {"cut": False, "tol": tol, "right": False}
    off = max(abs(100 * g / spread["extent"] - e) for g, e in zip(as_marked["gutter"], ends))
    return {"cut": True, "off": round(off, 2), "tol": tol, "right": off <= tol + 1e-9}


def paper_starts(strip, fill, paper, station, look):
    """`strip`: the picture turned so that the side runs along axis 1 and its border is row 0. For
    each station, the first row at which most of the station is paper: neither the flat colour
    painted outside the page nor something darker. NaN where there is none within `look` rows."""
    s = strip[:look].astype(np.int16)
    n = s.shape[1] // station
    s = s[:, :n * station]
    blank = (np.abs(s - fill).max(axis=2) <= 0) if fill is not None else np.zeros(s.shape[:2], bool)
    other = (paper - s).max(axis=2) > RAG_DARKER
    is_paper = (~blank & ~other).reshape(s.shape[0], n, station).mean(axis=2) > 0.5
    first = is_paper.argmax(axis=0).astype(float)
    first[~is_paper.any(axis=0)] = np.nan
    return first


def raggedness(picture, dpi):
    """How far the page's edge, as the finished picture shows it, strays from a straight line, mm.

    For each side: where paper starts at every millimetre along it, a straight line through those
    places (least squares), and the RMS distance from the line. `rag` is the worst side's, `sides`
    all four (top, bottom, left, right), None for a side with no paper to follow (a photo or a cover
    printed to its edge, or table all along it)."""
    a = np.asarray(picture)
    mm = dpi / 25.4
    station, look = max(2, round(RAG_STATION_MM * mm)), max(4, round(RAG_LOOK_MM * mm))
    h, w = a.shape[:2]
    if min(h, w) < 4 * look // 2:
        return {"rag": None, "sides": [None] * 4}
    # What was painted outside the page is one exact colour; it is the ring's commonest colour, if
    # any part of the ring was painted at all.
    ring = np.concatenate([a[0], a[-1], a[:, 0], a[:, -1]]).astype(np.int64)
    codes, counts = np.unique(ring[:, 0] << 16 | ring[:, 1] << 8 | ring[:, 2], return_counts=True)
    c = int(codes[counts.argmax()])
    fill = np.array([c >> 16, c >> 8 & 255, c & 255], np.int16) if counts.max() >= 0.02 * len(ring) else None
    # The paper's colour: the bright end of the middle of the page.
    middle = a[h // 10:h - h // 10:7, w // 10:w - w // 10:7].reshape(-1, 3)
    paper = np.percentile(middle, 75, axis=0).astype(np.int16)
    sides = []
    for strip in (a, a[::-1], a.transpose(1, 0, 2), a[:, ::-1].transpose(1, 0, 2)):
        y = paper_starts(strip, fill, paper, station, look) / mm
        # The first and last few millimetres belong to the sides next to this one.
        y = y[3:-3]
        seen = ~np.isnan(y)
        if len(y) < 10 or seen.mean() < RAG_SEEN:
            sides.append(None)
            continue
        x = np.arange(len(y))[seen]
        left = y[seen] - np.polyval(np.polyfit(x, y[seen], 1), x)
        sides.append(round(float(np.sqrt((left ** 2).mean())), 2))
    have = [s for s in sides if s is not None]
    return {"rag": max(have) if have else None, "sides": sides}


def outer_raggedness(pages, dpi, axis="x"):
    """The same for the two pages cut from a spread, the pictures the person gets: how far each page's own outer
    side strays, mm. `pages`: the first and the second; `axis` as in flatten.json's "spread" ("x": side by side).
    `prag` is the worse of the two, `sides` both. The gutter's side is not read: it is a cut, not an edge."""
    outer = (2, 3) if axis == "x" else (0, 1)
    sides = [raggedness(p, dpi)["sides"][k] for p, k in zip(pages, outer)]
    have = [s for s in sides if s is not None]
    return {"prag": max(have) if have else None, "sides": sides}


# (A change to `raggedness` must come with a new SCORER in eval_loop.py: its number is kept with
# the cached run. Everything below is worked out afresh for every table.)

# ---------------------------------------------------------------- what the app says, against the eye

def eye_mark(folder):
    """A case's by-eye mark: {"mark": good|look|poor|unsure, "tags": [...]}; None when not made."""
    path = os.path.join(folder, "eye_mark.json")
    if not os.path.exists(path):
        return None
    d = json.load(open(path, encoding="utf-8"))
    return {"mark": d.get("mark"), "tags": d.get("tags") or []}


def outcome(verdict, eye):
    """hit (doubted, and the eye doubts too), false alarm, miss, quiet (good by both), or None when
    either is missing or the eye was unsure."""
    if verdict not in ("good", "check", "retake") or eye not in ("good", "look", "poor"):
        return None
    if verdict == "good":
        return "quiet" if eye == "good" else "miss"
    return "false alarm" if eye == "good" else "hit"


OUTCOMES = ("hit", "false alarm", "miss", "quiet")


def verdict_counts(rows):
    out = {k: 0 for k in ("good", "check", "retake") + OUTCOMES}
    for r in rows:
        if r.get("app") in out:
            out[r["app"]] += 1
        o = outcome(r.get("app"), r.get("eye"))
        if o:
            out[o] += 1
    return out


def warning_kind(text):
    """A warning with its numbers taken out, so that the same warning counts as one."""
    return re.sub(r"\d+(?:\.\d+)?", "#", text)


def warning_counts(rows):
    """For each warning the app shows: on how many cases, and how many of those the eye doubts or
    calls good. `decided` counts the cases whose verdict was made from it. Commonest first."""
    out = {}
    for r in rows:
        heading = r.get("app_heading")
        kinds = {warning_kind(w): False for w in r.get("app_warnings") or []}
        if heading:
            kinds[warning_kind(heading)] = True
        elif r.get("app") in ("check", "retake"):     # a reason that is not one of the warnings listed
            kinds["(" + warning_kind(r.get("app_reason") or "no reason") + ")"] = True
        for w, decided in kinds.items():
            c = out.setdefault(w, {"shown": 0, "decided": 0, "eye doubts": 0, "eye good": 0})
            c["shown"] += 1
            c["decided"] += decided
            if r.get("eye") in ("look", "poor"):
                c["eye doubts"] += 1
            elif r.get("eye") == "good":
                c["eye good"] += 1
    return dict(sorted(out.items(), key=lambda kv: (-kv[1]["shown"], kv[0])))


ROLES = ("retake", "check", "told")


def term_counts(rows):
    """For each evidence term the verdict is made from (FlattenKit's PageEvidence.swift): what it does
    to the mark, on how many cases it was found, and how the eye judged those. Terms that mark first.
    Rows written before the terms existed have none."""
    out = {}
    for r in rows:
        for t in r.get("app_terms") or []:
            c = out.setdefault((t["name"], t["role"]), {"found": 0, "eye doubts": 0, "eye good": 0})
            c["found"] += 1
            if r.get("eye") in ("look", "poor"):
                c["eye doubts"] += 1
            elif r.get("eye") == "good":
                c["eye good"] += 1
    order = lambda kv: (ROLES.index(kv[0][1]) if kv[0][1] in ROLES else len(ROLES), -kv[1]["found"], kv[0][0])
    return dict(sorted(out.items(), key=order))


# ---------------------------------------------------------------- by document

SAME_SHEET_GAP_S = 90                  # two scans of loose paper of one kind this close in time are proposed as one sheet
LOOSE = ("mail-", "receipts", "handwriting")


def propose_documents(cases):
    """{case: document id}, from the capture times in the case names and the kinds only.

    A test sheet scanned again in one condition is one document. Loose paper (mail, receipts,
    handwriting) scanned again within SAME_SHEET_GAP_S of the scan before is taken for the same
    sheet: a guess, to be checked by someone who may look. Books, booklets, cards and objects are
    turned or changed between scans, so each scan is its own."""
    out, last, count = {}, {}, {}
    for c in sorted(cases, key=lambda c: c[-15:]):
        kind, sheet = cases[c]["group"], cases[c]["sheet"]
        if sheet != "mail":
            out[c] = f"{kind}-{sheet}"
            continue
        t = datetime.datetime.strptime(c[-15:], "%Y%m%d-%H%M%S")
        again = kind.startswith(LOOSE) and kind in last and (t - last[kind]).total_seconds() <= SAME_SHEET_GAP_S
        if not again:
            count[kind] = count.get(kind, 0) + 1
        last[kind] = t
        out[c] = f"{kind}-{count[kind]}"
    return out


def means(rows, name):
    """(mean over captures, mean over documents, captures, documents): a document counts once, by
    the mean of its captures. None when no row has the number."""
    have = [r for r in rows if r.get(name) is not None]
    if not have:
        return None
    docs = {}
    for r in have:
        docs.setdefault(r.get("document") or r["case"], []).append(r[name])
    return (sum(r[name] for r in have) / len(have),
            sum(sum(v) / len(v) for v in docs.values()) / len(docs), len(have), len(docs))


# ---------------------------------------------------------------- the report under the table

def median(values):
    v = sorted(values)
    return (v[(len(v) - 1) // 2] + v[len(v) // 2]) / 2 if v else None


def two_scores(rows):
    """The two lines that head the table, one for each use of the scanner. Not added up."""
    def part(name, words, digits=1, unit=" %"):
        m = means(rows, name)
        if not m:
            return []
        by_doc = f" ({m[1]:.{digits}f} by document)" if m[3] < m[2] else ""
        return [f"{words} {m[0]:.{digits}f}{unit}{by_doc}"]

    def mid(name, words, digits=1, unit=" %"):
        v = [r[name] for r in rows if r.get(name) is not None]
        return [f"{words} median {median(v):.{digits}f}, worst {max(v):.{digits}f}{unit}"] if v else []

    text = (part("cer", "characters misread") + part("pcer", "misread, halves read too") + part("key", "numbers read") + part("ocer", "out of order")
            + part("vcer", "app reader misread") + part("vkey", "app reader numbers read") + part("vocer", "app reader out of order"))
    n = max(sum(r.get("cer") is not None for r in rows), sum(r.get("vcer") is not None for r in rows))
    image = []
    over = [r["ovl"] for r in rows if r.get("ovl") is not None]
    marked = sum(1 for r in rows if r.get("marked_page"))
    if marked:
        image.append(f"outline right on {sum(v >= 100 * RIGHT_OVERLAP for v in over)} of {marked}")
    gut = [r["gutter_mark"] for r in rows if r.get("gutter_mark")]
    if gut:
        far = [g["off"] for g in gut if g.get("unit") == "mm" and "off" in g]
        older = sum(g.get("unit") != "mm" for g in gut)
        image.append(f"spreads cut within the mark's tolerance {sum(g['right'] for g in gut)} of {len(gut)} marked gutters"
                     + (f" (off by median {median(far):.1f}, worst {max(far):.1f} mm)" if far else "")
                     + (f" ({older} by the older mark, in percent)" if 0 < older < len(gut) else ""))
    image += mid("bg", "background kept") + mid("cut", "content cut") + mid("rag", "edges ragged", 2, " mm") + mid("prag", "a book's pages' outer edges ragged", 2, " mm")
    eyes = [r["eye"] for r in rows if r.get("eye") in ("good", "look", "poor")]
    if eyes:
        image.append(f"by eye {eyes.count('good')} good, {eyes.count('look')} look, {eyes.count('poor')} poor")
    return ["text:  " + ("; ".join(text) + f" ({n} pages with a reference)" if text else "nothing read"),
            "image: " + ("; ".join(image) + f" ({len(rows)} pages)" if image else "nothing scored")]


def worst(rows, name, digits=1, n=5):
    have = sorted((r for r in rows if r.get(name) is not None), key=lambda r: (-r[name], r["case"]))[:n]
    return ", ".join(f"{r['case'][-6:]} {r[name]:.{digits}f}" for r in have)


BY_DOCUMENT = (("cer", 1), ("pcer", 1), ("key", 1), ("vcer", 1), ("vkey", 1), ("ovl", 1), ("bg", 1), ("cut", 1), ("rag", 2), ("prag", 2),
               ("sim", 2), ("bend", 2), ("sec", 1))


def report(rows, groups):
    """The sections under the table: verdict, outline and edges, time, by document."""
    rows = list(rows)
    kinds = [(g, [r for r in rows if r["group"] == g]) for g in groups]
    kinds = [(g, r) for g, r in kinds if r]
    every = kinds + [("all", rows)]
    lines = []

    if any(r.get("app") for r in rows):
        seen = any(outcome(r.get("app"), r.get("eye")) for r in rows)
        lines += ["", "THE APP'S VERDICT" + (", against the marks made by eye" if seen else " (no marks by eye to set it against)"),
                  f"  {'kind':<16}{'good':>6}{'check':>7}{'retake':>8}" + ("".join(f"{o:>13}" for o in OUTCOMES) if seen else "")]
        for g, rs in every:
            c = verdict_counts(rs)
            lines.append(f"  {g:<16}{c['good']:>6}{c['check']:>7}{c['retake']:>8}" + ("".join(f"{c[o]:>13}" for o in OUTCOMES) if seen else ""))
        left = sum(1 for r in rows if r.get("eye") == "unsure")
        none = sum(1 for r in rows if r.get("app") and r.get("eye") is None)
        if seen and (left or none):
            lines.append(f"  not scored: {left} the eye was unsure of, {none} with no mark")
        t = term_counts(rows)
        if t:
            lines += ["", "  by evidence term (retake and check mark the page; told is listed in Details only):",
                      f"  {'does':>7}{'found':>7}" + (f"{'eye doubts':>12}{'eye good':>10}" if seen else "") + "  term"]
            lines += [f"  {role:>7}{c['found']:>7}" + (f"{c['eye doubts']:>12}{c['eye good']:>10}" if seen else "") + f"  {name}"
                      for (name, role), c in t.items()]
        w = warning_counts(rows)
        if w:
            lines += ["", "  by sentence shown in Details (numbers as #; in brackets, a reason with no sentence of its own):",
                      f"  {'shown':>7}{'decided':>9}" + (f"{'eye doubts':>12}{'eye good':>10}" if seen else "") + "  warning"]
            lines += [f"  {c['shown']:>7}{c['decided']:>9}" + (f"{c['eye doubts']:>12}{c['eye good']:>10}" if seen else "") + f"  {t}"
                      for t, c in w.items()]

    if any(r.get("bg") is not None or r.get("rag") is not None for r in rows):
        lines += ["", "OUTLINE AND EDGES", f"  {'kind':<16}{'marked':>7}{'outline':>9}{'overlap':>9}{'bg med':>8}{'bg max':>8}{'cut med':>9}{'cut max':>9}{'rag med':>9}{'rag max':>9}"]
        for g, rs in every:
            col = lambda k: [r[k] for r in rs if r.get(k) is not None]
            cell = lambda v, w, d=1: f"{'' if v is None else format(v, f'.{d}f'):>{w}}"
            lines.append(f"  {g:<16}{sum(1 for r in rs if r.get('marked_page')):>7}{len(col('ovl')):>9}{cell(median(col('ovl')), 9)}"
                         + cell(median(col("bg")), 8) + cell(max(col("bg"), default=None), 8)
                         + cell(median(col("cut")), 9) + cell(max(col("cut"), default=None), 9)
                         + cell(median(col("rag")), 9, 2) + cell(max(col("rag"), default=None), 9, 2))
        lines += [f"  worst background kept, %: {worst(rows, 'bg')}", f"  worst content cut, %:     {worst(rows, 'cut')}",
                  f"  worst raggedness, mm:     {worst(rows, 'rag', 2)}"]
        lost = [r["case"][-6:] for r in rows if r.get("marked_page") and r.get("ovl") is None]
        if lost:
            lines.append(f"  no outline to compare ({len(lost)}, in no median above): {' '.join(lost)}")

    if any(r.get("sec") is not None for r in rows):
        lines += ["", "TIME TO FLATTEN, seconds (here; the phone's own beside it, by whatever build made that scan)",
                  f"  {'kind':<16}{'median':>8}{'max':>8}{'phone median':>14}{'phone max':>11}{'phone cases':>13}"]
        for g, rs in every:
            s = [r["sec"] for r in rs if r.get("sec") is not None]
            p = [r["phone"] for r in rs if r.get("phone") is not None]
            lines.append(f"  {g:<16}" + (f"{median(s):>8.1f}{max(s):>8.1f}" if s else " " * 16)
                         + (f"{median(p):>14.1f}{max(p):>11.1f}" if p else " " * 25) + f"{len(p):>13}")

    grouped = [(g, rs) for g, rs in every if len({r.get("document") or r["case"] for r in rs}) < len(rs)]
    if grouped:
        shown = [(k, d) for k, d in BY_DOCUMENT if any(r.get(k) is not None for r in rows)]
        lines += ["", "BY DOCUMENT (mean over captures > mean over documents; kinds where a document was scanned more than once)",
                  f"  {'kind':<16}{'captures':>9}{'documents':>11}" + "".join(f"{k:>14}" for k, _ in shown)]
        for g, rs in grouped:
            cells = ""
            for k, d in shown:
                m = means(rs, k)
                cells += f"{'' if m is None else f'{m[0]:.{d}f} > {m[1]:.{d}f}':>14}"
            lines.append(f"  {g:<16}{len(rs):>9}{len({r.get('document') or r['case'] for r in rs}):>11}{cells}")
    return lines
