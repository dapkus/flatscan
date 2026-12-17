#!/usr/bin/env python3
"""The counts of docs/STAGES.md section 5, from the source, as a small table.

  tools/count_limits.py [--kit Packages/FlattenKit/Sources/FlattenKit]

Rows (each is a plain count, so the cleanup's progress is a number):
  lines in flattenCapture          the long overload (manifest:), signature to closing brace
  writes to options inside it      assignments through `options`, `meshOptions`, `trimOptions`
                                   (the copy `again` for the restart is shown apart)
  bare limits in the driver        numeric literals in code of flattenCapture (see below)
  bare limits per file             the same count, whole file, for the stage files
  options a caller can set         `public var` fields declared inside any `struct ...Options`

Every "Bare limits" row is also given as "named" and "unnamed". A literal is named when it is
the whole initial value of a `let` or `var` (`private let gapLimit: Double = 3.5`, an option's
default `public var minConfidence: Float = 0.5`); it is unnamed when it stands inside an
expression. Named + unnamed = the "Bare limits" figure, which is counted as before.

A bare limit is a numeric literal in code, not in a comment or a string, other than
0, 1, 2 and 0.5 (counting, halving and the identity are not limits). `0.12 * x` counts one;
`1e-6` counts one; a literal in a line that is an array subscript still counts. This is
a deliberately plain count: the same rule before and after is what matters
(docs/STAGES.md section 4, pull request 16: "the same set of values before and after").

Not counted here (done by reading, see docs/STAGES.md section 5): locals alive at the
end of the driver; judgements with more than one owning file; rule switches ablate.py reaches.
"""
import argparse, os, re, sys

NUM = re.compile(r'(?<![\w.])(?:\d[\d_]*\.\d[\d_]*(?:[eE][-+]?\d+)?|\d[\d_]*[eE][-+]?\d+|\d[\d_]*)(?![\w.])|(?<![\w])\.\d+')
IGNORE = {"0", "1", "2", "0.5", "0.0", "1.0", "2.0"}
STAGES = {
    "PageEdges": ["PageEdges.swift"],
    "SheetMesh": ["SheetMesh.swift"],
    "Trim": ["Trim.swift"],
    "stage files and PaperModel": None,
    "clean (Shading, SeamLight, EdgeStraighten, LinePolish)":
        ["Shading.swift", "SeamLight.swift", "EdgeStraighten.swift", "LinePolish.swift"],
}


def code_lines(text):
    """Yield (lineno, line) with comments and string literals blanked (block comments and multi-line strings too)."""
    in_block = False
    in_multi = False
    for n, line in enumerate(text.split("\n"), 1):
        out, i = [], 0
        while i < len(line):
            two = line[i:i + 2]
            if in_block:
                if two == "*/": in_block = False; i += 2
                else: i += 1
                continue
            if in_multi:
                if line[i:i + 3] == '"""': in_multi = False; i += 3
                else: i += 1
                continue
            if two == "//": break
            if two == "/*": in_block = True; i += 2; continue
            if line[i:i + 3] == '"""': in_multi = True; i += 3; continue
            if line[i] == '"':
                i += 1
                while i < len(line) and line[i] != '"':
                    i += 2 if line[i] == "\\" else 1
                i += 1
                out.append('""')
                continue
            out.append(line[i]); i += 1
        yield n, "".join(out)


NAMED = re.compile(r'^\s*(?:(?:public|private|fileprivate|internal|static|final|lazy)\s+)*(?:let|var)\s+\w+\s*'
                   r'(?::\s*[\w<>\[\]?.]+)?\s*=\s*-?(?:\d[\d_]*\.?[\d_]*(?:[eE][-+]?\d+)?|\.\d+)\s*$')


def limits(lines, named=False):
    """Count the literals; with named=True only those that are a declaration's whole initial value."""
    c = 0
    for _, l in lines:
        is_named = bool(NAMED.match(l))
        for m in NUM.finditer(l):
            if m.group(0).replace("_", "") not in IGNORE and (not named or is_named):
                c += 1
    return c


def driver_span(text):
    lines = text.split("\n")
    start = next(i for i, l in enumerate(lines) if l.startswith("public func flattenCapture(manifest:"))
    end = next(i for i in range(start, len(lines)) if lines[i] == "}")
    return start + 1, end + 1  # 1-based, inclusive


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--kit", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "..",
                                                  "Packages", "FlattenKit", "Sources", "FlattenKit"))
    a = ap.parse_args()
    rows = []
    fc = open(os.path.join(a.kit, "FlattenCapture.swift")).read()
    s, e = driver_span(fc)
    drv = [(n, l) for n, l in code_lines(fc) if s <= n <= e]
    rows.append(("Lines in flattenCapture", "%d (FC:%d-%d)" % (e - s + 1, s, e)))
    w = re.compile(r'\b(options|meshOptions|trimOptions)(\.\w+)+\s*(?<![=!<>])(=|\+=|-=|\*=)(?!=)')
    again = re.compile(r'\bagain(\.\w+)+\s*(?<![=!<>])(=|\+=|-=|\*=)(?!=)')
    writes = [n for n, l in drv if w.search(l)]
    rows.append(("Writes to options inside it", "%d (lines %s)" % (len(writes), ", ".join(map(str, writes)))))
    rows.append(("Writes to the restart's copy (again)", str(len([1 for n, l in drv if again.search(l)]))))
    rows.append(("Bare limits in the driver", "%d (named %d, unnamed %d)" % (limits(drv), limits(drv, True), limits(drv) - limits(drv, True))))
    for name, files in STAGES.items():
        if files is None:
            files = sorted("Stages/" + f for f in os.listdir(os.path.join(a.kit, "Stages")) if f.endswith(".swift")) + ["PaperModel.swift"]
        t = nm = 0
        for f in files:
            ls = list(code_lines(open(os.path.join(a.kit, f)).read()))
            t += limits(ls); nm += limits(ls, True)
        rows.append(("Bare limits, " + name, "%d (named %d, unnamed %d)" % (t, nm, t - nm)))
    opts = 0
    for f in sorted(os.listdir(a.kit)):
        if not f.endswith(".swift"): continue
        depth, inside = 0, []
        for _, l in code_lines(open(os.path.join(a.kit, f)).read()):
            if re.search(r'\bstruct\s+\w*Options\b', l) and "{" in l:
                inside.append(depth)
            if inside and re.match(r'\s*public var\b', l):
                opts += 1
            depth += l.count("{") - l.count("}")
            while inside and depth <= inside[-1]:
                inside.pop()
    rows.append(("Options a caller can set", str(opts)))
    wd = max(len(r[0]) for r in rows)
    for k, v in rows:
        print("%-*s  %s" % (wd, k, v))


if __name__ == "__main__":
    main()
