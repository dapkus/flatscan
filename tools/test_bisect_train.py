#!/usr/bin/env python3
"""Tests of tools/bisect_train.py: which merges it tries, and which it names.

  python3 tools/test_bisect_train.py
"""
import contextlib, io, json, math, os, subprocess, sys, tempfile, types, unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import bisect_train as bt  # noqa: E402

APP, KIT = "App/FlatScanCapture/AppModel.swift", "Packages/FlattenKit/Sources/FlattenKit/Trim.swift"
KIT_TEST, UI_TEST = "Packages/FlattenKit/Tests/FlattenKitTests/TrimTests.swift", "App/FlatScanCaptureUITests/BookUITests.swift"


class Search(unittest.TestCase):
    def test_every_culprit_is_found_in_few_runs(self):
        for count in range(2, 40):
            for culprit in range(1, count):
                ran = []
                how, good, bad = bt.search(count, lambda i: (ran.append(i), i >= culprit)[1])
                self.assertEqual((how, good, bad), ("found", culprit - 1, culprit))
                # Both runs that the answer rests on were made, and none twice.
                self.assertLessEqual({culprit - 1, culprit}, set(ran))
                self.assertEqual(len(ran), len(set(ran)))
                self.assertLessEqual(len(ran), math.ceil(math.log2(count - 1)) + 1 if count > 2 else 2)

    def test_a_failure_that_does_not_come_back_blames_nobody(self):
        self.assertEqual(bt.search(9, lambda i: False)[0], "bad-passes")

    def test_a_good_commit_that_fails_blames_nobody(self):
        self.assertEqual(bt.search(9, lambda i: True)[0], "good-fails")

    def test_a_run_that_cannot_tell_stops_it(self):
        self.assertEqual(bt.search(9, lambda i: None if i == 6 else False), ("stopped", 4, 8))
        self.assertEqual(bt.search(2, lambda i: None), ("stopped", 0, 1))


class Results(unittest.TestCase):
    def test_the_apps_failed_tests(self):
        def case(name, *results):
            return {"nodeType": "Test Case", "nodeIdentifier": f"BookUITests/{name}()", "name": f"{name}()", "result": results[-1],
                    "children": [{"nodeType": "Repetition", "result": r} for r in results] if len(results) > 1 else []}
        def bundle(kind, name, *cases):
            return {"nodeType": kind, "name": name, "children": [{"nodeType": "Test Suite", "name": "S", "children": list(cases)}]}
        nodes = [{"nodeType": "Test Plan", "name": "P", "children": [
            bundle("UI test bundle", "FlatScanCaptureUITests", case("testA", "Failed", "Failed"), case("testB", "Failed", "Passed")),
            bundle("Unit test bundle", "FlatScanCaptureTests", case("testC", "Failed"), case("testD", "Passed"), case("testE", "Skipped"))]}]
        with tempfile.NamedTemporaryFile("w", suffix=".json") as f:
            json.dump({"testNodes": nodes}, f)
            f.flush()
            self.assertEqual(bt.failed_app(f.name), ["FlatScanCaptureUITests/BookUITests/testA", "FlatScanCaptureTests/BookUITests/testC"])
        self.assertEqual(bt.failed_app("/no/such/file"), [])

    def test_the_kits_failed_tests(self):
        mac = "Test Case '-[FlattenKitTests.TrimTests testA]' failed (0.1 seconds).\nTest Case '-[FlattenKitTests.TrimTests testB]' passed\n"
        self.assertEqual(bt.failed_kit(mac), ["TrimTests/testA"])
        self.assertEqual(bt.failed_kit("Test Case 'TrimTests.testA' failed (0.1 seconds)\n"), ["TrimTests/testA"])

    def test_names(self):
        self.assertEqual(bt.test_names(" TrimTests/testA  FoldTests ", "kit"), ["TrimTests/testA", "FoldTests"])
        for check, bad in (("kit", "a/b/c"), ("kit", "--x"), ("app", "BookUITests/testA"), ("app", "FlatScanCaptureUITests/$(x)")):
            with self.assertRaises(SystemExit):
                bt.test_names(bad, check)


