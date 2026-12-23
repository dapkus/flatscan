#!/usr/bin/env python3
"""Are two builds' pictures the same bytes? (docs/STAGES.md section 4)

  tools/same_bytes.py hash OUT_DIR [-o LIST]      # write the sorted list "sha1  case/file"
  tools/same_bytes.py compare A.txt B.txt         # name the cases that differ; exit 1 if any

OUT_DIR is an eval_loop --out directory: it holds runs/<kit-hash>/<case>/flattened.jpg
and plain.jpg (plain.jpg only where one was made), and for a book cut at its gutter
flattened-page1.jpg and flattened-page2.jpg. With several kit hashes under
runs/, give --kit HASH. Lines starting with '#' in a list are comments.
"""
import argparse, hashlib, os, sys


def hash_dir(out, kit=None):
    runs = os.path.join(out, "runs")
    kits = sorted(os.listdir(runs))
    if kit:
        kits = [k for k in kits if k.startswith(kit)]
    if len(kits) != 1:
        sys.exit("need exactly one kit hash under %s, found %s; use --kit" % (runs, kits))
    base = os.path.join(runs, kits[0])
    lines = []
    for case in sorted(os.listdir(base)):
        for name in ("flattened.jpg", "plain.jpg", "flattened-page1.jpg", "flattened-page2.jpg"):
            p = os.path.join(base, case, name)
            if os.path.isfile(p):
                with open(p, "rb") as f:
                    lines.append("%s  %s/%s" % (hashlib.sha1(f.read()).hexdigest(), case, name))
    return sorted(lines, key=lambda l: l.split("  ", 1)[1])


def read_list(path):
    d = {}
    for l in open(path):
        l = l.rstrip("\n")
        if not l or l.startswith("#"):
            continue
        h, name = l.split("  ", 1)
        d[name] = h
    return d


def compare(a, b):
    A, B = read_list(a), read_list(b)
    bad = {}
    for name in sorted(set(A) | set(B)):
        if A.get(name) != B.get(name):
            why = "only in " + (b if name not in A else a) if (name not in A or name not in B) else "differs"
            bad.setdefault(name.split("/")[0], []).append("%s (%s)" % (name.split("/", 1)[1], why))
    print("compared %d files in %d cases; %d cases differ" %
          (len(set(A) | set(B)), len({n.split('/')[0] for n in set(A) | set(B)}), len(bad)))
    for case, items in bad.items():
        print("  %s: %s" % (case, ", ".join(items)))
    return 1 if bad else 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    h = sub.add_parser("hash"); h.add_argument("out"); h.add_argument("-o", "--output"); h.add_argument("--kit")
    h.add_argument("--header", help="comment lines to put first (use \\n between)")
    c = sub.add_parser("compare"); c.add_argument("a"); c.add_argument("b")
    a = ap.parse_args()
    if a.cmd == "hash":
        text = ""
        if a.header:
            text += "".join("# %s\n" % l for l in a.header.split("\\n"))
        text += "\n".join(hash_dir(a.out, a.kit)) + "\n"
        if a.output:
            open(a.output, "w").write(text)
        else:
            sys.stdout.write(text)
    else:
        sys.exit(compare(a.a, a.b))


if __name__ == "__main__":
    main()
