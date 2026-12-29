#!/usr/bin/env python3
"""The proof a release carries (docs/VERIFICATION.md, section 5), as Markdown.

  python3 tools/release_report.py release --plan plan.json --kit kit.log \\
      --app app-tests.json --outcome sent --build 701 --run-url URL --out report.md
  python3 tools/release_report.py app --app app-tests.json --sources App/FlatScanCaptureTests App/FlatScanCaptureUITests
  python3 tools/release_report.py late --github dapkus/flatscan [--dry-run]
  python3 tools/release_report.py drawn --github dapkus/flatscan --sha SHA --out drawn.json

  python3 tools/release_report.py outcome --kit success/passed --app failure/failed \
      --upload skipped --send true

`outcome` prints how the run ended, from each job's result and what its tests came to.
`release` writes the report of one run of the train, sent or not. A result that is
missing is said to be missing, never passed over. `app` prints a few lines on the
app's tests alone, and fails if a test in the sources left no result: a run
of no tests must not look like a pass. Given the parts of a run split over two Macs, it
puts them together (--merged) and says what they came to (--states). `late` puts real
scans' figures that came after a build was sent into the text of its release, and touches
nothing else. `drawn` fetches the figures of the drawn pages (drawn_scores.py) that CI left
for the kit in the checkout.

--kit is what `swift test` printed. --app is `xcrun xcresulttool get test-results tests`.
The figures of real scans are the records in tools/verified (record_eval.py), found by the
key of the kit in the checkout.
The report is public. It holds test names, their failure messages (the tests run
on made-up pages), and the titles of merged pull requests.
"""
import argparse, io, json, os, re, subprocess, sys, tarfile, tempfile, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
sys.path.insert(0, HERE)         # `python3 -I` leaves it out
import eval_loop, record_eval  # noqa: E402

LONGEST = 300


def clean(text):
    """One line of plain words: no table bars, no mentions, not too long."""
    text = " ".join(str(text).split()).replace("|", "/").replace("<", "‹").replace(">", "›")
    # A bare @name in a release mails that person.
    text = re.sub(r"@(?=\w)", "@\u200b", text)
    return text if len(text) <= LONGEST else text[:LONGEST - 1] + "…"


# MARK: Reading the results

def read_kit(path):
    """{"run", "failed", "skipped", "failures": [names]} from `swift test`, or None."""
    try:
        with open(path, errors="replace") as f:
            text = f.read()
    except OSError:
        return None
    # The last total is the whole suite's.
    totals = re.findall(r"Executed (\d+) tests?, with (?:(\d+) tests? skipped and )?(\d+) failures?", text)
    if not totals or not re.search(r"Test Suite 'All tests' (passed|failed)", text):
        return None
    run, skipped, _ = totals[-1]
    names = {".".join(n) for n in re.findall(r"Test Case '-\[\w+\.(\w+) (\w+)\]' failed", text)}
    names |= set(re.findall(r"Test Case '(\w+\.\w+)' failed", text))
    failed = re.search(r"Test Suite 'All tests' failed", text) is not None
    if failed and not names:
        names = {"(the log names none)"}
    return {"run": int(run), "skipped": int(skipped or 0), "failed": len(names), "failures": sorted(names)}


def merge_app(paths):
    """The results of tests that ran in parts, as one file would have them. A part that
    is missing or cannot be read is left out: its tests then have no result."""
    nodes = []
    for path in paths:
        try:
            with open(path) as f:
                nodes += json.load(f).get("testNodes") or []
        except (OSError, ValueError, AttributeError):
            pass
    return {"testNodes": nodes}


def state_of(paths):
    """What the parts came to: "failed" if tests failed (or did not build) in any,
    "passed" if they passed in all, else "" (a part never finished)."""
    states = set()
    for path in paths:
        try:
            with open(path) as f:
                states.add(f.read().strip())
        except OSError:
            states.add("")
    return "failed" if "failed" in states else "passed" if states == {"passed"} else ""


