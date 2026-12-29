#!/usr/bin/env python3
"""The six drawn pages, scored and held to limits (docs/EVAL_LOOP.md, "Drawn pages").

  cd Packages/FlattenKit && FLATSCAN_DRAWN=DIR swift test -c release -Xswiftc -enable-testing --filter DrawnPagesTests
  python3 tools/drawn_scores.py DIR [--out drawn.json]

The kit's test draws each page and flattens it as the app does; DIR then has a folder for each, with the pictures,
their numbers and truth.json: where the page, its gutter and its print truly are. The yardsticks are the evaluation's
own. Prints a table, and fails if a page is missing or outside a limit. No private data is involved.

This guards the main path: that the fold fit, the light step, the cut and the mark still do their work. It is no
stand-in for real paper, and a page inside the limits says nothing of how good real scans are."""
import argparse, json, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
sys.path.insert(0, HERE)

# The limits. Beside each: the worst of the scenes it holds for, as CI draws them; the worst over nine drawings with other
# noise and another shake of the hand (`seed` in DrawnPagesTests.swift); and the margin from that to the limit, so that a
# harmless change does not trip it. Whoever moves a limit says why in the pull request.
# Curved paper is held apart: its outline has four corners for bent sides, and its sides are measured along the curve.
CURVED = ("curled", "book")
#   the outline's overlap with the true page, %                                          now     of nine  margin
OUTLINE_LEAST_LEVEL = 98.0                                                           # 99.1  98.8     0.8
OUTLINE_LEAST_CURVED = 96.0                                                          # 97.4  97.4     1.4
#   the page's sides against the drawn sheet's, before it is made a paper size, mm
SIZE_OFF_MOST_LEVEL = 3.0                                                            #  0.3   2.0      1.0
SIZE_OFF_MOST_CURVED = 4.5                                                           #  3.1   3.1      1.4
#   the furthest a long printed rule lies from straight, mm (tools/straight_rule.py)
RULE_BOW_MOST = 1.5                                                                  # 0.88  1.14     0.36
#   the share of the long rules drawn that is found again: one broken at a fold or a step is not
RULES_FOUND_LEAST = 0.6                                                              #  1.0    1.0      0.4
#   the share of the page more than 4 % lighter or darker than its paper, % (tools/shade_added.py)
UNEVEN_MOST = 7.0                                                                    #  4.4   5.0      2.0
#   the cut's distance from the true gutter, mm
GUTTER_OFF_MOST = 1.0                                                                # 0.05  0.1      0.9
#   the app's mark
MARKS = {"flat": "good", "folded": "good", "curled": "good", "book": "good", "uneven-light": "good", "off-the-edge": "retake"}
SCENES = tuple(MARKS)


def unevenness(picture, dpi):
    """Share of the page's cells (4 mm) whose paper is lighter or darker than the page's by more than SHADE, %. Left out:
    what was painted outside the page, and the outermost cells, which the page's edge runs through."""
    import numpy as np
    import shade_added
    level, _, painted = shade_added.light_grid(picture, dpi)
    level, seen = level[1:-1, 1:-1], ~painted[1:-1, 1:-1]
    if not seen.any():
        return 100.0
    level = level[seen]
    return round(100 * float((np.abs(level / np.median(level) - 1) > shade_added.SHADE).mean()), 1)


