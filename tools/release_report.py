#!/usr/bin/env python3
"""The proof a release carries (docs/VERIFICATION.md, section 5), as Markdown.

  python3 tools/release_report.py release --plan plan.json --kit kit.log \\
      --app app-tests.json --outcome sent --build 701 --run-url URL --out report.md
  python3 tools/release_report.py app --app app-tests.json --sources App/FlatScanCaptureUITests

  python3 tools/release_report.py outcome --kit success/passed --app failure/failed \
      --upload skipped --send true

`outcome` prints how the run ended, from each job's result and what its tests came to.
`release` writes the report of one run of the train, sent or not. A result that is
missing is said to be missing, never passed over. `app` prints a few lines on the
app's tests alone, and fails if a test in the sources left no result: a run
of no tests must not look like a pass.

--kit is what `swift test` printed. --app is `xcrun xcresulttool get test-results tests`.
The report is public. It holds test names, their failure messages (the tests run
on made-up pages), and the titles of merged pull requests.
"""
import argparse, json, os, re, sys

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

    def messages(node):
        found = [node["name"]] if node.get("nodeType") == "Failure Message" else []
        for child in node.get("children", []):
            found += messages(child)
        return found

    def walk(node):
        if node.get("nodeType") != "Test Case":
            for child in node.get("children", []):
                walk(child)
            return
        tries = [c for c in node.get("children", []) if c.get("nodeType") == "Repetition"]
        last = (tries[-1] if tries else node).get("result", "")
        result = {"Passed": "passed", "Expected Failure": "passed", "Skipped": "skipped"}.get(last, "failed")
        tests.append({"name": node["name"].removesuffix("()"), "result": result, "tries": max(1, len(tries)),
                      "messages": messages(node)})

    for node in nodes:
        walk(node)
    return tests or None


def tests_in(folder):
    """The names of the tests written in the folder's Swift files."""
    names = set()
    for root, _, files in os.walk(folder):
        for name in files:
            if name.endswith(".swift"):
                with open(os.path.join(root, name)) as f:
                    names |= set(re.findall(r"^\s*func (test\w*)\(\)\s*(?:async\s*)?(?:throws\s*)?\{", f.read(), re.M))
    return names


# MARK: Writing

def kit_line(kit):
    if kit is None:
        return "NO RESULT: they did not finish"
    return f"{kit['run'] - kit['failed'] - kit['skipped']} passed, {kit['failed']} failed, {kit['skipped']} skipped"


def app_line(app):
    if app is None:
        return "NO RESULT: they did not finish"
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


def report(plan, kit, app, outcome, build, run_url):
    checks = ("NOT FINISHED" if outcome in ("broke-off", "cancelled")
              else "passed" if passed(kit, app) and outcome != "tests-failed" else "FAILED")
    last = plan["last"]
    out = [f"# FlatScan {plan['version']} (build {build}), commit {plan['sha'][:7]}", "",
           f"**{HEADLINES[outcome][0].upper() + HEADLINES[outcome][1:]}.** Automatic checks: "
           f"**{checks}**. Real scans on the Mac: NOT RUN. Phone: not reported.", "",
           "| Check | Result |", "|---|---|",
           f"| Kit tests, macOS | {kit_line(kit)} |",
           f"| App UI tests, simulator | {app_line(app)} |",
           "| Real scans, on the Mac | NOT RUN |", ""]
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
            "- Real scans: there is no record for this kit. Records are not kept yet (docs/VERIFICATION.md, step 3).",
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
    o = sub.add_parser("outcome")
    o.add_argument("--kit", required=True)
    o.add_argument("--app", required=True)
    o.add_argument("--upload", required=True)
    o.add_argument("--send", required=True, choices=["true", "false"])
    o.add_argument("--stopped", action="store_true")
    s = sub.add_parser("app")
    s.add_argument("--app", required=True)
    s.add_argument("--sources", required=True)
    a = ap.parse_args()
    if a.what == "outcome":
        print(outcome(a.kit, a.app, a.upload, a.send == "true", a.stopped))
        return 0
    app = read_app(a.app)
    if a.what == "release":
        with open(a.plan) as f:
            plan = json.load(f)
        with open(a.out, "w") as f:
            f.write(report(plan, read_kit(a.kit), app, a.outcome, a.build, a.run_url))
        return 0
    print("\n".join(["## App UI tests, simulator", "", app_line(app) + ".", "", *app_details(app)]))
    for t in app or []:
        if t["result"] == "passed" and t["tries"] > 1:
            print(f"::warning::{t['name']} passed only on try {t['tries']}", file=sys.stderr)
    silent = sorted(tests_in(a.sources) - {t["name"] for t in app or []})
    if silent:
        print(f"\n**These tests left no result:** {', '.join(silent)}")
    return 1 if silent or app is None else 0


if __name__ == "__main__":
    sys.exit(main())
