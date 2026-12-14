#!/usr/bin/env python3
"""Stitch a judge's tile transcripts into a draft reference for a page.

  merge_truth.py layout.json pass1.jsonl [pass2.jsonl] --out <case>.txt

Tiles overlap, so a line of print shows in two tiles side by side, and again
in the tiles above or below. Pieces are matched by where they sit on the
page: joined left to right where the end of one repeats the start of the
next, and counted once where one tile repeats another.

With two passes, a line the two read differently is kept as the first pass
read it and marked on the line before:

  # CHECK (pass 2 read): ...

The file's first line says it is an unreviewed LLM draft. The scorers skip
lines that start with '#'.

Evaluation only.
"""
import argparse, json, re, sys

BLANK = "▯"


def ns(s):
    return re.sub(r"\s+", " ", s).strip()


def edits(a, b):
    if not a:
        return len(b)
    if not b:
        return len(a)
    prev = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        cur = [i]
        for j, cb in enumerate(b, 1):
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ca != cb)))
        prev = cur
    return prev[-1]


def alike(a, b):
    """0 = the same, 1 = nothing in common."""
    return edits(a, b) / max(1, len(a), len(b))


def join(left, right, expect=None):
    """Join two pieces of one line whose ends repeat each other.

    `expect` is how many characters the repeat should be, from how far the
    two tiles overlap; it picks between repeats when a word comes twice.
    """
    most = min(len(left), len(right))
    exact = [n for n in range(3, most + 1) if left[-n:] == right[:n]]
    if exact:
        n = max(exact) if expect is None else min(exact, key=lambda n: (abs(n - expect), -n))
        return left + right[n:]
    if right in left:
        return left
    if left in right:
        return right
    lo, hi = (6, most) if expect is None else (max(6, int(expect * 0.7)), min(most, int(expect * 1.3) + 1))
    close = [(edits(left[-n:], right[:n]) / n, -n) for n in range(lo, hi + 1)]
    if close and min(close)[0] <= 0.15:
        return left + right[-min(close)[1]:]
    return left + " " + right


def load(path):
    out = {}
    for line in open(path, encoding="utf-8"):
        line = line.strip()
        if line:
            d = json.loads(line)
            if "id" in d:
                out[d["id"]] = d.get("lines") or []
    return out


def page_lines(layout, transcript, line_gap):
    """All pieces in page pixels, grouped into lines of print."""
    pieces = []
    for t in layout["tiles"]:
        for l in transcript.get(t["id"], []):
            text = ns(str(l.get("text", "")))
            if not text:
                continue
            pieces.append({"y": t["y"] + float(l.get("y", 0.5)) * t["h"],
                           "x": t["x"] + float(l.get("x", 0.0)) * t["w"],
                           "left": t["x"], "right": t["x"] + t["w"],
                           "text": text, "row": t["row"], "col": t["col"],
                           "cut_left": bool(l.get("cut_left")), "cut_right": bool(l.get("cut_right")),
                           "hand": bool(l.get("hand"))})
    pieces.sort(key=lambda p: (p["y"], p["x"]))
    # Width of a character, from pieces that run to their tile's right edge.
    spans = sorted((p["right"] - p["x"]) / len(p["text"]) for p in pieces if p["cut_right"] and len(p["text"]) >= 12)
    advance = spans[len(spans) // 2] if spans else None
    groups = []
    for p in pieces:
        for g in groups:
            if abs(g["y"] - p["y"]) <= line_gap:
                g["pieces"].append(p)
                g["y"] = sum(q["y"] for q in g["pieces"]) / len(g["pieces"])
                break
        else:
            groups.append({"y": p["y"], "pieces": [p]})
    lines = []
    for g in sorted(groups, key=lambda g: g["y"]):
        # One reading per tile row; within it, left to right across columns.
        by_row = {}
        for p in g["pieces"]:
            by_row.setdefault(p["row"], []).append(p)
        readings = []
        for row, ps in by_row.items():
            ps.sort(key=lambda p: (p["col"], p["x"]))
            runs, current = [], None
            for p in ps:
                if current is not None and (current["cut_right"] or p["cut_left"]) and p["col"] != current["col"]:
                    expect = (current["right"] - max(p["left"], p["x"])) / advance if advance else None
                    current = {**current, "text": join(current["text"], p["text"], expect),
                               "cut_right": p["cut_right"], "col": p["col"], "right": p["right"]}
                    runs[-1] = current
                elif current is not None and (alike(current["text"], p["text"]) < 0.3
                                              or p["text"] in current["text"]):
                    continue                                   # the overlap strip, seen whole twice
                else:
                    current = dict(p); runs.append(current)
            readings.append(runs)
        # Tile rows overlap too: keep the row whose reading is longest.
        best = max(readings, key=lambda runs: sum(len(r["text"]) - 3 * r["text"].count(BLANK) for r in runs))
        for r in sorted(best, key=lambda r: r["x"]):
            lines.append({"y": g["y"], "x": r["x"], "text": r["text"], "hand": r["hand"]})
    return lines


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("layout")
    ap.add_argument("first")
    ap.add_argument("second", nargs="?")
    ap.add_argument("--out", required=True)
    ap.add_argument("--line-gap", type=float, default=14, help="pieces within this many pixels in height are one line")
    ap.add_argument("--differ", type=float, default=0.0, help="share of a line that may differ before it is marked")
    a = ap.parse_args(argv)
    layout = json.load(open(a.layout))
    one = page_lines(layout, load(a.first), a.line_gap)
    two = page_lines(layout, load(a.second), a.line_gap) if a.second else None

    head = (f"# LLM draft, unreviewed — {layout['case']}, from {layout['picture']}, "
            f"{'two passes compared' if two is not None else 'one pass, not cross-checked'}")
    marked = 0
    used = set()
    entries = []                                              # (height on the page, lines to write)
    for l in one:
        note = None
        if two is not None:
            near = [(abs(m["y"] - l["y"]) + 0.05 * abs(m["x"] - l["x"]), i) for i, m in enumerate(two)
                    if i not in used and abs(m["y"] - l["y"]) <= 2.5 * a.line_gap]
            near = [n for n in near if alike(two[n[1]]["text"], l["text"]) < 0.6]
            if near:
                i = min(near)[1]; used.add(i)
                if alike(two[i]["text"], l["text"]) > a.differ or BLANK in l["text"]:
                    note = f"# CHECK (pass 2 read): {two[i]['text']}"
            else:
                note = "# CHECK (pass 2 did not read this line)"
        elif BLANK in l["text"]:
            note = "# CHECK (unreadable characters)"
        marked += note is not None
        entries.append((l["y"], l["x"], ([note] if note else []) + [l["text"]]))
    if two is not None:
        for i, m in enumerate(two):
            if i not in used:
                entries.append((m["y"], m["x"], [f"# CHECK (only pass 2 read this line): {m['text']}"])); marked += 1
    entries.sort(key=lambda e: (e[0], e[1]))
    out = [head] + [line for e in entries for line in e[2]]
    open(a.out, "w", encoding="utf-8").write("\n".join(out) + "\n")
    print(f"{len(one)} lines, {marked} marked for a check, in {a.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
