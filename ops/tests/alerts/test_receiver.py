import importlib.util
import json
import threading
import unittest
import urllib.error
import urllib.request
from pathlib import Path


spec = importlib.util.spec_from_file_location(
    "alert_receiver",
    Path(__file__).resolve().parent / "receiver.py",
)
receiver = importlib.util.module_from_spec(spec)
spec.loader.exec_module(receiver)


class AlertReceiverTest(unittest.TestCase):
    def setUp(self):
        receiver._events.clear()
        self.server = receiver.ThreadingHTTPServer(("127.0.0.1", 0), receiver.ReceiverHandler)
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()

    def _post(self, path, payload):
        req = urllib.request.Request(
            f"http://127.0.0.1:{self.port}{path}",
            data=json.dumps(payload).encode("utf-8"),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=5) as resp:
            return resp.status, json.loads(resp.read().decode("utf-8"))

    def _get(self, path):
        with urllib.request.urlopen(f"http://127.0.0.1:{self.port}{path}", timeout=5) as resp:
            return resp.status, json.loads(resp.read().decode("utf-8"))

    def test_accepts_firing_and_resolved_webhook_and_sanitizes(self):
        payload = {
            "version": "4",
            "status": "firing",
            "alerts": [
                {
                    "status": "firing",
                    "labels": {
                        "alertname": "NT548ReportsDown",
                        "severity": "critical",
                        "check": "reports-api",
                        "secret_token": "should-not-be-logged",
                    },
                    "annotations": {"summary": "API down"},
                    "startsAt": "2026-12-19T16:00:00Z",
                    "endsAt": "0001-01-01T00:00:00Z",
                },
                {
                    "status": "resolved",
                    "labels": {
                        "alertname": "NT548ReportsDown",
                        "severity": "critical",
                        "check": "reports-api",
                    },
                    "startsAt": "2026-12-19T16:00:00Z",
                    "endsAt": "2026-12-19T16:01:00Z",
                },
            ],
        }
        code, body = self._post("/alerts", payload)
        self.assertEqual(code, 200)
        self.assertEqual(body, {"accepted": 2})

        code, events_body = self._get("/events")
        self.assertEqual(code, 200)
        events = events_body["events"]
        self.assertEqual(len(events), 2)
        self.assertEqual(events[0]["status"], "firing")
        self.assertEqual(events[1]["status"], "resolved")
        self.assertNotIn("secret_token", json.dumps(events))
        self.assertTrue(events[0]["receivedAt"].endswith("Z"))

    def test_rejects_invalid_status(self):
        with self.assertRaises(urllib.error.HTTPError) as ctx:
            self._post("/alerts", {"alerts": [{"status": "silenced", "labels": {"alertname": "X"}}]})
        self.assertEqual(ctx.exception.code, 400)

    def test_health_endpoint(self):
        code, body = self._get("/health")
        self.assertEqual(code, 200)
        self.assertEqual(body, {"status": "ok"})


if __name__ == "__main__":
    unittest.main()
