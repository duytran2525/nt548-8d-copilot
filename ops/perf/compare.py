"""Validate k6 evidence, compare steady runs or measure continuity at the client."""
import argparse
import json
import math
import re
from datetime import datetime, timedelta
from pathlib import Path
from statistics import median

# route -> (scheduled iterations in 120 s, exclusive p95 limit in ms)
ROUTES = {"reports": (960, 500), "suggest": (240, 1000)}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def utc(value):
    require(isinstance(value, str) and "T" in value and value.endswith("Z"), "expected a UTC timestamp ending in Z")
    return datetime.fromisoformat(value.replace("Z", "+00:00"))


def number(value):
    return type(value) in (int, float) and math.isfinite(value) and value >= 0


def check_rate(metric, total, name):
    # A k6 Rate counts nonzero samples as passes. Both metrics represent errors.
    count = metric["passes"]
    require(type(count) is int and 0 <= count <= total and type(metric["fails"]) is int
            and count + metric["fails"] == total and number(metric["rate"])
            and math.isclose(metric["rate"], count / total), f"inconsistent {name} samples")


def read_summary(path, mode):
    run = json.loads(path.read_text(encoding="utf-8-sig"))
    require(run["mode"] == mode, f"expected {mode} mode")
    for key, pattern in {
        "appSha": r"[a-f0-9]{40}", "scriptSha": r"[a-f0-9]{40}", "setupId": r"[A-Za-z0-9_.-]{1,80}",
        "reportId": r"(?i)[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}",
    }.items():
        require(re.fullmatch(pattern, run[key]), f"invalid {key}")
    port = re.fullmatch(r"http://(?:localhost|127\.0\.0\.1|\[::1\]):([1-9][0-9]{0,4})", run["baseUrl"])
    require((port and int(port[1]) <= 65535) or
            run["baseUrl"] == "http://frontend.eightd-demo.svc.cluster.local:8080", "invalid baseUrl")
    model = run["expectedModelVersion"]
    require(model is None or re.fullmatch(r"[a-f0-9]{16}", model), "invalid expectedModelVersion")
    utc(run["endedAt"])
    seconds = run["seconds"]
    require(type(seconds) is int and (seconds == 120 if mode == "steady" else 3 <= seconds <= 3600),
            "unexpected duration")
    # Allow one second of clock tolerance and k6's six-second gracefulStop.
    require(number(run["elapsedMs"]) and seconds - 1 <= run["elapsedMs"] / 1000 <= seconds + 7,
            "elapsedMs inconsistent with schedule")
    total = run["requests"]
    dropped = run["dropped"]
    require(type(dropped) is int and dropped == 0, f"dropped iterations: {dropped}")
    # k6 constant-arrival-rate may emit one extra boundary tick per scenario at t=duration.
    if mode == "steady":
        min_total = sum(count for count, _ in ROUTES.values())
        max_total = min_total + len(ROUTES)
        require(type(total) is int and min_total <= total <= max_total, f"wrong request count: {total}")
    else:
        require(type(total) is int and seconds <= total <= seconds + 1, f"wrong request count: {total}")
    for key in ("httpFailed", "invalidPayload"):
        check_rate(run[key], total, key)
    return run


def steady_result(run):
    require(run["invalidPayload"]["passes"] == 0, "invalid HTTP 200 payloads")
    latencies = {}
    violations = []
    route_total = 0
    for route, (count, limit) in ROUTES.items():
        row = run[route]
        require(type(row["requests"]) is int and type(row["samples"]) is int
                and count <= row["requests"] == row["samples"] <= count + 1,
                f"wrong {route} request or sample count")
        route_total += row["requests"]
        value = row["p95Ms"]
        require(number(value), f"invalid {route} p95")
        latencies[route] = value
        if value >= limit:
            violations.append(route)
    require(route_total == run["requests"], "route request counts do not match total requests")
    error_rate = run["httpFailed"]["passes"] / run["requests"]
    if error_rate >= 0.01:
        violations.append("httpFailed")
    return {
        "endedAt": run["endedAt"], "p95Ms": latencies, "requests": run["requests"],
        "dropped": run["dropped"], "httpErrorRate": error_rate,
        "actualRps": run["requests"] * 1000 / run["elapsedMs"], "violations": violations,
    }


def compare(before, after):
    result = {}
    seen = set()
    passed = True
    for label, paths in (("before", before), ("after", after)):
        rows = []
        group = {}
        for path in paths:
            try:
                run = read_summary(path, "steady")
                for key in ("setupId", "baseUrl", "reportId", "scriptSha"):
                    require(result.setdefault(key, run[key]) == run[key], f"different {key}")
                for key in ("appSha", "expectedModelVersion"):
                    require(group.setdefault(key, run[key]) == run[key], f"different {key} within {label}")
                require(label == "before" or run["expectedModelVersion"], "after requires EIGHTD_EXPECTED_MODEL_VERSION")
                end = utc(run["endedAt"])
                require(end not in seen, "duplicate run")
                seen.add(end)
                rows.append(steady_result(run))
            except (ValueError, KeyError, TypeError) as exc:
                raise ValueError(f"{path}: {exc}") from exc
        group["runs"] = rows
        group["medianP95Ms"] = {key: median(row["p95Ms"][key] for row in rows) for key in ROUTES}
        result[label] = group
        passed &= all(not row["violations"] for row in rows)
    old = result["before"]["medianP95Ms"]
    new = result["after"]["medianP95Ms"]
    result["changePercent"] = {key: (new[key] - old[key]) / old[key] * 100 if old[key] else None
                               for key in ROUTES}
    return result, passed


