#!/usr/bin/env python3
"""Reading score on Linux: how well does a flattened page read?

The Mac yardstick (private test repo, experiments/ocr) uses Apple Vision, the
engine the app uses. This is the same scoring with Tesseract, for work done
where Vision is not to hand. The two engines differ, so compare a variant only
with other variants read by the same engine.

  read_score.py --truth DIR picture.png [picture2.png ...]
  read_score.py --truth DIR --case flat-arkit-20261213-083208 a.png b.png

The case name is taken from --case, or else from the first path part that
starts a truth file's name. Without a truth file only the proxies are given.

Each picture is read several times (--readings, default 5), each at a
slightly smaller size from 1.0x down to 0.8x; the score is the mean and the
± is the spread. Copies of one case are all read the same way up: the first
copy's turn is kept for the rest.

Measures (the Mac yardstick's definitions):
  cer   for each reference line, the fewest edits to match some stretch of
        the OCR text, summed, over the reference's characters. Reading order,
        line breaks and extra text are not charged.
  key   share of the reference's number-bearing words (amounts, dates, IDs)
        read exactly.
  good  words read with confidence >= 60 (a proxy; no reference needed).

Evaluation only: nothing here is linked into the app or FlattenKit.
"""
import argparse, csv, io, json, os, re, subprocess, sys, tempfile
from collections import Counter

import numpy as np
from PIL import Image

Image.MAX_IMAGE_PIXELS = None


def tokens(s):
    return [t for t in s.split() if re.search(r"[A-Za-z0-9]", t)]


def norm(t):
    return re.sub(r"^[^\w$€£#(+-]+|[^\w%)]+$", "", t.lower())


def ns(s):
    return re.sub(r"\s+", " ", s).strip()


def semi_global(needle, hay):
    """Fewest edits turning needle into some substring of hay."""
    if not needle:
        return 0
    h = np.frombuffer(hay.encode("utf-32-le"), np.uint32)
    idx = np.arange(len(h) + 1)
    prev = np.zeros(len(h) + 1, np.int64)
    for ch in needle:
        cost = (h != ord(ch)).astype(np.int64)
        e = np.empty_like(prev)
        e[0] = prev[0] + 1
        e[1:] = np.minimum(prev[1:] + 1, prev[:-1] + cost)
        prev = np.minimum.accumulate(e - idx) + idx
    return int(prev.min())


def tesseract(image):
    """Words as (text, confidence, line key) for a PIL image."""
    with tempfile.NamedTemporaryFile(suffix=".png") as f:
        image.save(f.name)
        out = subprocess.run(["tesseract", f.name, "-", "--psm", "3", "tsv"],
                             capture_output=True, text=True,
                             # One thread: on a busy machine Tesseract's
                             # threads fight each other and a page takes
                             # half an hour instead of ten seconds.
                             env={**os.environ, "OMP_THREAD_LIMIT": "1"}).stdout
    words = []
    for r in csv.DictReader(io.StringIO(out), delimiter="\t", quoting=csv.QUOTE_NONE):
        text = (r.get("text") or "").strip()
        try:
            conf = float(r["conf"])
        except (KeyError, ValueError):
            continue
        if text and conf >= 0:
            words.append((text, conf, (r["block_num"], r["par_num"], r["line_num"])))
    return words


TURNS = (0, 90, 180, 270)
CLEARLY_BETTER = 2.0     # a rotation other than the preferred one must score this many times higher to be taken


def turn_scores(image):
    """Reading weight at each quarter turn, judged on a small copy: the sum of confidences of words
    read at 60 or more. The same picture always gives the same four numbers. Pages Tesseract
    cannot read well (handwriting) give weak, close numbers, and a tiny change of the picture
    can reorder them."""
    small = image.copy()
    small.thumbnail((1400, 1400))
    out = {}
    for turn in TURNS:
        ws = tesseract(small.rotate(turn, expand=True) if turn else small)
        out[turn] = sum(c for t, c, _ in ws if c >= 60 and len(t) >= 2)
    return out


