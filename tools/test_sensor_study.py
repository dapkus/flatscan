"""sensor_study.py on depth made up here, where the truth is known."""
import os, sys

import numpy as np
import pytest

pytest.importorskip("cv2")
pytest.importorskip("scipy")
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sensor_study as st

K = np.array([[185.0, 0, 128], [0, 185.0, 96], [0, 0, 1]])


def tilted(noise=0.0, seed=1):
    v, u = np.mgrid[:192, :256]
    n = np.array([.1, -.05, 1]) / np.linalg.norm([.1, -.05, 1])
    ray = np.stack([(u - 128) / 185, (v - 96) / 185, np.ones(u.shape)], -1)
    Z = 280 * n[2] / (ray @ n)
    return Z + np.random.default_rng(seed).normal(0, noise, Z.shape)


def test_plane_gives_the_noise_back_and_ignores_an_object():
    Z = tilted(.5)
    Z[20:50, 30:70] -= 40
    r = st.heights(Z, K, np.ones(Z.shape, bool))
    n = np.array([.1, -.05, 1]) / np.linalg.norm([.1, -.05, 1])
    v, u = np.mgrid[25:45, 35:65]
    true = 40 * ((u - 128) / 185 * n[0] + (v - 96) / 185 * n[1] + n[2])      # 40 mm along the axis, seen square to the plane
    assert abs(np.median(r[25:45, 35:65] - true)) < .2     # toward the camera is up
    assert abs(st.rms_p95(r[80:])[0] - .5) < .03


def test_white_noise_averages_away_and_smooth_noise_does_not():
    a, m = np.random.default_rng(2).normal(0, 1, (192, 256)), np.ones((192, 256), bool)
    sd = st.block_sd(a, m)
    assert abs(sd[4] - 1 / 16) < .02
    assert st.independent_spacing(sd[0], sd[4], 16, 1.5) < 2.2       # one sample apart
    b = np.repeat(np.repeat(a[:24, :32], 8, 0), 8, 1)                # one value per 8 x 8 readings
    sd = st.block_sd(b, m)
    assert abs(st.independent_spacing(sd[0], sd[4], 16, 1.5) - 12) < 1.5


def test_a_fold_and_a_curve_are_measured():
    x, y = np.meshgrid(np.arange(-50, 51, 1.5), np.arange(-50, 51, 1.5))
    lean = 3 + .02 * x - .01 * y
    assert abs(st.fitted("fold", lean + np.abs(x) * np.tan(np.radians(5)), x, y) - np.radians(10)) < .001
    assert abs(1 / st.fitted("curve", lean + x * x / 800, x, y) - 400) < 1
    assert abs(st.fitted("step", lean + 2 * (x > 0), x, y) - 2) < 1e-6


def test_smallest_fold_grows_with_noise_and_shrinks_with_arm():
    m = np.ones((120, 120), bool)
    f = lambda s: [(np.random.default_rng(i).normal(0, s, m.shape), m, 1.5) for i in range(3)]
    small, _ = st.smallest("fold", f(.5), 60, 60, 0)
    assert small < st.smallest("fold", f(1.0), 60, 60, 0)[0]
    assert small > st.smallest("fold", f(.5), 120, 60, 0)[0]
    assert st.smallest("fold", f(.5)[:2], 60, 60, 0) is None


def test_edge_width_of_a_blurred_step():
    v, u = np.mgrid[:192, :256]
    from scipy.special import erf
    h = 25 * (1 + erf((u - 100) * 1.5 / (5 * np.sqrt(2)))) / 2      # 25 mm high, blur sigma 5 mm
    p, step, cuts = st.edge_profile(h, np.array([100., 30]), np.array([100., 160]), np.array([1., 0]), 1.5)
    assert abs(step - 25) < .1 and cuts == 60
    width = st.crossing(st.ESF_MM, p, .9) - st.crossing(st.ESF_MM, p, .1)
    assert abs(width - 2.563 * 5) < .5
    assert abs(st.crossing(st.ESF_MM, p, .5)) < .3
