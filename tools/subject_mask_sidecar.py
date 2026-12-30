#!/usr/bin/env python3
"""Write subject_mask.json beside captures: Apple's subject mask as geometry, an input like depth (Mac only).

    python3 tools/subject_mask_sidecar.py --captures DIR --work DIR [--cases a,b] [--redo]

For each case with a zip (all, or --cases), the still the eval uses (bestStillIndex, else the first, as
eval_loop.prepare picks it) is taken from the zip into --work, the mask is run by tools/subject_mask.swift
(built into --work), and cases/<case>/subject_mask.json is written. Cases that have one are skipped unless --redo.
Prints only the count written and the count with no subject, so held-out scans can be done without looking.

The file, in photo pixels as stored (no EXIF turn), instances largest first; for each: hull (the largest piece's
convex hull, simplified at 0.2 % of its length), quad (the hull cut to 4 corners, else rect), rect (smallest
rectangle round the hull), maskArea (px²), pieces, pieceShare (largest piece's share of the mask), fill (maskArea
over quad area)."""
import argparse, json, os, platform, subprocess, sys, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
LONG_SIDE = 2016


def still_of(zpath, work, case):
    with zipfile.ZipFile(zpath) as z:
        names = [n for n in z.namelist() if "__MACOSX" not in n]
        cj = next((n for n in names if os.path.basename(n) == "capture.json"), None)
        stills = (json.loads(z.read(cj)).get("stills") or []) if cj else []
        if not stills:
            return None
        man = json.loads(z.read(cj))
        best = man.get("bestStillIndex", stills[0]["index"])
        st = next((s for s in stills if s["index"] == best), stills[0])
        src = next((n for n in names if os.path.basename(n) == st["imageFile"]), None)
        if src is None:
            return None
        d = os.path.join(work, "photos", case)
        os.makedirs(d, exist_ok=True)
        p = os.path.join(d, st["imageFile"])
        with open(p, "wb") as f:
            f.write(z.read(src))
        return {"case": case, "photo": st["imageFile"], "stillIndex": st["index"], "path": p}


def quad(hull, cv2, np):
    peri = cv2.arcLength(hull, True)
    for f in np.linspace(0.005, 0.1, 40):
        q = cv2.approxPolyDP(hull, f * peri, True)
        if len(q) == 4:
            return q.reshape(4, 2).astype(float)
        if len(q) < 4:
            break
    return cv2.boxPoints(cv2.minAreaRect(hull)).astype(float)


def ring_area(p):
    return abs(sum(p[i][0] * p[(i + 1) % len(p)][1] - p[(i + 1) % len(p)][0] * p[i][1] for i in range(len(p)))) / 2


def instance(path, W, cv2, np):
    mk = cv2.imread(path, 0)
    s = W / mk.shape[1]
    cnt, lab, st, _ = cv2.connectedComponentsWithStats((mk > 127).astype(np.uint8), 8)
    if cnt < 2:
        return None
    big = 1 + int(np.argmax(st[1:, cv2.CC_STAT_AREA]))
    comp = (lab == big).astype(np.uint8)
    cs, _ = cv2.findContours(comp, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_NONE)
    hull = cv2.convexHull(max(cs, key=cv2.contourArea))
    simple = cv2.approxPolyDP(hull, 0.002 * cv2.arcLength(hull, True), True).reshape(-1, 2)
    q, rect = quad(hull, cv2, np) * s, cv2.boxPoints(cv2.minAreaRect(hull)) * s
    pts = lambda a: [[round(float(x)), round(float(y))] for x, y in a]
    a, qa = float(comp.sum()) * s * s, ring_area(q.tolist())
    return {"hull": pts(simple * s), "quad": pts(q), "rect": pts(rect), "maskArea": round(a), "pieces": int(cnt - 1),
            "pieceShare": round(float(st[big, cv2.CC_STAT_AREA]) / float(st[1:, cv2.CC_STAT_AREA].sum()), 4),
            "fill": round(a / qa, 4) if qa > 0 else None}


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--captures", required=True)
    p.add_argument("--work", required=True, help="scratch folder for the photos, masks and the built tool")
    p.add_argument("--cases", help="comma-separated case names (default: every case with a zip)")
    p.add_argument("--redo", action="store_true")
    a = p.parse_args()
    import cv2, numpy as np
    os.makedirs(a.work, exist_ok=True)
    tool = os.path.join(a.work, "subject_mask")
    subprocess.run(["swiftc", "-O", os.path.join(HERE, "subject_mask.swift"), "-o", tool], check=True)
    root = os.path.join(a.captures, "cases")
    names = a.cases.split(",") if a.cases else sorted(os.listdir(root))
    rows = []
    for case in names:
        z = os.path.join(root, case, case + ".zip")
        if not os.path.exists(z) or (os.path.exists(os.path.join(root, case, "subject_mask.json")) and not a.redo):
            continue
        r = still_of(z, a.work, case)
        if r:
            rows.append(r)
    if not rows:
        print("written 0"); return
    masks = os.path.join(a.work, "masks")
    res = subprocess.run([tool, masks, str(LONG_SIDE)] + [r["path"] for r in rows], check=True, capture_output=True, text=True)
    info = [json.loads(line) for line in res.stdout.splitlines() if line.startswith("{")]
    made = f"macOS {platform.mac_ver()[0]}, tools/subject_mask.swift"
    empty = 0
    for n, (r, m) in enumerate(zip(rows, info)):
        assert m["n"] == n
        insts = [i for k in range(m["instances"]) if (i := instance(os.path.join(masks, str(n), f"{k}.png"), m["w"], cv2, np))]
        insts.sort(key=lambda i: -i["maskArea"])
        empty += not insts
        out = {"what": "Apple subject mask (VNGenerateForegroundInstanceMaskRequest), geometry only; an input like depth, not a truth mark",
               "photo": r["photo"], "stillIndex": r["stillIndex"], "width": m["w"], "height": m["h"],
               "maskLongSide": LONG_SIDE, "made": made,
               "units": "photo pixels as stored (no EXIF turn); hull = largest piece's convex hull, simplified at 0.2 % of its length; "
                        "quad = hull cut to 4 corners (else the rect); rect = smallest rectangle round the hull; fill = maskArea / quad area",
               "instances": insts}
        with open(os.path.join(root, r["case"], "subject_mask.json"), "w") as f:
            json.dump(out, f, indent=1)
    print(f"written {len(info)}; no subject {empty}")


if __name__ == "__main__":
    main()
