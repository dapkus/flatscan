#!/usr/bin/env python3
"""Tests of tools/release_report.py on made-up results.

  python3 tools/test_release_report.py
"""
import json, os, subprocess, sys, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import release_report as rr  # noqa: E402

KIT_MAC = """Test Suite 'All tests' started at 2026-12-28 23:18:13.000.
Test Case '-[FlattenKitTests.TrimTests testTrim]' passed (0.1 seconds).
\t Executed 14 tests, with 0 failures (0 unexpected) in 5.787 (5.790) seconds
Test Suite 'All tests' passed at 2026-12-28 23:20:05.707.
\t Executed 623 tests, with 1 test skipped and 0 failures (0 unexpected) in 111.950 (112.071) seconds
"""
KIT_BAD = (KIT_MAC.replace("testTrim]' passed", "testTrim]' failed").replace("'All tests' passed", "'All tests' failed")
           .replace("1 test skipped and 0 failures", "2 failures"))


def case(name, *tries):
    """A test as xcresulttool writes it; a try is None (passed) or its message."""
    def said(m):
        return [] if m is None else [{"name": m, "nodeType": "Failure Message", "result": "Failed"}]
    node = {"name": name + "()", "nodeType": "Test Case", "nodeIdentifier": f"S/{name}()"}
    if len(tries) == 1:
        return {**node, "result": "Failed" if tries[0] else "Passed", "children": said(tries[0])}
    runs = [{"name": "First Run" if i == 0 else f"Retry {i}", "nodeType": "Repetition",
             "result": "Failed" if m else "Passed", "children": said(m)} for i, m in enumerate(tries)]
    return {**node, "result": runs[-1]["result"], "children": runs}


def results(*cases):
    return {"testNodes": [{"name": "FlatScanCapture", "nodeType": "Test Plan", "result": "Passed", "children": [
        {"name": "FlatScanCaptureUITests", "nodeType": "UI test bundle", "children": [
            {"name": "S", "nodeType": "Test Suite", "children": list(cases)}]}]}]}


PLAN = {"sha": "abc1234567", "version": "0.57", "last": "testflight/690", "batch": [
    {"sha": "1111111aaa", "number": 201, "title": "New button for @someone | here", "parts": ["app", "tests"]},
    {"sha": "2222222aaa", "number": 200, "title": "Better trim", "parts": ["kit"]},
    {"sha": "3333333aaa", "number": 199, "title": "Words", "parts": ["other"]}]}


