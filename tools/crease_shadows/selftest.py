#!/usr/bin/env python3
"""The drawn pages of CreaseShadowTests.swift, made the same way here, run through the
prototype. Checks what the Swift tests check and prints the numbers the Swift test
`testMatchesThePrototype` holds the port to.

  selftest.py

Evaluation only.
"""
import math, sys
import numpy as np
from crease_shadows import even_crease_shadows, LUM

PPM = 150 / 0.0254
MM = 25.4 / 150
W, H = int(120 / MM), int(160 / MM)


def page(paper=(228.0, 228.0, 228.0), ink=0.15, light=lambda x, y: (1.0, 1.0, 1.0), blocks=()):
    """A page 120 x 160 mm at 150 DPI: rows of strokes 2 mm tall every 5 mm, blocks of
    tint over them, a light that multiplies each channel, a little fixed grain."""
    is_ink = np.zeros((H, W), bool)
    widths, gaps = [0.3, 0.5, 0.2, 0.6, 0.4], [0.5, 0.4, 0.8, 0.3, 0.6, 0.9]
    y = 12.0
    while y < 150:
        x, k = 12.0, 0
        while x < 108:
            width, gap = widths[k % 5], gaps[k % 6]
            if k % 7 != 6:
                is_ink[int(y / MM):int((y + 2) / MM), int(x / MM):int((x + width) / MM) + 1] = True
            x += width + gap
            k += 1
        y += 5
    tint = np.ones((H, W, 3))
    in_block = np.zeros((H, W), bool)
    for (x0, y0, x1, y1, k3) in blocks:
        ys, xs = slice(int(y0 / MM), int(y1 / MM)), slice(int(x0 / MM), int(x1 / MM))
        tint[ys, xs] = k3
        in_block[ys, xs] = True
    is_ink &= ~in_block
    img = np.zeros((H, W, 3), np.uint8)
    for py in range(H):
        for px in range(W):
            l = light(px * MM, py * MM)
            n = float((px * 7 + py * 13) % 5) - 2
            for c in range(3):
                k = ink if is_ink[py, px] else tint[py, px, c]
                img[py, px, c] = max(0, min(255, math.floor(paper[c] * k * l[c] + n + 0.5)))
    return img, is_ink


def mean(img, box, keep=None):
    """Mean colour and brightness of the chosen pixels in a box given in millimetres."""
    x0, y0, x1, y1 = box
    ys, xs = slice(int(y0 / MM), int(y1 / MM)), slice(int(x0 / MM), int(x1 / MM))
    px = img[ys, xs].reshape(-1, 3).astype(float)
    if keep is not None:
        px = px[keep[ys, xs].ravel()]
    m = px.mean(axis=0)
    return m, float(m @ LUM)


LEFT, RIGHT = (14, 20, 50, 140), (70, 20, 106, 140)
STEPS = [1.0, 0.875, 0.75, 0.65, 0.55, 0.4, 0.2]


def wedge(y0=100.0):
    return [(12 + 12 * i, y0, 24 + 12 * i, y0 + 14, (s, s, s)) for i, s in enumerate(STEPS)]


def step_levels(img, y0=100.0):
    return [mean(img, (15 + 12 * i, y0 + 3, 21 + 12 * i, y0 + 11))[1] for i in range(len(STEPS))]


def check(name, ok, detail=""):
    print("%-58s %s %s" % (name, "ok  " if ok else "FAIL", detail))
    return ok


