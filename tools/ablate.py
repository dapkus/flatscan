#!/usr/bin/env python3
"""The ablation table: how many scans does each rule move?

  tools/ablate.py --captures ~/flatscan-captures                 # every rule of the page search, dev set
  tools/ablate.py --captures DIR --rules cut-short,band          # some rules
  tools/ablate.py --captures DIR --variants "--no-side-relief;--mesh-opt gate=0"   # any analyser flags
  tools/ablate.py --captures DIR --fast                          # the quick pass only (no net, 100 dpi)
  tools/ablate.py --captures DIR --jitter 3                      # margin: the default again on photos changed by noise

For each rule the analyser is run on the set with that one rule switched off
(`--without NAME`, see PageEdgeOptions.rules) and its outline compared with the
default's. A scan has moved when the page is found in one run and not the other,
or a side of the page or of the picture differs by more than --mm (default 1).
Nothing is read or scored here, so a run of the whole table costs about as
much as one evaluation. A second figure says how many pictures changed at all
(the SHA-1 of the flattened picture differs): a rule can leave every outline
where it was and still change the picture, and one that changes neither can go.
The run of the default also counts which cuts of the outline's confidence fired
(`confidenceCuts` of flatten.json; docs/STAGES.md, "As built"). Which way a scan moved (better or worse) is for
tools/eval_loop.py --variant "--without NAME" to say.

A rule that moves nothing can go. A rule that moves one or two scans is a
special case: it must be shown to be a general rule (synthetic property
tests, held-out) or be replaced. See docs/STOCKTAKE.md.

--jitter N asks the other question, how near its limits a scan's outline sits.
The default is run N more times on the same capture with the photo changed by
one level of noise (each pixel's channels up one, down one or left, at random;
far less than the camera's own noise). A scan whose outline moves is decided on
a margin too thin to trust: the same code gave two answers for one page on two
machines for this reason. The count is a number to drive down.

Uses the caches and the build of tools/eval_loop.py (same --out). Dev set only
unless --set says otherwise; never tune on held-out.
"""
import argparse, concurrent.futures as cf, hashlib, json, os, re, shlex, subprocess, sys, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import eval_loop as ev

PAGE_RULES = ["cliff", "cliff-patch", "patch", "middle", "cut-short", "band", "carry", "print-block", "whole-sheet",
              "runs-past", "leaning", "inner", "prior", "kinked", "directions", "t-step-down", "t-paper-outside", "t-runs-on", "t-unproven", "t-rim", "t-depth",
              "t-paper-size", "t-area", "t-angle", "check-rectangle", "check-one-sheet", "check-runs-past", "thin-margin", "judge-spread",
              "weigh-pool", "pool-rules", "pool-edges", "net-sides"]
FAST_FLAGS = ["--lean", "--dpi", "100", "--no-shading", "--no-polish", "--no-seams"]


def jittered(folder, seed, tmp):
    """A copy of an unpacked capture whose evaluated photo has one level of noise added. The other
    files are linked. The caller removes it."""
    import numpy as np
    m = json.load(open(os.path.join(folder, "capture.json")))
    still = m.get("evalStillIndex", 0)
    name = next(s["imageFile"] for s in m["stills"] if s.get("index") == still)
    os.makedirs(tmp, exist_ok=True)
    for f in os.listdir(folder):
        if f != name and not os.path.exists(os.path.join(tmp, f)):
            os.symlink(os.path.join(folder, f), os.path.join(tmp, f))
    raw = open(os.path.join(folder, name), "rb").read()
    head = re.match(rb"P6\s+(\d+)\s+(\d+)\s+255\s", raw)
    if not head:
        raise ValueError("not a plain 8-bit PPM: " + name)
    px = np.frombuffer(raw, dtype=np.uint8, offset=head.end()).astype(np.int16)
    rng = np.random.default_rng(seed * 1000003 + len(px) % 9973)
    px = np.clip(px + rng.integers(-1, 2, size=px.shape, dtype=np.int16), 0, 255).astype(np.uint8)
    with open(os.path.join(tmp, name), "wb") as f:
        f.write(raw[:head.end()] + px.tobytes())
    return tmp


