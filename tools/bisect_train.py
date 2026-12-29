#!/usr/bin/env python3
"""Which merge broke a check of the release train (.github/workflows/bisect.yml).

  python3 tools/bisect_train.py run --check kit --good testflight/747 --bad main --list
  python3 tools/bisect_train.py run --check app --udid UDID --work /tmp/bisect \\
      --tests "FlatScanCaptureUITests/SimBookUITests/testAnOpenBookScansItselfAsTwoPages"
  python3 tools/bisect_train.py start --plan plan.json --checks "kit app" --kit kit.log \\
      --app app-tests.json --github dapkus/flatscan

`run` goes through the merges between a good and a bad commit by halves, runs the
check on each it stops at, and reports the first bad one. Only merges that touch the app,
the kit, the tests or how they are run are candidates. Neither end is taken on trust where
the answer rests on it: a merge is named only if the check failed on it here, and
passed here on the candidate before it. A test that a commit does not have cannot fail there.
`--list` only lists the candidates. `start` is for the train: it starts bisect.yml for each
check that failed, with the names of the tests that failed.

It changes no branch, tag or mark: it reads commits, each in a folder of its own.
"""
import argparse, json, os, re, shutil, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)         # `python3 -I` leaves it out
import release_report, release_train  # noqa: E402
from release_train import git  # noqa: E402

APP_TARGETS = ("FlatScanCaptureTests", "FlatScanCaptureUITests")
KIT_TESTS = "Packages/FlattenKit/Tests"
CHECKS = ("kit", "app")


# MARK: Choosing

def candidates(merges):
    """The merges that could have broken a check, oldest first. `merges` as release_train.batch gives them."""
    return [m for m in reversed(merges) if any(p != "other" for p in m["parts"])]


def search(count, fails):
    """Finds the first bad of `count` commits in order: number 0 is held to be good, the last bad.

    `fails(i)` runs the check: True, False, or None if it could not tell. Returns (how it
    ended, the last good, the first bad), how being "found", "good-fails" or "bad-passes" (an end
    was not what it was said to be) or "stopped"."""
    good, bad = 0, count - 1
    ran = set()

    def ask(i):
        ran.add(i)
        return fails(i)

    while bad - good > 1:
        middle = (good + bad) // 2
        got = ask(middle)
        if got is None:
            return "stopped", good, bad
        good, bad = (good, middle) if got else (middle, bad)
    # An end the search came to rest on was never run. At most one, unless there is one merge only.
    for end, wanted, otherwise in ((bad, True, "bad-passes"), (good, False, "good-fails")):
        if end not in ran:
            got = ask(end)
            if got is None:
                return "stopped", good, bad
            if got != wanted:
                return otherwise, good, bad
    return "found", good, bad


def test_names(text, check):
    """The tests asked for: "Target/Class/test" of the app, "Class/test" of the kit. The last parts may be left out."""
    names = text.split()
    for name in names:
        parts = name.split("/")
        if not all(re.fullmatch(r"\w+", p) for p in parts) or len(parts) > (3 if check == "app" else 2):
            sys.exit(f"Not the name of a test: {name}")
        if check == "app" and parts[0] not in APP_TARGETS:
            sys.exit(f"{name}: begin with {' or '.join(APP_TARGETS)}")
    return names


def present(names, check, sha):
    """Those of the tests that the commit has."""
    def has(name):
        parts = name.split("/")
        folder = KIT_TESTS
        if check == "app":
            folder = f"App/{parts.pop(0)}"
        said = [rf"(^|[^[:alnum:]_])(class|func) {p}([^[:alnum:]_]|$)" for p in parts] or ["func test"]
        return all(subprocess.run(["git", "grep", "-qE", s, sha, "--", folder]).returncode == 0 for s in said)
    return [n for n in names if has(n)]


