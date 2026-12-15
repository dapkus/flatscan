#!/usr/bin/env python3
"""Unblind a judge's verdicts and add them up by variant.

  tally.py OUT/private/key.json verdicts.jsonl [second-judge.jsonl]
           [--truth DIR] [--panels OUT] [--json result.json]

Per variant: wins, ties and losses on reading; defects by kind; mean looks;
how its transcripts compare. With two verdict files, how far the two judges
agree (Cohen's kappa on the winner). Every verdict of cut content or altered
characters is listed with its panel, for a person to look at.

Transcripts. The judge writes down what it can read in each copy.
  unread   share of its characters the judge marked unreadable
  apart    with three or more variants: edits from the transcript the others
           agree with most (the one nearest all the rest), per 100
           characters. With two variants: edits between the two.
  wrong    with --truth: for each transcribed line, the fewest edits to match
           some stretch of the case's reference text, per 100 characters
           read. A region shows only part of a page, so this measures what
           was read wrongly, not what was missed; `read` (characters read)
           stands beside it.

Evaluation only.
"""
import argparse, json, os, re, sys
from collections import Counter, defaultdict

import numpy as np

DEFECTS = ["cut", "smeared", "ghosted", "altered", "faint_lost", "warped", "stain_shadow"]
BLANK = "▯"

try:                                   # the same scoring as tools/read_score.py
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
    from read_score import semi_global, ns
except Exception:                      # that file is absent or lacks its imports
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


def edits(a, b):
    """Edit distance between two strings."""
    if not a:
        return len(b)
    if not b:
        return len(a)
    hb = np.frombuffer(b.encode("utf-32-le"), np.uint32)
    idx = np.arange(len(hb) + 1)
    prev = idx.astype(np.int64)
    for i, ch in enumerate(a, 1):
        cost = (hb != ord(ch)).astype(np.int64)
        e = np.empty_like(prev)
        e[0] = i
        e[1:] = np.minimum(prev[1:] + 1, prev[:-1] + cost)
        prev = np.minimum.accumulate(e - idx) + idx
    return int(prev[-1])


def load_verdicts(path):
    head, rows = {}, {}
    for line in open(path, encoding="utf-8"):
        line = line.strip()
        if not line:
            continue
        d = json.loads(line)
        if "id" in d:
            rows[d["id"]] = d
        else:
            head.update(d)
    return head, rows


def winner(verdict, letters):
    """The verdict's winner as a variant name, 'tie' or 'none'."""
    m = verdict.get("most_readable")
    if m in letters:
        return letters[m]
    return m if m in ("tie", "none") else None


def kappa(pairs):
    if not pairs:
        return None
    n = len(pairs)
    agree = sum(a == b for a, b in pairs) / n
    ca, cb = Counter(a for a, _ in pairs), Counter(b for _, b in pairs)
    chance = sum(ca[k] * cb[k] for k in set(ca) | set(cb)) / (n * n)
    return 1.0 if chance >= 1 else (agree - chance) / (1 - chance)


