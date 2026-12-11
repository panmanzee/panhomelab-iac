#!/usr/bin/env node
/**
 * Capture headless Chromium screenshots of the live Homelab Hub over Tailscale.
 * Usage: HUB_URL=https://<hub-host>:8448/ capture-hub.mjs <out-dir>
 */
import fs from "node:fs";
import path from "node:path";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const pwPath = process.env.PW_MODULE_PATH || "/root/.cache/adp-demo/pw/node_modules/playwright";
const { chromium } = require(pwPath);

const outDir = process.argv[2] || ".demo-cache/frames";
const baseUrl = process.env.HUB_URL;
if (!baseUrl) {
  console.error("HUB_URL is not set: export HUB_URL=https://<hub-host>:8448/ (the tailnet URL of your Homelab Hub)");
  process.exit(2);
}
const chromePath =
  process.env.CHROME_PATH ||
  "/root/.cache/ms-playwright/chromium-1255/chrome-linux64/chrome";

// CSP blocks injected <style>, so hide elements through the DOM instead
async function hidePrivate(page) {
  await page.evaluate(() => {
    for (const sel of ["#ov-quota", "#sec-jobs", "#sec-skills", "button.nav-btn[data-target='sec-jobs']", "button.nav-btn[data-target='sec-skills']"]) {
      document.querySelectorAll(sel).forEach((el) => el.style.setProperty("display", "none", "important"));
    }
  });
  await page.waitForTimeout(300);
}

async function main() {
  fs.mkdirSync(outDir, { recursive: true });
  const browser = await chromium.launch({
    executablePath: fs.existsSync(chromePath) ? chromePath : undefined,
    headless: true,
    args: ["--no-sandbox", "--disable-gpu", "--disable-dev-shm-usage"],
  });

  try {
    const context = await browser.newContext({
      viewport: { width: 1410, height: 898 },
      ignoreHTTPSErrors: true,
      deviceScaleFactor: 1,
    });
    const page = await context.newPage();

    await page.goto(baseUrl, { waitUntil: "networkidle", timeout: 30000 });
    await page.waitForFunction(
      () => {
        const el = document.getElementById("updated-at");
        return el && el.textContent && !el.textContent.includes("Loading");
      },
      null,
      { timeout: 20000 }
    );
    await page.waitForTimeout(1500);
    // keep the demo about the homelab: hide the AI-quota card and the jobs/skills panels
    await hidePrivate(page);

    const overviewPath = path.join(outDir, "04-hub-overview.png");
    await page.screenshot({ path: overviewPath, fullPage: false });
    console.log("Saved", overviewPath);

    for (const [target, fname, scrollBottom] of [
      ["sec-storage", "05-hub-storage.png", false],
      ["sec-backups", "06-hub-backups.png", true],
    ]) {
      const btn = page.locator(`button.nav-btn[data-target="${target}"]`);
      if (await btn.count()) {
        await btn.click();
        await page.waitForTimeout(700);
        if (scrollBottom) {
          await page.evaluate(() => {
            const ms = document.getElementById("main-scroll");
            if (ms) ms.scrollTop = ms.scrollHeight;
          });
          await page.waitForTimeout(300);
        }
        await hidePrivate(page);
        const p = path.join(outDir, fname);
        await page.screenshot({ path: p, fullPage: false });
        console.log("Saved", p);
      }
    }
  } finally {
    await browser.close();
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
