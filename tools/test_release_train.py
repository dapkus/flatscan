#!/usr/bin/env python3
"""Tests of tools/release_train.py: what the train builds, and what it leaves.

  python3 tools/test_release_train.py
"""
import json, os, subprocess, sys, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import release_train as rt  # noqa: E402

LAST = ("testflight/9", "aaaa")
APP, KIT = "App/FlatScanCapture/AppModel.swift", "Packages/FlattenKit/Sources/FlattenKit/Trim.swift"
UI_TEST, KIT_TEST = "App/FlatScanCaptureUITests/Waits.swift", "Packages/FlattenKit/Tests/FlattenKitTests/TrimTests.swift"
UNIT_TEST = "App/FlatScanCaptureTests/RescanTests.swift"
RED = [(rt.TESTS, "failure")]


class Decide(unittest.TestCase):
    def builds(self, changed, event="schedule", force=False, last=LAST, head="bbbb", marks=(), since_red=None):
        return rt.decide(event, force, last, head, changed, list(marks), since_red)[0]

    def test_the_app_the_kit_and_how_it_is_built_ship(self):
        for path in (APP, KIT, "App/project.yml", "App/FlatScanCapture/Assets.xcassets/x.json",
                     "Packages/FlattenKit/Package.swift", "Packages/FlattenKit/Sources/StbJPEG/stb.c",
                     ".github/workflows/testflight.yml"):
            self.assertTrue(self.builds([path, "docs/PRD.md"]), path)

    def test_docs_tools_and_tests_alone_do_not(self):
        for path in ("docs/PRD.md", "README.md", "App/README.md", "Packages/FlattenKit/README.md", "tools/eval_loop.py",
                     UI_TEST, UNIT_TEST, KIT_TEST, ".github/workflows/ci.yml"):
            self.assertFalse(self.builds([path]), path)

    def test_nothing_new(self):
        self.assertFalse(self.builds([], head="aaaa"))

    def test_the_first_build(self):
        self.assertTrue(self.builds([], last=None))

    def test_a_failed_commit_is_not_tried_again_by_the_schedule(self):
        self.assertFalse(self.builds([APP], marks=RED))
        self.assertTrue(self.builds([APP], marks=RED, event="workflow_dispatch"))
        self.assertTrue(self.builds(["docs/PRD.md"], marks=RED, force=True, event="workflow_dispatch"))

    def test_the_newest_mark_counts(self):
        self.assertTrue(self.builds([APP], marks=[(rt.TESTS, "success")] + RED))

    def test_other_marks_do_not(self):
        self.assertTrue(self.builds([APP], marks=[("ci", "failure")]))

    def test_a_failed_upload_is_tried_twice(self):
        once = [(rt.UPLOAD, "failure"), (rt.TESTS, "success")]
        self.assertTrue(self.builds([APP], marks=once))
        self.assertFalse(self.builds([APP], marks=once * 2))

    def test_after_a_red_commit_only_what_could_mend_it_is_tried(self):
        self.assertFalse(self.builds([APP], since_red=("cccc", ["docs/PRD.md", "tools/eval_loop.py"])))
        for path in (APP, KIT, UI_TEST, UNIT_TEST, KIT_TEST, ".github/workflows/app-screens.yml"):
            self.assertTrue(self.builds([APP], since_red=("cccc", [path])), path)


class Batch(unittest.TestCase):
    """The whole command, on a made-up repository."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.at = tmp.name
        self.git("init", "-q", "-b", "main")
        self.write("App/project.yml", 'MARKETING_VERSION: "0.57"\n')
        self.commit("Start")

    def git(self, *args):
        subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false",
                        "-c", "tag.gpgsign=false", *args], cwd=self.at, check=True, capture_output=True)

    def write(self, path, text="x"):
        path = os.path.join(self.at, path)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(text)

    def commit(self, *lines):
        self.git("add", "-A")
        self.git("commit", "-q", *(a for line in lines for a in ("-m", line)))

    def merge(self, number, title, path):
        self.git("checkout", "-q", "-b", f"b{number}")
        self.write(path)
        self.commit("work in progress")
        self.git("checkout", "-q", "main")
        self.git("merge", "-q", "--no-ff", f"b{number}", "-m", f"Merge pull request #{number} from o/b{number}", "-m", title)

    def plan(self, *more):
        out = os.path.join(self.at, "plan.json")
        subprocess.run([sys.executable, os.path.join(HERE, "release_train.py"), "--event", "schedule", "--out", out, *more],
                       cwd=self.at, check=True, capture_output=True)
        with open(out) as f:
            return json.load(f)

    def test_every_merge_since_the_newest_tag(self):
        self.git("tag", "testflight/9")
        self.merge(1, "Sent already", APP)
        # 10 is newer than 9, though it sorts before it as text.
        self.git("tag", "testflight/10")
        self.merge(2, "A kit change", KIT)
        self.write("docs/PRD.md")
        self.commit("Words (#3)")
        plan = self.plan()
        self.assertTrue(plan["build"])
        self.assertEqual((plan["last"], plan["version"]), ("testflight/10", "0.57"))
        self.assertEqual([(m["number"], m["title"], m["parts"]) for m in plan["batch"]],
                         [(3, "Words", ["other"]), (2, "A kit change", ["kit"])])
        self.assertEqual(plan["sha"], plan["batch"][0]["sha"])

    def test_only_words(self):
        self.git("tag", "testflight/10")
        self.merge(4, "Words", "docs/PRD.md")
        self.assertFalse(self.plan()["build"])
        self.assertTrue(self.plan("--force")["build"])


if __name__ == "__main__":
    unittest.main()