def run_one(job):
    binary, folder, flags, variant, rundir = job[:5]
    seed = job[5] if len(job) > 5 else None
    summary = os.path.join(rundir, "flatten.json")
    done = os.path.join(rundir, "done")                       # written last: a run cut short is run again
    if not os.path.exists(done):
        os.makedirs(rundir, exist_ok=True)
        if os.path.exists(summary):
            os.remove(summary)
        still = json.load(open(os.path.join(folder, "capture.json"))).get("evalStillIndex", 0)
        tmp = None
        if seed is not None:
            import shutil
            tmp = folder = jittered(folder, seed, os.path.join(rundir, "capture"))
        r = subprocess.run([binary, folder, *flags, "--still-index", str(still), *variant, "--out", rundir],
                           capture_output=True, text=True, timeout=900)
        open(os.path.join(rundir, "log.txt"), "w").write(r.stdout + r.stderr)
        if tmp:
            shutil.rmtree(tmp, ignore_errors=True)
        for f in ("flattened.ppm", "plain.ppm"):              # only the numbers are kept
            p = os.path.join(rundir, f)
            if os.path.exists(p):
                if f == "flattened.ppm":
                    open(os.path.join(rundir, "pic.sha1"), "w").write(hashlib.sha1(open(p, "rb").read()).hexdigest())
                os.remove(p)
        if r.returncode == 0 or "could not find the page" in r.stdout + r.stderr:
            open(done, "w").close()
    if not os.path.exists(done):
        return "failed"
    if not os.path.exists(summary):
        return None                                           # the analyser ran and gave no picture
    s = json.load(open(summary))
    pic = os.path.join(rundir, "pic.sha1")
    return {"found": bool(s.get("pageFound")),
            "pic": open(pic).read() if os.path.exists(pic) else None,
            "cuts": [c.get("rule") for c in s.get("confidenceCuts") or []],
            "page": [s.get("pageWidthMM") or 0, s.get("pageHeightMM") or 0],
            "out": [s.get("widthMM") or 0, s.get("heightMM") or 0]}


def moved(a, b, mm):
    if a is None or b is None:
        return a is not b
    if a["found"] != b["found"]:
        return True
    return any(abs(x - y) > mm for k in ("page", "out") for x, y in zip(a[k], b[k]))


