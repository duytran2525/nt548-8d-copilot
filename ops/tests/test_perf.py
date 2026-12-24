"""Synthetic k6 summaries and console samples. Never connect to a target."""
import json
import subprocess
import sys
import tempfile
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "perf" / "compare.py"
START = datetime(2026, 1, 1, tzinfo=timezone.utc)
ID = "00000000-0000-0000-0000-000000000001"


def utc(seconds):
    return (START + timedelta(seconds=seconds)).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def rate(count, total=1200):
    # Both k6 Rate metrics count errors as nonzero samples ("passes").
    return {"rate": count / total, "passes": count, "fails": total - count}


def summary(index, p95):
    after = index >= 3
    return {
        "mode": "steady", "baseUrl": "http://localhost:8088", "reportId": ID,
        "setupId": "test", "appSha": ("a" if after else "b") * 40, "scriptSha": "c" * 40,
        "expectedModelVersion": "a" * 16 if after else None, "endedAt": utc(180 * (index + 1)),
        "seconds": 120, "elapsedMs": 120100, "requests": 1200, "dropped": 0,
        "httpFailed": rate(1), "invalidPayload": rate(0),
        "reports": {"requests": 960, "samples": 960, "p95Ms": p95},
        "suggest": {"requests": 240, "samples": 240, "p95Ms": 2 * p95},
    }


class PerfTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.runs = [summary(i, value) for i, value in enumerate([90, 300, 100, 91, 80, 60])]

    def write(self, name, data):
        path = self.root / name
        path.write_text(json.dumps(data), encoding="utf8")
        return path

    def cli(self, *args, code=0):
        process = subprocess.run([sys.executable, SCRIPT, *args], capture_output=True, encoding="utf8")
        self.assertEqual(process.returncode, code, process.stderr or process.stdout)
        if code == 2:
            self.assertIn("error:", process.stderr)
            self.assertNotIn("Traceback", process.stderr)
            self.assertFalse(process.stdout)
            return process.stderr
        return json.loads(process.stdout)

    def compare(self, code=0):
        paths = [self.write(f"{i}.json", row) for i, row in enumerate(self.runs)]
        return self.cli("--before", *paths[:3], "--after", *paths[3:], code=code)

    def test_per_run_results_and_medians_not_average_or_pooled(self):
        data = self.compare()
        first = data["before"]["runs"][0]
        self.assertEqual(first["p95Ms"], {"reports": 90, "suggest": 180})
        self.assertAlmostEqual(first["actualRps"], 1200 / 120.1)
        self.assertEqual(first["httpErrorRate"], 1 / 1200)
        self.assertEqual((first["requests"], first["dropped"]), (1200, 0))
        self.assertEqual(data["before"]["medianP95Ms"], {"reports": 100, "suggest": 200})
        self.assertEqual(data["after"]["medianP95Ms"], {"reports": 80, "suggest": 160})
        self.assertEqual(data["changePercent"], {"reports": -20, "suggest": -20})

    def test_zero_baseline_has_no_percentage(self):
        for item in self.runs[:3]:
            item["reports"]["p95Ms"] = 0
        self.assertIsNone(self.compare()["changePercent"]["reports"])

    def test_invalid_evidence_is_not_compared(self):
        for field, value in [
            ("mode", "warmup"), ("seconds", 30), ("elapsedMs", 0), ("requests", 1199),
            ("dropped", 1), ("invalidPayload", rate(1)), ("invalidPayload", rate(0, 1199)),
            ("httpFailed", dict(rate(12), rate=0)), ("httpFailed", {}), ("dropped", False),
            ("setupId", "other-network"), ("baseUrl", "http://localhost:8089"),
            ("scriptSha", "e" * 40), ("reportId", "a" + ID[1:]), ("appSha", "f" * 40),
            ("expectedModelVersion", None), ("expectedModelVersion", "b" * 16),
            ("endedAt", self.runs[3]["endedAt"]), ("endedAt", "bad"),
        ]:
            with self.subTest(field=field, value=value):
                old = self.runs[4][field]
                self.runs[4][field] = value
                self.compare(code=2)
                self.runs[4][field] = old

    def test_incomplete_route_or_nonfinite_latency(self):
        for field, value in [("requests", 959), ("samples", 959), ("requests", 962), ("p95Ms", -1),
                             ("p95Ms", float("nan")), ("p95Ms", "100"), ("p95Ms", None)]:
            with self.subTest(field=field, value=value):
                self.runs[0] = summary(0, 90)
                self.runs[0]["reports"][field] = value
                self.compare(code=2)
        del self.runs[0]["reports"]["samples"]
        self.compare(code=2)

    def test_accepts_single_k6_boundary_tick_per_scenario(self):
        self.runs[0]["requests"] = 1201
        self.runs[0]["httpFailed"] = rate(1, 1201)
        self.runs[0]["invalidPayload"] = rate(0, 1201)
        self.runs[0]["reports"] = {"requests": 961, "samples": 961, "p95Ms": 90}
        self.runs[1]["requests"] = 1202
        self.runs[1]["httpFailed"] = rate(1, 1202)
        self.runs[1]["invalidPayload"] = rate(0, 1202)
        self.runs[1]["reports"] = {"requests": 961, "samples": 961, "p95Ms": 300}
        self.runs[1]["suggest"] = {"requests": 241, "samples": 241, "p95Ms": 600}
        data = self.compare()
        self.assertEqual(data["before"]["runs"][0]["requests"], 1201)
        self.assertEqual(data["before"]["runs"][1]["requests"], 1202)
        # Mismatched total vs sum of routes must still fail.
        self.runs[0]["requests"] = 1200
        self.runs[0]["httpFailed"] = rate(1, 1200)
        self.runs[0]["invalidPayload"] = rate(0, 1200)
        self.compare(code=2)

    def test_threshold_equality_fails_but_retains_measurements(self):
        self.runs[1]["reports"]["p95Ms"] = 500
        self.runs[2]["suggest"]["p95Ms"] = 1000
        self.runs[5]["httpFailed"] = rate(12)
        result = self.compare(code=1)
        self.assertEqual(result["before"]["runs"][1]["violations"], ["reports"])
        self.assertEqual(result["before"]["runs"][2]["violations"], ["suggest"])
        self.assertEqual(result["after"]["runs"][2]["violations"], ["httpFailed"])

    def test_requires_three_distinct_files_per_group(self):
        self.runs[2] = self.runs[1]
        self.compare(code=2)
        self.cli("--before", "a", "b", "--after", "d", "e", "f", code=2)

    def continuity(self, statuses, *args, code=0, edit=None, encode=json.dumps):
        count = len(statuses)
        data = summary(0, 100)
        del data["reports"], data["suggest"]
        data.update(mode="continuity", requests=count, seconds=count, elapsedMs=count * 1000,
                    endedAt=utc(count), httpFailed=rate(sum(s not in (200, "invalid") for s in statuses), count),
                    invalidPayload=rate(statuses.count("invalid"), count))
        samples = [{"startedAt": utc(i), "reportId": ID, "status": 200 if s == "invalid" else s,
                    "timeout": s == 0, "contentOk": s == 200} for i, s in enumerate(statuses)]
        if edit:
            edit(data, samples)
        path = self.root / "samples.jsonl"
        # A timeout can finish after a later success.
        path.write_text("".join(encode(r) + "\n" for r in reversed(samples)), encoding="utf8")
        return self.cli("--continuity", self.write("summary.json", data), path, *args, code=code)

    def test_first_stable_recovery_and_longest_failure_streak(self):
        result = self.continuity([200, 503, 200, 200, "invalid", 0, 503, 200, 200, 200, 200],
                                 "--revert-start", utc(3), "--revert-end", utc(8))
        self.assertEqual(result["longestFailureStreak"], 3)
        self.assertEqual(result["firstFailureAt"], utc(1))
        self.assertEqual(result["stableAt"], utc(7))
        self.assertEqual(result["disruptionSeconds"], 6)
        self.assertEqual(result["revertSeconds"], 5)
        self.assertEqual(result["timeouts"], 1)
        self.assertEqual(result["failedSamples"], 4)

    def test_intermittent_failures_last_until_the_final_recovery(self):
        # Three good samples between two failure bursts do not end the disruption.
        result = self.continuity([200, 503, 200, 200, 200, 503, 503, 200, 200, 200])
        self.assertEqual(result["firstFailureAt"], utc(1))
        self.assertEqual(result["stableAt"], utc(7))
        self.assertEqual(result["disruptionSeconds"], 6)

    def test_server_errors_are_timed_apart_from_an_earlier_connection_failure(self):
        result = self.continuity([200, 0, 200, 200, 200, 503, 503, 200, 200, 200])
        self.assertEqual(result["disruptionSeconds"], 6)
        self.assertEqual(result["firstServerErrorAt"], utc(5))
        self.assertEqual(result["serverErrorSeconds"], 2)

    def test_no_detected_failure_is_limited_to_sampling_resolution(self):
        result = self.continuity([200] * 4)
        self.assertEqual(result["resolutionSeconds"], 1)
        self.assertIsNone(result["disruptionSeconds"])
        self.assertIsNone(result["revertSeconds"])
        self.assertEqual(result["longestFailureStreak"], 0)

    def test_two_successes_are_insufficient(self):
        result = self.continuity([200, 503, 200, 200], code=1)
        self.assertIsNone(result["stableAt"])
        self.assertIsNone(result["disruptionSeconds"])

    def test_console_envelopes_and_later_outage(self):
        for encode in [
            lambda row: json.dumps({"source": "console", "msg": json.dumps(row)}),
            lambda row: f'time="{utc(0)}" level=info msg={json.dumps(json.dumps(row))} source=console',
        ]:
            result = self.continuity([503, 200, 200, 200, 503, 503], code=1, encode=encode)
            self.assertIsNone(result["stableAt"])
            self.assertIsNone(result["disruptionSeconds"])
            self.assertFalse(result["stableAtEnd"])
            self.assertEqual(result["longestFailureStreak"], 2)

    def test_bad_or_mismatched_series(self):
        for edit in [
            lambda data, rows: rows.pop(), lambda data, rows: rows[1].update(startedAt=utc(0)),
            lambda data, rows: rows[2].update(startedAt=utc(4)),
            lambda data, rows: rows[1].update(reportId="a" + ID[1:]),
            lambda data, rows: rows[1].update(status=503),
            lambda data, rows: rows[1].update(timeout="false"),
            lambda data, rows: rows[0].update(contentOk=False),
            lambda data, rows: data.update(dropped=1),
            lambda data, rows: data.update(endedAt=utc(123)),
        ]:
            with self.subTest(edit=edit):
                self.continuity([200] * 3, code=2, edit=edit)
        self.continuity([200] * 3, "--revert-start", utc(1), code=2)
        self.continuity([200] * 3, "--revert-start", utc(2), "--revert-end", utc(1), code=2)


if __name__ == "__main__":
    unittest.main()
