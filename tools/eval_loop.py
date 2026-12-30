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

On a Mac it builds natively (no docker) and also reads each page with the
app's own text reader (App/FlatScanCapture/TextReader.swift, built for Mac
Catalyst as tools/app_reader): columns vcer and vkey, and vcer0, the same
reader with the skipped-line read-back turned off. Tesseract's columns (cer,
key) are filled only where tesseract is installed. Mac and Linux builds of
the analyser are kept apart, so their results never mix in one cache.

The captures are private: they live in another repository and are passed with
--captures. Results go to --out (outside this repository by default). Nothing
here is linked into the app or FlattenKit; the tool knows the test sheets, the
app must not.
"""
import argparse, concurrent.futures as cf, fcntl, hashlib, json, math, os, re, shlex, shutil
import subprocess, sys, tempfile, time, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
DEFAULT_OUT = (os.path.expanduser("~/Library/Caches/flatscan-evalloop") if sys.platform == "darwin"
               else os.path.join(tempfile.gettempdir(), "flatscan-evalloop"))
MAC = sys.platform == "darwin"
APP_READER_SOURCES = ["App/FlatScanCapture/TextReader.swift", "App/FlatScanCapture/PageTurnGeometry.swift",
                      "App/FlatScanCapture/LineRecovery.swift", "tools/app_reader/main.swift",
                      "tools/app_reader/AppStubs.swift",
                      "Packages/FlattenKit/Sources/FlattenKit/ReadingOrder.swift"]
SCORER = 12                       # bump when the scoring changes, so old cached scores are not reused
SWIFT_IMAGE = "swift:6.0-noble"
# The app flattens with FlattenOptions.app (FlattenCapture.swift): sheetMesh, 300 dpi, 10 million pixels.
# These flags say the same to the analyser; change them together.
APP_FLAGS = ["--lean", "--mesh", "--dpi", "300", "--max-pixels", "10000000"]
PHOTO_FLAGS = {"--parallax"}   # analyser flags that need every photo of a capture, not only the best
BARS = "bars 143.1/190.8"        # the test prints came out at 0.954 size; their scale bars measure this
LETTER = (279.4, 215.9)
A_CORNERS = 432

# Page condition of the printed test sheets, by the time of day they were scanned.
V2_DAY = "20261214"
V2_WINDOWS = [("flat", "141400", "141700"), ("across", "142100", "142800"),
              ("lengthwise", "142900", "143100"), ("thirds", "143400", "143900"),
              ("crumpled", "144700", "145000"), ("folded", "155200", "155400"),
              # Build 50 sweep scans (Manual, "move a little to the side"): B and C interleaved in
              # time, so these two windows also name their sheet.
              ("thirds-sweep", "232500", "233600", "B"), ("crumpled-sweep", "232500", "233600", "C")]
# Real mail and signs, by the last six digits of the case name. These have reference transcripts.
# on-object: paper on a 3D object (a sign taped over a cone), seen in the wild.
# booklet: a mover's booklet opened, centre fold (colour); 100429 and 100448 are opened right out.
# small: small cards and notes; a banknote three ways and a round, rigid coaster (its outline need not be a rectangle).
# book: open books, one spread per scan: two bound cookbooks (pages curving down into the spine; text spreads, a chapter opener, photo plates), a spiral-bound one that lies flat (dense recipes, a cover), and a paperback with charts and a drawing, lying on a closed hardback; two thick softcover textbooks (17 Dec: a deep gutter, pages that arch, the page block fanned at the fore-edges).
MAIL = {
    "mail-flat": "083115 083127 083143 083404 154558 154622 094301 201103 201151 201227 201356 201413 154406 154514 094807 094826 "
                 "20261216-123917 20261216-123938",
    "mail-curled": "083612 083624 083754 083800 083806",
    "mail-zigzag": "20261221-152701 20261221-162210 20261221-162257 084054 084110 201726",
    "receipts": "20261229-000011 20261229-000052 083208 084030",
    "handwriting": "121717 121740",
    "on-object": "095100",
    "booklet": "20261223-122326 100213 100250 100304 100333 100429",
    "small": "20261226-201452 20261226-201645 100824 100942 100957",
    "book": "20261228-211149 20261228-211207 20261227-193250 20261225-190800 20261225-190823 20261225-191008 20261225-191026 20261223-160221 20261223-160612 20261223-160637 20261224-212942 20261224-213002 20261224-213018 20261224-213029 20261223-155743 20261223-155828 20261223-155904 20261223-155943 20261223-160135 20261223-160153 20261220-131326 20261220-185514 20261220-185528 20261223-121134 20261223-121334 20261223-121354 114130 114157 114248 114405 114430 114521 120328 120419 121952 122100 122121 20261215-154222 20261215-154432 "
             "20261215-170924 20261215-170948 20261215-171155 20261215-171243 20261215-171328 20261215-171347 20261215-171421 20261215-171822 20261215-171856 20261215-171935 20261215-172012 20261215-172105 20261215-172214 20261215-172247 "
             "20261216-161909 20261216-162135 20261216-162312 20261216-162334 20261216-191253 20261216-191443 20261216-191547 "
             "20261217-134510 20261217-134519 20261217-134532 20261217-134555 20261217-160458 20261217-160524 20261217-160645 "
             "20261217-182405 20261217-182431 20261217-182443 20261217-182509 20261217-182734 20261217-182806 20261217-182835 "
             "20261218-182010 20261218-182043 20261220-130810 20261220-130903 20261220-130929",
}
# Real mail kept out of dev, for a final check only. Same form as MAIL.
MAIL_HELDOUT = {
    "mail-zigzag": "20261221-152658 20261221-162202 20261221-162250",
    "mail-flat": "20261216-123930",
    "booklet": "20261223-122336 100254 100338 100340 100448",
    "small": "20261226-201625 100900 101123",
    "receipts": "20261228-235958 20261229-000049",
    "book": "20261227-222336 20261228-211155 20261225-190756 20261225-190811 20261225-190842 20261225-191018 20261225-191030 20261223-160228 20261223-160628 20261223-160740 20261224-212956 20261224-213012 20261224-213022 20261223-155800 20261223-155839 20261223-155908 20261223-160133 20261223-160142 20261223-160212 20261220-185505 20261220-185524 20261223-121110 20261223-121149 20261223-121342 20261223-121404 114147 114211 114353 114413 114511 114626 120403 120506 122050 122108 20261215-154156 20261215-154423 20261215-154449 "
             "20261215-170933 20261215-171119 20261215-171210 20261215-171253 20261215-171339 20261215-171403 20261215-171755 20261215-171836 20261215-171909 20261215-171947 20261215-172029 20261215-172109 20261215-172225 20261215-172253 20261216-191433 20261216-191515 "
             "20261217-134454 20261217-134515 20261217-134526 20261217-134542 20261217-134606 20261217-160512 20261217-160542 "
             "20261217-182349 20261217-182421 20261217-182436 20261217-182459 20261217-182720 20261217-182751 20261217-182825 20261217-182847",
}
GROUPS = [w[0] for w in V2_WINDOWS] + list(MAIL)
QUICK = "141413 142125 142630 143058 143550 144735 144808 083115 083612 084054".split()

# name, unit, lower is better, floor below which a change is "no change"
GEOMETRY = [("sim", 0.03), ("hom", 0.03), ("local30", 0.03), ("p95", 0.06), ("step", 0.3)]
COLUMNS = ["sim", "hom", "local30", "p95", "found", "step", "cer", "pcer", "ocer", "rows", "key", "vcer", "vocer", "vrows", "vcer0", "vkey", "bend",
           "ovl", "bg", "cut", "rag", "prag", "sec", "phone"]
LOWER_BETTER = {"sim", "hom", "local30", "p95", "step", "cer", "pcer", "ocer", "vcer", "vocer", "vcer0", "bend", "bg", "cut", "rag", "prag", "sec", "phone"}
SAYS = {"app": ("good", "check", "retake"), "eye": ("good", "look", "poor")}
NOT_JUDGED = ("sec", "phone")                                          # the machine's load, or the phone's build, moves them
READING = ("cer", "ocer", "rows", "key", "vcer", "vocer", "vrows", "vcer0", "vkey")      # numbers with a spread over five readings
PAGE_FILES = tuple(f"flattened-page{i}.{ext}" for i in (1, 2) for ext in ("ppm", "png", "jpg")) + ("flatten-page1.json", "flatten-page2.json")
CUT_FILE = "cut-in-photo.json"     # where a spread's cut falls in the photo, by the analyser
TESSERACT = ("cer", "pcer", "ocer", "rows", "key")                             # the ones that depend on the rotation Tesseract read at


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
        group = next((g for g, a, b, *only in V2_WINDOWS
                      if a <= m.group(2) <= b and (not only or sheet == only[0])), None)
        if group:
            cases[m.group(1)] = {"sheet": sheet, "group": group,
                                 "heldout": "yes" in cells[cols.index("Held out")].lower()}
    names = sorted(os.listdir(os.path.join(captures, "cases")))
    for heldout, table in ((False, MAIL), (True, MAIL_HELDOUT)):
        for group, tails in table.items():
            for tail in tails.split():
                hit = [n for n in names if n.endswith("-" + tail)]
                if len(hit) == 1:
                    cases[hit[0]] = {"sheet": "mail", "group": group, "heldout": heldout}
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

def prepare(captures, case, cache, every_photo=False):
    """Unpack a capture for the analyser: the photos as the phone wrote them (JPEG), which
    the analyser decodes with FlattenKit's own decoder, as the phone does, so Mac, Linux
    and phone start from the same pixels. Depth as it is. On Linux only the best still,
    unless `every_photo` (in a cache of its own), for a variant that compares photos:
    without them `--parallax` is the plain run under another name. On a Mac every still."""
    dst = os.path.join(cache, case)
    if os.path.exists(os.path.join(dst, ".ready")):
        return dst
    tmp = dst + f".tmp{os.getpid()}"
    shutil.rmtree(tmp, ignore_errors=True)
    os.makedirs(tmp)
    with zipfile.ZipFile(os.path.join(captures, "cases", case, case + ".zip")) as z:
        by_name = top_entries(z)
        man = json.loads(z.read(by_name["capture.json"]))
        stills = man.get("stills") or []
        best = man.get("bestStillIndex", stills[0]["index"] if stills else 0)
        still = next((s for s in stills if s["index"] == best), stills[0])
        keep = {s["imageFile"] for s in stills} if MAC or every_photo else {still["imageFile"]}
        for base, name in by_name.items():
            if base.startswith(("depth_", "conf_")) or base in keep:
                with z.open(name) as src, open(os.path.join(tmp, base), "wb") as out:
                    shutil.copyfileobj(src, out)
    man["stills"] = [s for s in stills if s["imageFile"] in keep]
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
        with open(f, "rb") as source:
            h.update(source.read())
    return h.hexdigest()[:12]


def build(repo, out, rebuild=False):
    key = kit_hash(repo)
    if MAC:
        return build_native(repo, out, key, rebuild)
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
                "set -o pipefail; swift build -c release --package-path /src --scratch-path /build "
                "--product flatscan-analyze --static-swift-stdlib 2>&1 | tail -40 "
                "&& cp /build/release/flatscan-analyze /out/flatscan-analyze.new "
                "&& mv /out/flatscan-analyze.new /out/flatscan-analyze"])
        if r.returncode != 0 or not os.path.exists(binary):
            sys.exit("the analyser did not build:\n" + r.stdout[-4000:] + r.stderr[-2000:])
    return binary, key, time.time() - t


def build_native(repo, out, key, rebuild):
    """macOS: swift build in place of docker. The binary is kept apart from Linux ones (key-mac)."""
    bindir = os.path.join(out, "bin", key + "-mac")
    binary = os.path.join(bindir, "flatscan-analyze")
    if os.path.exists(binary) and not rebuild:
        return binary, key, 0.0
    os.makedirs(bindir, exist_ok=True)
    t = time.time()
    with open(os.path.join(out, "build.lock"), "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if os.path.exists(binary) and not rebuild:
            return binary, key, 0.0
        print(f"building the analyser ({key}, macOS) ...", file=sys.stderr, flush=True)
        scratch = os.path.join(out, "build-mac")
        r = sh(["swift", "build", "-c", "release", "--package-path", os.path.join(repo, "Packages", "FlattenKit"),
                "--scratch-path", scratch, "--product", "flatscan-analyze"])
        built = os.path.join(scratch, "release", "flatscan-analyze")
        if r.returncode != 0 or not os.path.exists(built):
            sys.exit("the analyser did not build:\n" + r.stdout[-4000:] + r.stderr[-2000:])
        shutil.copy2(built, binary + ".new")
        os.replace(binary + ".new", binary)
    return binary, key, time.time() - t


def build_verdict(repo, out, key):
    """tools/app_verdict against this kit: what the app says of a flatten.json (good, check, retake).
    The app works the verdict out when it reads the file, so FlattenKit's own rule is asked, not a
    copy of it. None, with a word on stderr, when it does not build (a kit from before the rule)."""
    src = os.path.join(HERE, "app_verdict")
    mine = sha(os.path.join(src, "Package.swift"), os.path.join(src, "Sources", "app-verdict", "main.swift"))[:8]
    bindir = os.path.join(out, "bin", f"app_verdict-{key}-{mine}" + ("-mac" if MAC else ""))
    binary = os.path.join(bindir, "app-verdict")
    if os.path.exists(binary):
        return binary
    kit = os.path.join(repo, "Packages", "FlattenKit")
    scratch = os.path.join(out, "build-verdict" + ("-mac" if MAC else ""))
    os.makedirs(bindir, exist_ok=True)
    os.makedirs(scratch, exist_ok=True)
    with open(os.path.join(out, "build.lock"), "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if os.path.exists(binary):
            return binary
        print(f"building the app's verdict ({key}) ...", file=sys.stderr, flush=True)
        if MAC:
            r = sh(["swift", "build", "-c", "release", "--package-path", src, "--scratch-path", scratch,
                    "--product", "app-verdict"], env=dict(os.environ, FLATTENKIT_PATH=kit))
            built = os.path.join(scratch, "release", "app-verdict")
            if r.returncode == 0 and os.path.exists(built):
                shutil.copy2(built, binary + ".new")
                os.replace(binary + ".new", binary)
        else:
            r = sh(["docker", "run", "--rm", "-v", kit + ":/kit:ro", "-v", src + ":/src:ro", "-v", scratch + ":/build",
                    "-v", bindir + ":/out", "-e", "FLATTENKIT_PATH=/kit", SWIFT_IMAGE, "bash", "-c",
                    "set -o pipefail; swift build -c release --package-path /src --scratch-path /build "
                    "--product app-verdict --static-swift-stdlib 2>&1 | tail -40 "
                    "&& cp /build/release/app-verdict /out/app-verdict.new && mv /out/app-verdict.new /out/app-verdict"])
    if not os.path.exists(binary):
        print("the app's verdict did not build; its column is left out:\n" + (r.stdout + r.stderr)[-2000:], file=sys.stderr)
        return None
    return binary


def build_app_reader(repo, out):
    """macOS: the app's TextReader as a command, built for Mac Catalyst (it imports UIKit)."""
    srcs = [os.path.join(repo, f) for f in APP_READER_SOURCES]
    key = sha(*srcs)[:12]
    binary = os.path.join(out, "bin", "app_reader-" + key)
    if os.path.exists(binary):
        return binary, key
    sdk = sh(["xcrun", "--sdk", "macosx", "--show-sdk-path"]).stdout.strip()
    ios = os.path.join(sdk, "System", "iOSSupport")
    print(f"building the app's text reader ({key}) ...", file=sys.stderr, flush=True)
    r = sh(["xcrun", "swiftc", "-O", "-sdk", sdk, "-target", "arm64-apple-ios17.0-macabi",
            "-Fsystem", os.path.join(ios, "System", "Library", "Frameworks"),
            "-I", os.path.join(ios, "usr", "lib", "swift"), "-L", os.path.join(ios, "usr", "lib", "swift"),
            *srcs, "-o", binary + ".new"])
    if r.returncode != 0:
        sys.exit("the app's text reader did not build:\n" + (r.stdout + r.stderr)[-4000:])
    os.replace(binary + ".new", binary)
    return binary, key


