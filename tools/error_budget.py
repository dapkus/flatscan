#!/usr/bin/env python3
"""Where the loss is: an error budget from runs of the evaluation loop, and the loop's noise floor.

  tools/error_budget.py figures RESULT.json [--documents FILE]        # the headline figures, each with an interval
  tools/error_budget.py compare BASE.json NAME=RESULT.json ...         # what each substitution or ablation moves, by kind of page
  tools/error_budget.py same A.json B.json                             # two runs of one build: every case that differs
  tools/error_budget.py thresholds RESULT.json                         # "outline right" at other limits than 95 %
  tools/error_budget.py ladder NODEPTH.json PLANE.json FULL.json       # what depth buys, rung by rung and shape by shape

RESULT.json is a result of tools/eval_loop.py (OUT/results/*.json). A run with the marked outline handed in
(`--given-outline`) or with a stage switched off (`--variant`, `--no-net`) is set against the plain run of the same
build, case by case. docs/ERROR_BUDGET.md says how the figures are read.

Intervals are by bootstrap over DOCUMENTS, not scans: several scans are one sheet scanned again, and five scans of one
letter are not five letters. The document of each case is in the result (`document`, from the private
cases/documents.json); `--documents FILE` overrides it.

Evaluation only. Prints counts, measures and case numbers; no text of a page and no picture.
"""
import argparse, json, math, os, random, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import page_scores as ps  # noqa: E402

RIGHT = 95.0                 # an outline is right at this overlap, % (outline_judge.RIGHT_OVERLAP)
LIMITS = (90.0, 93.0, 95.0, 97.0)
NEAR = 2.0                   # a miss within this many points of the limit is near the line
DRAWS = 10000
SEED = 20261230
Z90 = 1.645                  # two-sided 90 %


# ---------------------------------------------------------------- the figures of one run

def cases_of(path):
    return json.load(open(path))["cases"]


def page_bows(row):
    """The worst printed rule of each page of a book, mm; [] where none was measured."""
    v = row.get("rules")
    if not isinstance(v, list):
        return []
    return [max(r["bow"] for r in p["rules"]) for p in v if p.get("rules")]


def outline_right(row, limit=RIGHT):
    """True, False, or None for a page with no mark. A page not found has no overlap and is wrong."""
    if not row.get("marked_page"):
        return None
    return row.get("ovl") is not None and row["ovl"] >= limit


def doubted(row):
    return None if row.get("app") not in ("good", "check", "retake") else row["app"] != "good"


# name: (what one case gives, how the cases' values are put together, lower is better, digits)
def _mean(vs):
    return sum(vs) / len(vs) if vs else None


def _count(vs):
    return sum(1 for v in vs if v)


def _median(vs):
    return ps.median(vs)


FIGURES = {
    "outline right": (lambda r: outline_right(r), _count, False, 0),
    "page not found": (lambda r: (not r.get("page_found")) if "page_found" in r else None, _count, True, 0),
    "misread %": (lambda r: r.get("cer"), _mean, True, 2),
    "misread, halves too %": (lambda r: r.get("pcer"), _mean, True, 2),
    "numbers read %": (lambda r: r.get("key"), _mean, False, 1),
    "text lines bend mm": (lambda r: r.get("bend"), _mean, True, 3),
    "rule bow mm (median page)": (lambda r: page_bows(r) or None, lambda vs: _median([b for v in vs for b in v]), True, 2),
    "rule pages over 1 mm": (lambda r: page_bows(r) or None, lambda vs: sum(b > 1 for v in vs for b in v), True, 0),
    "gutter in tolerance": (lambda r: (r["gutter_mark"]["right"] if r.get("gutter_mark") else None), _count, False, 0),
    "gutter off mm (median)": (lambda r: (r.get("gutter_mark") or {}).get("off"), _median, True, 2),
    "sheet points off mm": (lambda r: r.get("sim"), _mean, True, 3),
    "sheet points off, 30 mm patch": (lambda r: r.get("local30"), _mean, True, 3),
    "sheet A fold step mm": (lambda r: r.get("step"), _mean, True, 2),
    "edges ragged mm (median)": (lambda r: r.get("rag"), _median, True, 2),
    "content cut % (mean)": (lambda r: r.get("cut"), _mean, True, 2),
    "background kept % (mean)": (lambda r: r.get("bg"), _mean, True, 2),
    "app doubts the page": (doubted, _count, True, 0),
    "verdict miss": (lambda r: (ps.outcome(r.get("app"), r.get("eye")) == "miss") if ps.outcome(r.get("app"), r.get("eye")) else None, _count, True, 0),
    "verdict false alarm": (lambda r: (ps.outcome(r.get("app"), r.get("eye")) == "false alarm") if ps.outcome(r.get("app"), r.get("eye")) else None,
                            _count, True, 0),
}


