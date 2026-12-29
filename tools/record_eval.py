#!/usr/bin/env python3
"""Records a finished run of the evaluation as numbers, for the release's report.

  python3 tools/record_eval.py OUT/results/latest.json
  python3 tools/record_eval.py OUT/results/latest.json --repo DIR    # the kit scored is another checkout's

OUT is eval_loop's --out. Writes tools/verified/<kit key>-mac.json or -linux.json
in this checkout, to be committed. docs/EVAL_LOOP.md, "Recording a run".

The repository is public and the scans are private. So a record is made from the
list FIELDS below and nothing else: counts, measures, two keys, and lists of case
numbers. A field that is not on the list, or a value that is not of its kind, is
refused, on writing and again on reading. No free text and no path fits any of them.

One file for each platform: the Mac and Linux are run by different sessions on
different days, and neither may write over the other's.
"""
import argparse, collections, glob, hashlib, json, math, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
RECORDS = os.path.join(HERE, "verified")
sys.path.insert(0, HERE)         # `python3 -I` leaves it out
import eval_loop  # noqa: E402

FAILED = ("crashed", "no-picture", "tool-error")      # eval_loop's flags for a scan that gave no page


# MARK: The list

def text(pattern):
    return lambda v: isinstance(v, str) and re.fullmatch(pattern, v, re.ASCII) is not None


def count(v):
    return type(v) is int and 0 <= v < 100_000


def measure(v):
    return type(v) in (int, float) and math.isfinite(v) and 0 <= v < 10_000


def cases(v):
    """Case numbers: the time of day a scan was made, with its date where two share a time."""
    return isinstance(v, list) and all(map(text(r"(\d{8}-)?\d{6}"), v)) and v == sorted(set(v))


def maybe(kind):
    return lambda v: v is None or kind(v)


KEY = text(r"[0-9a-f]{12}")
FIELDS = {
    "kit": KEY,                             # eval_loop.kit_hash: names the code that was scored
    "version": text(r"\d{1,3}(\.\d{1,3}){1,2}"),
    "date": text(r"20\d\d-[01]\d-[0-3]\d"),
    "platform": text("mac|linux"),
    "app_reader": text("none|[0-9a-f]{12}"),
    "set": text("dev"),
    "scans": count,
    "outline_marked": count,                # scans whose page is marked by eye
    "outline_right": count,
    "outline_wrong": cases,
    "gutter_marked": count,
    "gutter_right": count,                  # cut within the mark's tolerance
    "gutter_wrong": cases,
    "gutter_worst_mm": maybe(measure),
    "verdict_caught": count,                # the app doubts the page and so does the eye
    "verdict_missed": count,                # only the eye does
    "verdict_false": count,                 # only the app does
    "verdict_quiet": count,                 # neither
    "app_reader_misread_pct": maybe(measure),
    "app_reader_pages": count,
    "rules_pages": count,                   # pages of books looked at for a printed rule
    "rules_found": count,
    "rules_median_mm": maybe(measure),
    "rules_over_1mm": count,
    "rules_worst_mm": maybe(measure),
    "failed": cases,                        # crashed, or gave no picture
    "against": maybe(KEY),                  # the kit the next two are against (eval_loop --against)
    "pictures_changed": maybe(count),       # scans whose picture is not the same bytes
    "worse": maybe(cases),
}


def check(record):
    """The record, or ValueError. Names a bad field only if its name is on the list: the rest could be anything."""
    if not isinstance(record, dict):
        raise ValueError("a record is one JSON object")
    strange = set(record) - set(FIELDS)
    if strange:
        raise ValueError(f"{len(strange)} field(s) not on the list")
    for name, kind in FIELDS.items():
        if name not in record:
            raise ValueError(f"no {name}")
        if not kind(record[name]):
            raise ValueError(f"{name} is not of its kind")
    r = record
    if (r["platform"] == "mac") != (r["app_reader"] != "none"):
        raise ValueError("a Mac record has the app's reader, a Linux one has not")
    for what in ("outline", "gutter"):
        if r[f"{what}_right"] + len(r[f"{what}_wrong"]) != r[f"{what}_marked"] or r[f"{what}_marked"] > r["scans"]:
            raise ValueError(f"the {what} figures do not add up")
    return record


def file_name(record):
    return f"{record['kit']}-{record['platform']}.json"


def load(folder=RECORDS):
    """{(kit, platform): record}. A file that is refused is named on stderr and left out: it must not stop a report."""
    out = {}
    for path in sorted(glob.glob(os.path.join(folder, "*.json"))):
        try:
            with open(path, encoding="utf-8") as f:
                record = check(json.load(f))
            if os.path.basename(path) != file_name(record):
                raise ValueError("the file is not named after its kit and platform")
            out[record["kit"], record["platform"]] = record
        except (OSError, ValueError) as e:
            print(f"::warning::{os.path.basename(path)} is no record: {e}", file=sys.stderr)
    return out


# MARK: Making one

def numbers(names):
    """{case name: its number}. ValueError for a name that does not end in a date and a time."""
    found = {}
    for n in names:
        m = re.search(r"(\d{8})-(\d{6})$", n, re.ASCII)
        if not m:
            raise ValueError("a case is not named by its date and time")
        found[n] = m
    times = collections.Counter(m[2] for m in found.values())
    return {n: m[2] if times[m[2]] == 1 else m[0] for n, m in found.items()}


