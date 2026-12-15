"""FlatScan evaluation target D (v2 family): legibility. One US Letter sheet, greys only.

Blocks: type-size ladders (Helvetica, Courier), faint-ink ladder, text on grey and reversed,
a mock thermal receipt, grey step wedge and ramp, line pairs, a ruled table, a handwriting box.
The PDF writer, header and scale bars follow make_targets.py (sheets A-C).

usage: make_sheetD.py <outdir> [--paper letter|a4] [--handwriting scan.png [--handwriting-text lines.txt]]
Standard library only, unless --handwriting is given (then Pillow reads the picture).
Writes flatscan-target-D-<paper>.pdf, sheetD-text.txt (scored text, one block per section) and
layout-sheetD.json (every block: box in mm, lines with text, size, font, grey, position);
for A4 the two data files carry "-a4" in their names.

The handwriting box is blank unless --handwriting names a 300 dpi greyscale scan of real
writing, which is then printed at true size in the top of the box. Such a scan is a person's
own hand: keep it out of public repositories unless they agree.
"""
import json, os, random, sys, zlib

OUT = sys.argv[1]
os.makedirs(OUT, exist_ok=True)
def _opt(name, default=None):
    return sys.argv[sys.argv.index(name) + 1] if name in sys.argv else default
PAPER = _opt("--paper", "letter").lower()
HANDWRITING, HANDWRITING_TEXT = _opt("--handwriting"), _opt("--handwriting-text")
PW, PH = {"letter": (215.9, 279.4), "a4": (210.0, 297.0)}[PAPER]
PAPER_NAME = {"letter": "US Letter", "a4": "A4"}[PAPER]
SUFFIX = "" if PAPER == "letter" else "-" + PAPER
PT = 72 / 25.4
MM_PER_PT = 25.4 / 72

class Page:
    def __init__(self): self.ops = []; self.images = []
    def image(self, x, y, w, h, path):
        from PIL import Image as _I
        im = _I.open(path).convert("L"); name = f"Im{len(self.images)+1}"
        self.images.append((name, im.size, zlib.compress(im.tobytes(), 9)))
        self.ops.append(f"q {w*PT:.3f} 0 0 {h*PT:.3f} {x*PT:.3f} {(PH-y-h)*PT:.3f} cm /{name} Do Q")
    def rect(self, x, y, w, h, grey=0.0):
        self.ops.append(f"{grey:.3f} g {x*PT:.3f} {(PH-y-h)*PT:.3f} {w*PT:.3f} {h*PT:.3f} re f")
    def box(self, x, y, w, h, width=0.2, grey=0.0):
        self.ops.append(f"{grey:.3f} G {width*PT:.3f} w {x*PT:.3f} {(PH-y-h)*PT:.3f} {w*PT:.3f} {h*PT:.3f} re S")
    def line(self, x0, y0, x1, y1, width=0.2, grey=0.0):
        self.ops.append(f"{grey:.3f} G {width*PT:.3f} w {x0*PT:.3f} {(PH-y0)*PT:.3f} m {x1*PT:.3f} {(PH-y1)*PT:.3f} l S")
    def text(self, x, y, s, size=9, font="F1", grey=0.0):   # y = baseline, mm; grey 0 = black, 1 = white
        s = s.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
        self.ops.append(f"{grey:.3f} g BT /{font} {size} Tf {x*PT:.3f} {(PH-y)*PT:.3f} Td ({s}) Tj ET")

