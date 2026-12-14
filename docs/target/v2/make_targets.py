"""FlatScan evaluation targets, version 2: three US Letter sheets in one PDF, plus the ground truth.

  A  ChArUco board: 19 x 25 squares of 10 mm, ArUco 4x4 markers (IDs 0..236) in the white squares.
     432 inner corners found to a fraction of a pixel; any part of the page identifies itself.
  B  An ordinary-looking letter: heading, address block, paragraphs at 11, 9 and 7 pt, a ruled
     table and a list. No marks of any kind; scored by OCR and by comparison with the PDF.
  C  Random speckle (0.8 mm dots, about 45 % ink) inside a frame of four ArUco markers (IDs 900..903),
     for a dense displacement map against the PDF.

Every sheet carries a small header naming it, and two scale bars (150 mm across, 200 mm down) to
check the printer did not scale the page.

usage: make_targets.py <outdir> [--paper letter|a4]     (needs numpy and opencv-python 4.7+)
Writes flatscan-targets-v2-<paper>.pdf, sheetB-text.txt (the text, for OCR scoring) and
layout-v2.json (every corner and marker position in mm); for A4 the layout is layout-v2-a4.json.
Sheet D (legibility) is made by make_sheetD.py. The 600 dpi ground-truth pictures are rendered
from the PDF (pdftoppm -r 600 -png) and are not kept in this repository.
"""
import json, os, sys, zlib
import numpy as np, cv2

OUT = sys.argv[1]
os.makedirs(OUT, exist_ok=True)
PAPER = sys.argv[sys.argv.index("--paper") + 1].lower() if "--paper" in sys.argv else "letter"
PW, PH = {"letter": (215.9, 279.4), "a4": (210.0, 297.0)}[PAPER]      # mm
PAPER_NAME = {"letter": "US Letter", "a4": "A4"}[PAPER]
SUFFIX = "" if PAPER == "letter" else "-" + PAPER
PT = 72 / 25.4                   # points per mm
DICT = cv2.aruco.getPredefinedDictionary(cv2.aruco.DICT_4X4_1000)
GT_DPI = 600
layout = {"version": 2, "paper": PAPER, "page_mm": [PW, PH], "origin": "top-left of the page, x right, y down, mm"}

# ---------------------------------------------------------------- minimal PDF writer
class Page:
    def __init__(self):
        self.ops, self.images = [], []
    def rect(self, x, y, w, h, grey=0.0):          # mm, top-left origin
        self.ops.append(f"{grey:.3f} g {x*PT:.3f} {(PH-y-h)*PT:.3f} {w*PT:.3f} {h*PT:.3f} re f")
    def line(self, x0, y0, x1, y1, width=0.2, grey=0.0):
        self.ops.append(f"{grey:.3f} G {width*PT:.3f} w {x0*PT:.3f} {(PH-y0)*PT:.3f} m {x1*PT:.3f} {(PH-y1)*PT:.3f} l S")
    def text(self, x, y, s, size=9, font="F1"):      # y = baseline, mm
        s = s.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
        self.ops.append(f"0 g BT /{font} {size} Tf {x*PT:.3f} {(PH-y)*PT:.3f} Td ({s}) Tj ET")
    def image(self, x, y, w, h, bits):               # bits: 2-D uint8 0/1, 1 = black
        self.images.append(bits)
        self.ops.append(f"q {w*PT:.4f} 0 0 {h*PT:.4f} {x*PT:.4f} {(PH-y-h)*PT:.4f} cm /Im{len(self.images)-1} Do Q")

