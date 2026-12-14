"""Run from labs/03. All HTTP checks go through the validated Cilium TLS listener."""
import json
import os
import subprocess
import sys
import time
from base64 import b64decode
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import urlencode

ROOT = Path(__file__).resolve().parent
STATE = ROOT.parent / ".local" / "lab3"
EVIDENCE = STATE / "evidence"
os.environ["KUBECONFIG"] = str(STATE / "kubeconfig")
ALERT = "NT548HighErrorRate"
LOG = []


def run(*args, stdin=None):
    return subprocess.check_output(args, text=True, input=stdin, timeout=20).strip()


def k(*args):
    return run("kubectl", *args)


def note(step, data):
    event = dict(time=datetime.now(timezone.utc).isoformat(), step=step, result=data)
    print(json.dumps(event, ensure_ascii=False), flush=True)
    LOG.append(event)
    (EVIDENCE / "checks.json").write_text(json.dumps(LOG, indent=2, ensure_ascii=False) + "\n")


def wait(label, fn, timeout=150):
    end = time.monotonic() + timeout
    last = None
    while time.monotonic() < end:
        try:
            last = fn()
            if last:
                return last
        except (subprocess.CalledProcessError, json.JSONDecodeError, KeyError, subprocess.TimeoutExpired) as exc:
            last = type(exc).__name__
        time.sleep(4)
    raise RuntimeError(f"{label} not ready, last observation: {last!r}")


def password():
    return b64decode(k("-n", "monitoring", "get", "secret", "lab3-grafana-admin",
                       "-o", "jsonpath={.data.admin-password}")).decode()


def https(service, path, auth=False):
    host = service + ".nt548.test"
    config = f'user = "admin:{password()}"\n' if auth else ""
    return run("curl", "-q", "-fsS", "--max-time", "8", "--noproxy", "*",
               "--cacert", str(STATE / "tls.crt"), "--resolve", f"{host}:8443:127.0.0.1",
               "-K", "-", f"https://{host}:8443{path}", stdin=config)


def prom(path):
    return json.loads(https("prometheus", "/api/v1/" + path))["data"]


def query(expr):
    return prom("query?" + urlencode({"query": expr}))["result"]


def targets():
    active = prom("targets?state=active")["activeTargets"]
    result = {t["labels"]["service"]: t["health"] for t in active
              if t["scrapePool"].startswith("serviceMonitor/monitoring/eightd/") and
              t["scrapeUrl"].endswith("/metrics")}
    return result if result == {"gateway": "up", "reports": "up", "classifier": "up"} else None


def dashboards():
    for file in sorted((ROOT / "dashboards").glob("*.json")):
        uid = file.stem
        path = "/api/dashboards/uid/" + uid
        dash = wait(uid, lambda: json.loads(https("grafana", path, True))["dashboard"])
        assert len(dash["panels"]) >= 4
        result = {}
        if uid == "nt548-cluster":
            assert "namespace" in [v["name"] for v in dash["templating"]["list"]]
        for panel in dash["panels"]:
            expr = panel["targets"][0]["expr"].replace("$namespace", "eightd")
            samples = wait(expr, lambda: [s for s in query(expr) if s["value"][1] != "NaN"])
            result[panel["title"]] = [s["value"][1] for s in samples]
        note(uid, result)


def health():
    return next((a["state"] for a in prom("alerts")["alerts"] if a["labels"]["alertname"] == ALERT), "inactive")


def am_active():
    alerts = json.loads(https("alertmanager", "/api/v2/alerts"))
    return any(a["labels"]["alertname"] == ALERT and a["status"]["state"] == "active" for a in alerts)


def deliveries():
    # Count successful integration requests, independent of the in-cluster receipt logs.
    lines = https("alertmanager", "/metrics").splitlines()
    result = {}
    for channel in ("email", "slack"):
        def counter(metric):
            return sum(float(s.split()[1]) for s in lines
                       if s.startswith("alertmanager_notification_requests_" + metric + "{")
                       and f'integration="{channel}"' in s)
        result[channel] = counter("total") - counter("failed_total")
    return result