# ---------------------------------------------------------------- one case: run, then score

def marked_outline(captures, case):
    """The analyser's --outline flag with a case's marked outline; [] when it has none. Only this
    tool reads the marks: FlattenKit and the app never do."""
    path = os.path.join(captures, "cases", case, "outline_truth.json")
    if not os.path.exists(path):
        return []
    corners = json.load(open(path)).get("corners") or []
    if len(corners) != 4:
        return []
    return ["--outline", ",".join(f"{v:g}" for c in corners for v in c)]


def turn_hint(base, case, info, stood=0):
    """The rotation the baseline read this case at (Tesseract reading cases only), so a candidate is read
    the same way up unless another rotation is clearly better. None without a baseline. `stood`: the quarter
    turns clockwise this run's picture is saved at. The baseline's may be others (none, before scorer 11), and
    the same way up is then another rotation."""
    if base is None or info["sheet"] in "AC":
        return None
    was = base.get("cases", {}).get(case) or {}
    t = was.get("turn")
    return (t + 90 * (stood - was.get("stood", 0))) % 360 if t in (0, 90, 180, 270) else None


SELFCHECK_CASES = "121717,083115,083612"      # handwriting (the unsteady one), mail, a curled page
SELFCHECK_KEYS = ("turn", "words", "good", "conf", "cer", "cer_noise", "key", "key_noise")


