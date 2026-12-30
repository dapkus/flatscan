#!/usr/bin/env python3
"""Makes the reference pack: nine US Letter pages whose text and every mark are known.

  python3 tools/reference_set/make_pack.py [--out DIR]      (default: this folder)

Needs reportlab, numpy and opencv-python (4.7+). Writes
  reference_pack.pdf    the pages to print (docs/REFERENCE_SET.md says how)
  truth/R01.txt ...     the text of each page, in the form tools/read_score.py reads:
                        one line per printed line, a blank line between paragraphs, a
                        table row as one paragraph whose first cell is marked `| `
  layout.json           each page's size, markers, scale bar and grid dots, in mm from
                        its top left corner

The same run always writes the same text and layout; the numbers come from SEED. Everything
is public domain (the US Constitution, Moby-Dick) or invented. The passages were typed for this
pack and not checked against an edition: the truth is what is printed here.

Sheets A to D (docs/target/v2) stay as they are. What these pages add is in README.md.
"""
import argparse, json, os, random

import cv2
import reportlab
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont
from reportlab.pdfgen import canvas

HERE = os.path.dirname(os.path.abspath(__file__))
SEED = 20261230
VERSION = 1
PW, PH = 215.9, 279.4                   # US Letter, mm
PT = 72 / 25.4                          # points per mm
MARK, INSET = 9.0, 10.0                 # corner markers: side, and distance from the paper's edge
FIRST_ID = 500                          # page n's corners are FIRST_ID + 4n .. +3 (sheets A to C use 0..236, 900..903)
FIRST_GRID_ID = 600
STRIP_W, STRIP_H = 80.0, 240.0          # the receipt, once cut out
TITLES = {1: "body text, 11 pt", 2: "body text, 9 pt", 3: "body text, 7 pt", 4: "form with small print",
          5: "two columns", 6: "receipt", 7: "dot grid", 8: "faint ink and fine lines", 9: "book pages"}