def values(rows, name):
    """{case: value} for the cases that have this figure."""
    get = FIGURES[name][0]
    out = {}
    for c, r in rows.items():
        v = get(r)
        if v is not None:
            out[c] = v
    return out


def figure(rows, name):
    v = values(rows, name)
    return FIGURES[name][1](list(v.values())) if v else None, len(v)


def documents(rows, given=None):
    """{document: [cases]}. A case with no document is one of its own."""
    out = {}
    for c, r in rows.items():
        out.setdefault((given or {}).get(c) or r.get("document") or c, []).append(c)
    return out


def bootstrap(docs, stat, draws=DRAWS, seed=SEED):
    """Draws of `stat(cases)` with the documents resampled with replacement; a document's scans stay together."""
    rng, names = random.Random(seed), sorted(docs)
    out = []
    for _ in range(draws):
        picked = [c for d in rng.choices(names, k=len(names)) for c in docs[d]]
        v = stat(picked)
        if v is not None:
            out.append(v)
    return out


def interval(draws, share=0.90):
    """(low, high) holding the middle `share` of the draws."""
    if not draws:
        return None
    d = sorted(draws)
    k = (1 - share) / 2
    return d[int(math.floor(k * (len(d) - 1)))], d[int(math.ceil((1 - k) * (len(d) - 1)))]


def scaled(gather, vs, n):
    """The gathered figure of a draw. A draw of documents has more or fewer scans than the set, so a count is given as
    the count the set's `n` scans would have at the draw's share."""
    v = gather(vs)
    return v * n / len(vs) if gather is _count and vs else v


def figures_table(rows, docs, draws=DRAWS):
    """[(name, value, cases, low, high)] of one run: every headline figure with its 90 % interval by document."""
    out = []
    for name, (_, gather, _, _) in FIGURES.items():
        v = values(rows, name)
        if not v:
            continue
        own = {d: [c for c in cs if c in v] for d, cs in docs.items()}
        own = {d: cs for d, cs in own.items() if cs}
        got = interval(bootstrap(own, lambda cs: scaled(gather, [v[c] for c in cs], len(v)), draws))
        out.append((name, gather(list(v.values())), len(v), len(own), *(got or (None, None))))
    return out


# ---------------------------------------------------------------- one run against another, case by case

def comparable(name, new_row):
    """A reading made at another rotation than the baseline's is not a change of reading (docs/EVAL_LOOP.md, Comparing)."""
    return not (name in ("misread %", "misread, halves too %", "numbers read %") and new_row.get("turn_changed_from") is not None)


def paired(base, new, name):
    """({case: (before, after)}) over the cases both runs have this figure for."""
    a, b = values(base, name), values(new, name)
    return {c: (a[c], b[c]) for c in a if c in b and comparable(name, new[c])}


def change(pairs, name):
    """(before, after) of the gathered figure over the pairs."""
    gather = FIGURES[name][1]
    return gather([p[0] for p in pairs.values()]), gather([p[1] for p in pairs.values()])


