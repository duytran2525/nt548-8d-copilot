"""Isolated SMTP mailbox and Slack-compatible HTTP sink. No external delivery."""
import json
from datetime import datetime, timezone
from email import policy
from email.parser import BytesParser
from http.server import BaseHTTPRequestHandler, HTTPServer

from aiosmtpd.controller import Controller


def record(channel, subject):
    # Keep only lab metadata. Never log a URL, mailbox, password or raw request.
    parts = subject.split()
    if len(parts) != 2 or parts[0] not in {"firing", "resolved"} or not parts[1].startswith("NT548"):
        return False
    print(json.dumps(dict(time=datetime.now(timezone.utc).isoformat(), channel=channel,
                          status=parts[0], alert=parts[1])), flush=True)
    return True


class Mailbox:
    async def handle_DATA(self, server, session, envelope):
        mail = BytesParser(policy=policy.default).parsebytes(envelope.content)
        if "student@nt548.test" in envelope.rcpt_tos and record("smtp", mail["Subject"] or ""):
            return "250 OK"
        return "550 Unexpected lab mail"


class SlackSink(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_POST(self):
        data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        ok = self.path == "/slack" and record("slack-test", data["attachments"][0]["title"])
        self.send_response(200 if ok else 400)
        self.send_header("Content-Length", "2")
        self.end_headers()
        self.wfile.write(b"ok" if ok else b"no")

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    smtp = Controller(Mailbox(), hostname="0.0.0.0", port=1025)
    smtp.start()
    HTTPServer(("0.0.0.0", 8080), SlackSink).serve_forever()
