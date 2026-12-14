#!/usr/bin/env python3
"""Self-test of the judge tools on made-up pages. No real documents.

  python3 tools/judge/selftest.py

1. Panels: a page of text in three variants: good, one with a blurred block,
   one with a corner cut away. make_panels must put a difference region on
   the blurred block and a panel on the cut corner, and must keep variant
   names out of the judge's files.
2. Tally: a stand-in judge that answers from the key (so we know the right
   answer) must come out with the good variant winning and the cut flagged.
3. Truth: a page is tiled, a stand-in judge "reads" each tile from the known
   text, and merge_truth must give the page's lines back.
"""
import json, os, random, sys, tempfile

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import make_panels, make_truth_tasks, merge_truth, tally  # noqa: E402

MONO = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf"


def mono(size):
    try:
        return ImageFont.truetype(MONO, size)
    except OSError:
        return ImageFont.load_default()


def page(width=1700, height=2200, seed=3):
    """A page of made-up lines. Returns the picture and each line's box and text."""
    rng = random.Random(seed)
    words = "ledger folio parcel refund ticket permit batch order claim meter deposit transfer invoice".split()
    im = Image.new("RGB", (width, height), (246, 244, 238))
    d = ImageDraw.Draw(im)
    lines, y = [], 120
    while y < height - 160:
        size = rng.choice([30, 26, 22])
        f = mono(size)
        text = " ".join(rng.choice(words) if rng.random() < 0.7 else str(rng.randint(100, 99999))
                        for _ in range(rng.randint(6, 9)))
        advance = d.textlength("M", font=f)
        text = text[:int((width - 240) / advance)]
        d.text((120, y), text, fill=(25, 25, 30), font=f)
        lines.append({"x": 120, "y": y, "h": size * 1.2, "advance": advance, "text": text})
        y += int(size * 2.1)
    return im, lines


def check(ok, what):
    print(("ok   " if ok else "FAIL ") + what)
    if not ok:
        check.failed += 1


check.failed = 0


def test_panels_and_tally(tmp):
    good, _ = page()
    blur_box = (300, 900, 1100, 1250)
    blurred = good.copy()
    blurred.paste(good.crop(blur_box).filter(ImageFilter.GaussianBlur(4)), blur_box[:2])
    cut = good.copy()
    ImageDraw.Draw(cut).polygon([(0, 0), (700, 0), (0, 520)], fill=(112, 112, 112))   # top-left corner gone
    root = os.path.join(tmp, "root"); case = os.path.join(root, "case-one")
    os.makedirs(case)
    good.save(os.path.join(case, "good.png")); blurred.save(os.path.join(case, "blur.png")); cut.save(os.path.join(case, "cut.png"))
    # A second case that lacks a variant must be skipped, not crash.
    os.makedirs(os.path.join(root, "case-two")); good.save(os.path.join(root, "case-two", "good.png"))
    out = os.path.join(tmp, "out")
    make_panels.main([root, "--variants", "good,blur,cut", "--out", out, "--seed", "7", "--edges", "4",
                      "--differences", "3"])
    key = json.load(open(os.path.join(out, "private", "key.json")))
    tasks = [json.loads(l) for l in open(os.path.join(out, "tasks.jsonl"))]
    panels = key["panels"]

    def overlaps(box, other):
        x, y, w, h = box
        return x < other[2] and x + w > other[0] and y < other[3] and y + h > other[1]

    diffs = [p for p in panels.values() if p["kind"] == "difference"]
    check(any(overlaps(p["box"], blur_box) for p in diffs), "a difference region lies on the blurred block")
    check(any(overlaps(p["box"], (0, 0, 700, 520)) for p in panels.values() if p["kind"] in ("difference", "edge")),
          "a region lies on the cut corner")
    check(sum(p["kind"] == "page" for p in panels.values()) == 1, "one whole-page panel")
    public = open(os.path.join(out, "tasks.jsonl")).read()
    check(not any(v in public for v in ("good", "blur", "cut\"", "case-one")), "tasks.jsonl names no variant and no case")
    check(all(Image.open(os.path.join(out, t["panel"])).width <= 1600 for t in tasks), "panels are at most 1600 wide")
    orders = {tuple(p["letters"].values()) for p in panels.values()}
    check(len(orders) > 1, "the order of variants changes from panel to panel")
    make_panels.main([root, "--variants", "good,blur,cut", "--out", out + "2", "--seed", "7", "--edges", "4",
                      "--differences", "3"])
    check(json.load(open(os.path.join(out + "2", "private", "key.json")))["panels"] == panels, "the same seed gives the same panels")

    # A stand-in judge that knows the key: good is best wherever a copy is damaged.
    def verdicts(mistakes=0):
        rows = [{"judge": "stand-in", "blind": True}]
        for n, t in enumerate(tasks):
            k = panels[t["id"]]
            by_name = {v: l for l, v in k["letters"].items()}
            on_blur = k["kind"] != "page" and overlaps(k["box"], blur_box)
            on_cut = overlaps(k["box"], (0, 0, 700, 520))
            v = {"id": t["id"], "same_region": True, "confidence": 0.9, "reason": "stand-in",
                 "defects": {l: ["none"] for l in t["letters"]}}
            if k["kind"] == "page":
                v["looks"] = {by_name["good"]: 5, by_name["blur"]: 4, by_name["cut"]: 2}
                v["cut_content"] = {l: l == by_name["cut"] for l in t["letters"]}
            else:
                text = {"good": "ledger 4471 refund", "blur": "ledger 4471 refund", "cut": "ledger 4471 refund"}
                if on_blur:
                    text["blur"] = "ledg▯▯ 44▯1 refund"; v["defects"][by_name["blur"]] = ["smeared"]
                if on_cut:
                    text["cut"] = "ledger"; v["defects"][by_name["cut"]] = ["cut"]
                v["transcripts"] = {by_name[n_]: s for n_, s in text.items()}
                damaged = on_blur or on_cut
                v["most_readable"] = by_name["good"] if damaged and n >= mistakes else "tie"
            rows.append(v)
        return rows

    def write(rows, name):
        path = os.path.join(tmp, name)
        with open(path, "w", encoding="utf-8") as fh:
            for r in rows:
                fh.write(json.dumps(r, ensure_ascii=False) + "\n")
        return path

    one = write(verdicts(), "v1.jsonl"); two = write(verdicts(mistakes=len(tasks)), "v2.jsonl")
    _, loaded = tally.load_verdicts(one)
    r = tally.tally(key, loaded, panels_root=out)
    v = r["variants"]
    check(v["good"]["loss"] == 0 and v["blur"]["win"] == 0 and v["cut"]["win"] == 0, "after unblinding, the good variant never loses")
    check(v["blur"]["defects"]["smeared"] >= 1 and v["good"]["defects"]["smeared"] == 0, "smears are counted against the blurred variant only")
    check(any(f["variant"] == "cut" for f in r["flags"]) and not any(f["variant"] == "good" for f in r["flags"]),
          "cut content is flagged for the cut variant only")
    check(v["good"]["looks"] == 5 and v["cut"]["looks"] == 2, "looks are unblinded")
    check((v["blur"]["unread_pct"] or 0) > 0 and v["good"]["unread_pct"] == 0, "unreadable marks are counted per variant")
    check(v["good"]["apart_pct"] == 0 and v["blur"]["apart_pct"] > 0, "the good variant's transcript is the one the others agree with")
    check(tally.main([os.path.join(out, "private", "key.json"), one, two]) == 0, "tally runs with two judges")
    check(abs(tally.kappa([("a", "a"), ("b", "b"), ("a", "a"), ("b", "b")]) - 1) < 1e-9
          and abs(tally.kappa([("a", "a"), ("a", "b"), ("b", "a"), ("b", "b")])) < 1e-9, "kappa is 1 for agreement and 0 for chance")