def read_app(path):
    """The app's tests, one {"name", "result", "tries", "messages"} each, or None.

    "result" is of the last try: "passed", "failed" or "skipped". "messages" are of
    every try that failed, so a test that passed on its second try says why."""
    try:
        with open(path) as f:
            nodes = json.load(f).get("testNodes")
    except (OSError, ValueError, AttributeError):
        return None
    if not nodes:
        return None
    tests = []

    def target_of(node, target):
        """Which tests a node holds: the app's unit tests or its UI tests. What is neither counts as the UI's."""
        if not node.get("nodeType", "").lower().endswith("test bundle"):
            return target
        return "unit" if node["nodeType"].lower().startswith("unit") else "ui"

    def messages(node):
        found = [node["name"]] if node.get("nodeType") == "Failure Message" else []
        for child in node.get("children", []):
            found += messages(child)
        return found

    def walk(node, target="ui"):
        if node.get("nodeType") != "Test Case":
            for child in node.get("children", []):
                walk(child, target_of(node, target))
            return
        tries = [c for c in node.get("children", []) if c.get("nodeType") == "Repetition"]
        last = (tries[-1] if tries else node).get("result", "")
        result = {"Passed": "passed", "Expected Failure": "passed", "Skipped": "skipped"}.get(last, "failed")
        tests.append({"name": node["name"].removesuffix("()"), "result": result, "tries": max(1, len(tries)), "target": target,
                      "messages": messages(node)})

    for node in nodes:
        walk(node)
    return tests or None


def read_drawn(path, kit):
    """{scene: what of it is outside its limits} from drawn_scores.py, or None: no file, or another kit's."""
    try:
        with open(path) as f:
            got = json.load(f)
        if got["kit"] != kit:
            return None
        return {str(name): [str(o) for o in scene["outside"]] for name, scene in got["scenes"].items()} or None
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return None


def drawn_artifact(artifacts, sha):
    """Which of CI's artifacts to read: the newest left by this commit or by main. Never one from a fork, whose pull
    request could hold anything."""
    ours = [a for a in artifacts if not a["expired"] and a["workflow_run"]["head_repository_id"] == a["workflow_run"]["repository_id"]
            and (a["workflow_run"]["head_sha"] == sha or a["workflow_run"]["head_branch"] == "main")]
    return max(ours, key=lambda a: a["created_at"], default=None)


def fetch_drawn(repository, sha, out):
    """Named by the kit's key, so a commit whose own CI run was dropped has the figures of the same kit."""
    def said(path):
        return subprocess.run(["gh", "api", path], check=True, capture_output=True).stdout
    name = f"drawn-scores-{eval_loop.kit_hash(REPO)}"
    found = drawn_artifact(json.loads(said(f"repos/{repository}/actions/artifacts?per_page=100&name={name}"))["artifacts"], sha)
    if not found:
        print(f"CI left no {name}")
        return
    with zipfile.ZipFile(io.BytesIO(said(f"repos/{repository}/actions/artifacts/{found['id']}/zip"))) as z, open(out, "wb") as f:
        f.write(z.read("drawn.json"))
    print(f"The drawn pages' figures are from the CI run {found['workflow_run']['id']}")


def target_named(folder):
    return "ui" if os.path.basename(os.path.normpath(folder)).endswith("UITests") else "unit"


def tests_in(folder):
    """The names of the tests written in the folder's Swift files."""
    names = set()
    for root, _, files in os.walk(folder):
        for name in files:
            if name.endswith(".swift"):
                with open(os.path.join(root, name)) as f:
                    names |= set(re.findall(r"^\s*func (test\w*)\(\)\s*(?:async\s*)?(?:throws\s*)?\{", f.read(), re.M))
    return names


def kit_at(ref):
    """The key of the kit at a commit or tag, or None."""
    got = subprocess.run(["git", "-C", REPO, "archive", ref, "Packages/FlattenKit"], capture_output=True)
    if got.returncode:
        return None
    with tempfile.TemporaryDirectory() as folder:
        with tarfile.open(fileobj=io.BytesIO(got.stdout)) as tar:
            tar.extractall(folder, filter="data")
        return eval_loop.kit_hash(folder)


