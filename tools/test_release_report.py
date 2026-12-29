#!/usr/bin/env python3
"""Tests of tools/release_report.py on made-up results.

  python3 tools/test_release_report.py
"""
import copy, json, os, subprocess, sys, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import eval_loop  # noqa: E402
import record_eval  # noqa: E402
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


def bundle(name, kind, cases):
    return {"name": name, "nodeType": kind, "children": [{"name": "S", "nodeType": "Test Suite", "children": list(cases)}]}


def results(*cases, unit=()):
    """The UI tests' cases, and the unit tests' where that target is there."""
    bundles = [bundle("FlatScanCaptureTests", "Unit test bundle", unit)] if unit else []
    return {"testNodes": [{"name": "FlatScanCapture", "nodeType": "Test Plan", "result": "Passed", "children": [
        *bundles, bundle("FlatScanCaptureUITests", "UI test bundle", cases)]}]}


OLD, NEW = "aaaaaaaaaaaa", "bbbbbbbbbbbb"


def record(kit, platform="linux", **other):
    mac = platform == "mac"
    r = {"kit": kit, "version": "0.56", "date": "2026-12-28", "platform": platform, "app_reader": "cccccccccccc" if mac else "none",
         "set": "dev", "scans": 10, "outline_marked": 8, "outline_right": 7, "outline_wrong": ["101010"],
         "gutter_marked": 4, "gutter_right": 3, "gutter_wrong": ["111111"], "gutter_worst_mm": 3.1,
         "verdict_caught": 3, "verdict_missed": 1, "verdict_false": 2, "verdict_quiet": 4,
         "app_reader_misread_pct": 2.5 if mac else None, "app_reader_pages": 6 if mac else 0,
         "rules_pages": 8, "rules_found": 5, "rules_median_mm": 0.5, "rules_over_1mm": 1, "rules_worst_mm": 2.25,
         "failed": [], "against": None, "pictures_changed": None, "worse": None}
    return record_eval.check({**r, **other})