def last_good(bad):
    """The newest build's tag among the merges before `bad`."""
    line = {sha: i for i, sha in enumerate(git("rev-list", "--first-parent", bad).split())}
    tags = [t for t in git("tag", "--list", "testflight/*").split() if re.fullmatch(r"testflight/\d+", t)]
    before = [t for t in tags if line.get(git("rev-parse", t + "^{commit}").strip(), 0) > 0]
    if not before:
        sys.exit("No build was sent from a commit before the bad one: give a good commit")
    return max(before, key=lambda t: int(t.split("/")[1]))


def commit(name):
    got = subprocess.run(["git", "rev-parse", "--verify", "--quiet", "--end-of-options", name + "^{commit}"],
                         capture_output=True, text=True)
    if got.returncode:
        sys.exit(f"No such commit: {name}")
    return got.stdout.strip()


# MARK: The results

def failed_app(path):
    """The tests that failed in the end, as "Target/Class/test", from `xcresulttool get test-results tests`."""
    try:
        with open(path) as f:
            nodes = json.load(f).get("testNodes") or []
    except (OSError, ValueError, AttributeError):
        return []
    found = []

    def walk(node, target):
        kind = node.get("nodeType", "")
        if kind.lower().endswith("test bundle"):
            target = node["name"].removesuffix(".xctest")
        if kind == "Test Case":
            tries = [c for c in node.get("children", []) if c.get("nodeType") == "Repetition"]
            if (tries[-1] if tries else node).get("result") == "Failed":
                found.append(f"{target}/{node['nodeIdentifier'].removesuffix('()')}")
            return
        for child in node.get("children", []):
            walk(child, target)

    for node in nodes:
        walk(node, "FlatScanCaptureUITests")
    return found


def failed_kit(text):
    """The tests that failed, as "Class/test", from what `swift test` printed on a Mac or on Linux."""
    names = {"/".join(n) for n in re.findall(r"Test Case '-\[\w+\.(\w+) (\w+)\]' failed", text)}
    names |= {n.replace(".", "/") for n in re.findall(r"Test Case '(\w+\.\w+)' failed", text)}
    return sorted(names)


# MARK: Running a check

def call(command, log, cwd=None):
    """Runs it, all it prints into the log. True if it succeeded."""
    print("+", " ".join(command), flush=True)
    with open(log, "a") as f:
        return subprocess.run(command, cwd=cwd, stdout=f, stderr=subprocess.STDOUT).returncode == 0


def show_end(log):
    with open(log, errors="replace") as f:
        print("".join(f.readlines()[-60:]), flush=True)


def try_kit(tree, names, log, udid):
    """(failed? or None, the tests that failed, what to say). The command is the train's."""
    command = ["swift", "test", "-c", "release", "-Xswiftc", "-enable-testing"]
    for name in names:
        command += ["--filter", rf"\.{name}$" if "/" in name else rf"\.{name}/"]
    if call(command, log, cwd=os.path.join(tree, "Packages/FlattenKit")):
        return False, [], "passed"
    show_end(log)
    with open(log, errors="replace") as f:
        text = f.read()
    failed = failed_kit(text)
    if failed or re.search(r"Test Case '.*' started", text):
        return True, failed, "failed"
    return (None if names else True), [], "did not build"


# As app-screens.yml builds the app: an optimised Debug build, signed to run locally.
XCCONFIG = """SWIFT_OPTIMIZATION_LEVEL = -O
SWIFT_COMPILATION_MODE = wholemodule
GCC_OPTIMIZATION_LEVEL = s
CODE_SIGN_STYLE = Manual
CODE_SIGN_IDENTITY = -
DEVELOPMENT_TEAM =
"""


