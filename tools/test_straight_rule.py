#!/usr/bin/env python3
"""Tests of tools/straight_rule.py on made-up pages. No real documents.

  python3 tools/test_straight_rule.py
"""
import json, os, sys, tempfile, unittest

import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import straight_rule as sr  # noqa: E402

MM = 25.4 / 240                                     # the pixel a book's page is drawn at
W, H = 170, 235                                     # the page, mm
FONT = "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf"
WORDS = "the paper lies in the gutter where two leaves meet and the light is thin so that a line of print is lost there".split()


def page(rules=(), text=True, noise=2.0, shade=False):
    """A page seen a little soft, with grain. `rules`: (from mm, to mm, its height in mm at x, how black, how thick, mm)."""
    k = 2                                           # drawn at twice the size
    im = Image.new("L", (int(W / MM) * k, int(H / MM) * k), 235)
    d, font = ImageDraw.Draw(im), ImageFont.truetype(FONT, int(3.4 / MM * k))
    if text:
        for i in range(34):
            row = " ".join(WORDS[(i * 5 + j) % len(WORDS)] for j in range(14 if i % 6 else 5))
            d.text((15 / MM * k, (18 + i * 5.6) / MM * k), row, 40, font)
    a = np.array(im).astype(np.float32)
    ys = np.arange(a.shape[0])[:, None] * MM / k
    for x0, x1, height, black, thick in rules:
        i0, i1 = int(x0 / MM * k), int(x1 / MM * k)
        at = np.array([height(x * MM / k) for x in range(i0, i1)])
        cover = np.clip((thick / 2 - np.abs(ys - at)) / (MM / k) + 0.5, 0, 1)
        a[:, i0:i1] = a[:, i0:i1] * (1 - cover) + black * cover
    a = a.reshape(a.shape[0] // k, k, a.shape[1] // k, k).mean((1, 3))
    if shade:                                       # the left side is the spine's, and darkens into it
        a *= 1 - 0.6 * np.exp(-np.arange(a.shape[1]) * MM / 6)
    a += np.random.default_rng(1).normal(0, noise, a.shape)
    return a.clip(0, 255).astype(np.uint8)


def measured(picture, spine="left"):
    return sr.page_rules(picture, MM, spine)


class Straight(unittest.TestCase):
    def only(self, found):
        self.assertEqual(len(found["rules"]), 1, found["why"])
        return found["rules"][0]

    def test_a_straight_rule_reads_straight_even_when_the_page_is_crooked(self):
        for slope in (0, 0.02):
            r = self.only(measured(page([(12, 160, lambda x: 222 - slope * x, 60, 0.3)])))
            self.assertLess(r["bow"], sr.NOISE_MM)
            self.assertAlmostEqual(r["length"], 148, delta=3)
            self.assertAlmostEqual(r["to"], 12, delta=1.5)

    def test_a_bowed_rule(self):
        # A sagitta of 1.5 mm: off its best line by a third of it in the middle and two thirds at the ends.
        r = self.only(measured(page([(12, 160, lambda x: 222 - 1.5 * (1 - ((x - 86) / 74) ** 2), 60, 0.3)])))
        self.assertAlmostEqual(r["bow"], 1.0, delta=0.12)

    def test_a_kinked_end_is_seen_at_the_spine_and_not_at_the_other_side(self):
        rule = [(8, 160, lambda x: 222 + max(0, 24 - x) * 0.12, 60, 0.3)]
        near, far = (self.only(measured(page(rule, shade=shade), side)) for side, shade in (("left", True), ("right", False)))
        x = np.arange(8, 160, 0.1)
        y = np.maximum(0, 24 - x) * 0.12
        true = np.max(np.abs(y - np.polyval(np.polyfit(x, y, 1), x)))
        self.assertAlmostEqual(near["spine"], true, delta=0.2)
        self.assertEqual(near["spine"], near["bow"])
        self.assertLess(far["spine"], 0.5 * true)

    def test_a_rule_that_dives_into_the_spine_is_bent_and_no_jump(self):
        dive = lambda x: 222 + max(0, 24 - x) ** 2 / 50                       # 5 mm down at 8 mm, at a slope of 0.64
        r = self.only(measured(page([(8, 160, dive, 60, 0.3)], text=False)))
        self.assertGreater(r["spine"], 2)
        self.assertLess(r["to"], 14)

    def test_a_rule_far_from_the_spine_says_nothing_of_it(self):
        r = self.only(measured(page([(60, 160, lambda x: 222, 60, 0.3)])))
        self.assertIsNone(r["spine"])

    def test_a_book_on_its_side(self):
        rule = [(8, 160, lambda x: 222 + max(0, 24 - x) * 0.12, 60, 0.3)]
        upright = self.only(measured(page(rule)))
        # Turned a quarter clockwise the spine, on the left, comes to the top.
        turned = self.only(measured(np.rot90(page(rule), -1), "top"))
        self.assertAlmostEqual(turned["spine"], upright["spine"], delta=0.05)

    def test_rules_among_text(self):
        found = measured(page([(12, 160, lambda x: 222, 60, 0.3), (14, 150, lambda x: 12 + 0.004 * x, 120, 0.2)]))
        self.assertEqual(sorted(round(r["at"]) for r in found["rules"]), [12, 222])
        # Under a line of print, close: as an underline or a table's rule is.
        self.only(measured(page([(14, 150, lambda x: 18 + 5.6 * 3 - 0.6, 60, 0.25)])))


class Refused(unittest.TestCase):
    def refused(self, picture, word=""):
        found = measured(picture)
        self.assertEqual(found["rules"], [])
        self.assertIn(word, found["why"])

    def test_text_and_nothing_else(self):
        self.refused(page())

    def test_a_blank_page(self):
        self.refused(page(text=False), "no long thin line")

    def test_a_short_rule(self):
        self.refused(page([(12, 60, lambda x: 222, 60, 0.3)]), "mm")

    def test_a_row_of_dots_or_dashes(self):
        dashes = [(x, x + 2.5, lambda x: 222, 60, 0.3) for x in range(12, 160, 4)]
        self.refused(page(dashes), "gaps")

    def test_the_papers_edge(self):
        picture = page()
        for y, below in ((H - 6, 112), (H - 6, 60)):                 # paint, and a dark table
            cut = picture.copy()
            cut[int(y / MM):] = below
            self.refused(cut)
        cut = picture.copy()                                         # the leaves under the page: lines along its foot
        for y in np.arange(H - 2.8, H, 0.9):
            cut[int(y / MM):int((y + 0.3) / MM)] = 120
        self.refused(cut)

    def test_a_thick_bar_and_the_side_of_a_box(self):
        self.refused(page([(12, 160, lambda x: 222, 60, 3.0)]))
        self.refused(page([(12, 160, lambda x: 218, 170, 12.0)]))

    def test_a_line_that_jumps(self):
        self.refused(page([(12, 86, lambda x: 222, 60, 0.3), (86, 160, lambda x: 222.6, 60, 0.3)]))

    def test_a_drawn_curve(self):
        arrow = lambda x: 222 - max(0, 40 - x) ** 2 / 60 + max(0, x - 130) ** 2 / 60          # turns at both its ends
        self.refused(page([(12, 160, arrow, 60, 0.4)], text=False), "curves")


class Builds(unittest.TestCase):
    def test_a_case_and_the_same_rule_on_two_builds(self):
        with tempfile.TemporaryDirectory() as t:
            self.assertEqual(sr.book_rules(t), "not run")
            json.dump({"dpi": 240, "spread": None}, open(os.path.join(t, "flatten.json"), "w"))
            self.assertEqual(sr.book_rules(t), "not cut in two pages")
            json.dump({"dpi": 240, "spread": {"axis": "x"}}, open(os.path.join(t, "flatten.json"), "w"))
            kink = page([(8, 160, lambda x: 222 + max(0, 24 - x) * 0.12, 60, 0.3)])
            Image.fromarray(kink[:, ::-1]).save(os.path.join(t, "flattened-page1.jpg"), quality=90)
            Image.fromarray(page()).save(os.path.join(t, "flattened-page2.jpg"), quality=90)
            one, two = sr.book_rules(t)
            self.assertEqual(one["rules"][0]["spine"], one["rules"][0]["bow"])      # page 1's spine is on its right
            self.assertEqual(two["rules"], [])
            self.assertIn("found on 1 of 2 pages", sr.summary_line([[one, two], "not cut in two pages"]))
        straight = measured(page([(8, 160, lambda x: 224, 60, 0.3), (8, 160, lambda x: 12, 60, 0.3)]))
        self.assertEqual([(a["at"] > 200, b["at"] > 200) for a, b in sr.pairs(one, straight)], [(True, True)])

    def test_two_builds_are_read_over_the_stretch_both_show(self):
        kink = lambda x: 222 + max(0, 24 - x) * 0.12
        whole, short = (measured(page([(x0, 160, kink, 60, 0.3)])) for x0 in (8, 26))      # the second has lost the bent end
        self.assertGreater(whole["rules"][0]["bow"], short["rules"][0]["bow"] + 0.5)
        (a, b), = sr.pairs(whole, short)
        self.assertAlmostEqual(a["bow"], b["bow"], delta=sr.NOISE_MM)


if __name__ == "__main__":
    unittest.main()
