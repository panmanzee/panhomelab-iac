#!/usr/bin/env python3
# PNG of the overview dashboard, taken with headless Chromium (Grafana has no image renderer here).
# env: DASH (dashboard uid, default homelab-overview), RANGE (default 1h), GRAFANA_URL (https://host:8451/), GRAFANA_TOKEN_FILE (viewer service-account token), CHROME (browser binary), OUT
import os
import time

from playwright.sync_api import sync_playwright

url = os.environ["GRAFANA_URL"].rstrip("/")
token = open(os.environ["GRAFANA_TOKEN_FILE"]).read().strip()
out = os.environ.get("OUT", "docs/img/homelab-dashboard.png")
dash = os.environ.get("DASH", "homelab-overview")
range_ = os.environ.get("RANGE", "1h")
page_url = f"{url}/d/{dash}/{dash}?orgId=1&kiosk&from=now-{range_}&to=now"

with sync_playwright() as p:
    browser = p.chromium.launch(executable_path=os.environ.get("CHROME"), args=["--no-sandbox"])
    ctx = browser.new_context(viewport={"width": 1500, "height": 1900}, extra_http_headers={"Authorization": f"Bearer {token}"})
    page = ctx.new_page()
    page.goto(page_url, wait_until="load", timeout=90000)
    time.sleep(30)
    os.makedirs(os.path.dirname(out), exist_ok=True)
    page.screenshot(path=out)
    browser.close()
print("wrote", out)