def write_pdf(pages, path):
    objs = []
    def add(b): objs.append(b); return len(objs)
    f1 = add(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
    f2 = add(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>")
    pages_id = len(objs) + 1; objs.append(None)
    kids = []
    for p in pages:
        xo = []
        for i, bits in enumerate(p.images):
            h, w = bits.shape
            packed = np.packbits(1 - bits, axis=1).tobytes()      # 1-bit DeviceGray: 1 = white
            data = zlib.compress(packed, 9)
            iid = add(b"<< /Type /XObject /Subtype /Image /Width %d /Height %d /ColorSpace /DeviceGray /BitsPerComponent 1 /Interpolate false /Filter /FlateDecode /Length %d >>\nstream\n" % (w, h, len(data)) + data + b"\nendstream")
            xo.append(f"/Im{i} {iid} 0 R")
        content = zlib.compress("\n".join(p.ops).encode("latin-1"), 9)
        cid = add(b"<< /Length %d /Filter /FlateDecode >>\nstream\n" % len(content) + content + b"\nendstream")
        res = f"<< /Font << /F1 {f1} 0 R /F2 {f2} 0 R >> /XObject << {' '.join(xo)} >> >>"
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

# ---------------------------------------------------------------- shared furniture
def furniture(p, sheet, title):
    p.text(13, 8.5, f"FlatScan evaluation target {sheet} (v2): {title}", 8, "F2")
    p.text(13, 12.0, f"Print on {PAPER_NAME} at 100 % / Actual size, no scaling, no fit to page. Measure both bars with a ruler.", 6)
    # 150 mm bar across the foot, 200 mm bar down the right edge, 10 mm ticks.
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
    layout.setdefault("scale_bars", {"across_mm": [[30, PH - 7.0], [180, PH - 7.0]], "down_mm": [[PW - 5.5, 40], [PW - 5.5, 240]]})

def marker_bits(i, px_per_module):
    return (cv2.aruco.generateImageMarker(DICT, i, 6 * px_per_module) < 128).astype(np.uint8)

# ---------------------------------------------------------------- sheet A: ChArUco
SQ, MK, NX, NY = 10.0, 7.0, 19, 25
board = cv2.aruco.CharucoBoard((NX, NY), SQ, MK, DICT)
ax0, ay0 = (PW - NX * SQ) / 2, 17.0
PXMM = 40                                                  # 1016 dpi for the board picture
img = board.generateImage((int(NX * SQ * PXMM), int(NY * SQ * PXMM)), marginSize=0, borderBits=1)
A = Page(); furniture(A, "A", "ChArUco board, 10 mm squares, 4x4 markers 0-236")
A.image(ax0, ay0, NX * SQ, NY * SQ, (img < 128).astype(np.uint8))
corners = board.getChessboardCorners()                     # board frame, mm, y down
layout["A"] = {"squares": [NX, NY], "square_mm": SQ, "marker_mm": MK, "dictionary": "DICT_4X4_1000",
               "board_top_left_mm": [ax0, ay0],
               "corners_mm": [[float(ax0 + c[0]), float(ay0 + c[1])] for c in corners],
               "marker_ids": [int(i) for i in board.getIds().ravel()]}

# ---------------------------------------------------------------- sheet B: a letter
B = Page(); furniture(B, "B", "an ordinary letter (no marks; scored by OCR and by comparison with the PDF)")
lines = []
def tl(x, y, s, size, font="F1"):
    B.text(x, y, s, size, font); lines.append((size, s))
L = 25.0
tl(L, 26, "Northfield Garden Supply", 16, "F2")
tl(L, 32, "412 Orchard Lane, Millbrook, OR 97000  |  (555) 014-2290", 8)
B.line(L, 35, PW - L, 35, 0.4)
tl(L, 44, "December 14, 2026", 10)
for i, s in enumerate(["Account 30-4471-902", "Jordan Example", "88 Willow Court, Apt 3B", "Riverton, OR 97001"]):
    tl(L, 52 + 4.6 * i, s, 10)
tl(L, 76, "Re: Your seasonal order and delivery schedule", 11, "F2")
body11 = [
    "Thank you for your order of December 2. We have reserved the items listed below and will deliver",
    "them in two parts, so that the plants arrive after the risk of a hard frost has passed. Please check",
    "the quantities and tell us of any change before January 15; after that date the nursery begins",
    "potting and we can no longer swap varieties without a charge.",
]
y = 84
for s in body11: tl(L, y, s, 11); y += 5.2
y += 3
rows = [("Item", "Qty", "Unit", "Total"), ("Blueberry, Northland, 2 gal", "6", "18.50", "111.00"),
        ("Raspberry canes, bundle of 10", "2", "24.00", "48.00"), ("Compost, screened, cubic yard", "3", "42.75", "128.25"),
        ("Drip line kit, 50 ft", "1", "36.90", "36.90"), ("Delivery, two trips", "1", "30.00", "30.00"),
        ("Total", "", "", "354.15")]
cx = [L, L + 95, L + 115, L + 140, PW - L]
B.line(L, y - 4.2, PW - L, y - 4.2, 0.3)
for r, row in enumerate(rows):
    f = "F2" if r in (0, len(rows) - 1) else "F1"
    for c, s in enumerate(row):
        tl(cx[c] + 1.5, y, s, 9, f)
    B.line(L, y + 2.0, PW - L, y + 2.0, 0.3 if r in (0, len(rows) - 2) else 0.12)
    y += 6.0
ty0, ty1 = (y - 6.0 * len(rows)) - 4.2, y - 4.0
for x in cx: B.line(x, ty0, x, ty1, 0.12)
y += 4
body9 = [
    "Before delivery, please clear a level place near the gate about two metres square. Our driver will leave the",
    "compost on a tarp if you are not at home, and the plants in the shade on the north side of the house. Water",
    "the blueberries within a day of delivery; the pots dry quickly in wind even in cool weather.",
]
for s in body9: tl(L, y, s, 9); y += 4.4
y += 3
for s in ["Bring the pots indoors if a frost below -5 C is forecast in the first week.",
          "Mulch the raspberry canes with 5 cm of compost after planting.",
          "Keep this letter: it is your receipt for the deposit of 100.00."]:
    B.rect(L + 1, y - 1.6, 1.2, 1.2); tl(L + 5, y, s, 10); y += 5.0
y += 6
tl(L, y, "Kind regards,", 10); y += 14
B.line(L, y - 4, L + 55, y - 4, 0.2)
tl(L, y, "Sam Placeholder, Orders", 10); y += 10
body7 = [
    "Terms: deposits are refundable until January 15. Plants are guaranteed for one growing season when planted and watered as",
    "described above. Prices include tax where it applies. This letter was generated as a test page and refers to no real business.",
]
for s in body7: tl(L, y, s, 7); y += 3.3
tl(PW - L - 12, PH - 14, "Page 1 of 1", 7)
open(os.path.join(OUT, "sheetB-text.txt"), "w").write("\n".join(s for _, s in lines) + "\n")
layout["B"] = {"text_file": "sheetB-text.txt", "sizes_pt": sorted({s for s, _ in lines}), "line_sizes_pt": [s for s, _ in lines]}

# ---------------------------------------------------------------- sheet C: speckle
C = Page(); furniture(C, "C", "speckle for a dense displacement map; markers 900-903 at the corners")
rng = np.random.default_rng(20261214)
cx0, cy0, cw, ch = 13.0, 17.0, PW - 26.0, PH - 17.0 - 16.0
SP = 20                                                       # 508 dpi speckle picture
H, W = int(ch * SP), int(cw * SP)
sp = np.zeros((H, W), np.uint8)
r = 0.4 * SP                                                  # 0.8 mm dots
n = int(0.60 * cw * ch / (np.pi * 0.4 ** 2))                  # overlaps bring ink to about 45 %
for (x, y) in zip(rng.uniform(0, W, n), rng.uniform(0, H, n)):
    cv2.circle(sp, (int(x), int(y)), int(r), 1, -1, lineType=cv2.LINE_8)
mk = 12.0                                                     # 12 mm markers, 2 mm white quiet zone
quiet = 2.0
for i, (mx, my) in enumerate([(0, 0), (cw - mk, 0), (0, ch - mk), (cw - mk, ch - mk)]):
    x0, y0 = int((mx - (quiet if mx else 0)) * SP), int((my - (quiet if my else 0)) * SP)
    sp[max(0, y0):y0 + int((mk + quiet) * SP), max(0, x0):x0 + int((mk + quiet) * SP)] = 0
    bits = marker_bits(900 + i, int(mk * SP / 6))
    sp[int(my * SP):int(my * SP) + bits.shape[0], int(mx * SP):int(mx * SP) + bits.shape[1]] = bits
C.image(cx0, cy0, cw, ch, sp)
layout["C"] = {"area_mm": [cx0, cy0, cw, ch], "seed": 20261214, "dot_mm": 0.8, "ink_fraction": float(sp.mean()),
               "markers": {str(900 + i): [cx0 + mx, cy0 + my, mk] for i, (mx, my) in enumerate([(0, 0), (cw - mk, 0), (0, ch - mk), (cw - mk, ch - mk)])}}

write_pdf([A, B, C], os.path.join(OUT, f"flatscan-targets-v2-{PAPER}.pdf"))
json.dump(layout, open(os.path.join(OUT, f"layout-v2{SUFFIX}.json"), "w"), indent=1)
print("ink C %.2f, corners A %d, markers A %d" % (sp.mean(), len(corners), len(layout["A"]["marker_ids"])))
