#!/usr/bin/env python3
"""The evaluation loop: score one build of FlattenKit on a fixed set of captures.

  tools/eval_loop.py --captures ~/flatscan-captures                  # dev set
  tools/eval_loop.py --captures DIR --set quick                      # ten cases
  tools/eval_loop.py --captures DIR --save-baseline NAME             # keep it
  tools/eval_loop.py --captures DIR --against NAME                   # compare
  tools/eval_loop.py --captures DIR --variant "--no-polish"          # extra flags
  tools/eval_loop.py --captures DIR --cases 142125,083612            # some cases

It builds the analyser from this checkout (once per state of Packages/FlattenKit),
runs it on each capture as the app does (best still, net flattening, 300 dpi,
10 megapixel cap, default shading), scores the flattened page, and prints a
table by page condition. See docs/EVAL_LOOP.md for what each number means.

The captures are private: they live in another repository and are passed with
--captures. Results go to --out (outside this repository by default). Nothing
here is linked into the app or FlattenKit; the tool knows the test sheets, the
app must not.
"""
import argparse, concurrent.futures as cf, fcntl, hashlib, json, math, os, re, shlex, shutil
import subprocess, sys, time, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
DEFAULT_OUT = "/tmp/claude-0/s/729248745133/scratchpad/evalloop"
SCORER = 4                       # bump when the scoring changes, so old cached scores are not reused
SWIFT_IMAGE = "swift:6.0-noble"
APP_FLAGS = ["--lean", "--mesh", "--dpi", "300", "--max-pixels", "10000000"]
BARS = "bars 143.1/190.8"        # the test prints came out at 0.954 size; their scale bars measure this
LETTER = (279.4, 215.9)
A_CORNERS = 432

# Page condition of the printed test sheets, by the time of day they were scanned.
V2_DAY = "20261214"
V2_WINDOWS = [("flat", "141400", "141700"), ("across", "142100", "142800"),
              ("lengthwise", "142900", "143100"), ("thirds", "143400", "143900"),
              ("crumpled", "144700", "145000"), ("folded", "155200", "155400")]
# Real mail, by the last six digits of the case name. These have reference transcripts.
MAIL = {
    "mail-flat": "083115 083127 083143 083404 154558 154622 094301 201103 201151 201227 201356 201413 154406 154514",
    "mail-curled": "083612 083624 083754 083800 083806",
    "mail-zigzag": "084054 084110 201726",
    "receipts": "083208 084030",
    "handwriting": "121717 121740",
}
GROUPS = [g for g, _, _ in V2_WINDOWS] + list(MAIL)
QUICK = "141413 142125 142630 143058 143550 144735 144808 083115 083612 084054".split()

# name, unit, lower is better, floor below which a change is "no change"
GEOMETRY = [("sim", 0.03), ("hom", 0.03), ("local30", 0.03), ("p95", 0.06)]
COLUMNS = ["sim", "hom", "local30", "p95", "found", "cer", "key", "bend", "sec"]
LOWER_BETTER = {"sim", "hom", "local30", "p95", "cer", "bend", "sec"}


def sh(cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, **kw)


def sha(*paths):
    h = hashlib.sha1()
    for p in paths:
        h.update(open(p, "rb").read() if os.path.exists(p) else b"-")
    return h.hexdigest()


# ---------------------------------------------------------------- the set

