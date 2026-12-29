#!/usr/bin/env python3
"""Tests of tools/record_eval.py on a made-up run, and of the records kept in tools/verified.

  python3 tools/test_record_eval.py
"""
import copy, json, os, subprocess, sys, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import eval_loop  # noqa: E402
import record_eval as re_  # noqa: E402

SECRET = "Dear Mrs Example"


def row(case, **other):
    return {"case": case, "group": "book", "sheet": "mail", "flags": [], "marked_page": True, "ovl": 98.0, "app": "good", "eye": "good",
            "app_reason": SECRET, "error": "/Users/someone/" + SECRET, **other}


def rules(*bows):
    return [{"rules": [{"bow": b, "spine": None, "at": 1, "to": 2, "length": 90}] if b is not None else [], "why": SECRET} for b in bows]


def run(kit=None, platform="mac", rows=None):
    rows = rows or [
        row("a-20261228-101010", ovl=80.0, app="check", rules=rules(0.4, None), vcer=2.0),
        row("b-20261228-111111", gutter_mark={"right": True, "off": 1.25, "unit": "mm"}, rules=rules(1.5, 0.6), vcer=4.0),
        row("c-20261227-121212", gutter_mark={"right": False, "cut": False}, eye="poor", rules="not cut"),
        row("d-20261228-121212", ovl=None, flags=["crashed"], app="retake", eye="look")]
    return {"meta": {"kit": kit or "bbbbbbbbbbbb", "platform": platform, "app_reader": "cccccccccccc" if platform == "mac" else "-",
                     "variant": "", "set": "dev", "when": "2026-12-29 10:00:00", "against": None, "pictures": "/nowhere/" + SECRET,
                     "documents": "/Users/someone"},
            "headlines": [SECRET], "cases": {r["case"]: r for r in rows}}


class Record(unittest.TestCase):
    def test_a_run_becomes_its_numbers(self):
        r = re_.make(run(), "0.57")
        self.assertEqual(set(r), set(re_.FIELDS))
        want = {"scans": 4, "outline_marked": 4, "outline_right": 2, "outline_wrong": ["101010", "20261228-121212"],
                "gutter_marked": 2, "gutter_right": 1, "gutter_wrong": ["20261227-121212"], "gutter_worst_mm": 1.25,
                "verdict_caught": 1, "verdict_missed": 1, "verdict_false": 1, "verdict_quiet": 1,
                "app_reader_misread_pct": 3.0, "app_reader_pages": 2, "rules_pages": 4, "rules_found": 3,
                "rules_median_mm": 0.6, "rules_over_1mm": 1, "rules_worst_mm": 1.5, "failed": ["20261228-121212"],
                "against": None, "pictures_changed": None, "worse": None, "date": "2026-12-29"}
        self.assertEqual({k: r[k] for k in want}, want)

    def test_no_words_get_in(self):
        said = json.dumps(re_.make(run(), "0.57"))
        for private in (SECRET, "someone", "nowhere", "/"):
            self.assertNotIn(private, said)

    def test_a_field_not_on_the_list_is_refused(self):
        good = re_.make(run(), "0.57")
        with self.assertRaises(ValueError) as e:
            re_.check({**good, SECRET: 1})
        self.assertNotIn(SECRET, str(e.exception))
        with self.assertRaises(ValueError):
            re_.check({k: v for k, v in good.items() if k != "scans"})

    def test_a_value_of_another_kind_is_refused(self):
        good = re_.make(run(), "0.57")
        for name in re_.FIELDS:
            for bad in (SECRET, "/Users/someone/page.jpg", [SECRET], ["/a"], {"a": 1}, True, -1, float("nan"), [["101010"]]):
                with self.assertRaises(ValueError, msg=(name, bad)):
                    re_.check({**good, name: bad})
        for name, bad in (("version", "0.57\n"), ("outline_wrong", ["１０１０１０", "101010"]), ("outline_right", 3), ("app_reader", "none"),
                          ("set", "heldout")):
            with self.assertRaises(ValueError, msg=(name, bad)):
                re_.check({**good, name: bad})

    def test_linux_and_the_mac_are_told_apart(self):
        linux = re_.make(run(platform="linux", rows=[row("a-20261228-101010")]), "0.57")
        self.assertEqual((linux["app_reader"], linux["app_reader_misread_pct"], linux["app_reader_pages"]), ("none", None, 0))
        self.assertEqual(re_.file_name(linux), "bbbbbbbbbbbb-linux.json")
        self.assertEqual(re_.file_name(re_.make(run(), "0.57")), "bbbbbbbbbbbb-mac.json")

    def test_only_the_whole_dev_set_as_the_app_runs_it(self):
        for name, value in (("set", "heldout"), ("set", "101010"), ("variant", "--no-polish")):
            part = run()
            part["meta"][name] = value
            with self.assertRaises(ValueError):
                re_.make(part, "0.57")

    def test_against_an_earlier_kit(self):
        before = run("aaaaaaaaaaaa")
        now = copy.deepcopy(run())
        now["cases"]["a-20261228-101010"]["ovl"] = 70.0                              # a worse outline
        now["cases"]["b-20261228-111111"]["gutter_mark"]["right"] = False              # a lost gutter, and nothing else
        now["cases"]["b-20261228-111111"]["vcer"] = 1.0                               # though it reads better
        new = row("e-20261229-131313", ovl=10.0)
        now["cases"][new["case"]] = new
        with tempfile.TemporaryDirectory() as at:
            for one, name in ((before, "before"), (now, "now")):
                one["meta"]["pictures"] = os.path.join(at, name)
                for case in one["cases"]:
                    os.makedirs(os.path.join(at, name, case))
                    with open(os.path.join(at, name, case, "flattened.jpg"), "w") as f:
                        f.write(name if case.startswith("a-") else "same")
            r = re_.make(now, "0.58", before)
        self.assertEqual((r["against"], r["pictures_changed"], r["worse"]), ("aaaaaaaaaaaa", 1, ["101010", "111111"]))
        # The pictures of the earlier run are gone: not counted, and not said to be the same.
        self.assertIsNone(re_.make(now, "0.58", before)["pictures_changed"])

    def test_the_command(self):
        with tempfile.TemporaryDirectory() as at:
            path = os.path.join(at, "latest.json")
            with open(path, "w") as f:
                json.dump(run("0123456789ab"), f)
            said = subprocess.run([sys.executable, os.path.join(HERE, "record_eval.py"), path], capture_output=True, text=True)
        self.assertEqual(said.returncode, 1)
        self.assertIn("not the one that was scored", said.stderr)


class Kept(unittest.TestCase):
    """The guard on the public repository: every file in tools/verified is a record and nothing more."""

    def test_every_kept_record_is_one(self):
        names = [n for n in os.listdir(re_.RECORDS) if not n.startswith(".")] if os.path.isdir(re_.RECORDS) else []
        self.assertEqual(sorted(map(re_.file_name, re_.load().values())), sorted(names))


if __name__ == "__main__":
    unittest.main()