def picture_changed(a, b):
    """The flattened picture's bytes differ (or the picture exists in one run only)."""
    if a is None or b is None:
        return a is not b
    return a.get("pic") != b.get("pic")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--captures", required=True)
    ap.add_argument("--out", default=ev.DEFAULT_OUT)
    ap.add_argument("--repo", default=ev.REPO)
    ap.add_argument("--set", default="dev", choices=("dev", "quick"))
    ap.add_argument("--cases")
    ap.add_argument("--rules", help="comma-separated rules of the page search (default: all)")
    ap.add_argument("--variants", help="analyser flag sets to try instead, separated by ';'")
    ap.add_argument("--fast", action="store_true", help="the quick pass only: no net, 100 dpi, no light evening")
    ap.add_argument("--jitter", type=int, default=0, metavar="N",
                    help="instead: run the default N times on photos changed by one level of noise, and count the scans whose outline moves")
    ap.add_argument("--mm", type=float, default=1.0)
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--names", action="store_true", help="list the cases each rule moves (private: keep out of the repository)")
    a = ap.parse_args()

    captures = os.path.abspath(os.path.expanduser(a.captures))
    out = os.path.abspath(a.out)
    if os.path.commonpath([out, ev.REPO]) == ev.REPO:
        sys.exit("--out must be outside the repository: results name private captures")
    cases = ev.pick(ev.manifest(captures), a.set, a.cases)
    if any(i.get("heldout") for i in cases.values()):
        sys.exit("held-out cases are for final checks only; the ablation table is a dev tool")
    binary, key, _ = ev.build(os.path.abspath(a.repo), out)
    flags = FAST_FLAGS if a.fast else ev.APP_FLAGS
    if a.variants:
        variants = [(v.strip(), shlex.split(v)) for v in a.variants.split(";") if v.strip()]
    else:
        rules = a.rules.split(",") if a.rules else PAGE_RULES
        variants = [(r, ["--without", r]) for r in rules]
    with cf.ThreadPoolExecutor(a.jobs) as ex:
        folders = dict(zip(cases, ex.map(lambda c: ev.prepare(captures, c, os.path.join(out, "cache-jpeg" if ev.MAC else "cache-jpeg-best"), False), cases)))

    def run(name, variant, seed=None):
        """One pass over the set. A case the analyser could not be run on (no room, a crash) stops the
        table: counted as moved it would be a false figure."""
        slug = re.sub(r"[^A-Za-z0-9]+", "_", name).strip("_")[:40] + "-" + hashlib.sha1(" ".join(flags + variant).encode()).hexdigest()[:6]
        jobs = [(binary, folders[c], flags, variant, os.path.join(out, "ablate", key, slug, c), seed) for c in cases]
        with cf.ProcessPoolExecutor(a.jobs) as ex:
            got = dict(zip(cases, ex.map(run_one, jobs, chunksize=1)))
        bad = [c for c in cases if got[c] == "failed"]
        if bad:
            sys.exit(f"{name}: the analyser did not finish on {len(bad)} cases (see log.txt under {os.path.join(out, 'ablate', key, slug)}); run again")
        return got

    t = time.time()
    base = run("default", [])
    found = sum(1 for r in base.values() if r and r["found"])
    print(f"kit {key}, {len(cases)} cases ({a.cases or a.set}), flags {' '.join(flags)}; page found in {found}")
    if a.jitter:
        extra = shlex.split(a.variants) if a.variants else []
        if extra:
            base = run("default " + a.variants, extra)
        unsteady = {}
        for seed in range(1, a.jitter + 1):
            got = run(f"jitter{seed} " + (a.variants or ""), extra, seed)
            who = [c for c in cases if moved(base[c], got[c], a.mm)]
            for c in who:
                unsteady[c] = unsteady.get(c, 0) + 1
            print(f"noise {seed}: {len(who)} scans moved" + ("   " + " ".join(c[-6:] for c in who) if a.names else ""), flush=True)
        print(f"\n{len(unsteady)} of {len(cases)} scans gave another outline under one level of noise in the photo"
              + (f" (flags {a.variants})" if extra else "") + f"; {time.time() - t:.0f} s")
        return
    cuts = {}
    for r in base.values():
        for rule in (r or {}).get("cuts", []):
            cuts[rule] = cuts.get(rule, 0) + 1
    print("cuts of the outline's confidence that fired in the default run (scans): "
          + (", ".join(f"{k} {v}" for k, v in sorted(cuts.items())) or "none"))
    print(f"{'switched off':<34} {'moved':>5}  {'lost':>4} {'gained':>6} {'picture':>8}   (moved: a side differs by more than {a.mm:g} mm, or the page is found in one run only; picture: bytes differ)")
    rows = []
    for name, variant in variants:
        got = run(name, variant)
        who = [c for c in cases if moved(base[c], got[c], a.mm)]
        lost = sum(1 for c in who if base[c] and base[c]["found"] and not (got[c] and got[c]["found"]))
        gained = sum(1 for c in who if got[c] and got[c]["found"] and not (base[c] and base[c]["found"]))
        pics = sum(1 for c in cases if picture_changed(base[c], got[c]))
        rows.append((name, len(who), lost, gained, who, pics))
        print(f"{name:<34} {len(who):>5}  {lost:>4} {gained:>6} {pics:>8}" + ("   " + " ".join(c[-6:] for c in who) if a.names else ""), flush=True)
    few = [r[0] for r in rows if r[1] <= 2]
    print(f"\n{len(few)} of {len(rows)} move two outlines or fewer: " + ", ".join(few))
    none = [r[0] for r in rows if r[5] == 0]
    print(f"{len(none)} of {len(rows)} change no picture: " + (", ".join(none) or "none"))
    print(f"{time.time() - t:.0f} s")


if __name__ == "__main__":
    main()