def compare(base, new, docs, draws=DRAWS):
    """[(name, cases, before, after, low, high, better, worse)]: each figure before and after, the 90 % interval of the
    change by document, and for the counts how many cases went each way."""
    out = []
    for name, (_, gather, lower, _) in FIGURES.items():
        pairs = paired(base, new, name)
        if not pairs:
            continue
        before, after = change(pairs, name)
        own = {d: [c for c in cs if c in pairs] for d, cs in docs.items()}
        own = {d: cs for d, cs in own.items() if cs}

        def moved(cs):
            x, y = (scaled(gather, [pairs[c][k] for c in cs], len(pairs)) for k in (0, 1))
            return None if x is None or y is None else y - x
        got = interval(bootstrap(own, moved, draws)) or (None, None)
        sign = -1 if lower else 1
        if gather is _count:
            better = sum(1 for x, y in pairs.values() if bool(y) != bool(x) and (bool(y) if not lower else not bool(y)))
            worse = sum(1 for x, y in pairs.values() if bool(y) != bool(x)) - better
        elif all(isinstance(x, (int, float)) for p in pairs.values() for x in p):
            better = sum(1 for x, y in pairs.values() if sign * (y - x) > 0)
            worse = sum(1 for x, y in pairs.values() if sign * (y - x) < 0)
        else:
            better = worse = None
        out.append((name, len(pairs), before, after, got[0], got[1], better, worse))
    return out


def detectable(base, new, docs, name):
    """The smallest change of a mean that a paired run of this size shows at about 90 %: 1.645 standard errors of the mean
    change by document, taken from how unevenly this variant moved the documents. None for a count or a median."""
    if FIGURES[name][1] is not _mean:
        return None
    pairs = paired(base, new, name)
    per = []
    for cs in docs.values():
        d = [pairs[c][1] - pairs[c][0] for c in cs if c in pairs]
        if d:
            per.append(sum(d) / len(d))
    if len(per) < 3:
        return None
    m = sum(per) / len(per)
    sd = math.sqrt(sum((x - m) ** 2 for x in per) / (len(per) - 1))
    return Z90 * sd / math.sqrt(len(per)), sd, len(per)


def flips_needed(losses, z=Z90):
    """A paired count: with `losses` documents made wrong, how many must be mended for the net to be a gain at about
    90 % (the sign test's normal form: net over the root of the documents that changed, at least z; at least 4 with no loss,
    where the exact test gives 1 in 16 one-sided)."""
    wins = max(4, losses + 1)
    while (wins - losses) / math.sqrt(wins + losses) < z:
        wins += 1
    return wins


def thresholds(rows, limits=LIMITS, near=NEAR):
    """{limit: outlines right}, and the misses at 95 that lie within `near` points under it."""
    marked = {c: r for c, r in rows.items() if r.get("marked_page")}
    counts = {l: sum(1 for r in marked.values() if outline_right(r, l)) for l in limits}
    close = sorted(c for c, r in marked.items() if r.get("ovl") is not None and RIGHT - near <= r["ovl"] < RIGHT)
    just = sorted(c for c, r in marked.items() if r.get("ovl") is not None and RIGHT <= r["ovl"] < RIGHT + near)
    return counts, len(marked), close, just


SAME_KEYS = ("page_found", "page_mm", "out_mm", "paper", "confidence", "warnings", "panels", "net", "flags", "pages", "gutter",
             "sim", "hom", "local30", "p95", "found", "step", "turn", "cer", "pcer", "ocer", "key", "words", "good", "conf",
             "bend", "bend_max", "lines", "rag", "prag", "ovl", "bg", "cut", "gutter_mark", "app", "app_reason", "rules")


def differences(a, b, keys=SAME_KEYS):
    """{case: {key: (in a, in b)}} for every case whose figures are not the same in two runs. Times are left out."""
    out = {}
    for c in sorted(set(a) | set(b)):
        x, y = a.get(c) or {}, b.get(c) or {}
        d = {k: (x.get(k), y.get(k)) for k in keys if x.get(k) != y.get(k)}
        if d:
            out[c] = d
    return out


# ---------------------------------------------------------------- the depth ladder

SHAPES = {"flat": ("flat", "mail-flat", "receipts", "small", "handwriting", "on-object"),
          "folded": ("thirds", "thirds-sweep", "across", "lengthwise", "folded", "mail-zigzag"),
          "curled": ("mail-curled",), "crumpled": ("crumpled", "crumpled-sweep"), "book": ("book", "booklet")}
