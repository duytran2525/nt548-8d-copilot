"""Build Secrets on stdin, without storing credentials in Git, files or command arguments."""
import json
import os
import secrets
import subprocess
import sys


def create(name, data):
    obj = {"apiVersion": "v1", "kind": "Secret", "metadata": {"name": name},
           "type": "Opaque", "stringData": data}
    subprocess.run(["kubectl", "-n", "monitoring", "create", "-f", "-"],
                   input=json.dumps(obj), text=True, check=True)


def config(live):
    title = "{{ .Status }} {{ .CommonLabels.alertname }}"
    path = "/etc/alertmanager/secrets/lab3-notify/"
    slack = {"api_url_file": path + "slack-url", "send_resolved": True, "title": title,
             "text": "{{ .CommonAnnotations.summary }} | {{ .CommonAnnotations.description }}"}
    email = {"send_resolved": True, "headers": {"Subject": title}}
    if live:
        url = os.environ["SLACK_WEBHOOK_URL"]
        if not url.startswith("https://hooks.slack.com/services/"):
            raise ValueError("Expected a Slack incoming webhook")
        email.update(to=os.environ["SMTP_TO"], smarthost=os.environ["SMTP_HOSTPORT"],
                     auth_username=os.environ["SMTP_USER"], require_tls=True,
                     auth_password_file=path + "smtp-password")
        email["from"] = os.environ["SMTP_FROM"]
        credentials = {"slack-url": url, "smtp-password": os.environ["SMTP_PASSWORD"]}
        if not all([email["to"], email["smarthost"], email["auth_username"],
                    email["from"], credentials["smtp-password"]]):
            raise ValueError("Empty SMTP input")
    else:
        email.update(to="student@nt548.test", smarthost="receiver.monitoring.svc:1025", require_tls=False)
        email["from"] = "alertmanager@nt548.test"
        credentials = {"slack-url": "http://receiver.monitoring.svc:8080/slack"}
    am = {"route": {"receiver": "discard", "group_by": ["alertname"], "group_wait": "2s",
                    "group_interval": "5s", "repeat_interval": "1h",
                    "routes": [{"matchers": ['lab="nt548"'], "receiver": "lab3"}]},
          "receivers": [{"name": "discard"}, {"name": "lab3", "slack_configs": [slack],
                                              "email_configs": [email]}]}
    return credentials, am


if __name__ == "__main__":
    if sys.argv[1:] not in (["test"], ["live"]):
        sys.exit("Choose test or live explicitly")
    creds, settings = config(sys.argv[1] == "live")
    create("lab3-notify", creds)
    create("lab3-alertmanager-config", {"alertmanager.yaml": json.dumps(settings)})
    create("lab3-grafana-admin", {"admin-user": "admin", "admin-password": secrets.token_urlsafe(32)})