def main():
    good = True
    run = lambda img, **o: even_crease_shadows(img, PPM, **o)

    # A soft shadow: the light falls from 1.0 at the left to 0.6 at the right.
    grad = lambda x, y: (1 - 0.4 * x / 120,) * 3
    img, ink = page(light=grad)
    out, r = run(img)
    a, b = mean(out, LEFT, ~ink)[1], mean(out, RIGHT, ~ink)[1]
    a0, b0 = mean(img, LEFT, ~ink)[1], mean(img, RIGHT, ~ink)[1]
    good &= check("soft shadow is evened", r["applied"] and abs(a / b - 1) < 0.03 and abs(a - 240) < 6
                  and r["colourCorrected"] and r["followedShare"] > 0.95 and a0 / b0 > 1.2
                  and r["spreadAfterPercent"] < r["spreadBeforePercent"] / 3,
                  "paper %.1f / %.1f (was %.1f / %.1f); followed %.3f; spread %.2f%% -> %.2f%%" % (
                      a, b, a0, b0, r["followedShare"], r["spreadBeforePercent"], r["spreadAfterPercent"]))
    proto = dict(gradLeft=a, gradRight=b, gradInkLeft=mean(out, LEFT, ink)[1])

    # Grey steps on an evenly lit page keep their tone and their order.
    img, ink = page(blocks=wedge())
    out, r = run(img)
    s0, s1 = step_levels(img), step_levels(out)
    rel0, rel1 = [v / s0[0] for v in s0], [v / s1[0] for v in s1]
    good &= check("grey steps keep their tone, flat light",
                  all(abs(x - y) < 0.02 for x, y in zip(rel0, rel1)) and all(np.diff(s1) < -10),
                  " ".join("%.0f" % v for v in s1) + "  (was " + " ".join("%.0f" % v for v in s0) + ")")
    proto["steps"] = s1

    # The same under the soft shadow: each step keeps its share of the paper beside it.
    img, ink = page(light=grad, blocks=wedge())
    out, r = run(img)
    s0, s1 = step_levels(img), step_levels(out)
    paper_at = [mean(out, (15 + 12 * i, 93, 21 + 12 * i, 95), ~ink)[1] for i in range(len(STEPS))]
    share = [v / p for v, p in zip(s1, paper_at)]
    good &= check("grey steps keep their tone under a soft shadow",
                  all(abs(x - y) < 0.04 for x, y in zip(share, STEPS)) and all(np.diff(s1) < -8),
                  " ".join("%.3f" % v for v in share))
    proto["shadedSteps"] = s1

    # A pale grey block with a hard edge (80% of the paper) is not whitened.
    img, ink = page(blocks=[(40, 60, 90, 95, (0.8, 0.8, 0.8))])
    out, r = run(img)
    blk, pap = mean(out, (45, 65, 85, 90))[1], mean(out, (14, 20, 34, 140), ~ink)[1]
    good &= check("pale grey block keeps its tone", abs(blk / pap - 0.8) < 0.02, "%.3f of the paper" % (blk / pap))
    proto["block"] = blk

    # A pale yellow box keeps its colour.
    img, ink = page(blocks=[(40, 60, 90, 95, (1.0, 1.0, 0.7))])
    out, r = run(img)
    m, _ = mean(out, (45, 65, 85, 90))
    good &= check("pale yellow box keeps its colour", abs(m[2] / m[0] - 0.7) < 0.02, "blue/red %.3f" % (m[2] / m[0]))

    # Faint print (88% of the paper), half the page in a hard-edged shadow.
    half = lambda x, y: (0.6,) * 3 if x > 60 else (1.0,) * 3
    img, ink = page(ink=0.88, light=half)
    out, r = run(img)
    def contrast(im, box):
        p, i = mean(im, box, ~ink)[1], mean(im, box, ink)[1]
        return i / p, p - i
    for nm, box in (("lit", LEFT), ("shaded", RIGHT)):
        (q0, d0), (q1, d1) = contrast(img, box), contrast(out, box)
        good &= check("faint print keeps its depth, %s half" % nm, abs(q1 - q0) < 0.015 and d1 > d0 * 0.97,
                      "share %.3f -> %.3f, levels %.1f -> %.1f" % (q0, q1, d0, d1))
    proto["halfLeft"], proto["halfRight"] = mean(out, LEFT, ~ink)[1], mean(out, RIGHT, ~ink)[1]
    good &= check("a shadow with a hard edge is left", abs(proto["halfRight"] / proto["halfLeft"] - 0.6) < 0.03,
                  "%.3f of the lit half" % (proto["halfRight"] / proto["halfLeft"]))

    # The same faint print under the soft shadow: more grey levels apart where it was dark.
    img, ink = page(ink=0.88, light=grad)
    out, r = run(img)
    (q0, d0), (q1, d1) = contrast(img, RIGHT), contrast(out, RIGHT)
    good &= check("faint print under a soft shadow", abs(q1 - q0) < 0.015 and d1 > d0 * 1.2,
                  "share %.3f -> %.3f, levels %.1f -> %.1f" % (q0, q1, d0, d1))

    # Paper burnt out to white inside the page, and white painted round it.
    img, ink = page(light=grad)
    img[int(60 / MM):int(80 / MM), int(30 / MM):int(50 / MM)] = 255
    img[:, :12] = 255
    out, r = run(img)
    burnt = mean(out, (33, 63, 47, 77))[1]
    pr = mean(out, RIGHT, ~ink)[1]
    good &= check("burnt-out paper comes to paper white; surround untouched",
                  r["applied"] and (out[:, :12] == 255).all() and 232 <= burnt <= 255 and abs(pr - 240) < 6,
                  "burnt patch %.1f, paper at the right %.1f" % (burnt, pr))
    proto["burnt"] = burnt

    # Coloured paper keeps its colour.
    img, ink = page(paper=(225.0, 200.0, 140.0), light=grad)
    out, r = run(img)
    m, la = mean(out, LEFT, ~ink)
    lb = mean(out, RIGHT, ~ink)[1]
    good &= check("coloured paper keeps its colour", r["applied"] and not r["colourCorrected"] and r["reason"]
                  and abs(m[2] / m[0] - 140 / 225) < 0.03 and abs(la / lb - 1) < 0.04,
                  "blue/red %.3f, left/right %.3f" % (m[2] / m[0], la / lb))

    # A warm cast in the shade: the paper comes out neutral.
    warm = lambda x, y: (1 - 0.25 * x / 120, 1 - 0.32 * x / 120, 1 - 0.45 * x / 120)
    img, ink = page(light=warm)
    out, r = run(img)
    m, lw = mean(out, RIGHT, ~ink)
    good &= check("warm shade comes out neutral", r["colourCorrected"] and abs(m[2] / m[0] - 1) < 0.03 and abs(lw - 240) < 6,
                  "blue/red %.3f, level %.1f" % (m[2] / m[0], lw))
    proto["warmRight"] = [float(v) for v in m]

    # A page printed all over: squares of dark grey and of red, no paper.
    img = np.zeros((400, 400, 3), np.uint8)
    for y in range(400):
        for x in range(400):
            v = 30 + (x * 7 + y * 13) % 20
            img[y, x] = (v, v, v) if ((x // 40) + (y // 40)) % 2 == 0 else (200, 40, 40)
    out, r = run(img)
    good &= check("page printed all over keeps its dark blocks",
                  (r["applied"] or (out == img).all()) and out[20, 20, 0] < 120 and out[20, 60, 0] > 2 * int(out[20, 60, 1]),
                  "applied %s, dark block %d, red %s" % (r["applied"], out[20, 20, 0], out[20, 60].tolist()))

    print("\nFor CreaseShadowTests.testMatchesThePrototype:")
    for k, v in proto.items():
        print("  %s: %s" % (k, ", ".join("%.2f" % x for x in (v if isinstance(v, list) else [v]))))
    return 0 if good else 1


if __name__ == "__main__":
    sys.exit(main())