def manifest(captures):
    """Every scored case: name -> {sheet, group, heldout}."""
    cases = {}
    index = os.path.join(captures, "cases", "INDEX.md")
    cols = None
    for line in open(index, encoding="utf-8"):
        if not line.startswith("|"):
            cols = None
            continue
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if cells and cells[0] == "Case":
            cols = cells
            continue
        if not cols or "Sheet" not in cols or "Held out" not in cols or len(cells) < len(cols):
            continue
        m = re.match(r"`([\w-]+-" + V2_DAY + r"-(\d{6}))`", cells[0])
        sheet = cells[cols.index("Sheet")][:1]
        if not m or sheet not in "ABCD" or not sheet:
            continue
        group = next((g for g, a, b in V2_WINDOWS if a <= m.group(2) <= b), None)
        if group:
            cases[m.group(1)] = {"sheet": sheet, "group": group,
                                 "heldout": "yes" in cells[cols.index("Held out")].lower()}
    names = sorted(os.listdir(os.path.join(captures, "cases")))
    for group, tails in MAIL.items():
        for tail in tails.split():
            hit = [n for n in names if n.endswith("-" + tail)]
            if len(hit) == 1:
                cases[hit[0]] = {"sheet": "mail", "group": group, "heldout": False}
            else:
                print(f"warning: {len(hit)} cases end in {tail}; skipped", file=sys.stderr)
    return cases


def pick(cases, which, only):
    if only:
        want = [w.strip() for w in only.split(",") if w.strip()]
        out = {}
        for w in want:
            hit = [c for c in cases if c == w or c.endswith(w)]
            if len(hit) != 1:
                sys.exit(f"--cases: {w} matches {len(hit)} cases")
            out[hit[0]] = cases[hit[0]]
        return out
    if which == "dev":
        return {c: v for c, v in cases.items() if not v["heldout"]}
    if which == "heldout":
        return {c: v for c, v in cases.items() if v["heldout"]}
    if which == "quick":
        return {c: v for c, v in cases.items() if c[-6:] in QUICK and not v["heldout"]}
    return dict(cases)


# ---------------------------------------------------------------- captures, prepared once

def prepare(captures, case, cache):
    """Unpack a capture for the Linux analyser: the best still as PPM, depth as it is."""
    dst = os.path.join(cache, case)
    if os.path.exists(os.path.join(dst, ".ready")):
        return dst
    from PIL import Image
    Image.MAX_IMAGE_PIXELS = None
    tmp = dst + f".tmp{os.getpid()}"
    shutil.rmtree(tmp, ignore_errors=True)
    os.makedirs(tmp)
    with zipfile.ZipFile(os.path.join(captures, "cases", case, case + ".zip")) as z:
        by_name = {os.path.basename(n): n for n in z.namelist() if not n.endswith("/")}
        man = json.loads(z.read(by_name["capture.json"]))
        stills = man.get("stills") or []
        best = man.get("bestStillIndex", stills[0]["index"] if stills else 0)
        still = next((s for s in stills if s["index"] == best), stills[0])
        for base, name in by_name.items():
            if base.startswith(("depth_", "conf_")) or base == still["imageFile"]:
                with z.open(name) as src, open(os.path.join(tmp, base), "wb") as out:
                    shutil.copyfileobj(src, out)
    jpg = os.path.join(tmp, still["imageFile"])
    ppm = os.path.splitext(still["imageFile"])[0] + ".ppm"
    Image.open(jpg).convert("RGB").save(os.path.join(tmp, ppm))
    os.remove(jpg)
    still["imageFile"] = ppm
    man["evalStillIndex"] = still["index"]
    json.dump(man, open(os.path.join(tmp, "capture.json"), "w"))
    open(os.path.join(tmp, ".ready"), "w").close()
    shutil.rmtree(dst, ignore_errors=True)
    os.rename(tmp, dst)
    return dst


# ---------------------------------------------------------------- the analyser, built once

def kit_hash(repo):
    """A name for the present state of Packages/FlattenKit, uncommitted edits included."""
    kit = os.path.join(repo, "Packages", "FlattenKit")
    h = hashlib.sha1()
    files = [os.path.join(kit, "Package.swift")]
    for root, dirs, names in os.walk(os.path.join(kit, "Sources")):
        dirs.sort()
        files += [os.path.join(root, n) for n in sorted(names)]
    for f in files:
        h.update(os.path.relpath(f, kit).encode())
        h.update(open(f, "rb").read())
    return h.hexdigest()[:12]