def console_sample(line):
    # Some k6 console file sinks keep the log envelope even with --log-format=raw.
    if line.startswith("time=") and " level=info msg=" in line:
        message, _ = json.JSONDecoder().raw_decode(line.split(" level=info msg=", 1)[1])
        return json.loads(message)
    row = json.loads(line)
    if isinstance(row, dict) and row.get("source") == "console":
        return json.loads(row["msg"])
    return row


def read_samples(path, run):
    rows = []
    for line in path.read_text(encoding="utf-8-sig").splitlines():
        row = console_sample(line)
        require(row["reportId"] == run["reportId"], "wrong sample report ID")
        require(type(row["status"]) is int and (row["status"] == 0 or 100 <= row["status"] <= 599),
                "invalid HTTP status")
        require(type(row["timeout"]) is bool and type(row["contentOk"]) is bool, "invalid sample flags")
        require(not row["contentOk"] or (row["status"] == 200 and not row["timeout"]), "contradictory sample")
        row["time"] = utc(row["startedAt"])
        rows.append(row)
    require(len(rows) == run["requests"], "incomplete sample series")
    require(sum(r["status"] != 200 for r in rows) == run["httpFailed"]["passes"], "HTTP errors mismatch")
    require(sum(r["status"] == 200 and not r["contentOk"] for r in rows) == run["invalidPayload"]["passes"],
            "payload errors mismatch")
    rows.sort(key=lambda row: row["time"])
    for prev, row in zip(rows, rows[1:]):
        require(0.5 <= (row["time"] - prev["time"]).total_seconds() <= 1.5, "broken one-second cadence")
    end = utc(run["endedAt"])
    start = end - timedelta(milliseconds=run["elapsedMs"])
    require(abs((rows[0]["time"] - start).total_seconds()) <= 2 and rows[-1]["time"] <= end,
            "series outside summary time window")
    return rows


def continuity(summary, samples, revert_start, revert_end):
    run = read_summary(summary, "continuity")
    rows = read_samples(samples, run)
    revert = None
    require((revert_start is None) == (revert_end is None), "supply both revert timestamps")
    if revert_start is not None:
        revert = (utc(revert_end) - utc(revert_start)).total_seconds()
        require(revert >= 0, "revert ends before it starts")

    first = server = stable = None
    streak = longest = good = failures = 0
    for index, row in enumerate(rows):
        if not row["contentOk"]:
            first = first or row
            if row["status"] >= 500:
                server = server or row
            stable = None
            good = 0
            failures += 1
            streak += 1
            longest = max(streak, longest)
        else:
            streak = 0
            good += 1
            if first and not stable and good == 3:
                stable = rows[index - 2]
    def until_stable(row):
        return (stable["time"] - row["time"]).total_seconds() if row and stable else None

    return {
        "setupId": run["setupId"], "reportId": run["reportId"], "appSha": run["appSha"],
        "scriptSha": run["scriptSha"], "resolutionSeconds": 1, "samples": len(rows),
        "failedSamples": failures, "timeouts": sum(row["timeout"] for row in rows),
        "longestFailureStreak": longest, "firstFailureAt": first and first["startedAt"],
        "stableAt": stable and stable["startedAt"], "stableAtEnd": good >= 3,
        "disruptionSeconds": until_stable(first),
        "firstServerErrorAt": server and server["startedAt"],
        "serverErrorSeconds": until_stable(server), "revertSeconds": revert,
    }, good >= 3


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--before", type=Path, nargs=3)
    parser.add_argument("--after", type=Path, nargs=3)
    parser.add_argument("--continuity", type=Path, nargs=2, metavar=("SUMMARY", "SAMPLES"))
    parser.add_argument("--revert-start", help="UTC script revert start (ISO 8601, Z)")
    parser.add_argument("--revert-end", help="UTC script revert end (ISO 8601, Z)")
    args = parser.parse_args()
    try:
        if args.continuity:
            require(not (args.before or args.after), "run continuity separately")
            result, passed = continuity(*args.continuity, args.revert_start, args.revert_end)
        else:
            require(args.before and args.after, "supply --before and --after or --continuity")
            require(args.revert_start is None and args.revert_end is None, "revert requires --continuity")
            result, passed = compare(args.before, args.after)
        print(json.dumps(result, indent=2, allow_nan=False))
        return 0 if passed else 1
    except (OSError, ValueError, TypeError, KeyError, OverflowError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    raise SystemExit(main())
