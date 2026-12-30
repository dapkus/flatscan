#!/usr/bin/env python3
"""sensor_study.py on depth made up here, where the truth is known.

    python3 tools/test_sensor_study.py
"""
import math, os, sys, unittest

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sensor_study as st

K = np.array([[185.0, 0, 128], [0, 185.0, 96], [0, 0, 1]])
N = np.array([.1, -.05, 1]) / np.linalg.norm([.1, -.05, 1])


def tilted(noise=0.0, seed=1):
    v, u = np.mgrid[:192, :256]
    ray = np.stack([(u - 128) / 185, (v - 96) / 185, np.ones(u.shape)], -1)
    Z = 280 * N[2] / (ray @ N)
    return Z + np.random.default_rng(seed).normal(0, noise, Z.shape)


class SensorStudy(unittest.TestCase):
    def test_plane_gives_the_noise_back_and_ignores_an_object(self):
        Z = tilted(.5)
        Z[20:50, 30:70] -= 40
        r = st.heights(Z, K, np.ones(Z.shape, bool))
        v, u = np.mgrid[25:45, 35:65]
        true = 40 * ((u - 128) / 185 * N[0] + (v - 96) / 185 * N[1] + N[2])   # 40 mm along the axis, square to the plane
        self.assertAlmostEqual(np.median(r[25:45, 35:65] - true), 0, delta=.2)   # toward the camera is up
        self.assertAlmostEqual(st.rms_p95(r[80:])[0], .5, delta=.03)

    def test_white_noise_averages_away_and_smooth_noise_does_not(self):
        a, m = np.random.default_rng(2).normal(0, 1, (192, 256)), np.ones((192, 256), bool)
        sd = st.block_sd(a, m)
        self.assertAlmostEqual(sd[4], 1 / 16, delta=.02)
        self.assertLess(st.independent_spacing(sd[0], sd[4], 16, 1.5), 2.2)      # one sample apart
        b = np.repeat(np.repeat(a[:24, :32], 8, 0), 8, 1)                        # one value per 8 x 8 readings
        sd = st.block_sd(b, m)
        self.assertAlmostEqual(st.independent_spacing(sd[0], sd[4], 16, 1.5), 12, delta=1.5)

    def test_a_fold_a_curve_and_a_step_are_measured(self):
        x, y = np.meshgrid(np.arange(-50, 51, 1.5), np.arange(-50, 51, 1.5))
        lean = 3 + .02 * x - .01 * y
        self.assertAlmostEqual(st.fitted("fold", lean + np.abs(x) * np.tan(np.radians(5)), x, y), np.radians(10), delta=.001)
        self.assertAlmostEqual(1 / st.fitted("curve", lean + x * x / 800, x, y), 400, delta=1)
        self.assertAlmostEqual(st.fitted("step", lean + 2 * (x > 0), x, y), 2, places=6)

    def test_smallest_fold_grows_with_noise_and_shrinks_with_arm(self):
        m = np.ones((120, 120), bool)

        def flat(s):
            return [(np.random.default_rng(i).normal(0, s, m.shape), m, 1.5) for i in range(3)]
        small, sheets = st.smallest("fold", flat(.5), 60, 60, 0)
        self.assertEqual(sheets, 3)
        self.assertLess(small, st.smallest("fold", flat(1.0), 60, 60, 0)[0])
        self.assertGreater(small, st.smallest("fold", flat(.5), 120, 60, 0)[0])
        self.assertIsNone(st.smallest("fold", flat(.5)[:2], 60, 60, 0))

    def test_sample_reads_between_pixels(self):
        v, u = np.mgrid[:6, :8]
        y, x = np.array([0, 2.25, 5, 9]), np.array([0, 3.5, 7, -3])
        np.testing.assert_allclose(st.sample(3.0 * v + 2 * u, y, x), [0, 13.75, 29, 15])

    def test_edge_width_of_a_blurred_step(self):
        row = [25 * (1 + math.erf((u - 100) * 1.5 / (5 * math.sqrt(2)))) / 2 for u in range(256)]
        h = np.tile(row, (192, 1))                                               # 25 mm high, blur sigma 5 mm
        p, step, cuts = st.edge_profile(h, np.array([100., 30]), np.array([100., 160]), np.array([1., 0]), 1.5)
        self.assertAlmostEqual(step, 25, delta=.1)
        self.assertEqual(cuts, 60)
        width = st.crossing(st.ESF_MM, p, .9) - st.crossing(st.ESF_MM, p, .1)
        self.assertAlmostEqual(width, 2.563 * 5, delta=.5)
        self.assertAlmostEqual(st.crossing(st.ESF_MM, p, .5), 0, delta=.3)


if __name__ == "__main__":
    unittest.main()