class Page:
    """One page to print, or one strip of it: marks in mm from its top left corner."""

    def __init__(self, c, number, w=PW, h=PH, at=(0.0, 0.0), mark=MARK, inset=INSET):
        self.c, self.n, self.w, self.h, self.at = c, number, w, h, at
        self.paras = []
        self.info = {"title": TITLES[number], "pdf_page": number, "size_mm": [w, h], "at_mm": list(at),
                     "markers": {}}
        for k, (x, y) in enumerate(((inset, inset), (w - inset - mark, inset),
                                    (w - inset - mark, h - inset - mark), (inset, h - inset - mark))):
            self.marker(FIRST_ID + 4 * number + k, x, y, mark)

    def xy(self, x, y):
        return (x + self.at[0]) * PT, (PH - y - self.at[1]) * PT

    def marker(self, i, x, y, side):
        d = cv2.aruco.getPredefinedDictionary(cv2.aruco.DICT_4X4_1000)
        bits = cv2.aruco.generateImageMarker(d, i, 6)
        m = side / 6
        for r in range(6):
            col = 0
            while col < 6:                          # one rectangle per run of black, so no seams show within it
                end = col
                while end < 6 and bits[r, end] == 0:
                    end += 1
                if end > col:
                    self.box(x + col * m, y + r * m, (end - col) * m, m, fill=0)
                col = end + 1
        self.info["markers"][str(i)] = [round(x, 3), round(y, 3), side]

    def box(self, x, y, w, h, fill=None, line=0.2, grey=0.0):
        px, py = self.xy(x, y + h)
        if fill is not None:
            self.c.setFillGray(fill)
            self.c.rect(px, py, w * PT, h * PT, stroke=0, fill=1)
        else:
            self.c.setStrokeGray(grey)
            self.c.setLineWidth(line * PT)
            self.c.rect(px, py, w * PT, h * PT, stroke=1, fill=0)

    def line(self, x0, y0, x1, y1, width=0.2, grey=0.0):
        self.c.setStrokeGray(grey)
        self.c.setLineWidth(width * PT)
        self.c.line(*self.xy(x0, y0), *self.xy(x1, y1))

    def put(self, x, y, s, size, bold=False, grey=0.0, right=False):
        """Text on the baseline y. Draws only; `say` is what enters the truth."""
        self.c.setFillGray(grey)
        self.c.setFont("VeraBd" if bold else "Vera", size)
        (self.c.drawRightString if right else self.c.drawString)(*self.xy(x, y), s)

    def say(self, lines, row=False):
        self.paras.append((row, list(lines)))

    def text(self, x, y, s, size, **k):
        self.put(x, y, s, size, **k)
        self.say([s])

    def paragraph(self, x, y, width, s, size, lead=1.38, grey=0.0, bottom=1e9):
        """Set ragged right. Returns (the next baseline, the words that did not fit above `bottom`)."""
        lines, cur, words = [], "", s.split()
        used = 0
        step = size * lead / PT
        for i, w in enumerate(words + [None]):
            t = f"{cur} {w}".strip() if w else None
            if t and pdfmetrics.stringWidth(t, "Vera", size) <= width * PT:
                cur = t
                continue
            if y > bottom:
                break
            self.put(x, y, cur, size, grey=grey)
            lines.append(cur)
            used += len(cur.split())
            y += step
            cur = w
        if lines:
            self.say(lines)
        return y, " ".join(words[used:])

    def bar(self, x, y, length):
        self.line(x, y, x + length, y, 0.3)
        for i in range(int(length // 10) + 1):
            t = 2.4 if i % 5 == 0 else 1.4
            self.line(x + i * 10, y - t, x + i * 10, y, 0.2)
        self.info["bar_mm"] = [x, y, length]
        self.text(x, y + 3.2, f"{length:.0f} mm between the end ticks", 6)

    def heading(self):
        self.text(INSET + MARK + 4, 15.5, f"R{self.n:02d}  {TITLES[self.n]}", 9, bold=True)

    def close(self):
        """The foot's bar. Drawn last, so that the truth runs from top to bottom."""
        self.bar(33, 264, 150)

    def truth(self):
        return "\n\n".join("\n".join(("| " if row and i == 0 else "") + s for i, s in enumerate(lines))
                           for row, lines in self.paras) + "\n"


def passages(name):
    with open(os.path.join(HERE, "texts", name + ".txt"), encoding="ascii") as f:
        return [p.replace("\n", " ") for p in f.read().strip().split("\n\n")]


def fill(p, paras, columns, top, bottom, size):
    """Sets paragraphs into columns of (x, width), carrying on in the next. Returns what was left over."""
    left = list(paras)
    for x, width in columns:
        y = top
        while left and y <= bottom:
            y, rest = p.paragraph(x, y, width, left[0], size, bottom=bottom)
            y += size * 0.55 / PT
            if rest:
                left[0] = rest
                break
            left.pop(0)
    return left


def body(p, paras, size):
    p.heading()
    fill(p, paras, [(18, 180)], 28, 252, size)
    p.close()


def form(p, rng):
    p.heading()
    p.text(18, 30, "STATEMENT OF SUPPLIES", 14, bold=True)
    fields = [("Account", f"{rng.randint(1000, 9999)}-{rng.randint(1000, 9999)}-{rng.randint(10, 99)}"),
              ("Statement date", "2026-11-30"), ("Depot", "Harrow Mill, Bay 14"),
              ("Order number", f"HM-{rng.randint(100000, 999999)}"), ("Terms", "Net 45 days"),
              ("Reference", f"{rng.randint(100, 999)}/{rng.randint(10, 99)}/B")]
    for i, (k, v) in enumerate(fields):
        x, y = 18 + 91 * (i % 2), 36 + 13 * (i // 2)
        p.box(x, y, 88, 11)
        p.put(x + 1.5, y + 3.4, k, 6)
        p.put(x + 1.5, y + 8.8, v, 10)
        p.say([k])
        p.say([v])
    xs = (18, 40, 66, 124, 144, 170, 197)           # column edges
    heads = ("Item", "Date", "Description", "Qty", "Unit price", "Amount")
    things = ["Copper wire, 2 mm", "Oak board, planed", "Lamp glass, clear", "Brass hinge, pair", "Linseed oil, 1 L",
              "Canvas, unbleached", "Steel nails, 40 mm", "Chalk line, blue", "Slate tile, grey", "Hemp rope, 10 m",
              "Wax, yellow, 500 g", "Felt pad, square", "Iron bracket, L", "Glue, bone, 1 kg", "Sand paper, 120",
              "Cork sheet, 3 mm"]
    top, step = 80, 6.6
    p.line(xs[0], top - 4.6, xs[-1], top - 4.6, 0.4)

    def row(y, cells, bold=False):
        for i, s in enumerate(cells):
            if i >= 3:
                p.put(xs[i + 1] - 1.5, y, s, 8, bold=bold, right=True)
            else:
                p.put(xs[i] + 1.5, y, s, 8, bold=bold)
        p.say([s for s in cells if s], row=True)
        p.line(xs[0], y + 2, xs[-1], y + 2, 0.15)

    row(top, heads, bold=True)
    total = 0
    y = top
    for i, thing in enumerate(things):
        y += step
        n, cents = rng.randint(2, 96), rng.randint(35, 8999)
        total += n * cents
        row(y, (f"{rng.randint(10000, 99999)}", f"2026-{rng.randint(9, 11):02d}-{rng.randint(1, 28):02d}", thing, str(n),
                f"{cents / 100:.2f}", f"{n * cents / 100:,.2f}"))
    for x in xs:
        p.line(x, top - 4.6, x, y + 2, 0.15)
    y += 8
    p.put(xs[4], y, "Total due", 10, bold=True)
    p.put(xs[-1] - 1.5, y, f"{total / 100:,.2f}", 10, bold=True, right=True)
    p.say(["Total due", f"{total / 100:,.2f}"], row=True)
    small = ("Amounts are stated in the currency of the order. Goods remain the property of the depot until paid for in full. "
             "Claims for short or damaged goods must reach the depot within 14 days of delivery and must quote the item number. "
             "A charge of 1.25 per cent a month is made on sums outstanding after 45 days. Returned goods are credited at 85 per "
             "cent of the price charged, less carriage, and only where the seal is unbroken. No agent of the depot has power to "
             "vary these terms.")
    y, _ = p.paragraph(18, y + 9, 180, small, 6)
    more = ("Weights and measures are nominal. The depot may supply a like article of equal quality where the article ordered is "
            "not in stock. Notices under these terms are to be sent in writing to Bay 14 and take effect on the third working "
            "day after posting. If any term is held to be void the others stand.")
    p.paragraph(18, y + 1.5, 180, more, 6)
    p.close()


def two_columns(p, paras):
    p.heading()
    p.text(18, 29, "LOOMINGS", 14, bold=True)
    fill(p, paras, [(18, 86), (112, 86)], 38, 252, 9)
    p.line(108, 35, 108, 252, 0.15, 0.5)
    p.close()


def receipt(p, rng):
    w = p.w
    p.put(w / 2 - 16, 9, "R06  receipt", 8, bold=True)
    p.say(["R06  receipt"])
    y = 20
    for s, size in (("CORNER GOODS", 13), ("14 Example Row, Testford", 8), (f"Till 3   Sale {rng.randint(10000, 99999)}", 8),
                    ("2026-12-05   16:42", 8)):
        p.put((w - pdfmetrics.stringWidth(s, "Vera", size) / PT) / 2, y, s, size)
        p.say([s])
        y += 5.6
    p.line(5, y - 2, w - 5, y - 2, 0.25)
    y += 3
    goods = ["Rye bread 800 g", "Oat milk 1 L", "Plum jam", "Eggs, 12", "Butter, salted", "Leeks, bunch", "Green tea, 40",
             "Dish soap", "Rice, long 1 kg", "Olives, jar", "Apples, loose", "Pepper, whole", "Matches, 3 pk", "Candles, 6",
             "Soda water", "Yeast, dried", "Lentils, red", "Cocoa 250 g", "Paper towels", "Honey, clear", "Mustard",
             "Walnuts 200 g"]
    total = 0
    for g in goods:
        cents = rng.randint(65, 1499)
        total += cents
        p.put(6, y, g, 9)
        p.put(w - 6, y, f"{cents / 100:.2f}", 9, right=True)
        p.say([g, f"{cents / 100:.2f}"], row=True)
        y += 6
    p.line(5, y - 3, w - 5, y - 3, 0.25)
    y += 2.5
    tax = round(total * 0.0625)
    for k, v, size in (("Subtotal", total, 9), ("Tax 6.25%", tax, 9), ("TOTAL", total + tax, 12)):
        p.put(6, y, k, size, bold=size > 9)
        p.put(w - 6, y, f"{v / 100:.2f}", size, bold=size > 9, right=True)
        p.say([k, f"{v / 100:.2f}"], row=True)
        y += 6.5
    p.text(6, y, f"Card ending {rng.randint(1000, 9999)}   Auth {rng.randint(100000, 999999)}", 7)
    p.text(6, y + 5, "Returns within 30 days with this slip.", 7, grey=0.45)
    p.bar(15, p.h - 8, 50)


def grid(p):
    p.heading()
    dots, r = [], 0.6
    for j in range(45):
        for i in range(37):
            x, y = 17.95 + 5 * i, 26 + 5 * j
            if i % 6 == 3 and j % 6 == 4:           # an anchor in place of the dot: it says which dot is which
                p.marker(FIRST_GRID_ID + (j // 6) * 6 + i // 6, x - 3, y - 3, 6)
            else:
                p.c.setFillGray(0)
                p.c.circle(*p.xy(x, y), r * PT, stroke=0, fill=1)
                dots.append([i, j])
    p.info["grid"] = {"origin_mm": [17.95, 26], "pitch_mm": 5, "columns": 37, "rows": 45, "dot_mm": 2 * r}
    p.close()


def faint(p, rng):
    p.heading()
    nouns = "ledger harbor window garden engine letter bridge candle market orchard kettle mirror".split()
    verbs = "holds keeps marks turns shows meets carries follows".split()
    adjs = "quiet narrow early plain heavy bright distant broken level northern".split()

    def sentence():
        return (f"The {rng.choice(adjs)} {rng.choice(nouns)} {rng.choice(verbs)} the {rng.choice(adjs)} {rng.choice(nouns)} "
                f"{rng.randint(100, 999)}.")
    p.text(18, 27, "Left: black. Right: the same size, printed ever fainter.", 8)
    y = 35
    for ink in (60, 45, 35, 25, 18, 12):            # per cent black
        p.text(18, y, f"{ink} % ink", 7, bold=True)
        for x, grey in ((18, 0.0), (109, 1 - ink / 100)):
            p.paragraph(x, y + 5, 87, " ".join(sentence() for _ in range(4)), 9, grey=grey)
        y += 27
    p.text(18, y, "Fine lines, 0.10 to 0.50 mm, at 100, 50 and 25 % ink", 7, bold=True)
    for k, ink in enumerate((100, 50, 25)):
        x0 = 18 + 61 * k
        for j, width in enumerate((0.10, 0.15, 0.20, 0.30, 0.50)):
            p.box(x0 + 5 * j, y + 4 + 4 * j, 56 - 10 * j, 44 - 8 * j, line=width, grey=1 - ink / 100)
    p.close()


def book(p):
    p.heading()
    p.text(18, 31, "Book pages: how to pick them", 14, bold=True)
    y = 42
    for s in ("Take a printed book you own: a novel or essays, plain text, no pictures. It must have been first published "
              "before 1930, in English, so that its words are free to use and can be found on Project Gutenberg.",
              "Use pages of the author's own text. Leave out a modern introduction, notes or a new translation: "
              "those are someone's property.",
              "Pick three openings (left and right page together): one about 20 pages in, one in the middle, one about "
              "20 pages from the end. The stack of leaves on each side is what curls the paper.",
              "Prefer openings that are all text, with no chapter start.",
              "In notes.txt write the title, the author and the publisher's year, and for each page: the page number, its "
              "first five words and its last five words. The rest is cut from the free text.",
              "Flatbed: press each page flat on the glass, one page at a time. The strip near the spine may still lift. "
              "It is no truth there; the words are.",
              "With the app and the others: the book lies open by itself. Do not hold it down with fingers or a weight.",
              "The free text can differ from your printing in spelling and commas. The Mac session reads the flatbed "
              "picture beside it and mends the text to match the page."):
        y, _ = p.paragraph(18, y, 180, s, 11)
        y += 3.5
    p.close()


def build(out):
    fonts = os.path.join(os.path.dirname(reportlab.__file__), "fonts")
    for name in ("Vera", "VeraBd"):                 # come with reportlab, so the pages are the same on any machine
        pdfmetrics.registerFont(TTFont(name, os.path.join(fonts, name + ".ttf")))
    os.makedirs(os.path.join(out, "truth"), exist_ok=True)
    c = canvas.Canvas(os.path.join(out, "reference_pack.pdf"), pagesize=(PW * PT, PH * PT), invariant=1, pageCompression=1)
    c.setTitle(f"FlatScan reference pack {VERSION}")
    c.setViewerPreference("PrintScaling", "None")
    law, whale = passages("constitution"), passages("mobydick")
    rng = random.Random(SEED)
    pages = []

    def new(n, **k):
        if pages:
            c.showPage()
        pages.append(Page(c, n, **k))
        return pages[-1]

    body(new(1), law, 11)
    body(new(2), law[8:], 9)
    body(new(3), law, 7)
    form(new(4), rng)
    two_columns(new(5), whale)
    strip = dict(w=STRIP_W, h=STRIP_H, mark=6.0, inset=4.0)
    y0 = (PH - STRIP_H) / 2
    state = rng.getstate()
    receipt(new(6, at=(20.0, y0), **strip), rng)
    rng.setstate(state)
    receipt(Page(c, 6, at=(115.9, y0), **strip), rng)               # the second copy, the same
    for x in (20.0, 115.9):
        pages[-1].at = (0.0, 0.0)
        pages[-1].box(x, y0, STRIP_W, STRIP_H, line=0.1, grey=0.6)  # where to cut
        pages[-1].put(x, y0 - 2, "Cut along the line: copy " + ("a" if x < 50 else "b"), 6)
    grid(new(7))
    faint(new(8), rng)
    book(new(9))
    c.save()
    for p in pages:
        with open(os.path.join(out, "truth", f"R{p.n:02d}.txt"), "w", encoding="ascii") as f:
            f.write(p.truth())
    rows = ",\n".join(f'  "R{p.n:02d}": {json.dumps(p.info)}' for p in pages)
    with open(os.path.join(out, "layout.json"), "w") as f:
        f.write('{"version": %d, "paper": "US Letter", "origin": "top left of the page, mm", "pages": {\n%s\n}}\n' % (VERSION, rows))
    return {f"R{p.n:02d}": p for p in pages}


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", default=HERE)
    a = ap.parse_args()
    for name, p in build(a.out).items():
        print(name, TITLES[p.n], f"{len(p.truth())} characters")
    print(os.path.join(a.out, "reference_pack.pdf"), os.path.getsize(os.path.join(a.out, "reference_pack.pdf")), "bytes")
