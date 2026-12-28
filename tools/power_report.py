#!/usr/bin/env python3
"""What the battery did over each scan-screen session, from the captures of a folder (app 0.53 and later).

  python3 tools/power_report.py ~/captures

Reads `power` of each `*/capture.json` and `job` of `*/flatten.json` (docs/CAPTURE_FORMAT.md). Captures with the same
`openedAt` are one session, told by its last capture. Reads numbers only: no picture is opened, and a folder named
`private` is passed over. The battery's level moves in steps of 1 %, so a rate is printed only for a session of 5 minutes
or more with no charger in, and is rough until the drop is several steps.
"""
import argparse, json, os

THERMAL = ["nominal", "fair", "serious", "critical"]
MIN_DROP_SECONDS = 300


def read(path):
    try:
        with open(path) as f:
            d = json.load(f)
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def captures(folder):
    """(power, job or None) of each capture that has readings; and how many captures have none."""
    found, without = [], 0
    for name in sorted(os.listdir(folder)):
        at = os.path.join(folder, name)
        if name == "private" or not os.path.isfile(os.path.join(at, "capture.json")):
            continue
        power = read(os.path.join(at, "capture.json")).get("power")
        if isinstance(power, dict) and isinstance(power.get("session"), dict):
            found.append((power, read(os.path.join(at, "flatten.json")).get("job")))
        else:
            without += 1
    return found, without


def worst(states):
    return max(states, key=lambda s: THERMAL.index(s) if s in THERMAL else -1)


def sessions(found):
    """One row a session, oldest first."""
    groups = {}
    for power, job in found:
        groups.setdefault(power["session"]["openedAt"], []).append((power, job))
    rows = []
    for opened, group in sorted(groups.items()):
        group.sort(key=lambda g: g[0]["session"]["openSeconds"])
        last = group[-1][0]
        s, photo = last["session"], last.get("photo") or {}
        start, end = s.get("openBatteryLevel"), photo.get("batteryLevel")
        charged = any(p["session"].get("charged") for p, _ in group)
        drop = None if charged or start is None or end is None else start - end
        minutes = s["openSeconds"] / 60
        jobs = [j["wallSeconds"] for _, j in group if j]
        rows.append({
            "opened": opened, "scans": len(group), "minutes": minutes, "camera_minutes": s["runSeconds"] / 60,
            "charged": charged, "drop": drop,
            "drop_per_hour": drop / minutes * 60 if drop is not None and s["openSeconds"] >= MIN_DROP_SECONDS else None,
            "worst": worst([p["session"]["worstThermalState"] for p, _ in group]),
            "searches": s.get("searches"), "app_cpu": s.get("appCPUSeconds"),
            "flatten_seconds": sum(jobs) if jobs else None})
    return rows


def table(rows):
    def pct(v):
        return "-" if v is None else f"{100 * v:.0f} %"
    head = ["session", "scans", "min", "camera min", "drop", "drop/hour", "worst heat", "searches", "app CPU s/s", "flatten s"]
    body = []
    for i, r in enumerate(rows, 1):
        busy = "-" if r["app_cpu"] is None or not r["minutes"] else f"{r['app_cpu'] / (r['minutes'] * 60):.2f}"
        body.append([str(i), str(r["scans"]), f"{r['minutes']:.1f}", f"{r['camera_minutes']:.1f}",
                     "charger" if r["charged"] else pct(r["drop"]), pct(r["drop_per_hour"]), r["worst"],
                     str(r["searches"]), busy, "-" if r["flatten_seconds"] is None else f"{r['flatten_seconds']:.1f}"])
    wide = [max(len(x[c]) for x in [head] + body) for c in range(len(head))]
    return "\n".join("  ".join(cell.rjust(w) for cell, w in zip(line, wide)) for line in [head] + body)


def main():
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("folder", help="a folder of capture folders")
    folder = os.path.expanduser(a.parse_args().folder)
    found, without = captures(folder)
    if found:
        print(table(sessions(found)))
    print(f"{len(found)} captures with power readings, {without} without (made before 0.53, or unreadable)")


if __name__ == "__main__":
    main()