def write_pdf(pages, path):
    objs = []
    def add(b): objs.append(b); return len(objs)
    f1 = add(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
    f2 = add(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>")
    f3 = add(b"<< /Type /Font /Subtype /Type1 /BaseFont /Courier >>")
    pages_id = len(objs) + 1; objs.append(None)
    kids = []
    for p in pages:
        content = zlib.compress("\n".join(p.ops).encode("latin-1"), 9)
        cid = add(b"<< /Length %d /Filter /FlateDecode >>\nstream\n" % len(content) + content + b"\nendstream")
        xo = ""
        for name, (iw, ih), data in p.images:
            iid = add(b"<< /Type /XObject /Subtype /Image /Width %d /Height %d /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /FlateDecode /Length %d >>\nstream\n" % (iw, ih, len(data)) + data + b"\nendstream")
            xo += f"/{name} {iid} 0 R "
        res = f"<< /Font << /F1 {f1} 0 R /F2 {f2} 0 R /F3 {f3} 0 R >> /XObject << {xo}>> >>"
        kids.append(add(f"<< /Type /Page /Parent {pages_id} 0 R /MediaBox [0 0 {PW*PT:.3f} {PH*PT:.3f}] /Resources {res} /Contents {cid} 0 R >>".encode()))
    objs[pages_id-1] = f"<< /Type /Pages /Kids [{' '.join(f'{k} 0 R' for k in kids)}] /Count {len(kids)} >>".encode()
    cat = add(f"<< /Type /Catalog /Pages {pages_id} 0 R /ViewerPreferences << /PrintScaling /None >> >>".encode())
    out, offs = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n"), []
    for i, o in enumerate(objs, 1):
        offs.append(len(out)); out += f"{i} 0 obj\n".encode() + o + b"\nendobj\n"
    x = len(out)
    out += f"xref\n0 {len(objs)+1}\n0000000000 65535 f \n".encode() + b"".join(f"{o:010d} 00000 n \n".encode() for o in offs)
    out += f"trailer\n<< /Size {len(objs)+1} /Root {cat} 0 R >>\nstartxref\n{x}\n%%EOF\n".encode()
    open(path, "wb").write(out)

layout = {"version": 2, "sheet": "D", "page_mm": [PW, PH],
          "origin": "top-left of the page, x right, y down, mm; text y is the baseline",
          "grey": "ink as a fraction of black: 1.0 = black, 0.1 = 10 % black",
          "blocks": []}
FONTNAME = {"F1": "Helvetica", "F2": "Helvetica-Bold", "F3": "Courier"}

def furniture(p):
    p.text(13, 8.5, "FlatScan evaluation target D (v2): legibility - type sizes, faint ink, greys, fine lines", 8, "F2")
    p.text(13, 12.0, f"Print on {PAPER_NAME} at 100 % / Actual size, no scaling, no fit to page. Measure both bars with a ruler.", 6)
    y = PH - 7.0
    p.line(30, y, 180, y, 0.25)
    for i in range(16):
        p.line(30 + 10 * i, y - (1.8 if i % 5 == 0 else 1.0), 30 + 10 * i, y, 0.2)
    p.text(184, y + 0.8, "150 mm", 6)
    x = PW - 5.5
    p.line(x, 40, x, 240, 0.25)
    for i in range(21):
        p.line(x - (1.8 if i % 5 == 0 else 1.0), 40 + 10 * i, x, 40 + 10 * i, 0.2)
    p.text(x - 4.5, 245, "200", 6)
    p.text(x - 4.0, 248, "mm", 6)
    layout["scale_bars"] = {"across_mm": [[30, PH - 7.0], [180, PH - 7.0]], "down_mm": [[PW - 5.5, 40], [PW - 5.5, 240]]}

D = Page(); furniture(D)
labels = []
def label(x, y, s, size=5.5):
    D.text(x, y, s, size, "F2"); labels.append({"text": s, "x": x, "y": y, "size_pt": size})

class Block:
    def __init__(self, bid, kind, scored, measures):
        self.d = {"id": bid, "kind": kind, "scored_by": scored, "measures": measures, "lines": []}
        self.x0 = self.y0 = 1e9; self.x1 = self.y1 = -1e9
        layout["blocks"].append(self.d)
    def grow(self, x, y, w, h):
        self.x0, self.y0 = min(self.x0, x), min(self.y0, y); self.x1, self.y1 = max(self.x1, x + w), max(self.y1, y + h)
        self.d["box_mm"] = [round(self.x0, 2), round(self.y0, 2), round(self.x1 - self.x0, 2), round(self.y1 - self.y0, 2)]
    def text(self, x, y, s, size, font="F1", ink=1.0, on=0.0, page_grey=None):
        """ink and on are fractions of black for the glyphs and the ground under them."""
        D.text(x, y, s, size, font, grey=1.0 - ink)
        cw = 0.6 if font == "F3" else 0.5                     # rough advance, em
        h = size * MM_PER_PT
        self.grow(x, y - h * 0.8, len(s) * cw * h, h * 1.05)
        self.d["lines"].append({"text": s, "size_pt": size, "font": FONTNAME[font], "ink": ink, "ground": on,
                                "x": round(x, 2), "y": round(y, 2)})

# ---------------------------------------------------------------- invented text, different on every line
rng = random.Random(20261214)
FIRST = ["Harlow", "Finch", "Odessa", "Quill", "Marrow", "Tindal", "Voss", "Brandt", "Keswick", "Ludlow", "Penrose", "Wexley",
         "Ashby", "Corwin", "Dunmore", "Elgin", "Farrow", "Galt", "Hume", "Ivers", "Jarrow", "Kemble", "Lorne", "Mabry"]
NOUN = ["invoice", "parcel", "ledger", "voucher", "permit", "meter", "policy", "ticket", "order", "claim", "batch", "folio",
        "account", "deposit", "refund", "notice", "receipt", "balance", "transfer", "rebate"]
VERB = ["due", "paid", "sent", "held", "filed", "issued", "closed", "posted", "renewed", "voided", "logged", "cleared"]
MON = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
used = set()
def pick(pool):
    c = [w for w in pool if w not in used] or pool
    w = rng.choice(c); used.add(w); return w
def money(): return f"${rng.randint(1, 9)},{rng.randint(0, 999):03d}.{rng.randint(0, 99):02d}" if rng.random() < 0.5 else f"${rng.randint(10, 999)}.{rng.randint(0, 99):02d}"
def date(): return f"{rng.randint(1, 12):02d}/{rng.randint(1, 28):02d}/{rng.randint(2024, 2029)}"
def date2(): return f"{rng.randint(1, 28)} {rng.choice(MON)} {rng.randint(2024, 2029)}"
def code(): return f"{rng.choice('ABCDEFGHJKLMNPQRSTUVWXYZ')}{rng.choice('ABCDEFGHJKLMNPQRSTUVWXYZ')}-{rng.randint(1000, 99999)}"
def sentence(maxlen):
    forms = [lambda: f"{pick(NOUN).capitalize()} {rng.randint(10000, 99999)} {pick(VERB)} {date()}: {money()} to {pick(FIRST)}",
             lambda: f"{pick(FIRST)} {pick(VERB)} {pick(NOUN)} {code()} on {date2()} for {money()}",
             lambda: f"Ref {code()}: {pick(NOUN)} of {money()} {pick(VERB)} {date()} by {pick(FIRST)}"]
    if maxlen < 42:
        forms = [lambda: f"{pick(NOUN).capitalize()} {code()} {pick(VERB)} {date()}",
                 lambda: f"{pick(FIRST)} {pick(VERB)} {money()} on {date2()}",
                 lambda: f"{pick(NOUN).capitalize()} {rng.randint(10000, 99999)}: {money()} {pick(VERB)}"]
    for _ in range(200):
        s = rng.choice(forms)()
        if len(s) <= maxlen: return s
    return s[:maxlen]

LX = 13.0                         # left column 13..125, right column 132..200
SIZES = [12, 10, 9, 8, 7, 6, 5, 4]

# 1a, 1b: type-size ladders
def ladder(bid, font, y, maxlen, title):
    b = Block(bid, "type-size ladder", "ocr", "smallest type that still reads; resolution and sharpness")
    label(LX, y, title); y += 1.2
    for s in SIZES:
        y += max(2.7, s * MM_PER_PT * 1.3)
        b.text(LX + 7, y, sentence(maxlen), s, font)
        D.text(LX, y, f"{s} pt", 5, "F2")
    b.d["sizes_pt"] = SIZES
    return y
y = ladder("size-helvetica", "F1", 18.5, 46, "1a  TYPE SIZES, HELVETICA")
y = ladder("size-courier", "F3", y + 5.0, 38, "1b  TYPE SIZES, COURIER")

# 2: faint ink
y += 5.0; label(LX, y, "2  FAINT INK, 9 pt (percent of black)"); y += 1.2
b = Block("faint-ink", "faint-ink ladder", "ocr", "faintest print that survives shadow and light correction")
INKS = [1.00, 0.70, 0.50, 0.35, 0.25, 0.15, 0.10]
for ink in INKS:
    y += 4.4
    b.text(LX + 7, y, sentence(58), 9, "F1", ink=ink)
    D.text(LX, y, f"{int(round(ink * 100))}%", 5, "F2")
b.d["inks"] = INKS

# 4: text on grey, reversed text
y += 5.0; label(LX, y, "4  TEXT ON GREY, AND REVERSED, 9 pt"); y += 1.5
b = Block("on-grey", "text on a grey ground", "ocr", "text that sits on a tint or is printed white on black")
for ground, ink, note in [(0.20, 1.0, "20%"), (0.40, 1.0, "40%"), (1.00, 0.0, "rev")]:
    D.rect(LX + 6, y, 106, 6.2, grey=1.0 - ground); b.grow(LX + 6, y, 106, 6.2)
    b.text(LX + 8, y + 4.3, sentence(56), 9, "F1", ink=ink, on=ground)
    D.text(LX, y + 4.3, note, 5, "F2")
    y += 7.4
left_end = y

# 5: mock thermal receipt, right column
RX, RW = 132.0, 68.0
label(RX, 18.5, "5  RECEIPT, COURIER 7.5 pt, 60 % INK")
b = Block("receipt", "mock thermal receipt", "ocr", "receipt-style print: narrow column, faint ink, prices and totals")
D.box(RX, 20.0, RW, 92.0, 0.15, grey=0.6); b.grow(RX, 20.0, RW, 92.0)
ITEMS = [("OAT MILK 1L", 3.49), ("RYE LOAF", 4.25), ("BUTTER UNSALTED 250G", 5.10), ("EGGS LARGE DOZ", 4.79), ("TOMATO VINE KG", 2.86),
         ("COFFEE BEANS 340G", 11.99), ("DISH SOAP", 3.15), ("PAPER TOWEL 6PK", 8.40), ("APPLES GALA KG", 3.62), ("BLACK TEA 40CT", 6.05)]
sub = round(sum(p for _, p in ITEMS), 2); tax = round(sub * 0.0725, 2); tot = round(sub + tax, 2)
W = 36
def lr(a, c): return a + " " * max(1, W - len(a) - len(c)) + c
rows = ["PINEBROOK MARKET #0417".center(W).rstrip(), "2290 Alder Street, Riverton OR".center(W).rstrip(), "Tel (555) 013-7742".center(W).rstrip(), "",
        lr("Date 11/09/2026", "Time 17:42:08"), lr("Cashier 12 Dana", "Reg 03"), "-" * W]
rows += [lr(f"{i+1:02d} {n}", f"{p:.2f}") for i, (n, p) in enumerate(ITEMS)]
rows += ["-" * W, lr("SUBTOTAL", f"{sub:.2f}"), lr("TAX 7.25%", f"{tax:.2f}"), lr("TOTAL", f"${tot:.2f}"), lr("VISA ****4471", f"{tot:.2f}"), "",
         "Ref 8841-2096-5530-7718-0362", "Auth 05B7K2   Seq 000419", "Thank you. Keep this receipt."]
ry = 21.5
for r in rows:
    ry += 3.25
    if r: b.text(RX + 3.0, ry, r, 7.5, "F3", ink=0.6)
b.d["note"] = "Invented shop and data. Leading spaces of centred lines are not part of the scored text."
b.d["lines"] = [dict(l, text=l["text"].strip()) for l in b.d["lines"]]

# 6a: line pairs, right column under the receipt
label(RX, 117.5, "6a  LINE PAIRS (bar = gap, mm)")
b = Block("line-pairs", "line pairs", "eye", "finest detail kept apart: count the bars in each group")
groups = []
for i, w in enumerate([0.50, 0.35, 0.25, 0.18]):
    gx = RX + 2 + i * 17.0
    for k in range(5):                                         # vertical bars
        D.rect(gx + 2 * w * k, 120.0, w, 9.0)
    for k in range(5):                                         # horizontal bars
        D.rect(gx, 131.5 + 2 * w * k, 9.0, w)
    D.text(gx, 139.8, f"{w:.2f}", 5, "F2")
    groups.append({"bar_mm": w, "bars": 5, "vertical_at": [gx, 120.0], "horizontal_at": [gx, 131.5], "length_mm": 9.0})
    b.grow(gx, 120.0, 9.0, 17.0)
b.d["groups"] = groups

# 3: grey step wedge and ramp, full width
wy = max(left_end, 142.0) + 5.5
label(LX, wy, "3  GREY STEPS 0-100 % BLACK, AND A RAMP"); wy += 1.5
b = Block("wedge", "grey step wedge", "measure", "tone kept without clipping: all 11 steps stay distinct and in order")
steps = []
for i in range(11):
    g = i / 10
    D.rect(LX + i * 15.0, wy, 15.0, 15.0, grey=1.0 - g)
    steps.append({"ink": g, "box_mm": [LX + i * 15.0, wy, 15.0, 15.0]})
    D.text(LX + i * 15.0 + 5.2, wy + 18.0, f"{i*10}", 5, "F2")
D.box(LX, wy, 165.0, 15.0, 0.15); b.grow(LX, wy, 165.0, 15.0); b.d["steps"] = steps
ry0 = wy + 20.0
b2 = Block("ramp", "grey ramp", "measure", "smooth tone: no banding or flat ends after processing")
N = 110
for i in range(N):
    D.rect(LX + i * 165.0 / N, ry0, 165.0 / N + 0.05, 6.0, grey=1.0 - i / (N - 1))
D.box(LX, ry0, 165.0, 6.0, 0.15); b2.grow(LX, ry0, 165.0, 6.0); b2.d["steps"] = N; b2.d["ink_from_to"] = [0.0, 1.0]

# 6b: ruled table, left
ty = ry0 + 11.0
label(LX, ty, "6b  TABLE, 0.15 mm RULES, 7 pt"); ty += 1.5
b = Block("table", "ruled table", "ocr", "numbers in cells with thin rules; rules must not be read as characters or erase digits")
COLS = [("Item", 26), ("Qty", 14), ("Unit", 20), ("Amount", 22), ("Code", 20)]
TW = sum(w for _, w in COLS); RH = 5.0; NR = 7
for r in range(NR + 2): D.line(LX, ty + r * RH, LX + TW, ty + r * RH, 0.15)
cx = LX
for name, w in COLS: D.line(cx, ty, cx, ty + (NR + 1) * RH, 0.15); cx += w
D.line(cx, ty, cx, ty + (NR + 1) * RH, 0.15); b.grow(LX, ty, TW, (NR + 1) * RH)
cells = []
for r in range(NR + 1):
    cx = LX; row = []
    for name, w in COLS:
        if r == 0: s = name
        elif name == "Item": s = pick(FIRST)
        elif name == "Qty": s = str(rng.randint(1, 480))
        elif name == "Unit": s = f"{rng.randint(1, 99)}.{rng.randint(0, 99):02d}"
        elif name == "Amount": s = f"{rng.randint(100, 9999)}.{rng.randint(0, 99):02d}"
        else: s = code()
        b.text(cx + 1.2, ty + r * RH + 3.6, s, 7, "F2" if r == 0 else "F1"); row.append(s); cx += w
    cells.append(row)
b.d["cells"] = cells; b.d["rule_mm"] = 0.15

# 7: handwriting box, right. Blank, or with a scan of real writing printed at true size on top.
hw = 83.0
hx = 200.0 - hw
hh = PH - 12.0 - ty - 3.0
if HANDWRITING:
    from PIL import Image as _I
    _w, _h = _I.open(HANDWRITING).size
    HWW, HWH = _w / 300 * 25.4, _h / 300 * 25.4          # the scan is 300 dpi
    hw = max(hw, HWW); hx = 200.0 - hw
    label(hx, ty - 1.5, "7  HANDWRITING: PEN (printed from a scan, true size); BLANK BOX TO WRITE IN")
    b = Block("handwriting", "pen handwriting printed from a scan; blank box below", "ocr+eye", "handwriting stays readable; thin strokes are kept")
    D.image(hx, ty, HWW, HWH, HANDWRITING)
    D.box(hx, ty, hw, hh, 0.2); D.line(hx, ty + HWH, hx + hw, ty + HWH, 0.1, grey=0.6); b.grow(hx, ty, hw, hh)
    D.text(hx + 1.5, ty + HWH + 3.0, "write here by hand (optional)", 5)
    b.d["handwriting_box_mm"] = [hx, ty, HWW, HWH]
    if HANDWRITING_TEXT:
        b.d["handwriting_text"] = [l.rstrip("\n") for l in open(HANDWRITING_TEXT) if l.strip()]
else:
    label(hx, ty - 1.5, "7  WRITE HERE BY HAND (PEN ABOVE THE LINE, PENCIL BELOW)")
    b = Block("handwriting", "empty box for handwriting", "eye", "handwriting stays readable; not scored")
    D.box(hx, ty, hw, hh, 0.2); D.line(hx, ty + hh / 2, hx + hw, ty + hh / 2, 0.1, grey=0.6); b.grow(hx, ty, hw, hh)
    D.text(hx + 1.5, ty + 3.0, "pen", 5); D.text(hx + 1.5, ty + hh / 2 + 3.0, "pencil", 5)

layout["labels"] = {"note": "Small bold captions and row tags (sizes, percents). Not scored; OCR will read them, so drop them before scoring.", "items": labels}

write_pdf([D], os.path.join(OUT, f"flatscan-target-D-{PAPER}.pdf"))
with open(os.path.join(OUT, f"sheetD-text{SUFFIX}.txt"), "w") as f:
    for bl in layout["blocks"]:
        if bl["scored_by"] != "ocr": continue
        f.write(f"## {bl['id']}\n")
        for l in bl["lines"]: f.write(l["text"] + "\n")
        f.write("\n")
json.dump(layout, open(os.path.join(OUT, f"layout-sheetD{SUFFIX}.json"), "w"), indent=1)
ex = [(bl["id"], bl["box_mm"]) for bl in layout["blocks"]]
for i, bx in ex: print(i, bx)