# what the table shows: (heading, the key of a row, digits). `size` is the page's size against Letter on the test
# sheets; the rung with no depth has no size, and gives the shape of its rectangle against Letter's instead.
LADDER = (("points mm", "sim", 2), ("pose out mm", "hom", 2), ("30 mm patch", "local30", 3), ("fold step mm", "step", 2),
          ("size off %", "size_off_pct", 1), ("shape off %", "aspect_off_pct", 1), ("lines bend mm", "bend", 3),
          ("misread %", "pcer", 2))


def shape_of(row):
    return next((s for s, kinds in SHAPES.items() if row.get("group") in kinds), "other")


def ladder(rungs):
    """{shape: {heading: (cases, [mean on each rung])}} over the cases every rung has the measure for; the shape-off
    column is of the first rung alone and the size-off column of the others."""
    out = {}
    for shape in list(SHAPES) + ["other"]:
        cases = [c for c, r in rungs[-1].items() if shape_of(r) == shape]
        for head, key, _ in LADDER:
            own = [0] if key == "aspect_off_pct" else list(range(1, len(rungs))) if key == "size_off_pct" else list(range(len(rungs)))
            have = [c for c in cases if all(isinstance((rungs[i].get(c) or {}).get(key), (int, float)) for i in own)]
            if have and own:
                out.setdefault(shape, {})[head] = (len(have), [_mean([rungs[i][c][key] for c in have]) if i in own else None
                                                               for i in range(len(rungs))])
    return out


# ---------------------------------------------------------------- printing

def short(case):
    return case[-6:]


def num(v, digits):
    return "" if v is None else f"{v:.{digits}f}"


