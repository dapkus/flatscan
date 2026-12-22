#!/usr/bin/env python3
"""Tests of tools/page_scores.py on made-up outlines, pictures and marks. No real documents.

  python3 tools/test_page_scores.py
"""
import json, os, sys, tempfile, unittest

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import page_scores as ps  # noqa: E402

PAGE = {"kind": "sheet", "width": 400, "height": 300, "corners": [[100, 50], [300, 50], [300, 250], [100, 250]]}


class Outline(unittest.TestCase):
    def test_the_marked_page_itself(self):
        self.assertEqual(ps.outline_scores(PAGE["corners"], (400, 300), PAGE), {"overlap": 100, "bg": 0, "cut": 0})

    def test_too_wide_keeps_background_and_cuts_nothing(self):
        o = ps.outline_scores([[100, 50], [350, 50], [350, 250], [100, 250]], (400, 300), PAGE)
        self.assertEqual((o["overlap"], o["bg"], o["cut"]), (80, 20, 0))

    def test_too_narrow_cuts_content_and_keeps_no_background(self):
        o = ps.outline_scores([[100, 50], [250, 50], [250, 250], [100, 250]], (400, 300), PAGE)
        self.assertEqual((o["overlap"], o["bg"], o["cut"]), (75, 0, 25))

    def test_other_photo_size_and_other_way_round(self):
        o = ps.outline_scores([[200, 500], [600, 500], [600, 100], [200, 100]], (800, 600), PAGE)
        self.assertEqual(o["overlap"], 100)

    def test_outline_elsewhere(self):
        o = ps.outline_scores([[0, 0], [50, 0], [50, 40], [0, 40]], (400, 300), PAGE)
        self.assertEqual((o["overlap"], o["bg"], o["cut"]), (0, 100, 100))

    def test_nothing_to_compare(self):
        self.assertIsNone(ps.outline_scores(None, (400, 300), PAGE))
        self.assertIsNone(ps.outline_scores(PAGE["corners"], (400, 300), {"kind": "none", "corners": []}))