def selfcheck(jobs, workers):
    """Two runs of this commit, each flattened and read from scratch, must give the same rotation and the
    same Tesseract reading numbers. The second run is read as a candidate against the first as baseline."""
    if not shutil.which("tesseract"):
        sys.exit("selfcheck needs tesseract")
    pairs = []
    for j in jobs:
        a = dict(j, fresh=True, rundir=j["rundir"] + "-selfcheck-a", turn_hint=None)
        pairs.append(a)
    with cf.ProcessPoolExecutor(workers) as ex:
        first = list(ex.map(run_case, pairs, chunksize=1))
        seconds = [dict(j, fresh=True, rundir=j["rundir"] + "-selfcheck-b", turn_hint=turn_hint({"cases": {r["case"]: r}}, r["case"], j["info"], j["stood"]))
                   for j, r in zip(jobs, first)]
        second = list(ex.map(run_case, seconds, chunksize=1))
    bad = 0
    for x, y in zip(first, second):
        diff = {k: (x.get(k), y.get(k)) for k in SELFCHECK_KEYS if x.get(k) != y.get(k)}
        if y.get("turn_changed_from") is not None:
            diff["turn_changed_from"] = (None, y["turn_changed_from"])
        if x.get("error") or y.get("error"):
            diff["error"] = (x.get("error"), y.get("error"))
        bad += bool(diff)
        print(f"{x['case'][-6:]}: turn {x.get('turn')}/{y.get('turn')}, cer {x.get('cer')}/{y.get('cer')}, key {x.get('key')}/{y.get('key')}  "
              + ("DIFFERENT " + str(diff) if diff else "identical"))
    for j in jobs:
        for t in ("a", "b"):
            shutil.rmtree(j["rundir"] + "-selfcheck-" + t, ignore_errors=True)
    print("selfcheck " + ("FAILED" if bad else "passed") + f": {len(jobs) - bad} of {len(jobs)} cases identical")
    return 1 if bad else 0


def run_case(job):
    """Runs in a worker. Returns the case's row; never raises."""
    try:
        return _run_case(**job)
    except Exception as e:                                   # a broken case must not stop the set
        return {"case": job["case"], **job["info"], "flags": ["tool-error"], "error": f"{type(e).__name__}: {e}"}