class KitRun(unittest.TestCase):
    """What a run of `swift test` comes to, by how it ended and what it printed."""

    def tried(self, code, printed, names=("TrimTests/testA",)):
        with tempfile.TemporaryDirectory() as at:
            os.makedirs(f"{at}/Packages/FlattenKit")
            with open(f"{at}/swift", "w") as f:
                f.write(f"#!/bin/sh\necho \"$@\"\necho \"{printed}\"\nexit {code}\n")
            os.chmod(f"{at}/swift", 0o755)
            with mock.patch.dict(os.environ, PATH=f"{at}:{os.environ['PATH']}"), contextlib.redirect_stdout(io.StringIO()):
                got = bt.try_kit(at, list(names), f"{at}/log", "")
            with open(f"{at}/log") as f:
                return got, f.read()

    def test_how_it_ended(self):
        self.assertIs(self.tried(0, "")[0][0], False)
        self.assertEqual(self.tried(1, "Test Case 'TrimTests.testA' failed")[0][:2], (True, ["TrimTests/testA"]))
        # It crashed in the test.
        self.assertIs(self.tried(1, "Test Case 'TrimTests.testA' started")[0][0], True)
        # It did not build: that says nothing of a test, but it is what failed if no test is named.
        self.assertIsNone(self.tried(1, "error: no such type")[0][0])
        self.assertIs(self.tried(1, "error: no such type", names=())[0][0], True)

    def test_only_the_tests_named_are_run(self):
        self.assertIn(r"--filter \.TrimTests/testA$ --filter \.FoldTests/", self.tried(0, "", ("TrimTests/testA", "FoldTests"))[1])
        self.assertNotIn("--filter", self.tried(0, "", ())[1])


