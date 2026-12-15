"""Measure the untouched pages and each variant at the same places. Writes numbers.json."""
import sys, json, os, cv2, numpy as np
from lib import *

variants = sys.argv[1:]
res = {}
for p in range(14):
    orig = load(p); m = page_mask(orig)
    pl = d_places(p) if SHEET[p] == "D" else None
    bare, c = paper_cells(orig, m, pl["exclude"] if pl else ())
    for v in ["orig"] + variants:
        im = orig if v == "orig" else cv2.imread("out/%s/p-%03d.png" % (v, p))
        r = evenness(im, bare, c)
        if pl:
            d, st = stroke_depth(im)
            r["faint"] = {("%.2f" % s["ink"]): line_contrast(d, st, s["quads"], im.shape) for s in pl["faint"]}
            r["ongrey"] = {("%.1f" % s["ground"]): dict(line_contrast(d, st, s["quads"], im.shape),
                           ground=float(np.median(lum(im)[quad_mask(im.shape, s["bare"])]))) for s in pl["ongrey"]}
            r["wedge"] = wedge_levels(im, pl)
            r["ramp"] = ramp_levels(im, pl)
        res.setdefault(v, {})[p] = r
json.dump(res, open("numbers.json", "w"), indent=1)

def row(v, p):
    r = res[v][p]
    return "%-9s p-%03d %s%s  paper %3.0f/%3.0f/%3.0f  clipped %4.1f%%  tint %4.1f%%" % (
        v, p, SHEET[p], "c" if p in CRUMPLED else " ", r["p5"], r["p50"], r["p95"], 100 * r["clipped"], 100 * r["tint"])
for p in range(14):
    for v in ["orig"] + variants: print(row(v, p))
for p in (3, 12, 13):
    print("p-%03d faint lines: depth %% (10th-percentile window) wiped%%, by ink" % p)
    for v in ["orig"] + variants:
        f = res[v][p]["faint"]
        print("  %-9s" % v + " ".join("%s:%4.1f(%4.1f)%3.0f" % (k[1:], 100 * x["depth"], 100 * x["low"], 100 * x["wiped"]) for k, x in f.items()))
    for v in ["orig"] + variants:
        w = res[v][p]["wedge"]; d = -np.diff(w)
        print("  %-9s wedge %s  out of order %d  least step %.0f" % (v, " ".join("%3.0f" % x for x in w), int((d <= 0).sum()), d.min()))
    for v in ["orig"] + variants:
        w = res[v][p]["ramp"]; d = -np.diff(w)
        print("  %-9s ramp %s  rises %d" % (v, " ".join("%3.0f" % x for x in w), int((d < -3).sum())))
    for v in ["orig"] + variants:
        g = res[v][p]["ongrey"]
        print("  %-9s on grey: " % v + "  ".join("ground %s level %3.0f text depth %4.1f%%" % (k, x["ground"], 100 * x["depth"]) for k, x in g.items()))
