"""Internal Alertmanager webhook receiver for NT548 O2 verification.

Accepts native Alertmanager webhook JSON on POST /alerts without sending any
external notifications. Logs only sanitized alert metadata with UTC timestamps.
"""
import json
import os
import threading
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MAX_BODY_BYTES = 65536
MAX_EVENTS = 500
_lock = threading.Lock()
_events = []


def sanitize_payload(payload: dict) -> list[dict]:
    if not isinstance(payload, dict):
        raise ValueError("Payload must be a JSON object")
    alerts = payload.get("alerts")
    if not isinstance(alerts, list):
        raise ValueError("Payload must include an alerts list")
    received_at = datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")
    records = []
    for item in alerts:
        if not isinstance(item, dict):
            continue
        labels = item.get("labels") if isinstance(item.get("labels"), dict) else {}
        status = str(item.get("status", "unknown"))
        if status not in {"firing", "resolved"}:
            raise ValueError(f"Unexpected alert status: {status}")
        alertname = str(labels.get("alertname", ""))
        if not alertname:
            raise ValueError("Alert missing alertname label")
        record = {
            "receivedAt": received_at,
            "status": status,
            "alertname": alertname,
            "severity": str(labels.get("severity", "")),
            "check": str(labels.get("check", "")),
            "startsAt": str(item.get("startsAt", "")),
            "endsAt": str(item.get("endsAt", "")),
        }
        records.append(record)
    return records


def record_events(records: list[dict]) -> None:
    with _lock:
        for record in records:
            _events.append(record)
            print(json.dumps(record, ensure_ascii=False), flush=True)
        if len(_events) > MAX_EVENTS:
            del _events[:-MAX_EVENTS]


class ReceiverHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def _send_json(self, code: int, body: object) -> None:
        encoded = json.dumps(body).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(encoded)))
        self.end_headers()
        self.wfile.write(encoded)

    def do_GET(self) -> None:
        if self.path == "/health":
            self._send_json(200, {"status": "ok"})
            return
        if self.path == "/events":
            with _lock:
                snapshot = list(_events)
            self._send_json(200, {"events": snapshot})
            return
        self._send_json(404, {"error": "not found"})

    def do_POST(self) -> None:
        if self.path != "/alerts":
            self._send_json(404, {"error": "not found"})
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            self._send_json(400, {"error": "invalid content-length"})
            return
        if length <= 0 or length > MAX_BODY_BYTES:
            self._send_json(400, {"error": "invalid body size"})
            return
        try:
            payload = json.loads(self.rfile.read(length).decode("utf-8"))
            records = sanitize_payload(payload)
        except (UnicodeDecodeError, json.JSONDecodeError, ValueError) as exc:
            self._send_json(400, {"error": str(exc)})
            return
        record_events(records)
        self._send_json(200, {"accepted": len(records)})

    def log_message(self, format: str, *args) -> None:
        return


def main() -> None:
    port = int(os.environ.get("PORT", "8080"))
    server = ThreadingHTTPServer(("0.0.0.0", port), ReceiverHandler)
    print(json.dumps({"status": "listening", "port": port}), flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
