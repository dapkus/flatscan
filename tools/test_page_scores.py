#!/usr/bin/env python3
"""Tests of tools/page_scores.py and tools/look_scores.py on made-up outlines, pictures and marks. No real documents.

  python3 tools/test_page_scores.py
"""
import json, os, sys, tempfile, unittest

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import outline_judge  # noqa: E402
import page_scores as ps  # noqa: E402

PAGE = {"kind": "sheet", "width": 400, "height": 300, "corners": [[100, 50], [300, 50], [300, 250], [100, 250]]}


class EvennessOfPrint(unittest.TestCase):
    def test_a_tall_row_and_a_hanging_column_are_seen(self):
        import cv2
        import evenness as ev
        import fonts
        from PIL import Image, ImageDraw, ImageFont
        mm, font = 25.4 / 300, ImageFont.truetype(fonts.sans(), 40)

        def page(stretch, drop):
            """Ten rows of words, the fifth `stretch` times as tall, and three rules that fall `drop` mm to the right."""
            im, found = np.full((2000, 2400), 255, np.uint8), []
            for i in range(10):
                x = 100
                for w in ("Seasonal", "orders", "delivered", "without", "charge"):
                    b = font.getbbox(w)
                    ink = Image.new("L", (b[2] + 8, b[3] + 8), 255)
                    ImageDraw.Draw(ink).text((4, 4), w, font=font, fill=0)
                    ink = np.array(ink)
                    if i == 4:
                        ink = cv2.resize(ink, (ink.shape[1], round(ink.shape[0] * stretch)))
                    y = 100 + 120 * i
                    im[y:y + ink.shape[0], x:x + ink.shape[1]] = ink
                    found.append(((1, 1, 1, i), x, y, ink.shape[1], ink.shape[0], w))
                    x += ink.shape[1] + 20
            for y in (1500, 1600, 1700):
                cv2.line(im, (100, y), (2300, y + round(drop / mm * 2200 / 2400)), 0, 5)
            lines = ev.ink_boxes(im, mm, found)
            rows = [a for a, _ in ev.row_heights(lines, mm)]
            hang = [v for v, _ in ev.hangs(im, mm, lines)]
            return np.exp(max(rows) - np.median(rows)), hang

        tall, hang = page(1, 0)
        self.assertLess(tall, 1.08)
        self.assertLess(max(map(abs, hang)), 0.1)
        tall, hang = page(1.4, 3)
        self.assertAlmostEqual(tall, 1.4, delta=0.08)
        self.assertEqual(len(hang), 3)
        for h in hang:
            self.assertAlmostEqual(h, 3, delta=0.2)