# MARK: Writing

def kit_line(kit):
    if kit is None:
        return "NO RESULT: they did not finish"
    return f"{kit['run'] - kit['failed'] - kit['skipped']} passed, {kit['failed']} failed, {kit['skipped']} skipped"


def drawn_line(drawn):
    if drawn is None:
        return "NOT RUN"
    bad = [f"{name} ({', '.join(why)})" for name, why in drawn.items() if why]
    return f"{len(drawn) - len(bad)} of {len(drawn)} within limits" + (f"; outside: {clean('; '.join(bad))}" if bad else "")


def app_line(app, target):
    if app is None:
        return "NO RESULT: they did not finish"
    app = [t for t in app if t["target"] == target]
    if not app:
        return "NONE RAN"
    n = {r: sum(t["result"] == r for t in app) for r in ("passed", "failed", "skipped")}
    line = f"{n['passed']} passed, {n['failed']} failed"
    if n["skipped"]:
        line += f", {n['skipped']} skipped"
    late = [t["name"] for t in app if t["result"] == "passed" and t["tries"] > 1]
    if late:
        line += f"; {len(late)} only on the second try: {', '.join(late)}"
    return line


def app_details(app):
    """Why each test failed, whether or not a second try passed."""
    out = []
    for t in app or []:
        if t["result"] == "failed":
            out.append(f"- `{t['name']}` failed" + (f" {t['tries']} times" if t["tries"] > 1 else "") + ":")
        elif t["tries"] > 1:
            out.append(f"- `{t['name']}` passed only on try {t['tries']}. Before that:")
        else:
            continue
        said = list(dict.fromkeys(clean(m) for m in t["messages"])) or ["(no message)"]
        out += [f"  - {m}" for m in said[:5]]
        if len(said) > 5:
            out.append(f"  - and {len(said) - 5} more")
    return out


PARTS = {"app": "app", "kit": "kit", "train": "how it is built", "tests": "tests", "other": "docs or tools"}


def merge_line(m):
    what = ", ".join(PARTS[p] for p in m["parts"]) or "nothing"
    number = f"#{m['number']} " if m["number"] else ""
    return f"- {number}{clean(m['title'])} ({m['sha'][:7]}): {what}"


def passed(kit, app):
    return kit is not None and app is not None and not kit["failed"] and all(t["result"] != "failed" for t in app)


HEADLINES = {
    "sent": "sent to TestFlight",
    "tests-failed": "NOT SENT: a check failed",
    "broke-off": "NOT SENT: a job broke off, though no test failed. It is tried once more",
    "upload-failed": "NOT SENT: the checks passed, but the build could not be made or sent",
    "dry-run": "a trial run: nothing was to be sent",
    "cancelled": "NOT SENT: the run was stopped",
}


def outcome(kit, app, upload, send, stopped=False):
    """One of HEADLINES. `kit` and `app` are "result/tests": the job's result, and
    "passed", "failed" or nothing for its tests alone. A job can fail with its tests
    passed (GitHub would not take the log, say): nothing is sent, but the commit is
    not to blame, so it is not marked as one whose tests failed."""
    if stopped:
        return "cancelled"
    jobs = [j.partition("/")[::2] for j in (kit, app)]
    if any(tests == "failed" for _, tests in jobs):
        return "tests-failed"
    if any(result != "success" for result, _ in jobs):
        return "broke-off"
    if not send:
        return "dry-run"
    return "sent" if upload == "success" else "upload-failed"


# MARK: Real scans

# Between these the release's text is written again when a record comes late.
BEGIN, END = "<!-- real scans -->", "<!-- end of real scans -->"
PLATFORMS = (("mac", "On the Mac, with the app's reader"), ("linux", "On Linux, without the app's reader"))


def named(r):
    return f"{r['version']}, {r['date']}, {r['scans']} scans"