def records(*made):
    return {(r["kit"], r["platform"]): r for r in made}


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

    def report(self, outcome, kit=KIT_MAC, app=results(case("testA", None), case("testB", None)), plan=PLAN, scored=(), drawn=None):
        out = os.path.join(self.at, "report.md")
        os.makedirs(os.path.join(self.at, "records"), exist_ok=True)
        for r in scored:
            self.put(os.path.join("records", record_eval.file_name(r)), r)
        subprocess.run([sys.executable, os.path.join(HERE, "release_report.py"), "release",
                        "--plan", self.put("plan.json", plan),
                        "--kit", self.put("kit.log", kit) if kit else os.path.join(self.at, "none"),
                        "--app", self.put("app.json", app) if app else os.path.join(self.at, "none"),
                        "--outcome", outcome, "--build", "701", "--run-url", "https://example.com/run", "--out", out,
                        "--records", os.path.join(self.at, "records"),
                        *(["--drawn", self.put("drawn.json", drawn)] if drawn else [])],
                       check=True)
        with open(out) as f:
            return f.read()

    def test_a_good_build(self):
        text = self.report("sent")
        self.assertIn("# FlatScan 0.57 (build 701), commit abc1234", text)
        self.assertIn("Automatic checks: **passed**", text)
        self.assertIn("| Kit tests, macOS | 622 passed, 0 failed, 1 skipped |", text)
        self.assertIn("| App UI tests, simulator | 2 passed, 0 failed |", text)
        self.assertIn("**On the Mac, with the app's reader: NOT RUN** for this kit", text)
        self.assertIn("## Changes since build 690", text)
        self.assertIn("#200 Better trim (2222222): kit", text)
        self.assertNotIn("Tests that failed", text)

    def test_what_was_not_checked_is_always_said(self):
        for outcome in rr.HEADLINES:
            for kit, app in ((KIT_MAC, results(case("testA", None))), (None, None)):
                self.assertIn("## Not checked in this build\n- Real scans", self.report(outcome, kit, app))

    def test_the_record_of_the_kit_in_the_checkout_is_shown(self):
        text = self.report("sent", scored=[record(eval_loop.kit_hash(rr.REPO), "mac")])
        self.assertIn("| Characters the app's reader misread | 2.5 %, 6 pages |", text)
        self.assertNotIn("NOT RUN**", text)         # Linux's is not missed where the Mac's is there

    def test_the_drawn_pages_line(self):
        def line(drawn):
            return next(l for l in self.report("sent", drawn=drawn).splitlines() if l.startswith("| Drawn pages"))
        key = eval_loop.kit_hash(rr.REPO)
        scenes = {"flat": {"outside": []}, "book": {"outside": ["gutter off by not measured"]}}
        self.assertEqual(line({"kit": key, "scenes": scenes}),
                         "| Drawn pages, flattened and scored | 1 of 2 within limits; outside: book (gutter off by not measured) |")
        # Nothing there, another kit's, or no figures at all: NOT RUN, and the report is still made.
        for other in (None, {"kit": OLD, "scenes": scenes}, {"kit": key, "scenes": {}}, {"kit": key}, [1], "no json"):
            self.assertEqual(line(other), "| Drawn pages, flattened and scored | NOT RUN |")

    def test_which_of_cis_artifacts_is_read(self):
        def artifact(number, sha="f00", branch="other", fork=False, expired=False):
            return {"id": number, "expired": expired, "created_at": f"2026-12-29T10:00:0{number}Z", "workflow_run": {
                "id": 1, "head_sha": sha, "head_branch": branch, "repository_id": 5, "head_repository_id": 6 if fork else 5}}
        got = rr.drawn_artifact([artifact(1, branch="main"), artifact(2, sha="abc"), artifact(3), artifact(4, branch="main", fork=True),
                                 artifact(5, branch="main", expired=True)], "abc")
        self.assertEqual(got["id"], 2)
        self.assertIsNone(rr.drawn_artifact([artifact(3)], "abc"))

    def test_a_bad_record_file_does_not_stop_the_report(self):
        os.makedirs(os.path.join(self.at, "records"))
        self.put("records/x.json", "not json")
        self.assertIn("NOT RUN", self.report("sent"))

    def test_unit_tests_have_a_line_of_their_own(self):
        text = self.report("sent", app=results(case("testA", None), unit=[case("testU", None), case("testV", None), case("testW", None)]))
        self.assertIn("| App unit tests | 3 passed, 0 failed |\n| App UI tests, simulator | 1 passed, 0 failed |", text)
        text = self.report("tests-failed", app=results(case("testA", None), unit=[case("testU", "Not kept")]))
        self.assertIn("| App unit tests | 0 passed, 1 failed |\n| App UI tests, simulator | 1 passed, 0 failed |", text)
        self.assertIn("- `testU` failed:\n  - Not kept", text)

    def test_without_unit_tests_none_are_claimed(self):
        self.assertIn("| App unit tests | NONE RAN |\n| App UI tests, simulator | 2 passed, 0 failed |", self.report("sent"))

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
        self.assertEqual(text.count("NO RESULT"), 3)      # the kit, the unit tests, the UI tests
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
        ui, unit = os.path.join(self.at, "UITests"), os.path.join(self.at, "Tests")
        os.mkdir(ui), os.mkdir(unit)
        self.put("UITests/A.swift", "    func testA() {\n    func testB() {\n    func tested() -> Int\n")
        self.put("Tests/A.swift", "    func testB() async throws {\n")

        def run(app, *sources):
            return subprocess.run([sys.executable, os.path.join(HERE, "release_report.py"), "app", "--app", app,
                                   "--sources", *sources], capture_output=True, text=True)
        both = self.put("app.json", results(case("testA", None), case("testB", "x", None)))
        self.assertEqual(run(both, ui).returncode, 0)
        self.assertIn("::warning::testB passed only on try 2", run(both, ui).stderr)
        # A folder that is not there yet holds no tests; one that is must have run, whatever the other bundle's are called.
        self.assertEqual(run(both, ui, os.path.join(self.at, "none")).returncode, 0)
        self.assertIn("left no result:** testB", run(both, ui, unit).stdout)
        one = run(self.put("app.json", results(case("testA", None))), ui)
        self.assertEqual(one.returncode, 1)
        self.assertIn("left no result:** testB", one.stdout)
        self.assertEqual(run(os.path.join(self.at, "none"), ui).returncode, 1)

    def parts(self, *states, first=None, second=None):
        """The two halves of a run put together, as app-screens.yml does: (exit code, tests=, the merged file)."""
        os.makedirs(os.path.join(self.at, "UITests"), exist_ok=True)
        self.put("UITests/A.swift", "    func testA() {\n    func testB() {\n")
        files = [self.put(f"{n}.json", what) if what else os.path.join(self.at, "none")
                 for n, what in (("one", first), ("two", second))]
        out = os.path.join(self.at, "merged.json")
        got = subprocess.run([sys.executable, os.path.join(HERE, "release_report.py"), "app", "--app", *files, "--merged", out,
                              "--states", *[self.put(f"state{i}", s + "\n") if s else os.path.join(self.at, "none")
                                            for i, s in enumerate(states)],
                              "--sources", os.path.join(self.at, "UITests")], capture_output=True, text=True)
        said = [line for line in got.stdout.splitlines() if line.startswith("tests=")]
        self.assertEqual(len(said), 1, got.stderr)
        return got.returncode, said[0].removeprefix("tests="), out

    def test_two_halves_are_reported_as_one_run(self):
        a, b = results(case("testA", None), unit=[case("testU", None)]), results(case("testB", "Slow", None))
        code, tests, merged = self.parts("passed", "passed", first=a, second=b)
        self.assertEqual((code, tests), (0, "passed"))
        with open(merged) as f:
            text = self.report("sent", app=json.load(f))
        self.assertIn("| App unit tests | 1 passed, 0 failed |\n| App UI tests, simulator | 2 passed, 0 failed; 1 only on the second try: testB |", text)

    def test_a_half_that_failed_fails_the_run(self):
        a, b = results(case("testA", None)), results(case("testB", "No"))
        self.assertEqual(self.parts("passed", "failed", first=a, second=b)[:2], (0, "failed"))
        # A test that failed counts as such though the other half never finished.
        self.assertEqual(self.parts("failed", "", first=results(case("testA", "No")))[:2], (1, "failed"))

    def test_a_half_that_never_finished_is_no_pass(self):
        a = results(case("testA", None))
        self.assertEqual(self.parts("passed", "", first=a)[:2], (1, ""))
        self.assertEqual(self.parts("passed", "unfinished", first=a, second=a)[:2], (1, ""))
        # Both say passed, but a test is in neither.
        self.assertEqual(self.parts("passed", "passed", first=a, second=a)[:2], (1, ""))