def pick_turn(scores, prefer=None):
    """Which turn to read at. Without `prefer`: the first turn in 0, 90, 180, 270 order, where a later
    one must win by 10 % over the best so far (as before). With `prefer` (the turn a baseline was read
    at): that turn, unless another scores CLEARLY_BETTER times higher; then the highest scorer."""
    if prefer is not None and prefer in scores:
        top = max(TURNS, key=lambda t: (scores[t], -t))
        return top if scores[top] > CLEARLY_BETTER * scores[prefer] else prefer
    best = (-1.0, 0)
    for turn in TURNS:
        if scores[turn] > best[0] * 1.1:      # a later turn must win clearly
            best = (scores[turn], turn)
    return best[1]


def upright(image, prefer=None, scores=None):
    """The quarter turn that reads best, judged on a small copy."""
    return pick_turn(scores or turn_scores(image), prefer)


def score(words, truth):
    r = {"words": len(words),
         "good": sum(1 for t, c, _ in words if c >= 60 and len(t) >= 2),
         "conf": round(float(np.mean([c for _, c, _ in words])), 1) if words else 0.0}
    if truth:
        hay = " ".join(t for t, _, _ in words)
        n = sum(len(t) for t in truth)
        r["cer"] = 100 * sum(semi_global(t, hay) for t in truth) / max(1, n)
        ob = Counter(norm(t) for t, _, _ in words if norm(t))
        tb = Counter(norm(w) for t in truth for w in tokens(t) if norm(w))
        kb = Counter({w: k for w, k in tb.items() if re.search(r"\d", w)})
        if kb:
            r["key"] = 100 * sum(min(k, ob[w]) for w, k in kb.items()) / sum(kb.values())
    return r


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("pictures", nargs="+")
    ap.add_argument("--truth", help="folder of <case>.txt reference transcripts (private)")
    ap.add_argument("--case", help="case name, when the path does not show it")
    ap.add_argument("--turn", type=int, choices=(0, 90, 180, 270), help="skip the search for which way is up")
    ap.add_argument("--readings", type=int, default=5,
                    help="readings per picture, each at a slightly smaller size (default 5); "
                         "one reading of a receipt is worth about ±5 points")
    ap.add_argument("--json", help="also write the rows here")
    a = ap.parse_args()

    names = [f[:-4] for f in os.listdir(a.truth) if f.endswith(".txt")] if a.truth else []
    rows = []
    turns = {}      # one turn per case, so copies of one page are read the same way up
    for path in a.pictures:
        case = a.case
        if not case:
            for part in path.replace("\\", "/").split("/"):
                hit = [n for n in names if part.startswith(n) or n.endswith(part.split(".")[0][-15:]) and len(part) >= 15]
                if hit:
                    case = hit[0]
                    break
        truth = None
        if case and a.truth and os.path.exists(os.path.join(a.truth, case + ".txt")):
            truth = [ns(l) for l in open(os.path.join(a.truth, case + ".txt")) if ns(l) and not l.startswith("#")]
        image = Image.open(path).convert("RGB")
        if a.turn is not None:
            turn = a.turn
        elif case in turns:
            turn = turns[case]
        else:
            turn = upright(image)
            if case:
                turns[case] = turn
        if turn:
            image = image.rotate(turn, expand=True)
        n = max(1, a.readings)
        reads = []
        for i in range(n):
            f = 1.0 - 0.2 * i / max(1, n - 1) if n > 1 else 1.0     # 1.0 down to 0.8
            im = image if f == 1.0 else image.resize((round(image.width * f), round(image.height * f)), Image.LANCZOS)
            reads.append(score(tesseract(im), truth))
        row = {"picture": path, "case": case, "turn": turn, "truth": truth is not None, "readings": n}
        for k in reads[0]:
            vals = [r.get(k, reads[0][k]) for r in reads]
            mean = sum(vals) / len(vals)
            row[k] = round(mean, 2)
            row[k + "_noise"] = round((sum((v - mean) ** 2 for v in vals) / len(vals)) ** 0.5, 2)
        rows.append(row)
        parts = [f"good {row['good']:.0f}±{row['good_noise']:.0f}", f"conf {row['conf']:.1f}"]
        if "cer" in row:
            parts.insert(0, f"cer {row['cer']:.2f}%±{row['cer_noise']:.2f}")
        if "key" in row:
            parts.insert(1, f"key {row['key']:.0f}%")
        print(f"{path}: {'  '.join(parts)}  (turn {turn}{'' if truth else ', no reference'})", flush=True)
    if a.json:
        json.dump(rows, open(a.json, "w"), indent=1)


if __name__ == "__main__":
    sys.exit(main())
