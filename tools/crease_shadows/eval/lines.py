"""Per line of the answer key: mean edits over 21 readings, two copies of one page."""
import sys, os, numpy as np
from lib import PAGES, REPO
sys.path.insert(0, os.path.join(REPO, "tools"))
from PIL import Image
import read_score as rs
sheet, a, b = sys.argv[1:4]
t = [rs.ns(l) for l in open(os.path.join(REPO, "docs/target/v2/sheet%s-text.txt" % sheet)) if rs.ns(l) and not l.startswith("#")]
def per_line(path):
    image = Image.open(path).convert("RGB"); out = []
    for i in range(21):
        f = 1.0 - 0.2 * i / 20
        im = image if f == 1.0 else image.resize((round(image.width * f), round(image.height * f)), Image.LANCZOS)
        hay = " ".join(w for w, _, _ in rs.tesseract(im))
        out.append([rs.semi_global(l, hay) for l in t])
    return np.array(out)
A, B = per_line(a), per_line(b)
n = np.array([len(l) for l in t])
print("total cer %.2f -> %.2f" % (100 * A.sum(1).mean() / n.sum(), 100 * B.sum(1).mean() / n.sum()))
d = B.mean(0) - A.mean(0)
for k in np.argsort(-np.abs(d))[:14]:
    print("%+5.1f edits (%4.1f -> %4.1f of %2d)  %s" % (d[k], A.mean(0)[k], B.mean(0)[k], n[k], t[k][:60]))