class Report(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.at = tmp.name

    def put(self, name, what):
        path = os.path.join(self.at, name)
        with open(path, "w") as f:
            f.write(what if isinstance(what, str) else json.dumps(what))
        return path

    def report(self, outcome, kit=KIT_MAC, app=results(case("testA", None), case("testB", None)), plan=PLAN):
        out = os.path.join(self.at, "report.md")
        subprocess.run([sys.executable, os.path.join(HERE, "release_report.py"), "release",
                        "--plan", self.put("plan.json", plan),
                        "--kit", self.put("kit.log", kit) if kit else os.path.join(self.at, "none"),
                        "--app", self.put("app.json", app) if app else os.path.join(self.at, "none"),
                        "--outcome", outcome, "--build", "701", "--run-url", "https://example.com/run", "--out", out],
                       check=True)
        with open(out) as f:
            return f.read()

    def test_a_good_build(self):
        text = self.report("sent")
        self.assertIn("# FlatScan 0.57 (build 701), commit abc1234", text)
        self.assertIn("Automatic checks: **passed**", text)
        self.assertIn("| Kit tests, macOS | 622 passed, 0 failed, 1 skipped |", text)
        self.assertIn("| App UI tests, simulator | 2 passed, 0 failed |", text)
        self.assertIn("| Real scans, on the Mac | NOT RUN |", text)
        self.assertIn("## Changes since build 690", text)
        self.assertIn("#200 Better trim (2222222): kit", text)
        self.assertNotIn("Tests that failed", text)

    def test_what_was_not_checked_is_always_said(self):
        for outcome in rr.HEADLINES:
            for kit, app in ((KIT_MAC, results(case("testA", None))), (None, None)):
                self.assertIn("## Not checked in this build\n- Real scans", self.report(outcome, kit, app))

    def test_a_second_try_is_named_with_what_the_first_said(self):
        text = self.report("sent", app=results(case("testA", None), case("testSideways", "Page 1 did not scan", None)))
        self.assertIn("2 passed, 0 failed; 1 only on the second try: testSideways |", text)
        self.assertIn("- `testSideways` passed only on try 2. Before that:\n  - Page 1 did not scan", text)
        self.assertIn("Automatic checks: **passed**", text)

    def test_a_failed_app_test_names_itself_and_the_batch(self):
        text = self.report("tests-failed", app=results(case("testA", None), case("testB", "No Done button", "No Done button")))
        self.assertIn("NOT SENT: a check failed", text)
        self.assertIn("Automatic checks: **FAILED**", text)
        self.assertIn("1 passed, 1 failed", text)
        self.assertIn("- `testB` failed 2 times:\n  - No Done button\n", text)
        self.assertIn("(1111111): app, tests\n- #200 Better trim (2222222): kit\n- and 1 that changed only docs", text)

    def test_a_failed_kit_test_is_named(self):
        text = self.report("tests-failed", kit=KIT_BAD)
        self.assertIn("1 failed, 0 skipped", text)
        self.assertIn("`TrimTests.testTrim` (kit) failed", text)

    def test_missing_results_are_no_pass(self):
        text = self.report("tests-failed", kit=None, app=None)
        self.assertEqual(text.count("NO RESULT"), 2)
        self.assertNotIn("**passed**", text)
        # A log that stops half way has totals of some suites, and is no result.
        self.assertIsNone(rr.read_kit(self.put("half.log", "\n".join(KIT_MAC.splitlines()[:3]))))

    def test_a_job_that_failed_with_no_test_failing(self):
        text = self.report("tests-failed")
        self.assertIn("Automatic checks: **FAILED**", text)
        self.assertIn("No test is named", text)

    def test_how_a_run_ended(self):
        good = "success/passed"
        for kit, app, upload, send, want in (
                (good, good, "success", True, "sent"),
                (good, good, "failure", True, "upload-failed"),
                (good, good, "skipped", False, "dry-run"),
                (good, "failure/failed", "skipped", True, "tests-failed"),
                ("failure/failed", "failure/", "skipped", True, "tests-failed"),
                # The tests passed and GitHub would not take the log (run 721).
                ("failure/passed", good, "skipped", True, "broke-off"),
                # The machine was lost: nothing is known of the tests.
                (good, "cancelled/", "skipped", True, "broke-off"),
                ("/", good, "skipped", True, "broke-off")):
            self.assertEqual(rr.outcome(kit, app, upload, send), want, (kit, app))
        self.assertEqual(rr.outcome(good, "cancelled/", "skipped", True, stopped=True), "cancelled")

    def test_a_job_that_broke_off_is_no_pass_and_no_failure(self):
        text = self.report("broke-off", kit=None)
        self.assertIn("NOT SENT: a job broke off", text)
        self.assertIn("Automatic checks: **NOT FINISHED**", text)

    def test_titles_are_made_safe(self):
        text = self.report("sent")
        self.assertNotIn("@someone", text)
        self.assertIn("someone / here", text)

    def test_a_long_message_is_cut(self):
        self.assertEqual(len(rr.clean("x" * 5000)), rr.LONGEST)

    def test_a_test_that_never_ran_fails_the_app_job(self):
        os.mkdir(os.path.join(self.at, "src"))
        self.put("src/A.swift", "    func testA() {\n    func testB() {\n    func tested() -> Int\n")

        def run(app):
            return subprocess.run([sys.executable, os.path.join(HERE, "release_report.py"), "app", "--app", app,
                                   "--sources", os.path.join(self.at, "src")], capture_output=True, text=True)
        both = run(self.put("app.json", results(case("testA", None), case("testB", "x", None))))
        self.assertEqual(both.returncode, 0, both.stdout)
        self.assertIn("::warning::testB passed only on try 2", both.stderr)
        one = run(self.put("app.json", results(case("testA", None))))
        self.assertEqual(one.returncode, 1)
        self.assertIn("left no result:** testB", one.stdout)
        self.assertEqual(run(os.path.join(self.at, "none")).returncode, 1)


if __name__ == "__main__":
    unittest.main()