def sent_since(before):
    now = deliveries()
    return now if all(now[ch] > before[ch] for ch in before) else None


def receipts(status):
    lines = k("-n", "monitoring", "logs", "deploy/receiver", "--since=10m").splitlines()
    events = [json.loads(line) for line in lines if line.startswith("{")]
    found = [e for e in events if e["alert"] == ALERT and e["status"] == status and e["time"] >= LOG[0]["time"]]
    return found if {e["channel"] for e in found} == {"slack-test", "smtp"} else None


def report():
    cmd = """import urllib.request,urllib.error
try:
    with urllib.request.urlopen("http://gateway:8080/reports/8",timeout=4) as r:
        print(r.status,r.read().decode())
except urllib.error.HTTPError as e:
    print(e.code,e.read().decode())"""
    return k("-n", "eightd", "exec", "deploy/traffic", "--", "python", "-c", cmd)


def check_report(code):
    value = report()
    return value if value.startswith(str(code) + " ") else None


def verify(mode):
    if k("config", "current-context") != "kind-nt548-lab3":
        sys.exit("Refusing to change a different cluster")
    EVIDENCE.mkdir(parents=True, exist_ok=True)
    note("mode", mode)
    for service, path, marker in [("prometheus", "/-/ready", "Ready"),
                                  ("alertmanager", "/-/ready", "OK"),
                                  ("grafana", "/api/health", "database")]:
        wait(service, lambda: marker.lower() in https(service, path).lower())
        note("TLS", f"{service}.nt548.test:8443{path} OK")
    note("ServiceMonitor", wait("three scrape targets", targets))
    rules = wait("rules", lambda: next(([r["name"] for r in g["rules"]] for g in prom("rules")["groups"]
                                        if g["name"] == "nt548.eightd"), None))
    assert set(rules) == {"NT548GatewayUnavailable", ALERT, "NT548GatewaySlow"}
    note("PrometheusRule", rules)
    note("node exporter", wait("node exporter", lambda: len(query("node_uname_info"))))
    normal = wait("normal", lambda: check_report(200))
    assert json.loads(normal.split(" ", 1)[1]) == {"id": 8, "defect": "seal leak", "category": "sealing"}
    note("initial", normal)
    dashboards()
    wait("clean baseline", lambda: health() == "inactive" and not am_active())
    assert k("-n", "eightd", "get", "deployment/classifier", "-o", "jsonpath={.spec.replicas}") == "1"
    before = deliveries()
    try:
        k("-n", "eightd", "scale", "deployment/classifier", "--replicas=0")
        note("fault", wait("HTTP 503", lambda: check_report(503)))
        wait("Firing", lambda: health() == "firing" and am_active())
        note(ALERT, "firing / Alertmanager active")
        firing = wait("successful notification requests", lambda: sent_since(before))
        note("Alertmanager successful requests at firing", firing)
        if mode == "test":
            note("received firing", wait("both receivers firing", lambda: receipts("firing")))
    finally:
        k("-n", "eightd", "scale", "deployment/classifier", "--replicas=1")
    note("recovery", wait("recovery", lambda: check_report(200) == normal and normal))
    note("ServiceMonitor after recovery", wait("three targets after recovery", targets))
    wait("recovery", lambda: health() == "inactive" and not am_active())
    note(ALERT, "inactive")
    note("Alertmanager successful requests at resolve",
         wait("successful resolve requests", lambda: sent_since(firing)))
    if mode == "test":
        note("received resolved", wait("both receivers resolved", lambda: receipts("resolved")))
    else:
        note("live", "Check both external inboxes for delivery. No receipt claimed.")
    note("checks", "passed")


if __name__ == "__main__":
    os.chdir(ROOT)
    if sys.argv[1:] not in (["test"], ["live"]):
        sys.exit("Choose test or live explicitly")
    verify(sys.argv[1])
