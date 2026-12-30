#!/usr/bin/env python3
"""Tests of the reference set: the pack, and score.py on pages bent in ways that are known exactly.

  python3 tools/reference_set/test_reference_set.py        (or: python3 -m pytest tools/reference_set)

No real scans. Each bent page is drawn from the pack by known_warps.py, with blur, shade, grain and JPEG on top. What
the scorer reports is held to what the shape's own formula says at the same points.

Needs numpy, opencv-python, Pillow and pypdfium2; reportlab for the pack's own test; Tesseract for the reading test.
What is missing is skipped."""
import json, os, shutil, sys, tempfile, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
try:
    import cv2
    import numpy as np
    from PIL import Image
    import pypdfium2  # noqa: F401
    import known_warps as kw
    import score as sc
    MISSING = None
except ImportError as e:
    if os.environ.get("CI"):    # there a skip would pass by testing nothing
        raise
    MISSING = str(e)

try:
    import make_pack
    import reportlab
except ImportError:
    if os.environ.get("CI"):
        raise
    make_pack = None

FINE = 16                   # px per mm of the page a picture is taken of
# How far the scorer may be from the truth, mm. The worst point is read low where it lies in a corner or on a crease,
# since a patch is 8 mm wide.
MEAN, P95, WORST, POINT = 0.05, 0.10, 0.40, 0.15
_pages = {}


def page(name):
    """(the truth, a finer drawing of the same page to photograph)."""
    if name not in _pages:
        info = sc.layout()[name]
        im = np.array(sc.pdf_page(os.path.join(HERE, "reference_pack.pdf"), info["pdf_page"] - 1, 2 * FINE * 25.4, whole=True).convert("L"))
        (x, y), (w, h) = info["at_mm"], info["size_mm"]
        f = 2 * FINE
        im = im[round(y * f):round((y + h) * f), round(x * f):round((x + w) * f)]
        _pages[name] = sc.Reference.source(name), cv2.resize(im, (round(w * FINE), round(h * FINE)), interpolation=cv2.INTER_AREA)
    return _pages[name]


def rough(shot, picture, **k):
    return shot.photograph(picture, FINE, **{**dict(blur=0.08, shade=0.35, noise=4, jpeg=80), **k})


@unittest.skipIf(MISSING, f"not installed: {MISSING}")
class KnownWarps(unittest.TestCase):
    def compare(self, name, shape, turn=2.0, **k):
        ref, fine = page(name)
        shot = kw.Shot(kw.SHAPES[shape], ref.info["size_mm"], turn=turn)
        got = sc.score(rough(shot, fine, **k), ref, readings=0, full=True)
        g = got["grids"]
        true = shot.place(g["page"])
        want, _ = sc.distortion(g["page"], true, g["ok"])
        # point by point, once the constant shift between the two drawings (under 0.05 mm) is taken out
        off = (g["seen"] - true)[g["ok"]] / shot.px
        self.assertLess(np.hypot(*off.mean(0)), 0.05)
        p95 = np.percentile(np.hypot(*(off - off.mean(0)).T), 95)
        print(f"{name} {shape:8s} hom " + " ".join(f"{got['hom'][q]:.2f}/{want['hom'][q]:.2f}" for q in want["hom"])
              + "  sim " + " ".join(f"{got['sim'][q]:.2f}/{want['sim'][q]:.2f}" for q in want["sim"])
              + f"  local30 {got['local30']['mean']:.2f}/{want['local30']['mean']:.2f}"
              + f"  bend {got['bend']['typical']:.2f}/{want['bend']['typical']:.2f}"
              + f"  point p95 {p95:.3f}  matched {got['matched']:.3f}  missing {got['missing']['all']:.4f}")
        for fit in ("hom", "sim"):
            for q, tol in (("mean", MEAN), ("p95", P95), ("worst", WORST)):
                self.assertAlmostEqual(got[fit][q], want[fit][q], delta=tol, msg=f"{name} {shape} {fit} {q}")
        self.assertAlmostEqual(got["local30"]["mean"], want["local30"]["mean"], delta=MEAN)
        self.assertAlmostEqual(got["bend"]["typical"], want["bend"]["typical"], delta=MEAN)
        self.assertLess(p95, POINT)
        self.assertGreater(got["matched"], 0.97)
        self.assertLess(got["missing"]["all"], 0.005)
        return got, want

    def test_an_unbent_page_scores_near_zero(self):
        for name, turn in (("R02", 0), ("R04", 91), ("R06", 180), ("R07", -2), ("R08", 270)):
            with self.subTest(page=name):
                got, _ = self.compare(name, "flat", turn)
                self.assertLess(got["hom"]["mean"], 0.03)
                self.assertLess(got["hom"]["p95"], 0.06)
                self.assertLess(got["hom"]["worst"], 0.2)
                self.assertLess(got["bend"]["worst"], 0.15)

    def test_a_fold(self):
        for name in ("R02", "R07"):
            with self.subTest(page=name):
                _, want = self.compare(name, "fold")
                self.assertGreater(want["hom"]["p95"], 1)       # the bend is there to be found

    def test_a_curl(self):
        for name in ("R05", "R07"):
            with self.subTest(page=name):
                _, want = self.compare(name, "curl")
                self.assertGreater(want["hom"]["p95"], 1.5)

    def test_a_crumple(self):
        for name in ("R03", "R06", "R07", "R08"):
            with self.subTest(page=name):
                _, want = self.compare(name, "crumple")
                self.assertGreater(want["local30"]["mean"], 0.1)

    def test_soft_and_dark(self):
        self.compare("R04", "crumple", blur=0.18, shade=0.6, noise=7, jpeg=60)

    def test_a_page_without_markers(self):
        """A book's page has none: the print itself must lay the pictures together."""
        ref, fine = page("R05")
        def bare(im, f):
            im = im.copy()
            for x, y, s in ref.info["markers"].values():
                im[int((y - 1) * f):int((y + s + 1) * f), int((x - 1) * f):int((x + s + 1) * f)] = 255
            return im
        shot = kw.Shot(kw.curl, ref.info["size_mm"], turn=88)
        got = sc.score(rough(shot, bare(fine, FINE)), sc.Reference(bare(ref.grey, sc.RES)), readings=0, full=True)
        g = got["grids"]
        want, _ = sc.distortion(g["page"], shot.place(g["page"]), g["ok"])
        for q, tol in (("mean", MEAN), ("p95", P95), ("worst", WORST)):
            self.assertAlmostEqual(got["hom"][q], want["hom"][q], delta=tol)
        self.assertGreater(got["matched"], 0.97)


