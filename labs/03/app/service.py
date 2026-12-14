"""Three small, stateless 8D lab services. No production data or API keys."""
import json
import os
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlencode, urlsplit
from urllib.request import urlopen

from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest

ROLE = os.environ["ROLE"]
requests = Counter("eightd_http_requests", "Completed business requests", ["code"])
duration = Histogram("eightd_http_request_duration_seconds", "Business request duration")
for code in ("200", "503"):
    requests.labels(code)


def call(service, path):
    with urlopen(f"http://{service}:8080{path}", timeout=1.2) as response:
        return json.load(response)


def respond(path):
    url = urlsplit(path)
    if ROLE == "reports" and url.path == "/reports/8":
        return 200, {"id": 8, "defect": "seal leak"}
    if ROLE == "classifier" and url.path == "/classify":
        defect = parse_qs(url.query).get("defect", [""])[0]
        return 200, {"category": "sealing" if "leak" in defect else "other"}
    if ROLE == "gateway" and url.path == "/reports/8":
        try:
            report = call("reports", url.path)
            label = call("classifier", "/classify?" + urlencode({"defect": report["defect"]}))
            return 200, {**report, **label}
        except (OSError, ValueError):
            return 503, {"error": "upstream unavailable"}
    return 404, {"error": "unknown route"}


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        mime = "application/json"
        if self.path == "/metrics":
            code, body, mime = 200, generate_latest(), CONTENT_TYPE_LATEST
        elif self.path == "/healthz":
            code, body = 200, b'{"ok":true}'
        else:
            start = time.monotonic()
            code, result = respond(self.path)
            body = json.dumps(result).encode()
            duration.observe(time.monotonic() - start)
            requests.labels(str(code)).inc()
        self.send_response(code)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