def _run_case(case, info, folder, binary, rundir, variant, captures, fresh, stamp, reader=None, turn_hint=None, stood=0, app_flags=None):
    app_flags = APP_FLAGS if app_flags is None else app_flags
    os.makedirs(rundir, exist_ok=True)
    saved = os.path.join(rundir, "result.json")
    if not fresh and os.path.exists(saved):
        row = json.load(open(saved))
        if row.get("stamp") == stamp and row.get("turn_hint") == turn_hint and row.get("stood") == stood:
            row["cached"] = True
            return row
    row = {"case": case, **info, "flags": [], "stamp": stamp, "turn_hint": turn_hint, "stood": stood}
    still = json.load(open(os.path.join(folder, "capture.json"))).get("evalStillIndex", 0)
    for f in ("flatten.json", "flattened.ppm", "plain.ppm", "flattened.png", "plain.png", CUT_FILE, *PAGE_FILES):
        if os.path.exists(os.path.join(rundir, f)):
            os.remove(os.path.join(rundir, f))
    t = time.time()
    try:
        r = sh([binary, folder, *app_flags, "--still-index", str(still), "--turns", str(stood), *variant, "--out", rundir], timeout=900)
        log, code = r.stdout + r.stderr, r.returncode
    except subprocess.TimeoutExpired:
        log, code = "timed out after 900 s", -1
    row["wall_flatten"] = round(time.time() - t, 1)
    open(os.path.join(rundir, "log.txt"), "w").write(log)
    picture = os.path.join(rundir, "flattened.ppm")
    if not os.path.exists(picture):                          # the Mac build writes PNG
        picture = os.path.join(rundir, "flattened.png")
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
    if "--mesh" in app_flags and not row["net"]:
        row["flags"].append("no-net")
    # A spread the kit cut in two at its gutter: the pages are what the person gets, so they are what is read.
    pages = [next((p for p in (os.path.join(rundir, f"flattened-page{i}.{ext}") for ext in ("ppm", "png")) if os.path.exists(p)), None)
             for i in (1, 2)]
    pages = pages if all(pages) and s.get("spread") else []
    if pages:
        row["pages"] = len(pages)
        row["gutter"] = [round(100 * g / max(1, s["spread"]["extent"]), 1) for g in s["spread"]["gutter"]]

    t = time.time()
    if info["sheet"] in "AC":
        score_geometry(row, picture, dpi, info["sheet"], captures, rundir)
    else:
        truth = order = None
        if info["sheet"] == "B":
            truth = os.path.join(captures, "targets", "v2", "sheetB-text.txt")
            order = os.path.join(REPO, "docs", "target", "v2", "sheetB-order.txt")
        elif info["sheet"] == "mail":
            truth = os.path.join(captures, "experiments", "ocr", "truth", case + ".txt")
        if shutil.which("tesseract"):
            score_reading(row, picture, truth, turn_hint, order, pages=pages, pages_down=(s.get("spread") or {}).get("axis") == "y")
        if reader and info["sheet"] == "D":
            score_sheet_d(row, picture, reader)
        elif reader:
            score_app_reading(row, picture, truth, reader, rundir, order)
        score_lines(row, picture, dpi, binary, rundir)
    # Keep a small copy to look at; the big pictures would fill the disk.
    from PIL import Image
    Image.MAX_IMAGE_PIXELS = None
    shown = Image.open(picture).convert("RGB")
    if row["page_found"]:                                    # else it is the whole photo: no page's edge to follow
        sys.path.insert(0, HERE)
        import page_scores
        rag = page_scores.raggedness(shown, dpi)
        row["rag"], row["rag_sides"] = rag["rag"], rag["sides"]
    row["wall_score"] = round(time.time() - t, 1)
    shown.save(os.path.join(rundir, "flattened.jpg"), quality=90)
    page_pictures = [Image.open(p).convert("RGB") for p in pages]
    if page_pictures and row["page_found"]:
        outer = page_scores.outer_raggedness(page_pictures, dpi, s["spread"].get("axis", "x"))
        row["prag"], row["prag_sides"] = outer["prag"], outer["sides"]
        row["page_edges"] = [e is not None for e in s["spread"].get("pageEdges") or [None, None]]
    for i, p in enumerate(page_pictures):
        p.save(os.path.join(rundir, f"flattened-page{i + 1}.jpg"), quality=90)
    for f in ("flattened.ppm", "plain.ppm", "flattened.png", "plain.png", *(f for f in PAGE_FILES if f.endswith((".ppm", ".png")))):
        if os.path.exists(os.path.join(rundir, f)):
            os.remove(os.path.join(rundir, f))
    json.dump(row, open(saved, "w"), indent=1)
    return row


def annotate(row, captures, folder, rundir, verdict_tool, documents):
    """What is not kept with the cached run, because marks, truth and the document list change while
    the picture does not: the app's verdict, the mark by eye, the outline against the marked page,
    the document, and the phone's own time."""
    sys.path.insert(0, HERE)
    import page_scores as ps
    case = row["case"]
    row["document"] = documents.get(case, case)
    there = os.path.join(captures, "cases", case)
    eye = ps.eye_mark(there)
    if eye:
        row["eye"], row["eye_tags"] = eye["mark"], eye["tags"]
    row.update(phone_time(os.path.join(there, case + ".zip")))
    truth = os.path.join(there, "outline_truth.json")
    truth = json.load(open(truth)) if os.path.exists(truth) else None
    row["marked_page"] = bool(truth) and truth.get("kind") != "none"
    summary = os.path.join(rundir, "flatten.json")
    if not os.path.exists(summary):
        return
    if row["marked_page"]:
        still = json.load(open(os.path.join(folder, "capture.json")))
        still = next(s for s in still["stills"] if s["index"] == still["evalStillIndex"])
        o = ps.outline_scores(json.load(open(summary)).get("pageCorners"), (still["imageWidth"], still["imageHeight"]), truth)
        if o:
            row.update({"ovl": o["overlap"], "bg": o["bg"], "cut": o["cut"]})
    gutter = os.path.join(there, "gutter_truth.json")
    if os.path.exists(gutter):
        cut = os.path.join(rundir, CUT_FILE)
        cut = json.load(open(cut)) if os.path.exists(cut) else None
        g = ps.gutter_scores(json.load(open(summary)).get("spread"), json.load(open(gutter)), row.get("stood", 0), cut)
        if g:
            row["gutter_mark"] = g
    if verdict_tool:
        r = sh([verdict_tool, summary])
        if r.returncode == 0:
            v = json.loads(r.stdout)
            row.update({"app": v["verdict"], "app_reason": v["reason"], "app_mark": v["mark"], "app_warnings": v["warnings"],
                        "app_heading": v.get("heading"), "app_terms": v.get("terms")})
        else:
            row["app_error"] = r.stderr.strip()[-200:]
        # Each page of a split spread has its own numbers, and so its own verdict.
        own = []
        for i in (1, 2):
            page = os.path.join(rundir, f"flatten-page{i}.json")
            r = sh([verdict_tool, page]) if os.path.exists(page) else None
            if r is not None and r.returncode == 0:
                own.append(json.loads(r.stdout)["verdict"])
        if own:
            row["app_pages"] = own


def top_entries(z):
    """A capture zip's files by base name: the capture's own, not those of the same name in a folder
    inside it (a book's `spread-page1/flatten.json` beside the capture's `flatten.json`). The
    shallowest entry of each name wins."""
    out = {}
    for n in sorted((n for n in z.namelist() if not n.endswith("/")), key=lambda n: (n.count("/"), n)):
        out.setdefault(os.path.basename(n), n)
    return out


def phone_time(path):
    """The seconds the phone took to flatten this scan and the app build that did it, from the
    flatten.json and capture.json it sent; {} when it sent none."""
    try:
        with zipfile.ZipFile(path) as z:
            names = top_entries(z)
            if "flatten.json" not in names:
                return {}
            sec = (json.loads(z.read(names["flatten.json"])).get("timings") or {}).get("total")
            build = json.loads(z.read(names["capture.json"])).get("appBuild")
        return {} if sec is None else {"phone": round(sec, 1), "phone_build": build}
    except (OSError, KeyError, ValueError, zipfile.BadZipFile):
        return {}