def pictures(folder):
    """{file name: hash} of a scan's kept pictures; {} when they are gone."""
    out = {}
    for name in ("flattened.jpg", "flattened-page1.jpg", "flattened-page2.jpg"):
        path = os.path.join(folder, name)
        if os.path.exists(path):
            with open(path, "rb") as f:
                out[name] = hashlib.sha1(f.read()).hexdigest()
    return out


def changed(now, before, names):
    """How many scans have other pictures. None unless both runs' pictures are still there."""
    if not (os.path.isdir(now) and os.path.isdir(before)):
        return None
    pairs = [(pictures(os.path.join(now, n)), pictures(os.path.join(before, n))) for n in names]
    if not any(a for a, _ in pairs) or not any(b for _, b in pairs):
        return None
    return sum(a != b for a, b in pairs)


def outline_right(row):
    from page_scores import RIGHT_OVERLAP
    return row.get("ovl") is not None and row["ovl"] >= 100 * RIGHT_OVERLAP


def gutter_lost(row, was):
    return bool((was.get("gutter_mark") or {}).get("right")) and not (row.get("gutter_mark") or {"right": True})["right"]


def make(run, version, base=None):
    """The record of one run. `run` and `base` are what eval_loop writes; `base` is the run it was set against."""
    import page_scores, straight_rule
    meta, rows = run["meta"], run["cases"]
    if meta["set"] != "dev" or meta["variant"]:
        raise ValueError("only a plain run of the whole dev set is recorded: no --cases, no --variant, no other set")
    number = numbers(rows)

    def listed(pick):
        return sorted(number[n] for n, r in rows.items() if pick(r))

    marked = [r for r in rows.values() if r.get("marked_page")]
    gutters = [r["gutter_mark"] for r in rows.values() if r.get("gutter_mark")]
    misses = [g["off"] for g in gutters if g.get("unit") == "mm" and "off" in g]
    verdicts = page_scores.verdict_counts(rows.values())
    pages = [p for r in rows.values() if isinstance(r.get("rules"), list) for p in r["rules"]]
    bows = [h["bow"] for h in map(straight_rule.headline, pages) if h]
    read = page_scores.means(rows.values(), "vcer")
    record = {
        "kit": meta["kit"], "version": version, "date": meta["when"][:10], "platform": meta["platform"],
        "app_reader": "none" if meta["app_reader"] == "-" else meta["app_reader"], "set": meta["set"], "scans": len(rows),
        "outline_marked": len(marked), "outline_right": sum(map(outline_right, marked)),
        "outline_wrong": listed(lambda r: r.get("marked_page") and not outline_right(r)),
        "gutter_marked": len(gutters), "gutter_right": sum(bool(g["right"]) for g in gutters),
        "gutter_wrong": listed(lambda r: r.get("gutter_mark") and not r["gutter_mark"]["right"]),
        "gutter_worst_mm": max(misses, default=None),
        "verdict_caught": verdicts["hit"], "verdict_missed": verdicts["miss"],
        "verdict_false": verdicts["false alarm"], "verdict_quiet": verdicts["quiet"],
        "app_reader_misread_pct": round(read[0], 2) if read else None, "app_reader_pages": read[2] if read else 0,
        "rules_pages": len(pages), "rules_found": len(bows),
        "rules_median_mm": round(page_scores.median(bows), 2) if bows else None,
        "rules_over_1mm": sum(b > 1 for b in bows), "rules_worst_mm": round(max(bows), 2) if bows else None,
        "failed": listed(lambda r: set(r.get("flags", [])) & set(FAILED)),
        "against": None, "pictures_changed": None, "worse": None,
    }
    if base:
        if base["meta"]["platform"] != meta["platform"] or base["meta"]["variant"]:
            raise ValueError("the run it was set against is a variant, or another platform's")
        both = [n for n in rows if n in base["cases"]]
        was = base["cases"]
        record.update({
            "against": base["meta"]["kit"],
            "pictures_changed": changed(meta["pictures"], base["meta"]["pictures"], both),
            # The eval's own rule for a case that got worse, and a lost gutter, which that rule leaves out.
            "worse": sorted(number[n] for n in both
                            if eval_loop.against(rows[n], was[n])[1] < 0 or gutter_lost(rows[n], was[n])),
        })
    return check(record)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("results", help="OUT/results/latest.json, or another of the runs kept there")
    ap.add_argument("--repo", default=REPO, help="the checkout that was scored (default: this one)")
    a = ap.parse_args()
    with open(a.results, encoding="utf-8") as f:
        run = json.load(f)
    if eval_loop.kit_hash(a.repo) != run["meta"]["kit"]:
        sys.exit("the kit in this checkout is not the one that was scored; give the scored checkout with --repo")
    with open(os.path.join(a.repo, "App", "project.yml"), encoding="utf-8") as f:
        version = re.search(r'MARKETING_VERSION: "([^"]+)"', f.read())[1]
    base = None
    if run["meta"].get("against"):
        kept = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(a.results))), "baselines")
        with open(os.path.join(kept, run["meta"]["against"] + ".json"), encoding="utf-8") as f:
            base = json.load(f)
    try:
        record = make(run, version, base)
    except ValueError as e:
        sys.exit(f"not recorded: {e}")
    os.makedirs(RECORDS, exist_ok=True)
    path = os.path.join(RECORDS, file_name(record))
    with open(path, "w", encoding="utf-8") as f:
        # One field a line, with its list on the same line: easy to read in a diff.
        f.write("{\n" + ",\n".join(f' "{k}": {json.dumps(v)}' for k, v in record.items()) + "\n}\n")
    print(path)


if __name__ == "__main__":
    main()
