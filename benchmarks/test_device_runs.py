"""Synthetic fixtures exercise validation only. They are never published as measurements."""
from pathlib import Path
import runpy
import unittest

tools = runpy.run_path(str(Path(__file__).with_name("verify-device-runs.py")))
plan, verify = tools["plan"], tools["verify"]


class TestDeviceRuns(unittest.TestCase):
    def setUp(self):
        d = self.data = plan("android", True, 7)
        d.update(physical=True, release=True, refresh_hz=60, cache="cold", device="fixture",
                 os="test", workload="test", source_revision="test", configuration="test")
        for i, build in enumerate(d["builds"].values()):
            build.update(sha256=f"{i:064x}", bytes=1000000 + i, sdk_version="test" if i else "none")
        for r in d["runs"]:
            r.update(cold_ms=500 + r["round"], resident_mib=20, cpu_one_core_pct=5,
                     sdk_crashes=0, masked_capture_ms=1)

    def test_complete(self):
        self.assertEqual(verify(self.data, True)["verdict"], "pass")

    def test_boundaries(self):
        self.data["builds"]["caliper"]["bytes"] = 1300000
        for r in self.data["runs"]:
            if r["variant"] == "caliper":
                r.update(cold_ms=r["cold_ms"] + 15, resident_mib=24, cpu_one_core_pct=6)
        result = verify(self.data)
        self.assertEqual(result["verdict"], "block")
        self.assertEqual([k for k,v in result["checks"].items() if not v], ["binary"])

    def test_tail_startup_regression_despite_unchanged_p90(self):
        self.data["platform"] = "ios"
        for r in self.data["runs"]:
            # Two slow launches in 25 change nearest-rank P95 but leave P90 flat.
            slow = r["variant"] == "caliper" and r["round"] >= 24
            r["cold_ms"] = 220 if slow else 200
        result = verify(self.data)
        self.assertEqual(result["deltas_vs_off"]["caliper"]["cold_p95_delta_ms"], 20)
        self.assertFalse(result["checks"]["startup"])
        self.assertEqual(result["verdict"], "block")

    def test_regressions(self):
        for r in self.data["runs"]:
            if r["variant"] == "caliper":
                r.update(cold_ms=900, sdk_crashes=1, cpu_one_core_pct=25, resident_mib=44)
        self.assertEqual(sum(verify(self.data)["checks"].values()), 1)

    def test_closed_on_missing_evidence(self):
        for k, v in (("physical", False), ("device", "emulator-1234"), ("release", False)):
            with self.assertRaises(ValueError):
                verify({**self.data, k: v})
        with self.assertRaises(ValueError):
            verify({**self.data, "runs": self.data["runs"][:-1]})
        row = next(r for r in self.data["runs"] if r["variant"] == "caliper")
        row["masked_capture_ms"] = None
        with self.assertRaises(ValueError):
            verify(self.data)


if __name__ == "__main__":
    unittest.main()
