#!/usr/bin/env python3
"""Tests of tools/error_budget.py on made-up rows. No real scans.

  python3 tools/test_error_budget.py
"""
import os, sys, unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import error_budget as eb  # noqa: E402


def row(group="mail-flat", ovl=97.0, document=None, **more):
    r = {"group": group, "marked_page": True, "page_found": True, "ovl": ovl, **more}
    if document:
        r["document"] = document
    return r


class Figures(unittest.TestCase):
    def test_a_page_not_found_is_a_wrong_outline_and_an_unmarked_page_is_not_counted(self):
        rows = {"a": row(), "b": row(ovl=94.9), "c": row(ovl=None, page_found=False), "d": {"group": "small", "marked_page": False}}
        self.assertEqual(eb.figure(rows, "outline right"), (1, 3))
        self.assertEqual(eb.figure(rows, "page not found"), (1, 3))

    def test_a_mean_is_over_the_cases_that_have_the_number(self):
        rows = {"a": row(cer=2.0), "b": row(cer=4.0), "c": row()}
        self.assertEqual(eb.figure(rows, "misread %"), (3.0, 2))

    def test_rules_are_counted_by_page_each_by_its_worst(self):
        rows = {"a": row(group="book", rules=[{"rules": [{"bow": 0.4}, {"bow": 1.2}], "why": None}, {"rules": [], "why": "no rule"}]),
                "b": row(group="book", rules="not cut in two pages"),
                "c": row(group="book", rules=[{"rules": [{"bow": 0.2}], "why": None}, {"rules": [{"bow": 0.6}], "why": None}])}
        self.assertEqual(eb.figure(rows, "rule pages over 1 mm"), (1, 2))
        self.assertEqual(eb.figure(rows, "rule bow mm (median page)"), (0.6, 2))

    def test_thresholds_and_the_misses_near_the_line(self):
        rows = {"a": row(ovl=89.0), "b": row(ovl=93.5), "c": row(ovl=94.99), "d": row(ovl=95.0), "e": row(ovl=96.5), "f": row(ovl=99.0),
                "g": row(ovl=None)}
        counts, marked, close, just = eb.thresholds(rows)
        self.assertEqual((counts[90.0], counts[93.0], counts[95.0], counts[97.0], marked), (5, 5, 3, 1, 7))
        self.assertEqual((close, just), (["b", "c"], ["d", "e"]))