def tally(key, verdicts, truth_dir=None, panels_root=None):
    variants = key["variants"]
    stats = {v: {"win": 0, "tie": 0, "loss": 0, "defects": Counter(), "cut": 0, "looks": [],
                 "chars": 0, "blank": 0, "apart": 0, "apart_chars": 0, "wrong": 0, "read": 0}
             for v in variants}
    by_kind = defaultdict(lambda: {v: Counter() for v in variants})
    flags, broken, missing = [], [], []
    truths = {}
    for pid, k in key["panels"].items():
        v = verdicts.get(pid)
        if v is None:
            missing.append(pid); continue
        letters = k["letters"]
        if v.get("same_region") is False:
            broken.append(pid)
        w = winner(v, letters)
        if w is not None and k["kind"] != "page":
            for name in variants:
                if w == "tie" or w == "none":
                    outcome = "tie"
                else:
                    outcome = "win" if name == w else "loss"
                stats[name][outcome] += 1; by_kind[k["kind"]][name][outcome] += 1
        for letter, name in letters.items():
            s = stats[name]
            for d in (v.get("defects") or {}).get(letter, []) or []:
                if d in DEFECTS:
                    s["defects"][d] += 1
                    if d in ("cut", "altered"):
                        flags.append((pid, name, d, k["case"], k["kind"]))
            if (v.get("cut_content") or {}).get(letter) is True:
                s["cut"] += 1
                flags.append((pid, name, "cut_content", k["case"], k["kind"]))
            look = (v.get("looks") or {}).get(letter)
            if isinstance(look, (int, float)):
                s["looks"].append(float(look))
        texts = {letters[l]: t for l, t in (v.get("transcripts") or {}).items() if l in letters and isinstance(t, str)}
        if len(texts) >= 2:
            flat = {n: ns(t) for n, t in texts.items()}
            for n, t in flat.items():
                stats[n]["chars"] += len(t); stats[n]["blank"] += t.count(BLANK)
            names = list(flat)
            if len(names) >= 3:
                total = {n: sum(edits(flat[n], flat[m]) for m in names if m != n) for n in names}
                centre = min(names, key=lambda n: (total[n], n))
                for n in names:
                    stats[n]["apart"] += edits(flat[n], flat[centre]); stats[n]["apart_chars"] += max(1, len(flat[centre]))
            else:
                d = edits(flat[names[0]], flat[names[1]])
                for n in names:
                    stats[n]["apart"] += d; stats[n]["apart_chars"] += max(1, max(len(flat[m]) for m in names))
            if truth_dir:
                case = k["case"]
                if case not in truths:
                    path = next((os.path.join(truth_dir, f) for f in sorted(os.listdir(truth_dir))
                                 if f.endswith(".txt") and (f[:-4] == case or f[:-4].endswith(case) or case.endswith(f[:-4]))), None)
                    truths[case] = " ".join(ns(l) for l in open(path, encoding="utf-8")
                                            if ns(l) and not l.startswith("#")) if path else None
                hay = truths[case]
                if hay:
                    for n, t in texts.items():
                        for line in t.split("\n"):
                            line = ns(line.replace(BLANK, ""))
                            if len(line) >= 4:
                                stats[n]["wrong"] += semi_global(line, hay); stats[n]["read"] += len(line)
    result = {"variants": {}, "by_kind": {}, "flags": [], "broken_panels": broken, "unjudged": missing,
              "judged": len(key["panels"]) - len(missing)}
    for name, s in stats.items():
        result["variants"][name] = {
            "win": s["win"], "tie": s["tie"], "loss": s["loss"],
            "defects": {d: s["defects"][d] for d in DEFECTS}, "cut_content": s["cut"],
            "looks": round(float(np.mean(s["looks"])), 2) if s["looks"] else None,
            "unread_pct": round(100 * s["blank"] / s["chars"], 2) if s["chars"] else None,
            "apart_pct": round(100 * s["apart"] / s["apart_chars"], 2) if s["apart_chars"] else None,
            "wrong_pct": round(100 * s["wrong"] / s["read"], 2) if s["read"] else None,
            "read_chars": s["read"] if truth_dir else s["chars"]}
    for kind, d in by_kind.items():
        result["by_kind"][kind] = {n: dict(c) for n, c in d.items()}
    for pid, name, what, case, kind in flags:
        result["flags"].append({"panel": os.path.join(panels_root or "", "panels", pid + ".png"), "id": pid,
                                "variant": name, "what": what, "case": case, "kind": kind})
    return result


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("key")
    ap.add_argument("verdicts")
    ap.add_argument("second", nargs="?")
    ap.add_argument("--truth", help="folder of <case>.txt references (private)")
    ap.add_argument("--panels", help="the folder that holds panels/, to print full paths")
    ap.add_argument("--json")
    a = ap.parse_args(argv)
    key = json.load(open(a.key))
    head, verdicts = load_verdicts(a.verdicts)
    if head.get("blind") is False:
        print("WARNING: this judge says it was not blind.")
    r = tally(key, verdicts, a.truth, a.panels or os.path.dirname(os.path.dirname(os.path.abspath(a.key))))
    print(f"{r['judged']} of {len(key['panels'])} panels judged"
          + (f"; {len(r['broken_panels'])} called broken: {', '.join(r['broken_panels'])}" if r["broken_panels"] else ""))
    print(f"\n{'variant':16} {'win':>4} {'tie':>4} {'loss':>4} {'looks':>6} {'unread%':>8} {'apart%':>7} {'wrong%':>7}  defects")
    for name, s in r["variants"].items():
        d = ", ".join(f"{k} {n}" for k, n in s["defects"].items() if n) or "none"
        fmt = lambda x: "-" if x is None else f"{x:.2f}"
        print(f"{name:16} {s['win']:4} {s['tie']:4} {s['loss']:4} {fmt(s['looks']):>6} {fmt(s['unread_pct']):>8} "
              f"{fmt(s['apart_pct']):>7} {fmt(s['wrong_pct']):>7}  {d}" + (f"; cut content {s['cut_content']}" if s["cut_content"] else ""))
    if r["by_kind"]:
        print("\nby kind (win/tie/loss):")
        for kind, d in sorted(r["by_kind"].items()):
            print(f"  {kind:12} " + "  ".join(f"{n} {c.get('win', 0)}/{c.get('tie', 0)}/{c.get('loss', 0)}" for n, c in d.items()))
    if r["flags"]:
        print("\nfor a person to look at:")
        for f in r["flags"]:
            print(f"  {f['panel']}: {f['variant']} — {f['what']} ({f['case']}, {f['kind']})")
    if a.second:
        head2, second = load_verdicts(a.second)
        pairs = []
        for pid, k in key["panels"].items():
            if pid in verdicts and pid in second and k["kind"] != "page":
                w1, w2 = winner(verdicts[pid], k["letters"]), winner(second[pid], k["letters"])
                if w1 is not None and w2 is not None:
                    pairs.append((w1, w2))
        kp = kappa(pairs)
        same = sum(x == y for x, y in pairs)
        r["agreement"] = {"panels": len(pairs), "same": same, "kappa": None if kp is None else round(kp, 3)}
        print(f"\ntwo judges: same winner on {same} of {len(pairs)} panels" + (f", kappa {kp:.2f}" if kp is not None else ""))
        r2 = tally(key, second, a.truth, a.panels)
        r["second"] = r2["variants"]
        print("second judge: " + "  ".join(f"{n} {s['win']}/{s['tie']}/{s['loss']}" for n, s in r2["variants"].items()))
    if a.json:
        json.dump(r, open(a.json, "w"), indent=1)
    return 0


if __name__ == "__main__":
    sys.exit(main())