class RealScans(unittest.TestCase):
    def test_beside_the_last_build(self):
        now = record(NEW, outline_right=6, outline_wrong=["101010", "121212"], against=OLD, pictures_changed=3, worse=["121212"])
        text = rr.real_scans(records(record(OLD), now), NEW, ("690", OLD))
        self.assertIn("| | This build | Build 690 |", text)
        self.assertIn("| Outline right | 6 of 8 | 7 of 8 |", text)
        self.assertIn("- Wrong now, and not in build 690: outline 121212; gutter none.\n", text)
        self.assertIn("pictures changed: 3; scans worse in any measure: 121212.", text)
        self.assertNotIn("app's reader misread", text)      # Linux has none

    def test_not_run_names_the_last_record_of_that_platform(self):
        text = rr.real_scans(records(record(OLD, "mac"), record(OLD, date="2026-12-29")), NEW, ("690", OLD))
        self.assertIn(f"reader: NOT RUN** for this kit (`{NEW}`). Last record: 0.56, 2026-12-28, 10 scans.", text)
        self.assertEqual(text.count("NOT RUN"), 2)
        self.assertIn("There is no record yet.", rr.real_scans({}, NEW))

    def test_an_app_only_build_keeps_the_kits_record(self):
        text = rr.real_scans(records(record(NEW)), NEW, ("690", NEW))
        self.assertIn("The kit is the one in build 690, so its record stands.", text)
        self.assertIn("| Outline right | 7 of 8 |\n", text)
        self.assertIn("The kit is the one in build 690.\n", rr.real_scans({}, NEW, ("690", NEW)))

    def test_the_last_build_without_a_record(self):
        self.assertIn("There is no record for build 690", rr.real_scans(records(record(NEW)), NEW, ("690", OLD)))

    def test_a_crash_is_named(self):
        self.assertIn("- Crashed or gave no picture: 131313.", rr.real_scans(records(record(NEW, failed=["131313"])), NEW))

    def test_the_key_of_a_commit_is_that_of_its_checkout(self):
        clean = not subprocess.run(["git", "-C", rr.REPO, "status", "--porcelain", "Packages/FlattenKit"],
                                   capture_output=True, text=True).stdout
        if clean:
            self.assertEqual(rr.kit_at("HEAD"), eval_loop.kit_hash(rr.REPO))
        self.assertIsNone(rr.kit_at("no-such-tag"))


class Late(unittest.TestCase):
    KITS = {"testflight/9": OLD, "testflight/10": NEW}

    def release(self, tag="testflight/10", known=None):
        body = f"# Top\n\n{rr.real_scans(known or {}, self.KITS[tag], ('9', OLD))}\n\n## Changes\n- One.\n"
        return {"tag_name": tag, "body": body, "published_at": "2026-12-28T10:00:00Z"}

    def updates(self, release, known):
        return rr.late_updates([copy.deepcopy(release)], {9, 10}, self.KITS.get, known)

    def test_a_late_record_changes_its_own_block_only(self):
        known = records(record(NEW, "mac"), record(OLD, "mac"))
        [(tag, body)] = self.updates(self.release(), known)
        self.assertEqual(tag, "testflight/10")
        self.assertTrue(body.startswith("# Top\n\n<!-- real scans -->\n"))
        self.assertTrue(body.endswith("<!-- end of real scans -->\n\n## Changes\n- One.\n"))
        self.assertIn("| | This build | Build 9 |", body)
        # Once written it is not written again, also as GitHub may give it back.
        again = {**self.release(), "body": body.replace("\n", "\r\n")}
        self.assertEqual(self.updates(again, known), [])

    def test_a_record_of_another_kit_changes_nothing(self):
        self.assertEqual(self.updates(self.release(), records(record("dddddddddddd", "mac"))), [])

    def test_a_release_without_the_block_or_the_tag_is_left(self):
        known = records(record(NEW))
        self.assertEqual(self.updates({**self.release(), "body": "By hand"}, known), [])
        self.assertEqual(self.updates({**self.release(), "body": None}, known), [])
        self.assertEqual(self.updates({**self.release(), "tag_name": "v1"}, known), [])
        self.assertEqual(self.updates({**self.release(), "tag_name": "testflight/11"}, known), [])

    def test_a_later_kits_record_is_not_named_as_the_last(self):
        known = records(record(NEW), record("dddddddddddd", "mac", date="2027-01-05"))
        [(_, body)] = self.updates(self.release(), known)
        self.assertIn("There is no record yet.", body)


if __name__ == "__main__":
    unittest.main()