def build(repo, out, rebuild=False):
    key = kit_hash(repo)
    bindir = os.path.join(out, "bin", key)
    binary = os.path.join(bindir, "flatscan-analyze")
    if os.path.exists(binary) and not rebuild:
        return binary, key, 0.0
    os.makedirs(bindir, exist_ok=True)
    scratch = os.path.join(out, "build")
    os.makedirs(scratch, exist_ok=True)
    if sh(["docker", "info"]).returncode != 0:
        sys.exit("docker is not running; start it (dockerd) and try again")
    t = time.time()
    with open(os.path.join(out, "build.lock"), "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)         # one build at a time shares the scratch folder
        if os.path.exists(binary) and not rebuild:
            return binary, key, 0.0
        print(f"building the analyser ({key}) ...", file=sys.stderr, flush=True)
        r = sh(["docker", "run", "--rm",
                "-v", os.path.join(repo, "Packages", "FlattenKit") + ":/src:ro",
                "-v", scratch + ":/build", "-v", bindir + ":/out", SWIFT_IMAGE, "bash", "-c",
                "swift build -c release --package-path /src --scratch-path /build "
                "--product flatscan-analyze --static-swift-stdlib 2>&1 | tail -40 "
                "&& cp /build/release/flatscan-analyze /out/flatscan-analyze.new "
                "&& mv /out/flatscan-analyze.new /out/flatscan-analyze"])
        if r.returncode != 0 or not os.path.exists(binary):
            sys.exit("the analyser did not build:\n" + r.stdout[-4000:] + r.stderr[-2000:])
    return binary, key, time.time() - t


# ---------------------------------------------------------------- one case: run, then score

def run_case(job):
    """Runs in a worker. Returns the case's row; never raises."""
    try:
        return _run_case(**job)
    except Exception as e:                                   # a broken case must not stop the set
        return {"case": job["case"], **job["info"], "flags": ["tool-error"], "error": f"{type(e).__name__}: {e}"}


def _run_case(case, info, folder, binary, rundir, variant, captures, fresh, stamp):
    os.makedirs(rundir, exist_ok=True)
    saved = os.path.join(rundir, "result.json")
    if not fresh and os.path.exists(saved):
        row = json.load(open(saved))
        if row.get("stamp") == stamp:
            row["cached"] = True
            return row
    row = {"case": case, **info, "flags": [], "stamp": stamp}
    still = json.load(open(os.path.join(folder, "capture.json"))).get("evalStillIndex", 0)
    for f in ("flatten.json", "flattened.ppm", "plain.ppm"):
        if os.path.exists(os.path.join(rundir, f)):
            os.remove(os.path.join(rundir, f))
    t = time.time()
    try:
        r = sh([binary, folder, *APP_FLAGS, "--still-index", str(still), *variant, "--out", rundir], timeout=900)
        log, code = r.stdout + r.stderr, r.returncode
    except subprocess.TimeoutExpired:
        log, code = "timed out after 900 s", -1
    row["wall_flatten"] = round(time.time() - t, 1)
    open(os.path.join(rundir, "log.txt"), "w").write(log)
    picture = os.path.join(rundir, "flattened.ppm")
    summary = os.path.join(rundir, "flatten.json")
    if code != 0 or not os.path.exists(picture) or not os.path.exists(summary):
        row["flags"].append("crashed" if code != 0 else "no-picture")
        row["error"] = log.strip().splitlines()[-1][:200] if log.strip() else f"exit {code}"
        json.dump(row, open(saved, "w"), indent=1)
        return row
    s = json.load(open(summary))
    dpi = s.get("dpi", 300)
    row.update({
        "dpi": dpi, "sec": (s.get("timings") or {}).get("total"),
        "page_found": bool(s.get("pageFound")),
        "page_mm": [s.get("pageWidthMM"), s.get("pageHeightMM")],
        "out_mm": [s.get("widthMM"), s.get("heightMM")],
        "paper": s.get("paperShape") or s.get("paperSize"),
        "snapped": s.get("scaledToPaper") is not None,
        "confidence": s.get("pageConfidence"), "warnings": len(s.get("warnings") or []),
        "panels": s.get("panelCount"), "net": bool(s.get("sheetMesh")),
    })
    if not row["page_found"]:
        row["flags"].append("no-page")
    if info["sheet"] in "ABCD" and row["page_found"] and all(row["page_mm"]):
        long, short = max(row["page_mm"]), min(row["page_mm"])
        off = max(abs(long / LETTER[0] - 1), abs(short / LETTER[1] - 1))
        row["size_off_pct"] = round(100 * off, 1)
        if off > 0.05:
            row["flags"].append(f"size-off-{100 * off:.0f}%")
    if "--mesh" in APP_FLAGS and not row["net"]:
        row["flags"].append("no-net")

    t = time.time()
    if info["sheet"] in "AC":
        score_geometry(row, picture, dpi, info["sheet"], captures, rundir)
    else:
        truth = None
        if info["sheet"] == "B":
            truth = os.path.join(captures, "targets", "v2", "sheetB-text.txt")
        elif info["sheet"] == "mail":
            truth = os.path.join(captures, "experiments", "ocr", "truth", case + ".txt")
        score_reading(row, picture, truth)
        score_lines(row, picture, dpi, binary, rundir)
    row["wall_score"] = round(time.time() - t, 1)

    # Keep a small copy to look at; the big pictures would fill the disk.
    from PIL import Image
    Image.MAX_IMAGE_PIXELS = None
    Image.open(picture).convert("RGB").save(os.path.join(rundir, "flattened.jpg"), quality=90)
    for f in ("flattened.ppm", "plain.ppm"):
        if os.path.exists(os.path.join(rundir, f)):
            os.remove(os.path.join(rundir, f))
    json.dump(row, open(saved, "w"), indent=1)
    return row


def score_geometry(row, picture, dpi, sheet, captures, rundir):
    """Sheets A and C: where known printed points landed, against where they were printed."""
    out = os.path.join(rundir, "geometry.json")
    r = sh([sys.executable, os.path.join(captures, "tools", "eval_v2.py"), picture, "--sheet", sheet,
            "--dpi", str(dpi), "--notes", BARS, "--out", out], timeout=900)
    g = json.load(open(out)) if r.returncode == 0 and os.path.exists(out) else {"error": (r.stderr or r.stdout)[-200:]}
    if "similarity" not in g:
        row["flags"].append("not-scored")
        row["score_error"] = str(g.get("error", "no result"))[:200]
        if sheet == "A":
            row["found"] = g.get("found", 0)
        return
    row.update({"sim": g["similarity"][0], "hom": g["homography"][0], "local30": g["local30"][0],
                "p95": g.get("p95_similarity"), "sim_max": g["similarity"][2],
                "scale": g.get("scale_print_corrected", g.get("scale")),
                "rows": g.get("rows"), "cols": g.get("cols"), "points": g.get("points"),
                "turn": g.get("turn_deg")})
    if row["p95"] is None:
        row.pop("p95")
    if sheet == "A":
        row["found"] = g.get("found")
        if (g.get("found") or 0) < 0.9 * A_CORNERS:
            row["flags"].append("corners<90%")
    else:
        row["markers"] = g.get("markers_found")
        row["flow_kept"] = g.get("flow_kept")
    if row.get("scale") and abs(row["scale"] - 1) > 0.02:
        row["flags"].append(f"scale-{row['scale']:.3f}")


def score_reading(row, picture, truth_path):
    """Sheets B, D and real mail: how well Tesseract reads the page, five readings."""
    sys.path.insert(0, HERE)
    import read_score as rs
    from PIL import Image
    truth = None
    if truth_path and os.path.exists(truth_path):
        truth = [rs.ns(l) for l in open(truth_path, encoding="utf-8") if rs.ns(l) and not l.startswith("#")]
    image = Image.open(picture).convert("RGB")
    turn = rs.upright(image)
    if turn:
        image = image.rotate(turn, expand=True)
    n, reads = 5, []
    for i in range(n):
        f = 1.0 - 0.2 * i / (n - 1)
        im = image if f == 1.0 else image.resize((round(image.width * f), round(image.height * f)), Image.LANCZOS)
        reads.append(rs.score(rs.tesseract(im), truth))
    row["turn"] = turn
    for k in reads[0]:
        vals = [r.get(k, reads[0][k]) for r in reads]
        mean = sum(vals) / n
        row[k] = round(mean, 2)
        row[k + "_noise"] = round((sum((v - mean) ** 2 for v in vals) / n) ** 0.5, 2)
    if truth is None:
        row["no_reference"] = True
    elif row.get("cer", 0) > 10:
        row["flags"].append("cer>10")
    if row.get("good", 0) < 20:
        row["flags"].append("unread")


def score_lines(row, picture, dpi, binary, rundir):
    """How far the printed lines of text bend, by the analyser's own line scorer."""
    out = os.path.join(rundir, "lines")
    try:
        sh([binary, "--score-image", picture, "--dpi", str(dpi), "--score-lines", "--out", out], timeout=300)
        l = json.load(open(os.path.join(out, "scores.json")))[0].get("lines") or {}
        if l.get("enough") and l.get("linesMeasured", 0) >= 5:
            row.update({"bend": round(l["rms"], 3), "bend_median": round(l["medianLineRms"], 3),
                        "bend_max": round(l["max"], 2), "lines": l["linesMeasured"],
                        "line_angle_spread": round(l.get("angleSpreadDeg", 0), 3)})
    except Exception as e:
        row["lines_error"] = str(e)[:120]
    shutil.rmtree(out, ignore_errors=True)


# ---------------------------------------------------------------- tables

def fmt(name, v):
    if v is None:
        return ""
    if name == "found":
        return f"{v:.0f}"
    if name == "key":
        return f"{v:.0f}"
    if name == "sec":
        return f"{v:.1f}"
    return f"{v:.2f}"


def threshold(name, a, b):
    """The smallest change in this number that counts as a change."""
    for g, floor in GEOMETRY:
        if name == g:
            return floor
    if name == "bend":
        return 0.03
    if name == "found":
        return 4
    if name == "sec":
        return max(1.0, 0.25 * max(a.get("sec") or 0, b.get("sec") or 0))
    if name in ("cer", "key"):
        se = math.hypot(a.get(name + "_noise", 0), b.get(name + "_noise", 0)) / math.sqrt(5)
        return max(0.3 if name == "cer" else 1.5, 2 * se)
    return 0


def delta(name, new, old):
    """(text, verdict): verdict is +1 better, -1 worse, 0 no change, None not comparable."""
    a, b = new.get(name), old.get(name)
    if a is None or b is None:
        return "", None
    d = a - b
    if abs(d) <= threshold(name, new, old):
        return "·", 0
    if name == "sec":                 # shown, never judged: the machine's load moves it
        return f"{d:+.1f}", 0
    better = (d < 0) == (name in LOWER_BETTER)
    digits = 0 if name in ("found", "key") else 2
    return f"{d:+.{digits}f}{'✓' if better else '✗'}", 1 if better else -1


def page_text(r):
    if not r.get("page_found") or not all(r.get("page_mm") or [None]):
        return "—"
    w, h = r["page_mm"]
    return f"{w:.0f}x{h:.0f}" + (f" {r.get('paper')}" if r.get("snapped") and r.get("paper") else "")


def group_stats(rows, base=None):
    """Mean of each number over the cases that have it; with a baseline, over the cases both have."""
    out = {"cases": len(rows), "flagged": sum(1 for r in rows if hard_flags(r))}
    for name in COLUMNS:
        have = [r for r in rows if r.get(name) is not None and (base is None or (base.get(r["case"]) or {}).get(name) is not None)]
        if not have:
            continue
        out[name] = sum(r[name] for r in have) / len(have)
        out[name + "_n"] = len(have)
        if name in ("cer", "key"):
            out[name + "_noise"] = math.sqrt(sum(r.get(name + "_noise", 0) ** 2 for r in have)) / len(have)
        if base is not None:
            out[name + "_base"] = sum(base[r["case"]][name] for r in have) / len(have)
            if name in ("cer", "key"):
                out[name + "_base_noise"] = math.sqrt(sum(base[r["case"]].get(name + "_noise", 0) ** 2 for r in have)) / len(have)
    return out


def hard_flags(r):
    return [f for f in r.get("flags", []) if f not in ("cer>10",)]


def mean_delta(name, st):
    if name not in st or name + "_base" not in st:
        return "", None
    new = {name: st[name], name + "_noise": st.get(name + "_noise", 0), "sec": st.get("sec")}
    old = {name: st[name + "_base"], name + "_noise": st.get(name + "_base_noise", 0), "sec": st.get("sec_base")}
    if name in ("cer", "key"):                      # the mean of several pages is steadier than one page
        d = st[name] - st[name + "_base"]
        th = max(0.15 if name == "cer" else 0.8, 2 * math.hypot(new[name + "_noise"], old[name + "_noise"]) / math.sqrt(5))
        if abs(d) <= th:
            return "·", 0
        better = (d < 0) == (name in LOWER_BETTER)
        return f"{d:+.2f}{'✓' if better else '✗'}", 1 if better else -1
    return delta(name, new, old)


def table(results, base, show_cases=True):
    lines = []
    W = {"sim": 7, "hom": 7, "local30": 8, "p95": 7, "found": 6, "cer": 12, "key": 5, "bend": 7, "sec": 6}
    head = f"{'case':<8}{'sh':<5}" + "".join(f"{c:>{W[c]}}" for c in COLUMNS) + "  page / flags"
    tally = {1: 0, -1: 0, 0: 0}
    headlines = []
    for group in GROUPS:
        rows = sorted((r for r in results.values() if r["group"] == group), key=lambda r: r["case"])
        if not rows:
            continue
        lines += ["", f"== {group} ({len(rows)}) ==", head]
        for r in rows:
            cells = ""
            for c in COLUMNS:
                t = fmt(c, r.get(c))
                if c == "cer" and r.get("cer") is not None:
                    t += f"±{r.get('cer_noise', 0):.1f}"
                cells += f"{t:>{W[c]}}"
            extra = page_text(r)
            if r.get("flags"):
                extra += "  " + " ".join(r["flags"]).upper()
            if show_cases:
                lines.append(f"{r['case'][-6:]:<8}{r['sheet']:<5}{cells}  {extra}")
            b = (base or {}).get(r["case"])
            if b:
                ds = [delta(c, r, b) for c in COLUMNS]
                verdicts = [v for (_, v), c in zip(ds, COLUMNS) if v is not None and c != "sec"]
                v = -1 if -1 in verdicts else 1 if 1 in verdicts else 0
                was, now = set(hard_flags(b)), set(hard_flags(r))
                if now - was:
                    v = -1
                elif was - now and v == 0:
                    v = 1
                tally[v] += 1
                if show_cases and (any(x for _, x in ds if x) or was != now):
                    note = ""
                    if was != now:
                        note = "  flags were: " + (" ".join(sorted(was)).upper() or "none")
                    lines.append(f"{'  vs base':<13}" + "".join(f"{t:>{W[c]}}" for (t, _), c in zip(ds, COLUMNS)) + note)
        st = group_stats(rows)
        lines.append(f"{'mean':<13}" + "".join(f"{fmt(c, st.get(c)):>{W[c]}}" for c in COLUMNS)
                     + f"  {st['flagged']} of {st['cases']} flagged")
        parts = []
        if "sim" in st:
            parts.append(f"placement {st['sim']:.2f} mm, local {st['local30']:.2f} mm ({st['sim_n']} sheets)")
        if "cer" in st:
            parts.append(f"reading errors {st['cer']:.1f} %, numbers read {st.get('key', float('nan')):.0f} % ({st['cer_n']} pages)")
        if "bend" in st:
            parts.append(f"lines bend {st['bend']:.2f} mm")
        parts.append(f"{st['flagged']} of {st['cases']} flagged")
        hl = f"{group}: " + "; ".join(parts)
        if base:
            sb = group_stats(rows, base)
            md = [mean_delta(c, sb) for c in COLUMNS]
            if any(t for t, _ in md):
                lines.append(f"{'  vs base':<13}" + "".join(f"{t:>{W[c]}}" for (t, _), c in zip(md, COLUMNS))
                             + f"  (over the cases both have)")
            ch = [f"{c} {t}" for (t, v), c in zip(md, COLUMNS) if v]
            hl += "  | vs base: " + (", ".join(ch) if ch else "no change")
        headlines.append(hl)
    lines += ["", "HEADLINES"] + ["  " + h for h in headlines]
    if base:
        lines.append(f"  against the baseline: {tally[1]} cases better, {tally[-1]} worse, {tally[0]} unchanged"
                     "  (✓ better, ✗ worse, · within noise; time is not counted)")
    return "\n".join(lines), headlines


LEGEND = """sim/hom/local30/p95: mm that printed points sit from where they belong (whole page; after allowing
a tilt; within 30 mm; worst 5 %). found: corners read on sheet A, of 432. cer: % of characters misread,
± spread of five readings. key: % of numbers read exactly. bend: mm RMS that text lines bend.
sec: analyser's own time. page: the outline found, and the paper size it was snapped to."""


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--captures", required=True, help="checkout of the private captures repository")
    ap.add_argument("--out", default=DEFAULT_OUT, help="where caches, results and baselines go")
    ap.add_argument("--repo", default=REPO, help="checkout whose Packages/FlattenKit is built (default: this one)")
    ap.add_argument("--set", default="dev", choices=("dev", "heldout", "quick", "all"))
    ap.add_argument("--cases", help="comma-separated case names or endings; overrides --set")
    ap.add_argument("--variant", default="", help='extra analyser flags, such as "--no-polish"')
    ap.add_argument("--save-baseline", metavar="NAME")
    ap.add_argument("--against", metavar="NAME")
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--fresh", action="store_true", help="do not reuse cached runs of this build")
    ap.add_argument("--rebuild", action="store_true")
    ap.add_argument("--summary", action="store_true", help="group means and headlines only")
    a = ap.parse_args()

    t0 = time.time()
    captures = os.path.abspath(os.path.expanduser(a.captures))
    out = os.path.abspath(a.out)
    for d in ("cache", "runs", "baselines", "results"):
        os.makedirs(os.path.join(out, d), exist_ok=True)
    if os.path.commonpath([out, REPO]) == REPO:
        sys.exit("--out must be outside the repository: results name private captures")
    base = None
    if a.against:
        p = os.path.join(out, "baselines", a.against + ".json")
        if not os.path.exists(p):
            sys.exit(f"no baseline {a.against} in {os.path.dirname(p)}")
        base = json.load(open(p))
    cases = pick(manifest(captures), a.set, a.cases)
    if not cases:
        sys.exit("no cases")
    binary, key, build_s = build(os.path.abspath(a.repo), out, a.rebuild)
    variant = shlex.split(a.variant)
    slug = re.sub(r"[^A-Za-z0-9]+", "_", a.variant).strip("_")
    run = key + ("-" + slug[:60] + "-" + hashlib.sha1(a.variant.encode()).hexdigest()[:6] if variant else "")
    stamp = f"{SCORER}:{key}:{a.variant}:" + sha(os.path.join(captures, "tools", "eval_v2.py"),
                                                 os.path.join(HERE, "read_score.py"))[:10]

    t1 = time.time()
    with cf.ThreadPoolExecutor(a.jobs) as ex:
        folders = dict(zip(cases, ex.map(lambda c: prepare(captures, c, os.path.join(out, "cache")), cases)))
    prep_s = time.time() - t1
    jobs = [dict(case=c, info=cases[c], folder=folders[c], binary=binary,
                 rundir=os.path.join(out, "runs", run, c), variant=variant, captures=captures,
                 fresh=a.fresh, stamp=stamp) for c in cases]
    jobs.sort(key=lambda j: j["info"]["sheet"] in "AC")         # reading cases first: they take longest
    t1 = time.time()
    results = {}
    with cf.ProcessPoolExecutor(a.jobs) as ex:
        for i, row in enumerate(ex.map(run_case, jobs, chunksize=1), 1):
            results[row["case"]] = row
            print(f"\r{i}/{len(jobs)} cases", end="", file=sys.stderr, flush=True)
    print(file=sys.stderr)
    run_s = time.time() - t1

    head = sh(["git", "-C", a.repo, "rev-parse", "--short", "HEAD"]).stdout.strip()
    dirty = bool(sh(["git", "-C", a.repo, "status", "--porcelain", "Packages/FlattenKit"]).stdout.strip())
    text, headlines = table(results, (base or {}).get("cases"), show_cases=not a.summary)
    cached = sum(1 for r in results.values() if r.get("cached"))
    meta = {"head": head + ("+edits" if dirty else ""), "kit": key, "variant": a.variant, "set": a.cases or a.set,
            "cases": len(results), "when": time.strftime("%Y-%m-%d %H:%M:%S"), "jobs": a.jobs,
            "seconds": {"build": round(build_s, 1), "prepare": round(prep_s, 1), "run": round(run_s, 1),
                        "total": round(time.time() - t0, 1)}, "from_cache": cached,
            "against": a.against, "scorer": SCORER, "pictures": os.path.join(out, "runs", run)}
    print(f"FlattenKit {meta['head']} (kit {key})" + (f", variant {a.variant!r}" if variant else "")
          + f", set {meta['set']}, {len(results)} cases" + (f", against {a.against} ({base['meta']['head']})" if base else ""))
    print(LEGEND)
    print(text)
    print(f"\ntime: {meta['seconds']['total']:.0f} s (build {build_s:.0f}, unpack {prep_s:.0f}, run and score {run_s:.0f}"
          + (f"; {cached} of {len(results)} cases reused from cache" if cached else "") + ")")
    print(f"pictures to look at: {meta['pictures']}/<case>/flattened.jpg")
    doc = {"meta": meta, "headlines": headlines, "cases": results,
           "groups": {g: group_stats([r for r in results.values() if r["group"] == g])
                      for g in GROUPS if any(r["group"] == g for r in results.values())}}
    name = f"{time.strftime('%Y%m%d-%H%M%S')}-{run}-{re.sub(r'[^A-Za-z0-9]+', '_', meta['set'])[:30]}"
    for p in (os.path.join(out, "results", name + ".json"), os.path.join(out, "results", "latest.json")):
        json.dump(doc, open(p, "w"), indent=1)
    open(os.path.join(out, "results", name + ".txt"), "w").write(text + "\n")
    print(f"results: {os.path.join(out, 'results', name + '.json')}")
    if a.save_baseline:
        p = os.path.join(out, "baselines", a.save_baseline + ".json")
        json.dump(doc, open(p, "w"), indent=1)
        print(f"baseline saved: {p}")


if __name__ == "__main__":
    main()