def phone_turns(captures, case):
    """The quarter turns clockwise, from the photo as the sensor has it, at which the phone saved this scan's
    pictures: one for a phone held upright, and more when the print read another way up. Finding which way up
    print is takes the phone's reader (Apple Vision), so the phone's own answer is taken from the flatten.json
    it sent. A scan sent without one stands as the app first saves it: one turn."""
    try:
        with zipfile.ZipFile(os.path.join(captures, "cases", case, case + ".zip")) as z:
            names = top_entries(z)
            if "flatten.json" in names:
                return int(json.loads(z.read(names["flatten.json"])).get("quarterTurnsClockwise", 1)) % 4
    except (OSError, ValueError, zipfile.BadZipFile):
        pass
    return 1


def load_documents(captures, out, given):
    """({case: document id}, the file read). A private file, looked for where --documents says, else
    beside the cases, else in --out. A case it does not name is a document of its own."""
    if given and not os.path.exists(given):
        sys.exit(f"--documents: no file {given}")
    for p in ([given] if given else [os.path.join(captures, "cases", "documents.json"), os.path.join(out, "documents.json")]):
        if os.path.exists(p):
            return json.load(open(p)).get("documents") or {}, p
    return {}, None


def write_proposal(cases, out):
    sys.path.insert(0, HERE)
    import page_scores as ps
    path = os.path.join(out, "documents.json")
    if os.path.exists(path):
        sys.exit(f"{path} exists; move it away to have a new proposal")
    docs = ps.propose_documents(cases)
    guessed = sorted({d for c, d in docs.items() if cases[c]["sheet"] == "mail" and list(docs.values()).count(d) > 1})
    json.dump({"about": "Which scans show the same document. Proposed from capture times and kinds only, no page was read; "
                        "the ids under `check` are guesses. Private: file as cases/documents.json in the captures repository.",
               "check": guessed, "documents": docs}, open(path, "w"), indent=1)
    print(f"{len(docs)} cases, {len(set(docs.values()))} documents: {path}\nto check: {', '.join(guessed) or 'none'}")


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
        fs = g.get("fold_steps") or {}
        if "fold_step_max" in fs:
            row["step"] = fs["fold_step_max"]
            row["folds"] = fs.get("folds")
        if (g.get("found") or 0) < 0.9 * A_CORNERS:
            row["flags"].append("corners<90%")
    else:
        row["markers"] = g.get("markers_found")
        row["flow_kept"] = g.get("flow_kept")
    if row.get("scale") and abs(row["scale"] - 1) > 0.02:
        row["flags"].append(f"scale-{row['scale']:.3f}")


def score_app_reading(row, picture, truth_path, reader, rundir, order_path=None):
    """Mac: the app's own reader (Apple Vision, as TextReader runs it), five readings from 1.0x down
    to 0.8x as for Tesseract; with the skipped-line read-back (vcer, vkey) and without it (vcer0).
    The first reading picks the way up; the rest keep it, so all ten are read the same way up."""
    sys.path.insert(0, HERE)
    import read_score as rs
    from PIL import Image
    Image.MAX_IMAGE_PIXELS = None
    truth = paras = None
    if truth_path and os.path.exists(truth_path):
        truth, paras = rs.load_truth(truth_path, order_path if order_path and os.path.exists(order_path) else None)
    image = Image.open(picture).convert("RGB")
    tmp = os.path.join(rundir, "reading.png")
    turns, added, secs = None, [], []
    reads = {"": [], "0": []}
    n = 5
    for i in range(n):
        f = 1.0 - 0.2 * i / (n - 1)
        im = image if f == 1.0 else image.resize((round(image.width * f), round(image.height * f)), Image.LANCZOS)
        im.save(tmp)
        for tag, flags in (("", []), ("0", ["--no-recovery"])):
            cmd = [reader, tmp, *flags] + (["--turns", str(turns)] if turns is not None else [])
            try:
                r = sh(cmd, timeout=600)
            except subprocess.TimeoutExpired:
                # The reader now and then hangs on a page it reads in seconds; once more.
                r = sh(cmd, timeout=600)
            if r.returncode != 0:
                raise RuntimeError("app reader: " + (r.stderr or "failed")[-200:])
            d = json.loads(r.stdout)
            if turns is None:
                turns = d["turns"]
            words = [(w, 100 * l["confidence"], k) for k, l in enumerate(d["lines"]) for w in l["text"].split()]
            reads[tag].append(rs.score(words, truth, paras))
            if tag == "":
                added.append(d["recovered"]); secs.append(d["seconds"])
    os.remove(tmp)
    row["vturns"] = turns
    row["vadded"] = round(sum(added) / n, 1)
    row["vsec"] = round(sum(secs) / n, 2)
    for tag, names in (("", {"cer": "vcer", "ocer": "vocer", "rows": "vrows", "key": "vkey", "good": "vgood"}), ("0", {"cer": "vcer0"})):
        rd = reads[tag]
        for k, name in names.items():
            if k not in rd[0]:
                continue
            vals = [r.get(k, rd[0][k]) for r in rd]
            mean = sum(vals) / n
            row[name] = round(mean, 2)
            row[name + "_noise"] = round((sum((v - mean) ** 2 for v in vals) / n) ** 0.5, 2)
    if row.get("vcer", 0) > 10:
        row["flags"].append("vcer>10")


def score_sheet_d(row, picture, reader):
    """Sheet D with the app's reader (tools/sheets/score_d.py). Its figures stay in row["d"], apart from
    sheets B and mail (vcer, vkey), because the sheet mixes 4 pt type and 15 % ink with ordinary print."""
    sys.path.insert(0, os.path.join(HERE, "sheets"))
    import score_d
    layout = json.load(open(os.path.join(REPO, "docs", "target", "v2", "layout-sheetD.json")))
    r = score_d.score(picture, layout, reader)
    row["d"] = {"misread": r["sheet"]["misread_pct"], "numbers": r["sheet"]["numbers_pct"],
                "helvetica_pt": (r.get("helvetica") or {}).get("smallest_pt"),
                "courier_pt": (r.get("courier") or {}).get("smallest_pt"),
                "faintest_ink": (r.get("faint") or {}).get("faintest_ink"),
                "receipt": (r.get("receipt") or {}).get("misread_pct"),
                "wedge_apart": (r.get("wedge") or {}).get("distinct_of_10"),
                "ramp_falling": (r.get("ramp") or {}).get("falling_share"),
                "placed_by": r.get("placed_by_lines")}