class Raggedness(unittest.TestCase):
    DPI = 101.6                                         # four pixels a millimetre

    def page(self):
        rng = np.random.default_rng(1)
        return np.clip(rng.normal(232, 3, (800, 1000, 3)), 0, 239).astype(np.uint8)

    def test_straight_edges(self):
        r = ps.raggedness(self.page(), self.DPI)
        self.assertLess(r["rag"], 0.1)

    def test_a_straight_slanted_strip_of_table_is_not_ragged(self):
        a = self.page()
        for x in range(1000):
            a[:4 + x // 40, x] = (90, 70, 50)
        r = ps.raggedness(a, self.DPI)
        self.assertLess(r["sides"][0], 0.15)

    def test_steps_of_table_and_of_fill(self):
        for colour in ((90, 70, 50), (240, 240, 240)):
            a = self.page()
            a[-2:] = a[:, :2] = a[:, -2:] = (240, 240, 240)
            for x in range(0, 1000, 100):
                a[:16 if x % 200 else 0, x:x + 100] = colour        # 4 mm teeth, half the time: 2 mm RMS
            r = ps.raggedness(a, self.DPI)
            self.assertAlmostEqual(r["sides"][0], 2.0, delta=0.15)
            self.assertEqual(r["rag"], r["sides"][0])
            self.assertLess(max(r["sides"][1:]), 0.3)

    def test_a_side_with_no_paper_is_not_measured(self):
        a = self.page()
        a[:200] = (40, 60, 90)
        r = ps.raggedness(a, self.DPI)
        self.assertIsNone(r["sides"][0])
        self.assertIsNotNone(r["sides"][1])


class Verdict(unittest.TestCase):
    def test_outcomes(self):
        self.assertEqual([ps.outcome(a, e) for a, e in (("check", "poor"), ("retake", "good"), ("good", "look"), ("good", "good"))],
                         ["hit", "false alarm", "miss", "quiet"])
        for a, e in (("good", "unsure"), ("good", None), (None, "good")):
            self.assertIsNone(ps.outcome(a, e))

    def test_warnings_counted_without_their_numbers(self):
        rows = [{"app": "check", "app_heading": "Corners off by 4°. See.", "app_warnings": ["Corners off by 4°. See."], "eye": "good"},
                {"app": "check", "app_heading": "Corners off by 5.5°. See.", "app_warnings": ["Corners off by 5.5°. See."], "eye": "look"},
                {"app": "check", "app_reason": "outline doubtful", "app_warnings": ["Corners off by 6°. See."], "eye": "poor"}]
        w = ps.warning_counts(rows)
        self.assertEqual(w["Corners off by #°. See."], {"shown": 3, "decided": 2, "eye doubts": 2, "eye good": 1})
        self.assertEqual(w["(outline doubtful)"]["decided"], 1)

    def test_terms(self):
        term = lambda name, role: {"name": name, "role": role}
        rows = [{"app": "check", "eye": "look", "app_terms": [term("edge-paint", "check"), term("wrinkles", "told")]},
                {"app": "check", "eye": "good", "app_terms": [term("edge-paint", "check")]},
                {"app": "retake", "eye": "poor", "app_terms": [term("no-page", "retake")]},
                {"app": "good", "eye": "good", "app_terms": []},
                {"app": "good", "eye": "good"}]                      # a row written before the terms existed
        t = ps.term_counts(rows)
        self.assertEqual(list(t), [("no-page", "retake"), ("edge-paint", "check"), ("wrinkles", "told")])
        self.assertEqual(t[("edge-paint", "check")], {"found": 2, "eye doubts": 1, "eye good": 1})
        text = "\n".join(ps.report([dict(r, case="x-1", group="flat") for r in rows], ["flat"]))
        self.assertIn("by evidence term", text)
        self.assertIn("edge-paint", text)

    def test_marks_absent(self):
        with tempfile.TemporaryDirectory() as d:
            self.assertIsNone(ps.eye_mark(d))
            with open(os.path.join(d, "eye_mark.json"), "w") as f:
                json.dump({"mark": "look", "tags": ["shadow"]}, f)
            self.assertEqual(ps.eye_mark(d), {"mark": "look", "tags": ["shadow"]})
        text = "\n".join(ps.report([{"case": "x-1", "group": "flat", "app": "good", "app_warnings": []}], ["flat"]))
        self.assertIn("no marks by eye", text)
        self.assertNotIn("false alarm", text)


class Documents(unittest.TestCase):
    def test_proposal(self):
        mail = lambda g: {"group": g, "sheet": "mail"}
        d = ps.propose_documents({
            "a-20260101-120000": mail("mail-flat"), "a-20260101-120100": mail("mail-flat"), "a-20260101-120400": mail("mail-flat"),
            "a-20260101-120010": mail("book"), "a-20260101-120015": mail("book"),
            "a-20260101-130000": {"group": "flat", "sheet": "A"}, "a-20260101-150000": {"group": "flat", "sheet": "A"}})
        self.assertEqual(d["a-20260101-120000"], d["a-20260101-120100"])
        self.assertNotEqual(d["a-20260101-120100"], d["a-20260101-120400"])
        self.assertNotEqual(d["a-20260101-120010"], d["a-20260101-120015"])
        self.assertEqual(d["a-20260101-130000"], d["a-20260101-150000"])

    def test_a_document_counts_once(self):
        rows = [{"case": "1", "document": "a", "cer": 10}, {"case": "2", "document": "a", "cer": 20}, {"case": "3", "cer": 3}, {"case": "4"}]
        self.assertEqual(ps.means(rows, "cer"), (11, 9, 3, 2))
        self.assertIsNone(ps.means(rows, "key"))


if __name__ == "__main__":
    unittest.main()