def measure(folder):
    """The figures of one scene's folder. A figure is None where there was nothing to measure."""
    import numpy as np
    from PIL import Image
    import page_scores, straight_rule

    def read(name):
        path = os.path.join(folder, name)
        if not os.path.exists(path):
            return None
        with open(path) as f:
            return json.load(f)
    truth, said = read("truth.json"), read("flatten.json")
    outline = page_scores.outline_scores(said.get("pageCorners"), (truth["width"], truth["height"]), truth)
    sides = [said.get("pageWidthMM"), said.get("pageHeightMM")]
    pages = [p for i in (1, 2) if os.path.exists(p := os.path.join(folder, f"flattened-page{i}.ppm"))] or [os.path.join(folder, "flattened.ppm")]
    bows = []
    for p in pages:
        grey = np.array(Image.open(p).convert("L"))
        for side in ("left", "top"):               # the rules across the page, then those down it
            bows += [r["bow"] for r in straight_rule.page_rules(grey, 25.4 / said["dpi"], side)["rules"]]
    out = {"outline": outline and outline["overlap"],
           "size_off": None if None in sides else round(max(abs(a - b) for a, b in zip(sides, truth["sizeMM"])), 1),
           "rule_bow": max(bows, default=None), "rules": len(bows), "rules_drawn": truth["rulesDrawn"],
           "uneven": max(unevenness(p, said["dpi"]) for p in pages), "mark": truth["verdict"], "gutter_off": None,
           "has_gutter": bool(truth.get("points"))}
    if out["has_gutter"]:
        cut = page_scores.gutter_scores(said.get("spread"), truth, cut=read("cut-in-photo.json"))
        out["gutter_off"] = cut and cut.get("off")
    return out


def outside(name, f):
    """What of a scene's figures is outside its limits, in words."""
    curved = name in CURVED
    out = []

    def hold(what, value, limit, unit, least=False):
        if value is None:
            out.append(f"{what.removesuffix(' off by')} not measured")
        elif value < limit if least else value > limit:
            out.append(f"{what} {value:g}{unit}, at {'least' if least else 'most'} {limit:g}")
    hold("outline", f["outline"], OUTLINE_LEAST_CURVED if curved else OUTLINE_LEAST_LEVEL, " %", least=True)
    hold("size off by", f["size_off"], SIZE_OFF_MOST_CURVED if curved else SIZE_OFF_MOST_LEVEL, " mm")
    hold("printed rule bent", f["rule_bow"], RULE_BOW_MOST, " mm")
    if f["rules"] < RULES_FOUND_LEAST * f["rules_drawn"]:
        out.append(f"{f['rules']} of {f['rules_drawn']} long rules found")
    hold("uneven paper", f["uneven"], UNEVEN_MOST, " %")
    if f["has_gutter"] and f["gutter_off"] is None:
        out.append("not cut at its gutter")
    elif f["has_gutter"]:
        hold("gutter off by", f["gutter_off"], GUTTER_OFF_MOST, " mm")
    if f["mark"] != MARKS[name]:
        out.append(f"marked {f['mark']}, not {MARKS[name]}")
    return out


def score(folder):
    """{scene: its figures and "outside"}; a scene that left no result is outside."""
    out = {}
    for name in SCENES:
        at = os.path.join(folder, name)
        if not os.path.exists(os.path.join(at, "truth.json")):       # written last
            out[name] = {"outside": ["no result"]}
            continue
        figures = measure(at)
        out[name] = {**figures, "outside": outside(name, figures)}
    return out


def table(scenes):
    def cell(v, unit=""):
        return "-" if v is None else f"{v:g}{unit}"
    lines = ["| Drawn page | Outline | Size off | Worst rule | Uneven | Gutter off | Mark | |", "|---|---|---|---|---|---|---|---|"]
    for name, f in scenes.items():
        lines.append(f"| {name} | {cell(f.get('outline'), ' %')} | {cell(f.get('size_off'), ' mm')} | {cell(f.get('rule_bow'), ' mm')} | "
                     f"{cell(f.get('uneven'), ' %')} | {cell(f.get('gutter_off'), ' mm')} | {f.get('mark', '-')} | "
                     + ("**outside:** " + "; ".join(f["outside"]) if f["outside"] else "within limits") + " |")
    return "\n".join(lines)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("folder")
    ap.add_argument("--out", metavar="FILE", help="the figures as JSON, for tools/release_report.py")
    a = ap.parse_args()
    scenes = score(a.folder)
    print(table(scenes))
    if a.out:
        import eval_loop
        with open(a.out, "w") as f:
            json.dump({"kit": eval_loop.kit_hash(REPO), "scenes": scenes}, f, indent=1)
    return 1 if any(f["outside"] for f in scenes.values()) else 0


if __name__ == "__main__":
    sys.exit(main())