def by_kind(rows):
    kinds = {}
    for c, r in rows.items():
        kinds.setdefault(r.get("group", "?"), {})[c] = r
    return kinds


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("what", choices=("figures", "compare", "same", "thresholds", "ladder"))
    ap.add_argument("runs", nargs="+", help="results of tools/eval_loop.py; for compare the first is the plain run, the rest NAME=FILE")
    ap.add_argument("--documents", metavar="FILE", help='{"documents": {case: id}}; default: the document each result names')
    ap.add_argument("--draws", type=int, default=DRAWS)
    ap.add_argument("--kinds", action="store_true", help="compare: also by kind of page")
    ap.add_argument("--json", metavar="FILE", help="also write the tables as JSON (case numbers and figures only)")
    a = ap.parse_args()
    given = json.load(open(a.documents)).get("documents") if a.documents else None
    kept = {}

    if a.what == "figures":
        rows = cases_of(a.runs[0])
        docs = documents(rows, given)
        print(f"{len(rows)} scans of {len(docs)} documents; 90 % intervals by bootstrap over documents ({a.draws} draws)")
        print(f"  {'figure':<32}{'value':>9}{'scans':>7}{'docs':>6}{'low':>9}{'high':>9}")
        for name, v, n, nd, lo, hi in figures_table(rows, docs, a.draws):
            d = FIGURES[name][3]
            print(f"  {name:<32}{num(v, d):>9}{n:>7}{nd:>6}{num(lo, d):>9}{num(hi, d):>9}")
            kept[name] = {"value": v, "scans": n, "documents": nd, "low": lo, "high": hi}
        print("\nby kind of page (value, scans)")
        shown = ("outline right", "misread %", "numbers read %", "text lines bend mm", "rule bow mm (median page)", "gutter in tolerance",
                 "sheet points off mm", "app doubts the page")
        print(f"  {'kind':<16}{'scans':>6}" + "".join(f"{s[:17]:>19}" for s in shown))
        kept_kinds = {}
        for g, rs in sorted(by_kind(rows).items()):
            cells = ""
            for s in shown:
                v, n = figure(rs, s)
                cells += f"{'' if v is None else f'{num(v, FIGURES[s][3])} ({n})':>19}"
                kept_kinds.setdefault(g, {})[s] = [v, n]
            print(f"  {g:<16}{len(rs):>6}{cells}")
        kept["by kind"] = kept_kinds

    elif a.what == "thresholds":
        rows = cases_of(a.runs[0])
        counts, marked, close, just = thresholds(rows)
        print(f"outline right of {marked} marked: " + ", ".join(f"{counts[l]} at {l:.0f} %" for l in LIMITS))
        print(f"misses within {NEAR:.0f} points under 95 ({len(close)}): {' '.join(short(c) for c in close)}")
        print(f"right within {NEAR:.0f} points over 95 ({len(just)}): {' '.join(short(c) for c in just)}")
        kept = {"counts": {str(k): v for k, v in counts.items()}, "marked": marked, "near_misses": [short(c) for c in close],
                "near_rights": [short(c) for c in just]}

    elif a.what == "ladder":
        rungs = [cases_of(p) for p in a.runs]
        names = ("no depth", "plane", "full")[:len(rungs)]
        print("mean on each rung (" + " / ".join(names) + "), over the cases every rung has the measure for")
        for shape, cols in ladder(rungs).items():
            print(f"  {shape}")
            for head, key, d in LADDER:
                if head in cols:
                    n, vs = cols[head]
                    print(f"    {head:<16}{n:>4} cases  " + " / ".join(num(v, d) or "-" for v in vs))
        kept = {shape: {h: {"cases": n, "rungs": vs} for h, (n, vs) in cols.items()} for shape, cols in ladder(rungs).items()}

    elif a.what == "same":
        d = differences(cases_of(a.runs[0]), cases_of(a.runs[1]))
        n = len(set(cases_of(a.runs[0])) | set(cases_of(a.runs[1])))
        print(f"{n - len(d)} of {n} cases the same in both runs; {len(d)} differ")
        for c, keys in d.items():
            print(f"  {short(c)}: " + ", ".join(f"{k} {x!r} / {y!r}" for k, (x, y) in keys.items())[:300])
        kept = {"cases": n, "differ": {short(c): sorted(k) for c, k in d.items()}}

    else:
        base = cases_of(a.runs[0])
        docs = documents(base, given)
        for item in a.runs[1:]:
            label, _, path = item.partition("=")
            new = cases_of(path)
            print(f"\n== {label}: {len(set(base) & set(new))} cases in both runs ==")
            print(f"  {'figure':<32}{'cases':>6}{'before':>9}{'after':>9}{'change':>9}{'90 % low':>10}{'high':>8}{'better':>8}{'worse':>7}{'detectable':>12}")
            kept[label] = {}
            for name, n, before, after, lo, hi, better, worse in compare(base, new, docs, a.draws):
                d = FIGURES[name][3]
                det = detectable(base, new, docs, name)
                print(f"  {name:<32}{n:>6}{num(before, d):>9}{num(after, d):>9}{num(after - before, d):>9}{num(lo, d):>10}{num(hi, d):>8}"
                      f"{'' if better is None else better:>8}{'' if worse is None else worse:>7}{'' if det is None else num(det[0], d):>12}")
                kept[label][name] = {"cases": n, "before": before, "after": after, "low": lo, "high": hi, "better": better, "worse": worse,
                                     "detectable": det[0] if det else None}
            if a.kinds:
                shown = ("outline right", "misread %", "numbers read %", "text lines bend mm", "rule bow mm (median page)", "sheet points off mm",
                         "app doubts the page")
                print(f"  by kind (before > after, cases)\n  {'kind':<16}" + "".join(f"{s[:20]:>24}" for s in shown))
                kept[label]["by kind"] = {}
                for g, rs in sorted(by_kind(base).items()):
                    cells = ""
                    for s in shown:
                        pairs = paired(rs, new, s)
                        if pairs:
                            x, y = change(pairs, s)
                            d = FIGURES[s][3]
                            cells += f"{f'{num(x, d)} > {num(y, d)} ({len(pairs)})':>24}"
                            kept[label]["by kind"].setdefault(g, {})[s] = [x, y, len(pairs)]
                        else:
                            cells += f"{'':>24}"
                    print(f"  {g:<16}{cells}")
        print("\na paired count: documents mended needed for a gain at about 90 %, by documents broken: "
              + ", ".join(f"{l} broken > {flips_needed(l)} mended" for l in (0, 1, 2, 3, 5)))
    if a.json:
        json.dump(kept, open(a.json, "w"), indent=1)


if __name__ == "__main__":
    main()