def score_reading(row, picture, truth_path, turn_hint=None, order_path=None, pages=(), pages_down=False):
    """Sheets B, D and real mail: how well Tesseract reads the page, five readings.
    `turn_hint` is the rotation the baseline was read at: it is kept unless another rotation
    reads clearly better (read_score.CLEARLY_BETTER times as well); then row["turn_changed_from"] says so.
    `pages`: the two pictures of a spread the kit cut at its gutter, in the picture's order (left then right,
    or top then bottom with `pages_down`). They are then what is read, each alone, and their words joined
    in reading order; which way up is still judged on the whole picture, as for the baseline."""
    sys.path.insert(0, HERE)
    import read_score as rs
    from PIL import Image
    truth = paras = None
    if truth_path and os.path.exists(truth_path):
        truth, paras = rs.load_truth(truth_path, order_path if order_path and os.path.exists(order_path) else None)
    image = Image.open(picture).convert("RGB")
    scores = rs.turn_scores(image)
    turn = rs.upright(image, prefer=turn_hint, scores=scores)
    if turn_hint is not None and turn != turn_hint:
        row["turn_changed_from"] = turn_hint
    row["turn_scores"] = {str(t): round(v) for t, v in scores.items()}
    if turn:
        image = image.rotate(turn, expand=True)
    parts = [image]
    if pages:
        parts = [Image.open(p).convert("RGB") for p in pages]
        if turn:
            parts = [p.rotate(turn, expand=True) for p in parts]
        # `rotate` turns anticlockwise. Side by side, a quarter turn puts the right page on top and a half turn
        # puts it on the left; one above the other, three quarters and a half put the lower one first.
        if turn in ((270, 180) if pages_down else (90, 180)):
            parts.reverse()
    n, reads, whole = 5, [], None
    for i in range(n):
        f = 1.0 - 0.2 * i / (n - 1)
        words = []
        for k, part in enumerate(parts):
            im = part if f == 1.0 else part.resize((round(part.width * f), round(part.height * f)), Image.LANCZOS)
            words += [(t, c, (k, *key)) for t, c, key in rs.tesseract(im)]      # a line belongs to its page
        if whole is None:
            whole = words
        reads.append(rs.score(words, truth, paras))
    if truth:
        # Read in pieces too: where the reader's page layout drops a column or a page of a spread, the
        # halves read alone still have it. Each reference line is looked for in all three readings.
        row["pcer"] = round(rs.score(whole + [w for part in parts for half in rs.halves(part) for w in rs.tesseract(half)], truth)["cer"], 2)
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
    if name in ("key", "vkey", "rows", "vrows"):
        return f"{v:.0f}"
    if name in ("sec", "phone", "ovl", "bg", "cut"):
        return f"{v:.1f}"
    return f"{v:.2f}"


def threshold(name, a, b):
    """The smallest change in this number that counts as a change."""
    for g, floor in GEOMETRY:
        if name == g:
            return floor
    if name == "bend":
        return 0.03
    if name in ("ovl", "bg", "cut"):
        return 0.5
    if name in ("rag", "prag"):
        return 0.1
    if name == "found":
        return 4
    if name in NOT_JUDGED:
        return max(1.0, 0.25 * max(a.get(name) or 0, b.get(name) or 0))
    if name == "pcer":               # one reading: the spread of `cer` stands in for its own
        se = math.hypot(a.get("cer_noise", 0), b.get("cer_noise", 0))
        return max(0.5, 2 * se)
    if name in READING:
        se = math.hypot(a.get(name + "_noise", 0), b.get(name + "_noise", 0)) / math.sqrt(5)
        return max(1.5 if name.endswith("key") else 0.3, 2 * se)
    return 0


def delta(name, new, old):
    """(text, verdict): verdict is +1 better, -1 worse, 0 no change, None not comparable."""
    a, b = new.get(name), old.get(name)
    if a is None or b is None:
        return "", None
    d = a - b
    if abs(d) <= threshold(name, new, old):
        return "·", 0
    if name in NOT_JUDGED:            # shown, never judged
        return f"{d:+.1f}", 0
    better = (d < 0) == (name in LOWER_BETTER)
    digits = 0 if name in ("found", "key", "vkey") else 2
    return f"{d:+.{digits}f}{'✓' if better else '✗'}", 1 if better else -1


def against(r, b, columns=COLUMNS):
    """A case's row set against the baseline's: (the delta of each column, +1 better, -1 worse or 0 for the case)."""
    moved = r.get("turn_changed_from") is not None          # read at another rotation: not a reading change
    ds = [("", None) if moved and c in TESSERACT else delta(c, r, b) for c in columns]
    verdicts = [v for (_, v), c in zip(ds, columns) if v is not None and c not in NOT_JUDGED]
    v = -1 if -1 in verdicts else 1 if 1 in verdicts else 0
    was, now = set(hard_flags(b)), set(hard_flags(r))
    if now - was:
        v = -1
    elif was - now and v == 0:
        v = 1
    return ds, v


def page_text(r):
    if not r.get("page_found") or not all(r.get("page_mm") or [None]):
        return "—"
    w, h = r["page_mm"]
    return f"{w:.0f}x{h:.0f}" + (f" {r.get('paper')}" if r.get("snapped") and r.get("paper") else "") + (" in 2 pages" if r.get("pages") else "")


def group_stats(rows, base=None):
    """Mean of each number over the cases that have it; with a baseline, over the cases both have."""
    out = {"cases": len(rows), "flagged": sum(1 for r in rows if hard_flags(r))}
    for name in COLUMNS:
        have = [r for r in rows if r.get(name) is not None and (base is None or (base.get(r["case"]) or {}).get(name) is not None)
                and not (base is not None and name in TESSERACT and r.get("turn_changed_from") is not None)]
        if not have:
            continue
        out[name] = sum(r[name] for r in have) / len(have)
        out[name + "_n"] = len(have)
        if name in READING:
            out[name + "_noise"] = math.sqrt(sum(r.get(name + "_noise", 0) ** 2 for r in have)) / len(have)
        if base is not None:
            out[name + "_base"] = sum(base[r["case"]][name] for r in have) / len(have)
            if name in READING:
                out[name + "_base_noise"] = math.sqrt(sum(base[r["case"]].get(name + "_noise", 0) ** 2 for r in have)) / len(have)
    return out


def hard_flags(r):
    return [f for f in r.get("flags", []) if f not in ("cer>10", "vcer>10")]


def mean_delta(name, st):
    if name not in st or name + "_base" not in st:
        return "", None
    new = {name: st[name], name + "_noise": st.get(name + "_noise", 0), "sec": st.get("sec"), "phone": st.get("phone")}
    old = {name: st[name + "_base"], name + "_noise": st.get(name + "_base_noise", 0), "sec": st.get("sec_base"), "phone": st.get("phone_base")}
    if name in READING:                             # the mean of several pages is steadier than one page
        d = st[name] - st[name + "_base"]
        th = max(0.8 if name.endswith("key") else 0.15, 2 * math.hypot(new[name + "_noise"], old[name + "_noise"]) / math.sqrt(5))
        if abs(d) <= th:
            return "·", 0
        better = (d < 0) == (name in LOWER_BETTER)
        return f"{d:+.2f}{'✓' if better else '✗'}", 1 if better else -1
    return delta(name, new, old)


