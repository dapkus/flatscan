"""Reading score of pages of sheets B and D, with tools/read_score.py's reader and measures:
five readings each, at 1.0x down to 0.8x. Also the faint-ink lines of sheet D one by one.
usage: ocr.py variant [variant ...]   ('orig' is the untouched pages)   -> ocr/<variant>.json
"""
import sys, os, json, re
from lib import PAGES, REPO
sys.path.insert(0, os.path.join(REPO, "tools"))
import numpy as np
from PIL import Image
import read_score as rs

PAGES = {1: "B", 6: "B", 3: "D", 12: "D", 13: "D"}
if os.environ.get("ONLY"): PAGES = {p: s for p, s in PAGES.items() if str(p) in os.environ["ONLY"].split(",")}
def truth(sheet):
    return [rs.ns(l) for l in open(os.path.join(REPO, "docs/target/v2/sheet%s-text.txt" % sheet)) if rs.ns(l) and not l.startswith("#")]
FAINT = ["1.00", "0.70", "0.50", "0.35", "0.25", "0.15", "0.10"]
def faint_lines():
    t = open(os.path.join(REPO, "docs/target/v2/sheetD-text.txt")).read().split("## faint-ink")[1].split("##")[0]
    return [rs.ns(l) for l in t.splitlines() if rs.ns(l)]

N = int(os.environ.get("READINGS", "5"))
OUT = "ocr" if N == 5 else "ocr%d" % N
os.makedirs(OUT, exist_ok=True)
for v in sys.argv[1:]:
    out = {}
    for p, sheet in PAGES.items():
        path = os.path.join(PAGES, "p-%03d.jpg" % p) if v == "orig" else "out/%s/p-%03d.png" % (v, p)
        image = Image.open(path).convert("RGB")
        t = truth(sheet); reads = []; faint = []
        for i in range(N):
            f = 1.0 - 0.2 * i / (N - 1)
            im = image if f == 1.0 else image.resize((round(image.width * f), round(image.height * f)), Image.LANCZOS)
            words = rs.tesseract(im)
            reads.append(rs.score(words, t))
            if sheet == "D":
                hay = " ".join(w for w, _, _ in words)
                faint.append([100 * rs.semi_global(l, hay) / len(l) for l in faint_lines()])
        row = {k: [r[k] for r in reads] for k in ("cer", "key", "good", "conf")}
        if faint: row["faint"] = np.array(faint).T.tolist()
        out[p] = row
        print(v, p, sheet, "cer %.2f ± %.2f  key %.0f  good %.0f" % (np.mean(row["cer"]), np.std(row["cer"]), np.mean(row["key"]), np.mean(row["good"])), flush=True)
    json.dump(out, open("%s/%s.json" % (OUT, v), "w"))