def try_app(tree, names, log, udid):
    """The same for the app's tests, built and run as app-screens.yml does, in an erased simulator."""
    app, out = os.path.join(tree, "App"), os.path.join(tree, "bisect-out")
    os.makedirs(out)
    with open(os.path.join(out, "screens.xcconfig"), "w") as f:
        f.write(XCCONFIG)
    common = ["-project", "FlatScanCapture.xcodeproj", "-scheme", "FlatScanCapture",
              "-destination", f"platform=iOS Simulator,id={udid}", "-xcconfig", f"{out}/screens.xcconfig",
              "-derivedDataPath", f"{out}/derived"]
    if not (call(["xcodegen", "generate"], log, cwd=app) and call(["xcodebuild", "build-for-testing", *common], log, cwd=app)):
        show_end(log)
        return (None if names else True), [], "did not build"
    # Nothing that another commit's app left behind.
    call(["xcrun", "simctl", "shutdown", udid], log)
    if not (call(["xcrun", "simctl", "erase", udid], log) and call(["xcrun", "simctl", "bootstatus", udid, "-b"], log)):
        show_end(log)
        return None, [], "the simulator did not start"
    if call(["xcodebuild", "test-without-building", *(f"-only-testing:{n}" for n in names),
             "-retry-tests-on-failure", "-test-iterations", "2", *common, "-resultBundlePath", f"{out}/tests.xcresult"], log, cwd=app):
        return False, [], "passed"
    show_end(log)
    got = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", f"{out}/tests.xcresult"],
                         capture_output=True, text=True).stdout
    with open(f"{out}/tests.json", "w") as f:
        f.write(got)
    failed = failed_app(f"{out}/tests.json")
    return (True, failed, "failed") if failed else (None, [], "the test run broke off, and no test failed")


TRY = {"kit": try_kit, "app": try_app}


class Runs:
    """The check, run on one commit after another, and what came of each."""

    def __init__(self, check, names, shas, work, udid, minutes, clock=time.monotonic):
        self.check, self.names, self.shas, self.work, self.udid = check, names, shas, os.path.abspath(work), udid
        self.clock, self.start, self.minutes, self.longest = clock, clock(), minutes, 0
        self.results = {}     # number: (failed?, tests, words)

    def fails(self, i):
        self.results[i] = self.run(i)
        print(f"{self.shas[i][:7]}: {self.results[i][2]}", flush=True)
        return self.results[i][0]

    def run(self, i):
        sha = self.shas[i]
        names = present(self.names, self.check, sha)
        if self.names and not names:
            return False, [], "passes: it has none of these tests yet"
        began = self.clock()
        if (began - self.start) / 60 + self.longest > self.minutes:
            return None, [], "not run: no time was left"
        os.makedirs(self.work, exist_ok=True)
        tree, log = os.path.join(self.work, "tree"), os.path.join(self.work, f"{sha[:7]}.log")
        git("worktree", "add", "--detach", "--force", tree, sha)
        try:
            return TRY[self.check](tree, names, log, self.udid)
        finally:
            shutil.rmtree(tree, ignore_errors=True)
            git("worktree", "prune")
            self.longest = max(self.longest, (self.clock() - began) / 60)


# MARK: Saying it

def report(check, names, good, line, how, last, first, results):
    """`line`: the good commit as (its name, its sha), then the candidates."""
    def said(i):
        name = good[1][:7] if good[1].startswith(good[0]) else f"{good[0]} ({good[1][:7]})"
        return f"{name}, held to be good" if i == 0 else release_report.merge_line(line[i - 1])[2:]
    heads = {
        "found": f"**The first bad merge: {said(first)}.** The check failed on it, and passed on the candidate before it.",
        "bad-passes": "**No merge is to blame that this could find.** The check passed on the bad commit too, when run again: "
                      "the failure comes and goes, or lies in the machine.",
        "good-fails": f"**No merge is to blame that this could find.** The check fails on {good[0]} too, which was held to be good: "
                      "give an older good commit, or look at what changed on the machine.",
        "stopped": f"**Not settled.** The last run could not tell. Held to be good: {said(last)}. Held to be bad: {said(first)}.",
    }
    out = [f"# Which merge broke the {check}'s tests", "", heads[how], "",
           "Tests: " + (", ".join(f"`{n}`" for n in names) or "all of them") + ".", ""]
    if how == "found" and names and results[first][1]:
        others = sorted(set(names) - set(results[first][1]))
        if others and all(n.split("/")[-1].startswith("test") for n in others):
            out += [f"Not failed on that merge, so perhaps another's doing: {', '.join(f'`{n}`' for n in others)}. "
                    "Start this again with these alone.", ""]
    out += ["| Commit, oldest first | Run here |", "|---|---|"]
    for i in range(len(line) + 1):
        words = results[i][2] if i in results else "not run"
        if i in results and results[i][1]:
            words += ": " + ", ".join(results[i][1])
        out.append(f"| {said(i)} | {words} |")
    return "\n".join(out + ["", "This run only reports. It took nothing back and marked nothing.", ""])