def table(results, base, show_cases=True):
    lines = []
    W = {"sim": 7, "hom": 7, "local30": 8, "p95": 7, "found": 6, "step": 6, "cer": 12, "pcer": 7, "ocer": 12, "rows": 6, "key": 5, "vcer": 12, "vocer": 12, "vrows": 6, "vcer0": 12,
         "vkey": 5, "bend": 7, "ovl": 7, "bg": 6, "cut": 6, "rag": 6, "prag": 6, "sec": 6, "phone": 7}
    says = [(k, w) for k, w in (("app", 10), ("eye", 10)) if any(r.get(k) for r in results.values())]
    shown = [c for c in COLUMNS if any(r.get(c) is not None for r in results.values())
             or any(r.get(c) is not None for r in (base or {}).values())]
    head = f"{'case':<8}{'sh':<5}" + "".join(f"{c:>{W[c]}}" for c in shown) + "".join(f"{k:>{w}}" for k, w in says) + "  page / flags"
    tally = {1: 0, -1: 0, 0: 0}
    headlines = []
    for group in GROUPS:
        rows = sorted((r for r in results.values() if r["group"] == group), key=lambda r: r["case"])
        if not rows:
            continue
        lines += ["", f"== {group} ({len(rows)}) ==", head]
        for r in rows:
            cells = ""
            for c in shown:
                t = fmt(c, r.get(c))
                if c in ("cer", "ocer", "vcer", "vocer", "vcer0") and r.get(c) is not None:
                    t += f"±{r.get(c + '_noise', 0):.1f}"
                cells += f"{t:>{W[c]}}"
            cells += "".join(f"{r.get(k) or '':>{w}}" for k, w in says)
            extra = page_text(r)
            if r.get("d"):
                d = r["d"]
                extra += (f"  D: misread {d['misread']:.1f} %, smallest {d['helvetica_pt']}/{d['courier_pt']} pt,"
                          f" faintest ink {d['faintest_ink']}, receipt {d['receipt']} %, wedge {d['wedge_apart']}/10")
            if r.get("flags"):
                extra += "  " + " ".join(r["flags"]).upper()
            if show_cases:
                lines.append(f"{r['case'][-6:]:<8}{r['sheet']:<5}{cells}  {extra}")
            b = (base or {}).get(r["case"])
            if b:
                moved = r.get("turn_changed_from") is not None
                ds, v = against(r, b, shown)
                was, now = set(hard_flags(b)), set(hard_flags(r))
                tally[v] += 1
                if moved:
                    lines.append(f"{'  turn':<13}read at {r['turn']}\u00b0, the baseline at {r['turn_changed_from']}\u00b0: another rotation reads "
                                 f"clearly better ({r.get('turn_scores')}); cer and key not compared")
                if show_cases and (any(x for _, x in ds if x) or was != now):
                    note = ""
                    if was != now:
                        note = "  flags were: " + (" ".join(sorted(was)).upper() or "none")
                    lines.append(f"{'  vs base':<13}" + "".join(f"{t:>{W[c]}}" for (t, _), c in zip(ds, shown)) + note)
        st = group_stats(rows)
        lines.append(f"{'mean':<13}" + "".join(f"{fmt(c, st.get(c)):>{W[c]}}" for c in shown)
                     + "".join(f"{'/'.join(str(sum(r.get(k) == v for r in rows)) for v in SAYS[k]):>{w}}" for k, w in says)
                     + f"  {st['flagged']} of {st['cases']} flagged")
        parts = []
        if "sim" in st:
            parts.append(f"placement {st['sim']:.2f} mm, local {st['local30']:.2f} mm ({st['sim_n']} sheets)")
        if "cer" in st:
            parts.append(f"reading errors {st['cer']:.1f} %, numbers read {st.get('key', float('nan')):.0f} % ({st['cer_n']} pages)")
        if "vcer" in st:
            parts.append(f"app reader errors {st['vcer']:.1f} % ({st.get('vcer0', float('nan')):.1f} % without read-back), "
                         f"numbers read {st.get('vkey', float('nan')):.0f} % ({st['vcer_n']} pages)")
        if "vocer" in st:
            parts.append(f"app reader order errors {st['vocer']:.1f} % ({st['vocer_n']} pages)")
        if "vrows" in st:
            parts.append(f"table rows whole {st['vrows']:.0f} % ({st['vrows_n']} pages)")
        ds = [r["d"] for r in rows if r.get("d") and r["d"].get("misread") is not None]
        if ds:
            parts.append(f"sheet D misread {sum(d['misread'] for d in ds) / len(ds):.1f} %, wedge "
                         f"{sum(d['wedge_apart'] or 0 for d in ds) / len(ds):.1f}/10 apart ({len(ds)} pages)")
        if "bend" in st:
            parts.append(f"lines bend {st['bend']:.2f} mm")
        if "ovl" in st:
            parts.append(f"outline overlap {st['ovl']:.1f} %, background kept {st['bg']:.1f} %, content cut {st['cut']:.1f} % ({st['ovl_n']} outlines)")
        if "rag" in st:
            parts.append(f"edges ragged {st['rag']:.2f} mm")
        parts.append(f"{st['flagged']} of {st['cases']} flagged")
        hl = f"{group}: " + "; ".join(parts)
        if base:
            sb = group_stats(rows, base)
            md = [mean_delta(c, sb) for c in shown]
            if any(t for t, _ in md):
                lines.append(f"{'  vs base':<13}" + "".join(f"{t:>{W[c]}}" for (t, _), c in zip(md, shown))
                             + f"  (over the cases both have)")
            ch = [f"{c} {t}" for (t, v), c in zip(md, shown) if v]
            hl += "  | vs base: " + (", ".join(ch) if ch else "no change")
        headlines.append(hl)
    lines += ["", "HEADLINES"] + ["  " + h for h in headlines]
    if base:
        lines.append(f"  against the baseline: {tally[1]} cases better, {tally[-1]} worse, {tally[0]} unchanged"
                     "  (✓ better, ✗ worse, · within noise; time is not counted)")
    return "\n".join(lines), headlines