@unittest.skipIf(MISSING, f"not installed: {MISSING}")
class Ink(unittest.TestCase):
    def test_faint_ink_wiped_out_is_missed_and_black_is_not(self):
        ref, fine = page("R08")
        shot = kw.Shot(kw.crumple, ref.info["size_mm"])
        got = sc.score(rough(shot, np.where(fine > 120, 255, fine).astype(np.uint8)), ref, readings=0)["missing"]
        self.assertGreater(got["faint"], 0.85)
        self.assertLess(got["dark"], 0.05)

    def test_a_blank_patch_is_counted_by_its_size(self):
        ref, fine = page("R02")
        hole = fine.copy()
        hole[100 * FINE:150 * FINE] = 255           # 50 of the 225 mm of text
        shot = kw.Shot(kw.fold, ref.info["size_mm"])
        got = sc.score(rough(shot, hole), ref, readings=0)
        whole = ref.dark > 0.3
        want = whole[100 * sc.RES:150 * sc.RES].sum() / whole.sum()
        self.assertAlmostEqual(got["missing"]["all"], want, delta=0.04)
        self.assertLess(got["matched"], 0.9)

    def test_another_page_is_refused(self):
        ref, fine = page("R02")[0], page("R04")[1]
        with self.assertRaises(sc.CannotScore):
            sc.score(rough(kw.Shot(kw.flat, ref.info["size_mm"]), fine), ref, readings=0)