class PagesOfASpread(unittest.TestCase):
    def test_only_the_outer_sides_of_the_pages_are_read(self):
        # 10 pixels a millimetre. The first page's outer side is straight and its gutter side is not; the second
        # page's outer side goes in and out by 2 mm.
        first = np.random.default_rng(1).integers(225, 240, (600, 400, 3), np.uint8)
        second = first.copy()
        for y in range(600):
            first[y, 400 - (y // 100 % 2) * 40:] = 255
            second[y, 400 - (y // 100 % 2) * 40:] = 255
        r = ps.outer_raggedness([first, second], 254)
        self.assertLess(r["sides"][0] or 0, 0.1)
        self.assertGreater(r["sides"][1], 1.0)
        self.assertEqual(r["prag"], r["sides"][1])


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

    def test_what_counts_as_right(self):
        """An outline that takes in 4 % too much is right, one that takes in 6 % too much is not, wherever it is asked."""
        import record_eval
        for part, right in ((0.96, True), (0.94, False)):
            wide = 100 + 200 / part
            o = ps.outline_scores([[100, 50], [wide, 50], [wide, 250], [100, 250]], (400, 300), PAGE)
            self.assertAlmostEqual(o["overlap"], 100 * part, delta=0.1)
            self.assertEqual(record_eval.outline_right({"ovl": o["overlap"]}), right)
            self.assertEqual(outline_judge.is_right({"overlap": o["overlap"] / 100}), right)
        self.assertFalse(record_eval.outline_right({"ovl": None}))

    def test_nothing_to_compare(self):
        self.assertIsNone(ps.outline_scores(None, (400, 300), PAGE))
        self.assertIsNone(ps.outline_scores(PAGE["corners"], (400, 300), {"kind": "none", "corners": []}))


class Gutter(unittest.TestCase):
    def test_a_cut_at_the_mark_and_off_it(self):
        mark = {"top_pct": 51.9, "bottom_pct": 51.3, "tol_pct": 0.6}
        at = ps.gutter_scores({"axis": "x", "split": True, "extent": 2000, "gutter": [1038, 1018]}, mark)
        self.assertEqual((at["cut"], at["right"], at["off"]), (True, True, 0.4))
        off = ps.gutter_scores({"axis": "x", "split": True, "extent": 2000, "gutter": [1038, 1000]}, mark)
        self.assertEqual((off["right"], off["off"]), (False, 1.3))

    def test_a_spread_that_lies_sideways(self):
        mark = {"axis": "y", "left_pct": 50.3, "right_pct": 50.5, "tol_pct": 0.6}
        self.assertTrue(ps.gutter_scores({"axis": "y", "split": True, "extent": 1000, "gutter": [503, 508]}, mark)["right"])
        other = ps.gutter_scores({"axis": "x", "split": True, "extent": 1000, "gutter": [503, 505]}, mark)
        self.assertEqual((other["cut"], other["right"]), (False, False))

    def test_a_mark_made_before_the_picture_was_turned(self):
        def turned(s, height):                                  # SpreadReport.turnedClockwise
            a, b = s["gutter"]
            return dict(s, axis="y", gutter=[b, a]) if s["axis"] == "x" else dict(s, axis="x", gutter=[height - a, height - b])
        whole = {"axis": "x", "split": True, "extent": 1000, "gutter": [530, 520]}
        mark = {"top_pct": 53, "bottom_pct": 52, "tol_pct": 0.1}
        once = turned(whole, None)
        twice = turned(once, 1000)
        for spread, stood in ((whole, 0), (once, 1), (twice, 2), (turned(twice, None), 3)):
            self.assertTrue(ps.gutter_scores(spread, mark, stood)["right"], stood)
        self.assertFalse(ps.gutter_scores(twice, mark, 0)["right"])
        # A mark that says how its picture stood is read there; one that does not is, where only that axis fits.
        self.assertTrue(ps.gutter_scores(twice, {"top_pct": 48, "bottom_pct": 47, "tol_pct": 0.1, "turns": 2}, 2)["right"])
        side = {"axis": "y", "split": True, "extent": 1000, "gutter": [503, 505]}
        saved = turned(side, 1000)
        self.assertTrue(ps.gutter_scores(saved, {"axis": "y", "left_pct": 50.3, "right_pct": 50.5}, 1)["right"])
        self.assertTrue(ps.gutter_scores(saved, {"top_pct": 49.7, "bottom_pct": 49.5}, 1)["right"])

    def test_not_cut_and_not_marked(self):
        mark = {"top_pct": 50, "bottom_pct": 50}
        for spread in (None, {"axis": "x", "split": False, "extent": 1000, "gutter": [500, 500]}):
            self.assertEqual(ps.gutter_scores(spread, mark), {"cut": False, "tol": 0.6, "right": False})
        self.assertIsNone(ps.gutter_scores({"axis": "x", "split": True, "extent": 1000, "gutter": [500, 500]}, None))
        self.assertIsNone(ps.gutter_scores(None, {"note": "no ends"}))


class GutterOnThePhoto(unittest.TestCase):
    """A mark made on the untouched photo, against the cut as the analyser takes it back there."""
    SPREAD = {"axis": "x", "split": True, "extent": 4000, "gutter": [2000, 2000]}

    def cut(self, at=2000.0, lean=0.0, bow=0.0, per_mm=9.0, first=400, last=2600, n=33):
        """A cut down a photo at x = `at`, leaning and bowing, seen a little smaller towards its foot."""
        across, places = list(range(-50, 51, 2)), []
        for i in range(n):
            t = i / (n - 1)
            x = at + lean * t + bow * 4 * t * (1 - t)
            places.append([[x + mm * per_mm * (1 - 0.1 * t), first + (last - first) * t] for mm in across])
        return {"photo": "image_0001.jpg", "width": 4032, "height": 3024, "acrossMM": across, "places": places}

    def mark(self, *points, **more):
        return dict({"photo": "image_0001.jpg", "width": 4032, "height": 3024, "points": [list(p) for p in points], "tol_mm": 2.4}, **more)

    def test_the_miss_is_in_millimetres_on_the_page(self):
        g = ps.gutter_scores(self.SPREAD, self.mark((2018, 400), (1990.28, 2600)), 0, self.cut())
        self.assertEqual((g["cut"], g["right"], g["unit"], g["ends"], g["off"]), (True, True, "mm", [2.0, -1.2], 2.0))
        self.assertFalse(ps.gutter_scores(self.SPREAD, self.mark((2027, 400), (2000, 2600)), 0, self.cut())["right"])

    def test_how_far_off_is_right_where_the_mark_does_not_say(self):
        """2 mm off is right and 3 mm off is not."""
        for off, right in ((2, True), (3, False)):
            mark = self.mark((2000 + 9 * off, 400), (2000 + 8.1 * off, 2600))
            del mark["tol_mm"]
            self.assertEqual(ps.gutter_scores(self.SPREAD, mark, 0, self.cut())["right"], right)

    def test_the_marks_place_along_the_cut_and_order_do_not_matter(self):
        cut = self.cut(lean=100, bow=30)
        for t in (-0.02, 0.03, 0.31, 0.5, 0.97, 1.02):
            x, y = 2000 + 100 * t + 120 * t * (1 - t), 400 + 2200 * t
            self.assertAlmostEqual(ps.off_the_cut(cut, (x, y)), 0, delta=0.05)
            self.assertAlmostEqual(ps.off_the_cut(cut, (x + 9 * (1 - 0.1 * t) * 3, y)), 3, delta=0.05)
        a, b = (2010, 460), (2095, 2550)
        self.assertEqual(ps.gutter_scores(self.SPREAD, self.mark(a, b), 0, cut)["off"],
                         ps.gutter_scores(self.SPREAD, self.mark(b, a), 0, cut)["off"])

    def test_paper_seen_ever_more_narrowly_towards_the_gutter(self):
        """A page turning down into the crease: a step of one scale from the cut would say 20 mm and more."""
        cut = self.cut()
        squeezed = [(2000 + 9 * abs(mm) * mm / 50) for mm in cut["acrossMM"]]
        cut["places"] = [[[x, row[0][1]] for x in squeezed] for row in cut["places"]]
        self.assertAlmostEqual(ps.off_the_cut(cut, (2000 + 9 * 20 * 20 / 50, 1000)), 20, delta=0.05)
        self.assertAlmostEqual(ps.off_the_cut(cut, (2000 - 9 * 10 * 10 / 50, 1010)), -10, delta=0.05)

    def test_a_page_that_curls_over_the_gutter(self):
        """From the cut the photo's place goes 9 pixels right, back 12, and on: a mark one pixel past the curl's edge is at
        the edge, 2 mm off, and not 8 mm off where the page comes out from under it."""
        cut = self.cut()
        def x(mm):
            return 2000 + (9 * mm if mm <= 0 else 4.5 * mm if mm <= 2 else 9 - 3 * (mm - 2) if mm <= 6 else -3 + 9 * (mm - 6))
        cut["places"] = [[[x(mm), row[0][1]] for mm in cut["acrossMM"]] for row in cut["places"]]
        self.assertAlmostEqual(ps.off_the_cut(cut, (2010, 1000)), 2, delta=0.06)
        self.assertAlmostEqual(ps.off_the_cut(cut, (2030, 1000)), 6 + 33 / 9, delta=0.06)
        self.assertIsNone(ps.off_the_cut(cut, (3000, 1000)))
        self.assertEqual(ps.gutter_scores(self.SPREAD, self.mark((3000, 450), (3000, 2500)), 0, cut),
                         {"cut": True, "tol": 2.4, "unit": "mm", "right": False})

    def test_a_wider_picture_or_another_way_up_changes_nothing(self):
        """What the older mark got wrong: the picture gains 8 mm on one side and the cut stays on the crease."""
        old = {"top_pct": 50, "bottom_pct": 50, "tol_pct": 0.6}
        wider = dict(self.SPREAD, extent=4080, gutter=[2080, 2080])
        self.assertTrue(ps.gutter_scores(self.SPREAD, old)["right"])
        self.assertFalse(ps.gutter_scores(wider, old)["right"])
        mark = self.mark((2000, 450), (2000, 2500), previous=old)
        for spread, stood in ((self.SPREAD, 0), (wider, 0), (dict(wider, axis="y"), 1)):
            g = ps.gutter_scores(spread, mark, stood, self.cut())
            self.assertEqual((g["right"], g["off"]), (True, 0))

    def test_cut_the_other_way_or_not_at_all(self):
        across = self.mark((700, 1500), (3300, 1510))
        self.assertEqual(ps.gutter_scores(self.SPREAD, across, 0, self.cut()), {"cut": False, "tol": 2.4, "unit": "mm", "right": False})
        self.assertFalse(ps.gutter_scores(None, self.mark((2000, 450), (2000, 2500)), 0, None)["cut"])

    def test_a_build_that_does_not_say_where_it_cut(self):
        """The percent mark kept under "previous" is read, and nothing where there is none; so is a cut in another photo."""
        old = {"top_pct": 50, "bottom_pct": 50}
        points = (2000, 450), (2000, 2500)
        elsewhere = dict(self.cut(), photo="image_0000.jpg")
        for cut in (None, elsewhere):
            g = ps.gutter_scores(self.SPREAD, self.mark(*points, previous=old), 0, cut)
            self.assertEqual((g["right"], g.get("unit")), (True, None))
            self.assertIsNone(ps.gutter_scores(self.SPREAD, self.mark(*points), 0, cut))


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


class LookScores(unittest.TestCase):
    """tools/look_scores.py on a drawn page: paper, dark print, faint strokes, a red block."""

    def setUp(self):
        import look_scores
        self.ls = look_scores
        rng = np.random.default_rng(3)
        page = np.full((600, 600, 3), 230.0)
        page[100:104, 50:550] = 40                              # dark print
        for x in range(60, 540, 20):
            page[200:240, x:x + 3] = 230 * 0.9                  # faint strokes, a tenth under the paper
        page[400:500, 100:300] = (200, 60, 50)                  # colour that is content
        self.page = np.clip(page + rng.normal(0, 1, page.shape), 0, 255).astype(np.uint8)

    def test_the_same_picture_loses_and_makes_nothing(self):
        r = self.ls.ink_and_colour(self.page, self.page, 300)
        self.assertGreater(r["faint_px"], 1000)
        self.assertAlmostEqual(r["faint_before"], r["faint_after"])
        self.assertEqual((r["faint_weaker"], r["faint_gone"], r["made_up"], r["colour_lost"]), (0, 0, 0, 0))
        self.assertEqual(r["colour_ratio"], 1)

    def test_a_look_that_whitens_faint_ink_is_caught(self):
        after = self.page.copy()
        after[self.page.min(axis=2) > 190] = 255                # everything light goes to white: the strokes too
        r = self.ls.ink_and_colour(self.page, after, 300)
        self.assertGreater(r["faint_gone"], 95)
        self.assertGreater(r["faint_weaker"], 95)
        self.assertEqual(r["colour_lost"], 0)

    def test_a_grey_look_loses_the_colour_and_keeps_the_strokes(self):
        grey = self.page.astype(np.float32) @ np.array([0.299, 0.587, 0.114], dtype=np.float32)
        after = np.repeat(grey[:, :, None], 3, axis=2).astype(np.uint8)
        r = self.ls.ink_and_colour(self.page, after, 300)
        self.assertEqual(r["colour_lost"], 100)
        self.assertLess(r["faint_gone"], 1)

    def test_grain_brought_out_counts_as_made_up(self):
        after = self.page.copy()
        after[300:303, 50:550] = 200                            # a line on what was bare paper
        r = self.ls.ink_and_colour(self.page, after, 300)
        self.assertGreater(r["made_up"], 0.2)

    def test_washout_is_the_share_of_ink_turned_white(self):
        before = np.full((100, 100, 3), 220, dtype=np.uint8)
        before[:10] = 40                                        # dark ink, 1000 pixels
        before[10:20] = (220, 215, 160)                         # a pale colour, 1000 pixels
        before[20:30] = 210                                     # paper a little darker: no ink
        after = np.where(before >= 200, 255, before).astype(np.uint8)
        self.assertEqual(self.ls.washout(before, after), 0)     # the colour's blue is still 160
        after[10:20] = 250
        self.assertEqual(self.ls.washout(before, after), 50)
        rows = [{"case": "scan-1", "kind": "book", "washed": 5.0}, {"case": "scan-2", "kind": "mail", "washed": 1.0}]
        was = [{"case": "scan-1", "washed": 9.0}, {"case": "scan-2", "washed": 1.1}]
        self.assertIn("1 pages down, 0 up, 1 within 0.3", "\n".join(self.ls.worst_washed(rows, was)))

    def test_kinds_and_documents(self):
        self.assertEqual([self.ls.kind(i) for i in ({"sheet": "B", "group": "flat"}, {"sheet": "mail", "group": "book"},
                                                    {"sheet": "mail", "group": "receipts"}, {"sheet": "mail", "group": "small"})],
                         ["sheet", "book", "mail", "rest"])
        rows = [{"case": "1", "document": "a", "kind": "book", "left": 2.0, "tags": ["shadow"]},
                {"case": "2", "document": "a", "kind": "book", "left": 4.0}, {"case": "3", "kind": "mail", "left": 1.0}]
        docs = self.ls.by_document(rows)
        self.assertEqual(sorted((d["case"], d["left"]) for d in docs), [("3", 1.0), ("a", 3.0)])
        text = self.ls.table(rows)
        self.assertEqual(len(text), 13)
        self.assertIn("tagged shadow or dark", text[6])


if __name__ == "__main__":
    unittest.main()