def figures(r):
    """A record as (what, figure) lines."""
    def mm(v):
        return "none" if v is None else f"{v:g} mm"
    out = [("Scored", named(r)),
           ("Outline right", f"{r['outline_right']} of {r['outline_marked']}"),
           ("Gutter within tolerance", f"{r['gutter_right']} of {r['gutter_marked']}, worst {mm(r['gutter_worst_mm'])}"),
           ("Doubtful pages the app marked", f"{r['verdict_caught']} of {r['verdict_caught'] + r['verdict_missed']}"),
           ("Good pages it marked too", f"{r['verdict_false']} of {r['verdict_false'] + r['verdict_quiet']}")]
    if r["app_reader"] != "none":
        misread = r["app_reader_misread_pct"]
        out.append(("Characters the app's reader misread", "none read" if misread is None
                    else f"{misread:g} %, {r['app_reader_pages']} pages"))
    out += [("Bend of printed rules", f"median {mm(r['rules_median_mm'])}, worst {mm(r['rules_worst_mm'])}, "
             f"over 1 mm on {r['rules_over_1mm']} of {r['rules_found']} pages"),
            ("Crashed or gave no picture", str(len(r["failed"])))]
    return out


def losses(r, was, build):
    """Sentences on what got worse, with the case numbers."""
    def listed(cases):
        return ", ".join(cases) if cases else "none"
    out = []
    if was and was["kit"] != r["kit"]:
        lost = [f"{what} {listed(sorted(set(r[f'{what}_wrong']) - set(was[f'{what}_wrong'])))}" for what in ("outline", "gutter")]
        out.append(f"- Wrong now, and not in build {build}: {'; '.join(lost)}."
                   + (" A scan new to the set counts too." if r["scans"] != was["scans"] else ""))
    if r["against"]:
        moved = "not counted" if r["pictures_changed"] is None else str(r["pictures_changed"])
        out.append(f"- Against kit {r['against']}: pictures changed: {moved}; scans worse in any measure: {listed(r['worse'])}.")
    if r["failed"]:
        out.append(f"- Crashed or gave no picture: {listed(r['failed'])}.")
    return out


def real_scans(records, kit, before=None, until="9999"):
    """The report's block on real scans. `records` as record_eval.load gives them; `kit` the key of the kit in the
    build; `before` the last build as (number, key of its kit); `until`: no later record is named as the last."""
    out = [BEGIN, "## Real scans", ""]
    build, old = before or (None, None)
    if old and old == kit:
        stands = any(k == kit for k, _ in records)
        out += [f"The kit is the one in build {build}" + (", so its record stands." if stands else "."), ""]
    for platform, title in PLATFORMS:
        r = records.get((kit, platform))
        if not r and (kit, "mac") in records:
            continue             # the Mac's says all that Linux's would
        if not r:
            earlier = [e for (_, p), e in records.items() if p == platform and e["date"] <= until]
            last = max(earlier, key=lambda e: (e["date"], [int(n) for n in e["version"].split(".")]), default=None)
            out += [f"**{title}: NOT RUN** for this kit (`{kit}`). "
                    + (f"Last record: {named(last)}." if last else "There is no record yet."), ""]
            continue
        was = records.get((old, platform)) if old != kit else None
        out += [f"**{title}**, kit `{kit}`:", ""]
        if was:
            out += [f"| | This build | Build {build} |", "|---|---|---|"]
            out += [f"| {what} | {now} | {then} |" for (what, now), (_, then) in zip(figures(r), figures(was))]
        else:
            out += ["| | This build |", "|---|---|"] + [f"| {what} | {now} |" for what, now in figures(r)]
            if old and old != kit:
                out += ["", f"There is no record for build {build} to set it beside."]
        said = losses(r, was, build)
        out += ["", *said, ""] if said else [""]
    return "\n".join(out + [END])


