#!/usr/bin/env python3
"""Tests of tools/power_report.py on made-up captures. No real ones.

  python3 tools/test_power_report.py
"""
import json, os, sys, tempfile, unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import power_report as pr  # noqa: E402


def capture(opened, seconds, level, start=0.80, worst="nominal", charged=False, **more):
    return {"formatVersion": 2, "power": {
        "photo": {"batteryLevel": level, "batteryState": "unplugged", "thermalState": worst, "lowPowerMode": False,
                  "brightness": 0.5},
        "session": {"openedAt": opened, "openSeconds": seconds, "runSeconds": seconds - 6, "openBatteryLevel": start,
                    "charged": charged, "worstThermalState": worst, "searches": 10, "searchCPUSeconds": 0.1,
                    "searchSeconds": 0.4, "appCPUSeconds": seconds * 0.9, **more}}}


class PowerReport(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)

    def put(self, name, manifest, job=None):
        at = os.path.join(self.tmp.name, name)
        os.makedirs(at)
        with open(os.path.join(at, "capture.json"), "w") as f:
            f.write(manifest if isinstance(manifest, str) else json.dumps(manifest))
        if job:
            with open(os.path.join(at, "flatten.json"), "w") as f:
                json.dump({"job": job}, f)

    def rows(self):
        found, self.without = pr.captures(self.tmp.name)
        return pr.sessions(found)

    def test_a_session_is_told_by_its_last_capture(self):
        # The folders' names do not run in the order of the scans.
        self.put("b", capture(1000.0, 120, 0.79, worst="serious"), {"wallSeconds": 5.0})
        self.put("a", capture(1000.0, 600, 0.75, worst="fair"), {"wallSeconds": 7.0})
        self.put("c", capture(9000.0, 60, 0.69, start=0.70))
        first, second = self.rows()
        self.assertEqual((first["scans"], first["minutes"], first["worst"]), (2, 10, "serious"))
        self.assertAlmostEqual(first["camera_minutes"], 9.9)
        self.assertAlmostEqual(first["drop"], 0.05)
        self.assertAlmostEqual(first["drop_per_hour"], 0.30)
        self.assertEqual(first["flatten_seconds"], 12)
        self.assertAlmostEqual(second["drop"], 0.01)
        self.assertIsNone(second["drop_per_hour"], "a minute is too short for a rate")
        text = pr.table([first, second])
        self.assertIn("30 %", text)
        self.assertIn("serious", text)

    def test_no_drop_with_a_charger_or_an_unknown_level(self):
        self.put("a", capture(1.0, 600, 0.85, charged=True))
        self.put("b", capture(2.0, 600, None))
        charger, unknown = self.rows()
        self.assertIsNone(charger["drop"])
        self.assertIsNone(unknown["drop_per_hour"])
        self.assertIn("charger", pr.table([charger, unknown]))

    def test_older_and_broken_captures_are_counted_and_private_is_not_opened(self):
        self.put("old", {"formatVersion": 2})
        self.put("broken", "{")
        self.put("private", capture(1.0, 600, 0.7))
        self.assertEqual(self.rows(), [])
        self.assertEqual(self.without, 2)


if __name__ == "__main__":
    unittest.main()
