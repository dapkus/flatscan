#!/usr/bin/env python3
"""Tests of tools/drawn_scores.py on made-up figures and pictures.

  python3 tools/test_drawn_scores.py
"""
import json, os, subprocess, sys, tempfile, unittest

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import drawn_scores as ds  # noqa: E402

DPI = 100
GOOD = {"outline": 99.0, "size_off": 0.3, "rule_bow": 0.5, "rules": 5, "rules_drawn": 5, "uneven": 0.5, "gutter_off": None,
        "has_gutter": False, "mark": "good"}


def page(bow=0.0, shade=0.0):
    """A Letter page in grain, with three long rules across and two down. The middle one across bows by `bow` mm, and the
    left half of the paper is darker by the share `shade`."""
    mm = DPI / 25.4
    w, h = round(215.9 * mm), round(279.4 * mm)
    grey = np.random.default_rng(1).integers(228, 236, (h, w)).astype(float)
    grey[:, :w // 2] *= 1 - shade
    x = np.arange(round(20 * mm), round(196 * mm))
    for at, bend in ((30, 0), (140, bow), (249, 0)):
        y = at * mm + bend * mm * np.sin(np.pi * (x - x[0]) / (x[-1] - x[0]))
        for k in (0, 1):
            grey[np.round(y).astype(int) + k, x] = 30
    for at in (21, 195):
        grey[round(20 * mm):round(260 * mm), round(at * mm):round(at * mm) + 2] = 30
    return Image.fromarray(np.repeat(grey.astype(np.uint8)[:, :, None], 3, axis=2))


class DrawnPages(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.at = tmp.name

    def scene(self, name, picture, corners=((100, 100), (900, 100), (900, 700), (100, 700)), size=(215.9, 279.4)):
        folder = os.path.join(self.at, name)
        os.makedirs(folder)
        picture.save(os.path.join(folder, "flattened.ppm"))
        with open(os.path.join(folder, "flatten.json"), "w") as f:
            json.dump({"pageCorners": corners, "pageWidthMM": size[0], "pageHeightMM": size[1], "dpi": DPI}, f)
        with open(os.path.join(folder, "truth.json"), "w") as f:
            json.dump({"kind": "sheet", "width": 1000, "height": 800, "corners": [[100, 100], [900, 100], [900, 700], [100, 700]],
                       "sizeMM": [215.9, 279.4], "rulesDrawn": 5, "verdict": "good"}, f)
        return ds.outside(name, ds.measure(folder))

    def test_a_good_page_is_within_every_limit(self):
        self.assertEqual(self.scene("flat", page()), [])

    def test_a_bent_rule_a_shaded_half_a_short_page_and_a_wide_outline_are_outside(self):
        self.assertRegex(" ".join(self.scene("flat", page(bow=4))), r"^printed rule bent")
        self.assertRegex(" ".join(self.scene("folded", page(shade=0.12))), r"^uneven paper")
        self.assertEqual(self.scene("curled", page(), size=(215.9, 269.4)), ["size off by 10 mm, at most 4.5"])
        self.assertEqual(self.scene("off-the-edge", page(), corners=((60, 100), (900, 100), (900, 700), (100, 700)))[0],
                         "outline 97.56 %, at least 98")

    def test_what_counts_as_uneven(self):
        """Paper 6 % off the page's is shade, paper 2 % off is not."""
        def share(shade):
            path = os.path.join(self.at, "p.ppm")
            a = np.random.default_rng(2).integers(228, 236, (800, 800, 3)).astype(float)
            a[:, :200] *= 1 - shade
            Image.fromarray(a.astype(np.uint8)).save(path)
            return ds.unevenness(path, DPI)
        self.assertEqual(share(0.02), 0)
        self.assertAlmostEqual(share(0.06), 23, delta=3)

    def test_each_figure_past_its_limit_is_named(self):
        self.assertEqual(ds.outside("flat", GOOD), [])
        for figure, value, word in (("outline", ds.OUTLINE_LEAST_LEVEL - 0.1, "outline"), ("size_off", ds.SIZE_OFF_MOST_LEVEL + 0.1, "size"),
                                    ("rule_bow", ds.RULE_BOW_MOST + 0.1, "rule"), ("rules", 2, "rules"),
                                    ("uneven", ds.UNEVEN_MOST + 0.1, "uneven"), ("mark", "check", "marked check")):
            said = ds.outside("flat", {**GOOD, figure: value})
            self.assertEqual(len(said), 1, figure)
            self.assertIn(word, said[0])

    def test_what_could_not_be_measured_is_outside(self):
        for figure in ("outline", "size_off", "rule_bow"):
            self.assertIn("not measured", ds.outside("flat", {**GOOD, figure: None})[0])
        book = {**GOOD, "has_gutter": True}
        self.assertEqual(ds.outside("book", book), ["gutter off by not measured"])       # a book left whole
        self.assertEqual(ds.outside("book", {**book, "gutter_off": 0.1}), [])
        self.assertEqual(len(ds.outside("book", {**book, "gutter_off": ds.GUTTER_OFF_MOST + 0.1})), 1)

    def test_a_page_off_the_photo_must_be_marked_so(self):
        self.assertEqual(ds.outside("off-the-edge", GOOD), ["marked good, not retake"])

    def test_no_results_fail(self):
        out = os.path.join(self.at, "drawn.json")
        r = subprocess.run([sys.executable, os.path.join(HERE, "drawn_scores.py"), self.at, "--out", out], capture_output=True, text=True)
        self.assertEqual(r.returncode, 1, r.stderr)
        with open(out) as f:
            scenes = json.load(f)["scenes"]
        self.assertEqual(list(scenes), list(ds.SCENES))
        self.assertTrue(all(s["outside"] == ["no result"] for s in scenes.values()))


if __name__ == "__main__":
    unittest.main()