def run(a):
    bad = commit(a.bad or "HEAD")
    good_name = a.good or last_good(bad)
    good = commit(good_name)
    if good == bad or good not in git("rev-list", "--first-parent", bad).split():
        sys.exit(f"{good_name} is not a merge before {bad[:7]} on the same branch")
    names = test_names(a.tests, a.check)
    if names and not present(names, a.check, bad):
        sys.exit(f"{bad[:7]} has none of these tests: {' '.join(names)}")
    line = candidates(release_train.batch(good, bad))
    print(f"{len(line)} merges after {good_name} ({good[:7]}) could have broken it:")
    for m in line:
        print(release_report.merge_line(m))
    if a.list:
        return 0
    if not line:
        sys.exit("There is nothing to look through")
    runs = Runs(a.check, names, [good] + [m["sha"] for m in line], a.work, a.udid, a.minutes)
    how, last, first = search(len(line) + 1, runs.fails)
    text = report(a.check, names, (good_name, good), line, how, last, first, runs.results)
    with open(a.out, "w") as f:
        f.write(text)
    print(text)
    return 1 if how == "stopped" else 0


# MARK: Starting it from the train

def to_start(plan, checks, kit_log, app_json):
    """[(check, its failed tests)] worth a search, and a line to say."""
    if not plan["last"]:
        return [], "No build was sent before, so there is no good commit to search from."
    line = candidates(plan["batch"])
    if len(line) < 2:
        return [], "One merge at most could have broken it, so there is nothing to search:\n" + "\n".join(map(release_report.merge_line, line))
    failed = {"kit": [], "app": failed_app(app_json)}
    if os.path.exists(kit_log):
        with open(kit_log, errors="replace") as f:
            failed["kit"] = failed_kit(f.read())
    return [(c, failed[c]) for c in checks], f"Looking for the merge that broke it, among {len(line)}: see the workflow Bisect."


def start(a):
    with open(a.plan) as f:
        plan = json.load(f)
    checks = a.checks.split()
    if not set(checks) <= set(CHECKS):
        sys.exit(f"No such check: {a.checks}")
    found, words = to_start(plan, checks, a.kit, a.app)
    print(words)
    for check, names in found:
        print(f"- {check}: {' '.join(names) or 'all tests'}", flush=True)
        subprocess.run(["gh", "workflow", "run", "bisect.yml", "--repo", a.github, "--ref", "main", "-f", f"check={check}",
                        "-f", f"good={plan['last']}", "-f", f"bad={plan['sha']}", "-f", f"tests={' '.join(names)}"], check=True)
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="what", required=True)
    r = sub.add_parser("run")
    r.add_argument("--check", required=True, choices=CHECKS)
    r.add_argument("--good", default="", help="a commit or tag; else the newest build's tag before the bad one")
    r.add_argument("--bad", default="", help="a commit; else the one checked out")
    r.add_argument("--tests", default="", help="the tests that fail, with spaces between; else all of the check's")
    r.add_argument("--udid", default="", help="the simulator, for the app's tests")
    r.add_argument("--work", default="bisect-work")
    r.add_argument("--minutes", type=float, default=320, help="start no run that would likely end later than this")
    r.add_argument("--out", default="bisect.md")
    r.add_argument("--list", action="store_true")
    s = sub.add_parser("start")
    s.add_argument("--plan", required=True)
    s.add_argument("--checks", required=True)
    s.add_argument("--kit", required=True)
    s.add_argument("--app", required=True)
    s.add_argument("--github", required=True)
    a = ap.parse_args()
    return run(a) if a.what == "run" else start(a)


if __name__ == "__main__":
    sys.exit(main())
