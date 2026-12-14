"""Capture the two provisioned Grafana dashboards from the local Cilium endpoint."""
import base64
import hashlib
import subprocess
from playwright.sync_api import sync_playwright
from verify import EVIDENCE, STATE, password

public = subprocess.check_output(["openssl", "x509", "-in", str(STATE / "tls.crt"), "-pubkey", "-noout"])
der = subprocess.check_output(["openssl", "pkey", "-pubin", "-outform", "DER"], input=public)
fingerprint = base64.b64encode(hashlib.sha256(der).digest()).decode()
with sync_playwright() as pw:
    browser = pw.chromium.launch(channel="chrome", args=[
        "--host-resolver-rules=MAP *.nt548.test 127.0.0.1",
        "--ignore-certificate-errors-spki-list=" + fingerprint,
    ])
    origin = "https://grafana.nt548.test:8443"
    context = browser.new_context(viewport={"width": 1440, "height": 1030}, locale="en-US")
    # Grafana's session cookie is not written to disk.
    page = context.new_page()
    page.on("pageerror", lambda error: print("Browser error:", error.name))
    page.goto(origin + "/login")
    page.locator('input[name="user"]').fill("admin")
    page.locator('input[name="password"]').fill(password())
    page.locator('button[type="submit"]').click()
    page.wait_for_url(lambda url: "/login" not in url, timeout=20000)
    page.set_default_timeout(30000)
    for uid in ["nt548-cluster", "nt548-eightd"]:
        page.goto(f"{origin}/d/{uid}/lab?from=now-3m&to=now&kiosk&theme=light&var-namespace=eightd")
        page.locator("canvas").first.wait_for(state="visible", timeout=40000)
        page.wait_for_timeout(5500)
        if page.get_by_text("No data", exact=True).count():
            raise RuntimeError(f"{uid} has an empty panel")
        page.screenshot(path=str(EVIDENCE / (uid + ".png")))
    browser.close()