def late_updates(releases, builds, kit_of, records):
    """[(tag, new text)] for the releases whose kit now has a record that their text does not show. `builds`: the
    numbers of all builds tagged; `kit_of`: a tag's kit."""
    out = []
    for release in releases:
        tag, body = release["tag_name"], (release["body"] or "").replace("\r\n", "\n")
        number = re.fullmatch(r"testflight/(\d+)", tag)
        if not number or int(number[1]) not in builds or body.count(BEGIN) != 1 or body.count(END) != 1:
            continue
        kit = kit_of(tag)
        if not any(k == kit for k, _ in records):
            continue
        earlier = max((b for b in builds if b < int(number[1])), default=None)
        before = (str(earlier), kit_of(f"testflight/{earlier}")) if earlier else None
        head, rest = body.split(BEGIN)
        new = head + real_scans(records, kit, before, release["published_at"][:10]) + rest.split(END)[1]
        if new != body:
            out.append((tag, new))
    return out


def late(repository, records, dry_run):
    def said(*command):
        return subprocess.run(command, check=True, capture_output=True, text=True, cwd=REPO).stdout
    releases = json.loads(said("gh", "api", f"repos/{repository}/releases?per_page=20"))
    builds = {int(t.split("/")[1]) for t in said("git", "tag", "--list", "testflight/*").split() if re.fullmatch(r"testflight/\d+", t)}
    updates = late_updates(releases, builds, kit_at, records)
    for tag, body in updates:
        print(f"{'Would write' if dry_run else 'Writing'} real scans' figures into the release {tag}")
        if dry_run:
            continue
        with tempfile.NamedTemporaryFile("w", suffix=".md", encoding="utf-8") as f:
            f.write(body)
            f.flush()
            # Changes the text of a release that is there. --verify-tag: never makes a tag.
            said("gh", "release", "edit", tag, "--repo", repository, "--verify-tag", "--notes-file", f.name)
    if not updates:
        print("No release needs a change")


def report(plan, kit, app, outcome, build, run_url, scans, drawn=None):
    checks = ("NOT FINISHED" if outcome in ("broke-off", "cancelled")
              else "passed" if passed(kit, app) and outcome != "tests-failed" else "FAILED")
    last = plan["last"]
    out = [f"# FlatScan {plan['version']} (build {build}), commit {plan['sha'][:7]}", "",
           f"**{HEADLINES[outcome][0].upper() + HEADLINES[outcome][1:]}.** Automatic checks: "
           f"**{checks}**. Phone: not reported.", "",
           "| Check | Result |", "|---|---|",
           f"| Kit tests, macOS | {kit_line(kit)} |",
           f"| App unit tests | {app_line(app, 'unit')} |",
           f"| App UI tests, simulator | {app_line(app, 'ui')} |",
           f"| Drawn pages, flattened and scored | {drawn_line(drawn)} |", "", scans, ""]
    failed = [f"- `{name}` (kit) failed" for name in (kit or {}).get("failures", [])][:20] + app_details(app)
    if outcome == "tests-failed" and passed(kit, app):
        failed.append("- No test is named: the build or the test run itself failed. See the run.")
    if failed:
        out += ["## Tests that failed, on any try", *failed, ""]
    batch = plan["batch"]
    if outcome == "tests-failed":
        out += ["## The merges in this batch: one of them did it, or two together",
                "Newest first. Each passed the fast checks alone. A red train is mended or taken back "
                "before other work merges.", ""]
        likely = [m for m in batch if any(p in m["parts"] for p in ("app", "kit", "tests"))]
        rest = len(batch) - len(likely)
        out += [merge_line(m) for m in likely]
        if rest:
            out.append(f"- and {rest} that changed only docs, tools or how it is built")
        out.append("")
    out += ["## Not checked in this build",
            "- Real scans: what says NOT RUN above. The figures are of the kit, scored apart from this build.",
            "- Camera, depth sensor, real upload, install: phone only.",
            "- The app's tests run a Debug build in the simulator, not the build that "
            + ("was sent." if outcome == "sent" else "would be sent."),
            "- What no test covers is listed in docs/VERIFICATION.md, section 3."]
    skipped = [t["name"] for t in app or [] if t["result"] == "skipped"]
    if skipped:
        out.append(f"- Skipped tests: {', '.join(skipped)}.")
    if kit and kit["skipped"]:
        out.append(f"- Kit tests skipped: {kit['skipped']}.")
    out.append("")
    if outcome != "tests-failed":
        out += [f"## Changes since {'build ' + last.split('/')[1] if last else 'the start (the newest 20)'}"]
        out += [merge_line(m) for m in batch] or ["- None."]
        out.append("")
    out += [f"[The run]({run_url}) has the logs" + (". The screenshots are attached." if outcome == "sent"
                                                   else " and the screenshots."), ""]
    return "\n".join(out)