@unittest.skipIf(MISSING, f"not installed: {MISSING}")
class Files(unittest.TestCase):
    def flatbed(self, path, name, print_scale, dpi=300):
        """What a flatbed would write: the sheet printed small, laid a little askew, on a white lid."""
        ref, fine = page(name)
        w, h = ref.info["size_mm"]
        shot = kw.Shot(lambda p, *_: np.asarray(p, float) * print_scale, (w, h), px_mm=dpi / 25.4, turn=0.8)
        Image.fromarray(shot.photograph(fine, FINE, noise=2)).save(path, dpi=(dpi, dpi))

    def test_a_flatbed_twin_gives_the_print_scale_and_a_folder_is_scored_against_it(self):
        with tempfile.TemporaryDirectory() as d:
            self.flatbed(os.path.join(d, "R06a_flatbed.png"), "R06", 0.954)
            twin = sc.Reference.flatbed(os.path.join(d, "R06a_flatbed.png"))
            self.assertEqual(twin.name, "R06")
            self.assertAlmostEqual(twin.print_scale, 0.954, delta=0.001)
            ref, fine = page("R06")
            small = lambda f: lambda p, w, h: f(np.asarray(p, float) * 0.954, w * 0.954, h * 0.954)     # noqa: E731
            for app, shape in (("flatscan", kw.flat), ("notes", kw.curl)):
                shot = kw.Shot(small(shape), ref.info["size_mm"], turn=1)
                cv2.imwrite(os.path.join(d, f"R06a_curl_{app}_1.jpg"), rough(shot, fine))
            open(os.path.join(d, "holiday.jpg"), "w").close()
            cv2.imwrite(os.path.join(d, "R06a_crumple_flatscan_1.png"), np.full((900, 400), 240, np.uint8))
            rows = {r["file"]: r for r in sc.run_set(d, 0, None, None)}
            json.dumps(list(rows.values()))
            self.assertEqual(len(rows), 4)
            self.assertIn("error", rows["R06a_crumple_flatscan_1.png"])
            self.assertLess(rows["R06a_flatbed.png"]["hom"]["p95"], 0.1)
            flat, bent = rows["R06a_curl_flatscan_1.jpg"], rows["R06a_curl_notes_1.jpg"]
            self.assertLess(flat["hom"]["p95"], 0.1)
            g = sc.score(sc.load(os.path.join(d, "R06a_curl_notes_1.jpg"))[0], twin, readings=0, full=True)["grids"]
            want, _ = sc.distortion(g["page"], shot.place(g["page"] / 0.954), g["ok"])
            self.assertAlmostEqual(bent["hom"]["mean"], want["hom"]["mean"], delta=MEAN)
            self.assertAlmostEqual(bent["hom"]["p95"], want["hom"]["p95"], delta=P95)

    def test_a_pdf_gives_back_the_picture_in_it(self):
        with tempfile.TemporaryDirectory() as d:
            im = Image.fromarray(np.random.default_rng(3).integers(0, 255, (330, 250), np.uint8))
            im.save(os.path.join(d, "a.pdf"), resolution=100)
            self.assertEqual(sc.load(os.path.join(d, "a.pdf"))[0].shape, (330, 250))

    def test_edits(self):
        for a, b, n in (("", "abc", 3), ("abc", "", 3), ("kitten", "sitting", 3), ("same", "same", 0), ("ab", "ba", 2)):
            self.assertEqual(sc.edits(a, b), n)

    def test_character_error_of_given_readings(self):
        lines = ["Total due 41.50", "Paid in full"]
        def read(*said):
            return sc.misread([(w, 90, n) for n, line in enumerate(said) for w in line.split()], lines)
        right = read(*lines)
        self.assertEqual((right["cer"], right["strict"], right["key"]), (0, 0, 100))
        one = read("Total due 41.80", "Paid in full")               # 1 wrong of 27, or of 28 with the space between
        self.assertAlmostEqual(one["cer"], 100 / 27)
        self.assertAlmostEqual(one["strict"], 100 / 28)
        self.assertEqual(one["key"], 0)
        more = read("Total due 41.50", "Paid in full", "abc")       # extra text: only the strict rate minds
        self.assertEqual(more["cer"], 0)
        self.assertAlmostEqual(more["strict"], 400 / 28)
        self.assertGreater(read("Paid in full", "Total due 41.50")["strict"], 50)
        self.assertEqual(read()["strict"], 100)

    @unittest.skipUnless(shutil.which("tesseract"), "Tesseract is not installed")
    def test_reading(self):
        ref, fine = page("R06")
        good = sc.score(rough(kw.Shot(kw.flat, ref.info["size_mm"], turn=180), fine), ref, readings=1)["reading"]
        self.assertLess(good["cer"], 3)
        self.assertGreater(good["key"], 75)              # Tesseract drops a decimal point here and there
        hole = fine.copy()
        hole[60 * FINE:120 * FINE] = 255
        bad = sc.score(rough(kw.Shot(kw.flat, ref.info["size_mm"]), hole), ref, readings=1)["reading"]
        self.assertGreater(bad["cer"], good["cer"] + 10)
        self.assertGreater(bad["strict"], good["strict"] + 15)


@unittest.skipIf(MISSING or not make_pack, "reportlab is not installed")
class Pack(unittest.TestCase):
    def test_the_generator_gives_the_texts_and_layout_kept_here(self):
        with tempfile.TemporaryDirectory() as d:
            make_pack.build(d)
            names = ["layout.json"] + [f"truth/R{n:02d}.txt" for n in range(1, 10)]
            for n in names:
                with open(os.path.join(d, n)) as a, open(os.path.join(HERE, n)) as b:
                    self.assertEqual(a.read(), b.read(), f"{n}: run make_pack.py and commit what it writes")
            self.assertLess(os.path.getsize(os.path.join(d, "reference_pack.pdf")), 1_000_000)
            if reportlab.Version == "5.0.1":        # another version may write the same pages in other bytes
                with open(os.path.join(d, "reference_pack.pdf"), "rb") as a, open(os.path.join(HERE, "reference_pack.pdf"), "rb") as b:
                    self.assertTrue(a.read() == b.read(), "reference_pack.pdf is not what make_pack.py writes")

    def test_the_pdf_holds_the_words_and_markers_the_truth_says(self):
        doc = pypdfium2.PdfDocument(os.path.join(HERE, "reference_pack.pdf"))
        self.assertEqual(len(doc), 9)
        for name, info in sc.layout().items():
            shown = "".join(doc[info["pdf_page"] - 1].get_textpage().get_text_range().split())
            for line in sc.read_score.load_truth(os.path.join(HERE, "truth", name + ".txt"))[0]:
                self.assertIn("".join(line.split()), shown, name)
            self.assertEqual(set(sc.markers(sc.Reference.source(name).grey)), {int(i) for i in info["markers"]}, name)


if __name__ == "__main__":
    unittest.main(verbosity=1)
