#!/usr/bin/env python3
"""What the release train (.github/workflows/testflight.yml) builds, if anything.

  python3 tools/release_train.py --event schedule --github dapkus/flatscan --out plan.json

Reads the checked-out commit, the last build's tag (testflight/N) and the marks
earlier runs left on commits (commit statuses; see CONTEXT below). Writes the
plan as JSON: whether to build, why, and the batch, which is every merge since
the last build with what each one touched. Changes nothing.
"""
import argparse, json, re, subprocess, sys

# The marks. "failure" on TESTS: the tests failed on this commit, so nothing was
# sent. "failure" on UPLOAD: no test failed, but a job broke off or the build could
# not be made or sent; tried again at the next look, UPLOAD_TRIES times in all.
TESTS = "release-train/tests"
UPLOAD = "release-train/upload"
UPLOAD_TRIES = 2


def part(path):
    """What a changed file belongs to: "app", "kit", "train", "tests" or "other"."""
    if path.startswith("App/"):
        if path.startswith(("App/FlatScanCaptureUITests/", "App/FlatScanCaptureTests/")):
            return "tests"
        return "other" if path.endswith(".md") else "app"
    if path.startswith("Packages/FlattenKit/"):
        if path.startswith("Packages/FlattenKit/Tests/"):
            return "tests"
        return "other" if path.endswith(".md") else "kit"
    # How the build is made and sent.
    if path == ".github/workflows/testflight.yml":
        return "train"
    if path == ".github/workflows/app-screens.yml":
        return "tests"
    return "other"


def parts(paths):
    """The parts touched, each once, the ones in the build first."""
    found = {part(p) for p in paths}
    return [p for p in ("app", "kit", "train", "tests", "other") if p in found]


def in_the_build(found):
    """A build made now would differ from the last one: the app, the kit it is
    built on, or how it is built. The commands and scorers in the kit's folder
    count too: telling them apart is not worth a kit change that never ships."""
    return any(p in found for p in ("app", "kit", "train"))


def decide(event, force, last, head, changed, marks, since_red=None):
    """(build?, why). `event`: "schedule" or "workflow_dispatch". `last`: the last
    build's tag and commit, or None. `changed`: the files changed since it.
    `marks`: this commit's marks, (context, state), newest first. `since_red`: the
    newest commit of the batch whose tests failed, with the files changed since."""
    if force:
        return True, "forced by hand"
    if last is None:
        return True, "no build is tagged yet"
    tag, sent = last
    if sent == head:
        return False, f"nothing new since {tag}"
    if not in_the_build(parts(changed)):
        return False, f"nothing merged since {tag} changes the app or the kit"
    if event != "schedule":
        return True, "started by hand"
    if ([s for c, s in marks if c == TESTS] or [None])[0] == "failure":
        return False, "the tests failed on this commit; it waits for a fix, or a run started by hand"
    if sum(1 for c, s in marks if c == UPLOAD and s == "failure") >= UPLOAD_TRIES:
        return False, f"sending this commit failed {UPLOAD_TRIES} times; it waits for a fix, or a run started by hand"
    if since_red:
        red, later = since_red
        found = parts(later)
        if not in_the_build(found) and "tests" not in found:
            return False, f"the tests failed on {red[:7]}, and nothing merged since then could mend that"
    return True, f"main has changed since {tag}"


# MARK: git and GitHub

def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True, text=True).stdout


def last_build():
    tags = [t for t in git("tag", "--list", "testflight/*").split() if re.fullmatch(r"testflight/\d+", t)]
    if not tags:
        return None
    tag = max(tags, key=lambda t: int(t.split("/")[1]))
    return tag, git("rev-parse", tag + "^{commit}").strip()


def batch(last, head):
    """Every merge since the last build, newest first."""
    span = [f"{last}..{head}"] if last else ["-n", "20", head]
    out = []
    for sha in git("log", "--first-parent", "--format=%H", *span).split():
        subject, _, body = git("log", "-1", "--format=%s%n%b", sha).partition("\n")
        number = None
        merge = re.match(r"Merge pull request #(\d+) ", subject)
        squash = re.search(r" \(#(\d+)\)$", subject)
        if merge:
            number = int(merge[1])
            subject = next((line.strip() for line in body.splitlines() if line.strip()), subject)
        elif squash:
            number, subject = int(squash[1]), subject[:squash.start()]
        parents = git("rev-list", "--parents", "-n", "1", sha).split()[1:]
        paths = git("diff", "--name-only", parents[0], sha).splitlines() if parents else []
        out.append({"sha": sha, "number": number, "title": subject, "parts": parts(paths)})
    return out


def read_marks(repository, sha):
    answer = subprocess.run(["gh", "api", f"repos/{repository}/commits/{sha}/statuses?per_page=100"],
                            check=True, capture_output=True, text=True).stdout
    return [(s["context"], s["state"]) for s in json.loads(answer)]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--event", required=True)
    ap.add_argument("--force", action="store_true")
    ap.add_argument("--github", help="owner/name, to read the marks; without it there are none")
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    head = git("rev-parse", "HEAD").strip()
    last = last_build()
    changed = git("diff", "--name-only", last[1], head).splitlines() if last else []
    merges = batch(last[1] if last else None, head)
    marks, since_red = [], None
    if a.github:
        marks = read_marks(a.github, head)
        if last:
            for m in merges[1:30]:
                mine = [s for c, s in read_marks(a.github, m["sha"]) if c == TESTS]
                if mine:
                    # Only the newest tested commit counts: green since means mended.
                    if mine[0] == "failure":
                        since_red = m["sha"], git("diff", "--name-only", m["sha"], head).splitlines()
                    break
    build, why = decide(a.event, a.force, last, head, changed, marks, since_red)
    with open("App/project.yml") as f:
        version = re.search(r'MARKETING_VERSION: "([^"]+)"', f.read())
    plan = {"build": build, "why": why, "sha": head, "version": version[1] if version else "?",
            "last": last[0] if last else None, "batch": merges}
    with open(a.out, "w") as f:
        json.dump(plan, f, indent=1)
    print(("Building " if build else "Not building ") + head[:7] + ": " + why + ".")


if __name__ == "__main__":
    sys.exit(main())