def app_job(a):
    """The app's tests of one run, or of the parts of one: printed, and 1 if something is missing."""
    with tempfile.TemporaryDirectory() as folder:
        path = a.merged or os.path.join(folder, "merged.json")
        with open(path, "w") as f:
            json.dump(merge_app(a.app), f)
        app = read_app(path)
    print("\n".join(["## App tests, simulator", "", f"- Unit tests: {app_line(app, 'unit')}",
                     f"- UI tests: {app_line(app, 'ui')}", "", *app_details(app)]))
    for t in app or []:
        if t["result"] == "passed" and t["tries"] > 1:
            print(f"::warning::{t['name']} passed only on try {t['tries']}", file=sys.stderr)
    written = {(target_named(folder), name) for folder in a.sources for name in tests_in(folder)}
    silent = sorted(name for _, name in written - {(t["target"], t["name"]) for t in app or []})
    if silent:
        print(f"\n**These tests left no result:** {', '.join(silent)}")
    missing = bool(silent) or app is None
    if a.states:
        state = state_of(a.states)
        print(f"\ntests={'' if state == 'passed' and missing else state}")
    return 1 if missing else 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="what", required=True)
    r = sub.add_parser("release")
    r.add_argument("--plan", required=True)
    r.add_argument("--kit", required=True)
    r.add_argument("--app", required=True)
    r.add_argument("--outcome", required=True, choices=sorted(HEADLINES))
    r.add_argument("--build", required=True)
    r.add_argument("--run-url", required=True)
    r.add_argument("--out", required=True)
    r.add_argument("--records", default=record_eval.RECORDS)
    r.add_argument("--drawn", default="", help="what drawn_scores.py wrote; without it the line says NOT RUN")
    d = sub.add_parser("drawn")
    d.add_argument("--github", required=True, help="owner/name")
    d.add_argument("--sha", required=True)
    d.add_argument("--out", required=True)
    o = sub.add_parser("outcome")
    o.add_argument("--kit", required=True)
    o.add_argument("--app", required=True)
    o.add_argument("--upload", required=True)
    o.add_argument("--send", required=True, choices=["true", "false"])
    o.add_argument("--stopped", action="store_true")
    s = sub.add_parser("app")
    s.add_argument("--app", required=True, nargs="+", help="more than one: the parts of a run split over machines")
    s.add_argument("--merged", help="write the parts here as one")
    s.add_argument("--states", default=[], nargs="+", help="a file for each part: passed, failed or unfinished; prints tests=...")
    s.add_argument("--sources", default=[], nargs="+", help="fails if a test written here left no result")
    n = sub.add_parser("late")
    n.add_argument("--github", required=True, help="owner/name")
    n.add_argument("--records", default=record_eval.RECORDS)
    n.add_argument("--dry-run", action="store_true")
    a = ap.parse_args()
    if a.what == "outcome":
        print(outcome(a.kit, a.app, a.upload, a.send == "true", a.stopped))
        return 0
    if a.what == "late":
        late(a.github, record_eval.load(a.records), a.dry_run)
        return 0
    if a.what == "drawn":
        fetch_drawn(a.github, a.sha, a.out)
        return 0
    if a.what == "app":
        return app_job(a)
    with open(a.plan) as f:
        plan = json.load(f)
    last, key = plan["last"], eval_loop.kit_hash(REPO)
    scans = real_scans(record_eval.load(a.records), key,
                       (last.split("/")[1], kit_at(last)) if last else None)
    with open(a.out, "w") as f:
        f.write(report(plan, read_kit(a.kit), read_app(a.app), a.outcome, a.build, a.run_url, scans,
                       read_drawn(a.drawn, key)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
