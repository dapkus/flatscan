#!/usr/bin/env python3
"""The app's own reader (Apple Vision, as App/FlatScanCapture/TextReader.swift runs it) on two printed pages, each lying all
four ways, held to limits. macOS only: CI runs it in flattenkit-macos.

  python3 tools/reader_check.py READER [--keep DIR]      READER as tools/eval_loop.py's build_app_reader makes it

The pages are test sheet B, from the PDF the app carries, and a made-up page of two columns. Their words are known, so
characters misread and reading order are measured as in the evaluation (tools/read_score.py). Needs numpy, pillow and
pypdfium2. The pages are clean: this says that the reader works, not how well it reads real paper."""
import argparse, json, os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
sys.path.insert(0, HERE)

DPI = 300
SHEETS = os.path.join(REPO, "App", "FlatScanCapture", "TestSheets", "FlatScanTestSheets-Letter.pdf")
SHEET_B = 1                                 # its page in that file, from 0
TARGET = os.path.join(REPO, "docs", "target", "v2")
WAIT_S = 180                                # for one reading

# The limits, for each page at each of the four turns. On GitHub's Mac (2026-12-29) all eight readings came to 0 % on both, so
# the limits are the margin: room for another version of Vision. The turn has none. Whoever moves one says why in the
# pull request.
MISREAD_MOST = 2.0                          # characters misread, %
ORDER_MOST = 4.0                            # the same, over whole paragraphs and table rows: lines out of order cost here, %

HEADING = "Notes from the allotment"
COLUMNS = (("The first frost came early this year, and the beans were lost in a single night. We had covered the lettuces "
            "with old curtains, which did better than the fleece bought for the purpose.",
            "The shed roof was mended in October. Two sheets of felt were enough, with a tin of nails left over from the "
            "fence. Rain has not come in since.",
            "Water is turned off at the main tap from November until March. Please fill your own butt before then, and "
            "leave the hose coiled on its hook."),
           ("Apples keep best if they do not touch. A tray lined with newspaper holds forty, and the cellar of the hall "
            "is cool enough until February.",
            "Seed orders go in together on the tenth of January. The catalogue is in the shed; write your plot number "
            "beside each line and the money in the envelope.",
            "Paths between the plots are for everyone. Barrows, canes and netting left on them will be moved to the gate "
            "at the end of each month."))


def two_columns():
    """(picture, paragraphs in reading order): a Letter page with a heading over two columns of print."""
    from PIL import Image, ImageDraw, ImageFont
    import fonts
    mm = DPI / 25.4
    image = Image.new("RGB", (round(215.9 * mm), round(279.4 * mm)), (246, 246, 244))
    draw = ImageDraw.Draw(image)
    body, head = (ImageFont.truetype(fonts.sans(), round(points * DPI / 72)) for points in (11, 20))
    draw.text((22 * mm, 22 * mm), HEADING, font=head, fill=(25, 25, 25))
    for x, paragraphs in zip((22, 113), COLUMNS):
        y = 42.0
        for paragraph in paragraphs:
            line = ""
            for word in paragraph.split() + [None]:
                longer = f"{line} {word}".strip()
                if word is None or draw.textlength(longer, font=body) > 81 * mm:
                    draw.text((x * mm, y * mm), line, font=body, fill=(25, 25, 25))
                    y, line = y + 5.4, word
                else:
                    line = longer
            y += 5.4
    return image, [HEADING, *(p for column in COLUMNS for p in column)]


def pages():
    """{name: (picture, lines, paragraphs)}, upright."""
    import pypdfium2
    import read_score
    image = pypdfium2.PdfDocument(SHEETS)[SHEET_B].render(scale=DPI / 72).to_pil().convert("RGB")
    lines, paragraphs = read_score.load_truth(os.path.join(TARGET, "sheetB-text.txt"), os.path.join(TARGET, "sheetB-order.txt"))
    columns, said = two_columns()
    return {"sheet B": (image, lines, paragraphs), "two columns": (columns, said, said)}


def read(reader, picture):
    """What the reader made of a picture file: {turns, seconds, lines}."""
    for last in (False, True):
        try:
            r = subprocess.run([reader, picture], capture_output=True, text=True, timeout=WAIT_S)
            break
        except subprocess.TimeoutExpired:   # it hangs now and then; once more
            if last:
                raise
    if r.returncode:
        raise RuntimeError("the reader failed: " + r.stderr[-300:])
    return json.loads(r.stdout)


def figures(said, owed, lines, paragraphs):
    """The figures of one reading. `owed`: the quarter turns clockwise that stand the picture upright."""
    import read_score
    words = [(w, 100 * l["confidence"], k) for k, l in enumerate(said["lines"]) for w in l["text"].split()]
    s = read_score.score(words, lines, paragraphs)
    return {"turn": said["turns"], "owed": owed, "misread": round(s["cer"], 2), "order": round(s["ocer"], 2), "seconds": round(said["seconds"], 1)}


def outside(f):
    """What of a reading is outside the limits, in words."""
    out = []
    if f["turn"] != f["owed"]:
        out.append(f"turned {f['turn']} quarters, not {f['owed']}")
    if f["misread"] > MISREAD_MOST:
        out.append(f"misread {f['misread']:g} %, at most {MISREAD_MOST:g}")
    if f["order"] > ORDER_MOST:
        out.append(f"order {f['order']:g} %, at most {ORDER_MOST:g}")
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("reader")
    ap.add_argument("--keep", metavar="DIR", help="keep the pictures here")
    a = ap.parse_args()
    from PIL import Image
    print("| Page | Lies turned | Turn chosen | Misread | Order | Time | |\n|---|---|---|---|---|---|---|")
    bad = False
    with tempfile.TemporaryDirectory() as tmp:
        folder = a.keep or tmp
        os.makedirs(folder, exist_ok=True)
        for name, (image, lines, paragraphs) in pages().items():
            for owed in range(4):
                path = os.path.join(folder, f"{name.replace(' ', '-')}-{owed}.png")
                # Laid `owed` quarters anticlockwise, so that as many clockwise stand it up.
                (image.transpose((None, Image.Transpose.ROTATE_90, Image.Transpose.ROTATE_180, Image.Transpose.ROTATE_270)[owed])
                 if owed else image).save(path, dpi=(DPI, DPI))
                f = figures(read(a.reader, path), owed, lines, paragraphs)
                why = outside(f)
                bad = bad or bool(why)
                print(f"| {name} | {90 * owed}° left | {90 * f['turn']}° right | {f['misread']:g} % | {f['order']:g} % | {f['seconds']:g} s | "
                      + ("**outside:** " + "; ".join(why) if why else "within limits") + " |", flush=True)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