class Bootstrap(unittest.TestCase):
    def test_scans_of_one_document_are_drawn_together(self):
        # Ten scans of one wrong document and ten documents scanned once, all right: by scan the count could be anything from
        # 0 to 20, by document it moves in steps of ten.
        rows = {f"w{i}": row(ovl=50.0, document="letter") for i in range(10)}
        rows.update({f"r{i}": row() for i in range(10)})
        docs = eb.documents(rows)
        self.assertEqual(len(docs), 11)
        v = eb.values(rows, "outline right")
        draws = eb.bootstrap(docs, lambda cs: (sum(v[c] for c in cs), len(cs)), draws=300)
        # Eleven documents are drawn each time. Each draw of the letter brings all ten of its scans, wrong, and no other
        # document is wrong: so the scans drawn are always the right ones plus ten for each draw of the letter.
        self.assertTrue(all((n - right) % 10 == 0 and right + (n - right) // 10 == 11 for right, n in draws))
        self.assertTrue(len({right for right, _ in draws}) > 2)

    def test_the_interval_holds_the_value_and_is_the_same_each_time(self):
        rows = {f"c{i}": row(cer=float(i % 7), document=f"d{i // 2}") for i in range(40)}
        docs = eb.documents(rows)
        a, b = eb.figures_table(rows, docs, draws=400), eb.figures_table(rows, docs, draws=400)
        self.assertEqual(a, b)
        name, value, scans, ndocs, low, high = next(t for t in a if t[0] == "misread %")
        self.assertEqual((scans, ndocs), (40, 20))
        self.assertTrue(low <= value <= high and low < high)

    def test_documents_can_be_given_apart_from_the_result(self):
        rows = {"a": row(document="x"), "b": row(document="y")}
        self.assertEqual(eb.documents(rows, {"a": "z", "b": "z"}), {"z": ["a", "b"]})


class Compare(unittest.TestCase):
    def setUp(self):
        self.base = {"a": row(ovl=90.0, cer=5.0, turn=0), "b": row(ovl=96.0, cer=2.0, turn=0), "c": row(ovl=97.0, cer=1.0, turn=0),
                     "d": row(ovl=80.0)}
        self.new = {"a": row(ovl=99.0, cer=3.0, turn=0), "b": row(ovl=94.0, cer=2.0, turn=0),
                    "c": row(ovl=97.0, cer=30.0, turn=90, turn_changed_from=0), "d": row(ovl=99.0)}

    def test_counts_say_how_many_went_each_way(self):
        t = {x[0]: x for x in eb.compare(self.base, self.new, eb.documents(self.base), draws=200)}
        name, n, before, after, low, high, better, worse = t["outline right"]
        self.assertEqual((n, before, after, better, worse), (4, 2, 3, 2, 1))
        self.assertTrue(low <= after - before <= high)

    def test_a_reading_at_another_rotation_is_left_out(self):
        t = {x[0]: x for x in eb.compare(self.base, self.new, eb.documents(self.base), draws=200)}
        name, n, before, after, low, high, better, worse = t["misread %"]
        self.assertEqual((n, before, after, better, worse), (2, 3.5, 2.5, 1, 0))

    def test_lower_is_better_where_it_is(self):
        base, new = {"a": row(app="check"), "b": row(app="good")}, {"a": row(app="good"), "b": row(app="retake")}
        t = {x[0]: x for x in eb.compare(base, new, eb.documents(base), draws=50)}
        self.assertEqual(t["app doubts the page"][6:], (1, 1))

    def test_what_a_paired_run_can_show(self):
        base = {f"c{i}": row(cer=3.0) for i in range(30)}
        new = {f"c{i}": row(cer=3.0 + (1.0 if i % 2 else -1.0)) for i in range(30)}
        least, sd, n = eb.detectable(base, new, eb.documents(base), "misread %")
        self.assertEqual(n, 30)
        self.assertAlmostEqual(sd, 1.017, places=3)
        self.assertAlmostEqual(least, 1.645 * sd / 30 ** 0.5, places=6)
        self.assertIsNone(eb.detectable(base, new, eb.documents(base), "outline right"))

    def test_mended_needed_for_a_gain(self):
        self.assertEqual([eb.flips_needed(l) for l in (0, 1, 2, 5)], [4, 6, 7, 12])
        for l in (1, 2, 5):
            w = eb.flips_needed(l)
            self.assertTrue((w - l) / (w + l) ** 0.5 >= 1.645 > (w - 1 - l) / (w - 1 + l) ** 0.5)


class Same(unittest.TestCase):
    def test_only_cases_that_differ_are_listed_and_time_does_not_count(self):
        a = {"x": row(cer=1.0, sec=3.0), "y": row(cer=2.0)}
        b = {"x": row(cer=1.0, sec=9.0), "y": row(cer=2.5)}
        self.assertEqual(eb.differences(a, b), {"y": {"cer": (2.0, 2.5)}})
        self.assertEqual(eb.differences(a, {"x": a["x"]}).keys(), {"y"})


class Ladder(unittest.TestCase):
    def test_a_shape_is_averaged_over_the_cases_every_rung_measured(self):
        none = {"a": row("thirds", sim=3.0, aspect_off_pct=2.0), "b": row("thirds", sim=5.0), "c": row("book", bend=0.5)}
        plane = {"a": row("thirds", sim=2.0, size_off_pct=1.0), "b": row("thirds"), "c": row("book", bend=0.3)}
        full = {"a": row("thirds", sim=1.0, size_off_pct=0.5), "b": row("thirds", sim=1.0), "c": row("book", bend=0.1)}
        got = eb.ladder([none, plane, full])
        self.assertEqual(got["folded"]["points mm"], (1, [3.0, 2.0, 1.0]))
        self.assertEqual(got["folded"]["size off %"], (1, [None, 1.0, 0.5]))
        self.assertEqual(got["folded"]["shape off %"], (1, [2.0, None, None]))
        self.assertEqual(got["book"]["lines bend mm"], (1, [0.5, 0.3, 0.1]))


class NoDepth(unittest.TestCase):
    def test_the_shape_of_a_tilted_rectangle_comes_back_from_its_corners_and_the_focal_length(self):
        import math
        import depth_ladder as dl
        f, c, w, h, tilt = 2900.0, (2000.0, 1500.0), 215.9, 279.4, 0.4
        seen = []
        for x, y in ((0, 0), (w, 0), (w, h), (0, h)):
            X, Y, Z = x - w / 2, (y - h / 2) * math.cos(tilt), 400 + (y - h / 2) * math.sin(tilt)
            seen.append((f * X / Z + c[0], f * Y / Z + c[1]))
        self.assertAlmostEqual(dl.aspect(seen, f, c), w / h, places=6)
        self.assertEqual(dl.clockwise(list(reversed(seen))), [seen[3], seen[0], seen[1], seen[2]])


if __name__ == "__main__":
    unittest.main()