def test_truth(tmp):
    im, lines = page(seed=11)
    path = os.path.join(tmp, "page.png"); im.save(path)
    out = os.path.join(tmp, "truth")
    make_truth_tasks.main([path, "--case", "made-up", "--out", out, "--tile-width", "900", "--tile-height", "700"])
    layout = json.load(open(os.path.join(out, "layout.json")))
    check(layout["rows"] >= 3 and layout["cols"] >= 2, "the page is cut into several rows and columns of tiles")

    def read(slip=None):
        """What a careful reader would write for each tile, from the known text."""
        rows = []
        for t in layout["tiles"]:
            got = []
            for n, l in enumerate(lines):
                mid = l["y"] + l["h"] / 2
                if not (t["y"] + 0.5 * l["h"] <= mid <= t["y"] + t["h"] - 0.5 * l["h"]):
                    continue
                first = max(0, int(np.ceil((t["x"] - l["x"]) / l["advance"])))
                last = min(len(l["text"]), int((t["x"] + t["w"] - l["x"]) / l["advance"]))
                if last - first < 1:
                    continue
                text = l["text"][first:last]
                if slip is not None and n == slip and len(text) > 6:
                    text = text[:3] + "X" + text[4:]
                got.append({"y": round((mid - t["y"]) / t["h"], 3),
                            "x": round(max(0, l["x"] + first * l["advance"] - t["x"]) / t["w"], 3), "text": text,
                            "cut_left": first > 0, "cut_right": last < len(l["text"])})
            rows.append({"id": t["id"], "lines": got})
        return rows

    def write(rows, name):
        p = os.path.join(tmp, name)
        with open(p, "w") as fh:
            for r in rows:
                fh.write(json.dumps(r) + "\n")
        return p

    p1, p2 = write(read(), "pass1.jsonl"), write(read(slip=4), "pass2.jsonl")
    ref = os.path.join(tmp, "made-up.txt")
    merge_truth.main([os.path.join(out, "layout.json"), p1, "--out", ref])
    text = [l.rstrip("\n") for l in open(ref, encoding="utf-8")]
    check(text[0].startswith("# LLM draft, unreviewed"), "the draft says it is an unreviewed LLM draft")
    body = [l for l in text if not l.startswith("#")]
    want = [merge_truth.ns(l["text"]) for l in lines]
    check(body == want, f"the stitched lines are the page's lines ({sum(a == b for a, b in zip(body, want))} of {len(want)} match, {len(body)} written)")
    merge_truth.main([os.path.join(out, "layout.json"), p1, p2, "--out", ref])
    text = [l.rstrip("\n") for l in open(ref, encoding="utf-8")]
    checks = [i for i, l in enumerate(text) if l.startswith("# CHECK")]
    check(len(checks) == 1 and text[checks[0] + 1] == want[4], "a line the two passes read differently is marked, and only that line")


def main():
    with tempfile.TemporaryDirectory() as tmp:
        test_panels_and_tally(tmp)
        test_truth(tmp)
    print("all passed" if not check.failed else f"{check.failed} failed")
    return 1 if check.failed else 0


if __name__ == "__main__":
    sys.exit(main())