LEGEND = """sim/hom/local30/p95: mm that printed points sit from where they belong (whole page; after allowing
a tilt; within 30 mm; worst 5 %). found: corners read on sheet A, of 432. step: sheet A's largest jump
across a fold, mm (eval_v2 fold_steps; each fold's place, and how much of it opens or slides, in the json). cer: % of characters misread
by Tesseract, ± spread of five readings. pcer: the same with the picture's two halves read alone as well
as the whole (each reference line is looked for in all three readings, at full size, once): what is on the page and
readable, whether or not the reader's layout of the whole page found it. key: % of numbers read exactly. vcer, vkey (Mac): the same by the
app's own reader; vcer0: that reader with the skipped-line read-back off. ocer, vocer: reading order, % of
characters misread when each reference paragraph must come out whole (pages with paragraph-marked references).
rows, vrows: % of the reference's table rows (marked `| `) whose cells come out together and in order. bend: mm RMS that text lines bend.
ovl, bg, cut: the outline taken against the page marked by eye, in the photo, %: overlap; background kept (outline that is
not page); content cut (page outside the outline). rag: mm RMS that the picture's worst side strays from a straight line.
sec: analyser's own time. phone: the phone's own time for that scan, by the build it had. app: the app's verdict (in a
group's line, how many good/check/retake). eye: the mark made by eye (good/look/poor). page: the outline found, and the paper size it was snapped to."""


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--captures", required=True, help="checkout of the private captures repository")
    ap.add_argument("--out", default=DEFAULT_OUT, help="where caches, results and baselines go")
    ap.add_argument("--repo", default=REPO, help="checkout whose Packages/FlattenKit is built (default: this one)")
    ap.add_argument("--set", default="dev", choices=("dev", "heldout", "quick", "all"))
    ap.add_argument("--cases", help="comma-separated case names or endings; overrides --set")
    ap.add_argument("--variant", default="", help='extra analyser flags, such as "--no-polish"')
    ap.add_argument("--given-outline", action="store_true",
                    help="hand each case its marked outline (cases/<case>/outline_truth.json) as the person's own; "
                         "cases without one are left out")
    ap.add_argument("--no-net", action="store_true",
                    help="an ablation, never what the app does: flatten without the fine net (the app's flags less --mesh), "
                         "to measure what the net is worth (docs/ERROR_BUDGET.md)")
    ap.add_argument("--save-baseline", metavar="NAME")
    ap.add_argument("--against", metavar="NAME")
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--fresh", action="store_true", help="do not reuse cached runs of this build")
    ap.add_argument("--rebuild", action="store_true")
    ap.add_argument("--summary", action="store_true", help="group means and headlines only")
    ap.add_argument("--documents", metavar="FILE", help="which scans show the same document (default: cases/documents.json in the "
                    "captures, else documents.json in --out)")
    ap.add_argument("--propose-documents", action="store_true",
                    help="write OUT/documents.json for the dev set, from capture times and kinds only, and stop")
    ap.add_argument("--selfcheck", action="store_true",
                    help="flatten and score three cases twice (fresh) and check the reading numbers and rotation are identical")
    ap.add_argument("--no-app-reader", action="store_true", help="on a Mac, skip the app's own reader")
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
    if a.selfcheck and not a.cases:
        a.cases = SELFCHECK_CASES
    cases = pick(manifest(captures), a.set, a.cases)
    if a.propose_documents:
        return write_proposal(pick(manifest(captures), "dev", None), out)
    documents, documents_file = load_documents(captures, out, a.documents)
    given = {}
    if a.given_outline:
        given = {c: marked_outline(captures, c) for c in cases}
        cases = {c: v for c, v in cases.items() if given[c]}
    if not cases:
        sys.exit("no cases")
    binary, key, build_s = build(os.path.abspath(a.repo), out, a.rebuild)
    verdict_tool = build_verdict(os.path.abspath(a.repo), out, key)
    # The reader is part of the yardstick: always this checkout's, whatever --repo builds the analyser from.
    reader, reader_key = build_app_reader(REPO, out) if MAC and not a.no_app_reader else (None, "-")
    variant = shlex.split(a.variant)
    if a.given_outline:
        a.variant = (a.variant + " --given-outline").strip()     # names the run; each case gets its own corners below
    app_flags = APP_FLAGS
    if a.no_net:
        app_flags = [f for f in APP_FLAGS if f != "--mesh"]
        a.variant = (a.variant + " --no-net").strip()            # names the run, as --given-outline does
    slug = re.sub(r"[^A-Za-z0-9]+", "_", a.variant).strip("_")
    run = key + ("-mac" if MAC else "") + ("-" + slug[:60] + "-" + hashlib.sha1(a.variant.encode()).hexdigest()[:6] if a.variant else "")
    stamp = f"{SCORER}:{key}:{a.variant}:{reader_key}:{'mac' if MAC else 'linux'}-stb-jpeg:" + sha(os.path.join(captures, "tools", "eval_v2.py"),
                                                 os.path.join(HERE, "sheets", "score_d.py"),
                                                 os.path.join(HERE, "read_score.py"))[:10]

    t1 = time.time()
    with cf.ThreadPoolExecutor(a.jobs) as ex:
        # On Linux a variant that uses the capture's other photos gets them all; every
        # other run keeps the one-photo cache, so its results stay what they were.
        every = not MAC and any(v in PHOTO_FLAGS for v in variant)
        folders = dict(zip(cases, ex.map(lambda c: prepare(captures, c, os.path.join(out, "cache-jpeg" if MAC or every else "cache-jpeg-best"), every), cases)))
    prep_s = time.time() - t1
    stood = {c: phone_turns(captures, c) for c in cases}
    jobs = [dict(case=c, info=cases[c], folder=folders[c], binary=binary, stood=stood[c],
                 rundir=os.path.join(out, "runs", run, c), variant=variant + given.get(c, []), captures=captures,
                 fresh=a.fresh, stamp=stamp, reader=reader, app_flags=app_flags,
                 turn_hint=turn_hint(base, c, cases[c], stood[c])) for c in cases]
    if a.selfcheck:
        sys.exit(selfcheck(jobs, a.jobs))
    jobs.sort(key=lambda j: j["info"]["sheet"] in "AC")         # reading cases first: they take longest
    t1 = time.time()
    results = {}
    with cf.ProcessPoolExecutor(a.jobs) as ex:
        for i, row in enumerate(ex.map(run_case, jobs, chunksize=1), 1):
            results[row["case"]] = row
            print(f"\r{i}/{len(jobs)} cases", end="", file=sys.stderr, flush=True)
    print(file=sys.stderr)
    run_s = time.time() - t1
    for j in jobs:
        annotate(results[j["case"]], captures, j["folder"], j["rundir"], verdict_tool, documents)
    sys.path.insert(0, HERE)
    import straight_rule
    straight_rule.score_books(results, {j["case"]: j["rundir"] for j in jobs}, a.jobs)

    head = sh(["git", "-C", a.repo, "rev-parse", "--short", "HEAD"]).stdout.strip()
    dirty = bool(sh(["git", "-C", a.repo, "status", "--porcelain", "Packages/FlattenKit"]).stdout.strip())
    text, headlines = table(results, (base or {}).get("cases"), show_cases=not a.summary)
    import page_scores
    two = page_scores.two_scores(results.values())
    text = "\n".join(two + [text] + page_scores.report(results.values(), GROUPS) + straight_rule.report(results))
    cached = sum(1 for r in results.values() if r.get("cached"))
    meta = {"head": head + ("+edits" if dirty else ""), "kit": key, "platform": "mac" if MAC else "linux",
            "app_reader": reader_key, "tesseract": bool(shutil.which("tesseract")), "variant": a.variant, "set": a.cases or a.set,
            "cases": len(results), "when": time.strftime("%Y-%m-%d %H:%M:%S"), "jobs": a.jobs,
            "seconds": {"build": round(build_s, 1), "prepare": round(prep_s, 1), "run": round(run_s, 1),
                        "total": round(time.time() - t0, 1)}, "from_cache": cached,
            "against": a.against, "scorer": SCORER, "documents": documents_file, "pictures": os.path.join(out, "runs", run)}
    print(f"FlattenKit {meta['head']} (kit {key})" + (f", variant {a.variant!r}" if a.variant else "")
          + f", set {meta['set']}, {len(results)} cases" + (f", against {a.against} ({base['meta']['head']})" if base else ""))
    print(LEGEND)
    print(text)
    print(f"\ntime: {meta['seconds']['total']:.0f} s (build {build_s:.0f}, unpack {prep_s:.0f}, run and score {run_s:.0f}"
          + (f"; {cached} of {len(results)} cases reused from cache" if cached else "") + ")")
    print(f"pictures to look at: {meta['pictures']}/<case>/flattened.jpg")
    doc = {"meta": meta, "scores": two, "headlines": headlines, "cases": results,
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