class Whole(unittest.TestCase):
    """The commands, on a made-up repository whose kit "fails" where a file says so."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.addCleanup(os.chdir, os.getcwd())
        self.at = os.path.join(tmp.name, "repo")
        self.work = os.path.join(tmp.name, "work")
        os.makedirs(self.at)
        os.chdir(self.at)
        self.git("init", "-q", "-b", "main")
        self.commit("Start", {KIT_TEST: "class TrimTests {\n    func testA() {}\n}\n"})
        self.git("tag", "testflight/9")
        self.tried = []

    def git(self, *args):
        return subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false",
                               "-c", "tag.gpgsign=false", *args], check=True, capture_output=True, text=True).stdout

    def commit(self, title, files):
        for path, text in files.items():
            os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
            with open(path, "w") as f:
                f.write(text)
        self.git("add", "-A")
        self.git("commit", "-q", "-m", title)

    def merge(self, number, files):
        self.git("checkout", "-q", "-b", f"b{number}")
        self.commit("work in progress", files)
        self.git("checkout", "-q", "main")
        self.git("merge", "-q", "--no-ff", f"b{number}", "-m", f"Merge pull request #{number} from o/b{number}", "-m", f"Title {number}")

    def fake(self, tree, names, log, udid):
        with open(os.path.join(tree, KIT)) as f:
            text = f.read()
        self.tried.append(text)
        broken = "broken" in text
        return broken, ["TrimTests/testA"] if broken else [], "failed" if broken else "passed"

    def run_it(self, *more):
        said = io.StringIO()
        with mock.patch.dict(bt.TRY, kit=self.fake), contextlib.redirect_stdout(said), \
                mock.patch.object(sys, "argv", ["bisect_train.py", "run", "--check", "kit", "--work", self.work,
                                                "--out", self.work + ".md", *more]):
            code = bt.main()
        return code, said.getvalue()

    def test_the_merge_that_broke_it_is_named_and_nothing_is_changed(self):
        for n in range(1, 9):
            self.merge(n, {KIT: f"{n} broken" if n >= 6 else str(n)})
            self.merge(100 + n, {"docs/PRD.md": str(n)})
        before = self.git("for-each-ref"), self.git("status", "--porcelain"), self.git("rev-parse", "HEAD")
        code, said = self.run_it("--tests", "TrimTests/testA")
        self.assertEqual(code, 0)
        self.assertIn("**The first bad merge: #6 Title 6", said)
        self.assertNotIn("#106", said)              # docs alone are no candidate
        self.assertEqual(len(self.tried), 3)
        self.assertEqual((self.git("for-each-ref"), self.git("status", "--porcelain"), self.git("rev-parse", "HEAD")), before)
        self.assertEqual(len(self.git("worktree", "list").splitlines()), 1)
        with open(self.work + ".md") as f:
            self.assertIn("first bad merge: #6", f.read())

    def test_a_test_that_a_commit_lacks_cannot_fail_there(self):
        for n in (1, 2, 3):
            self.merge(n, {KIT: f"{n} broken"})
        self.merge(4, {KIT_TEST: "class TrimTests {\n    func testA() {}\n    func testNew() {}\n}\n"})
        code, said = self.run_it("--tests", "TrimTests/testNew")
        self.assertIn("first bad merge: #4", said)
        self.assertEqual(len(self.tried), 1)        # only the last was worth a run
        with self.assertRaises(SystemExit):
            self.run_it("--tests", "TrimTests/testNe")

    def test_two_causes(self):
        self.merge(1, {KIT: "1"})
        self.merge(2, {KIT: "2 broken", KIT_TEST: "class TrimTests { func testA() {}; func testB() {} }\n"})
        said = self.run_it("--tests", "TrimTests/testA TrimTests/testB")[1]
        self.assertIn("perhaps another's doing: `TrimTests/testB`", said)

    def test_the_last_good_is_the_newest_build_before_the_bad_commit(self):
        self.merge(1, {KIT: "1"})
        self.git("tag", "testflight/10")
        self.merge(2, {KIT: "2 broken"})
        self.git("tag", "testflight/11")
        self.assertEqual(bt.last_good("main"), "testflight/10")
        self.assertEqual(bt.last_good("main^"), "testflight/9")
        # A side branch's commit is no place to start from.
        with self.assertRaises(SystemExit):
            self.run_it("--good", "b1")
        with self.assertRaises(SystemExit):
            self.run_it("--good", "main")
        with self.assertRaises(SystemExit):
            self.run_it("--good=--all")

    def test_no_time_left(self):
        for n in range(1, 5):
            self.merge(n, {KIT: str(n)})
        code, said = self.run_it("--minutes", "-1")
        self.assertEqual((code, self.tried), (1, []))
        self.assertIn("**Not settled.**", said)

    def test_list_runs_nothing(self):
        self.merge(1, {KIT: "1"})
        self.assertIn("#1 Title 1", self.run_it("--list")[1])
        self.assertEqual(self.tried, [])


class Start(unittest.TestCase):
    """What the train starts when its tests fail."""

    def started(self, parts, last="testflight/9", checks="kit app"):
        batch = [{"sha": f"{n}" * 40, "number": n, "title": f"T{n}", "parts": p} for n, p in enumerate(parts, 1)]
        with tempfile.TemporaryDirectory() as at:
            with open(f"{at}/plan.json", "w") as f:
                json.dump({"last": last, "sha": "f" * 40, "batch": batch}, f)
            with open(f"{at}/kit.log", "w") as f:
                f.write("Test Case '-[FlattenKitTests.TrimTests testA]' failed (0.1 seconds).\n")
            with mock.patch.object(bt.subprocess, "run") as ran, contextlib.redirect_stdout(io.StringIO()):
                bt.start(types.SimpleNamespace(plan=f"{at}/plan.json", checks=checks, kit=f"{at}/kit.log", app=f"{at}/none.json", github="o/r"))
            return [c.args[0] for c in ran.call_args_list]

    def test_a_search_for_each_check_that_failed(self):
        got = self.started([["app"], ["kit"], ["other"]])
        self.assertEqual([c[:4] for c in got], [["gh", "workflow", "run", "bisect.yml"]] * 2)
        self.assertEqual([c[-1] for c in got], ["tests=TrimTests/testA", "tests="])
        self.assertIn("good=testflight/9", got[0])
        self.assertIn("bad=" + "f" * 40, got[0])
        self.assertEqual(len(self.started([["app"], ["kit"]], checks="app")), 1)

    def test_nothing_to_search(self):
        self.assertEqual(self.started([["app"], ["other"], ["other"]]), [])
        self.assertEqual(self.started([["app"], ["kit"]], last=None), [])


if __name__ == "__main__":
    unittest.main()
