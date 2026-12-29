// browser.js - fetch Amazon HTML with a real Chrome (clears the soft "checkpoint"
// interstitial that plain HTTP scrapers trip on) and a persistent profile so the
// clearance cookie sticks across runs. ASCII only (no-unicode-in-scripts hook).

import { chromium } from "playwright-core";
import os from "node:os";
import path from "node:path";
import fs from "node:fs";

const PROFILE_DIR = path.join(os.homedir(), ".amazon-finder", "profile");
const DIAG_DIR = path.join(os.homedir(), ".amazon-finder", "diag");

// A current, ordinary desktop Chrome UA. Kept realistic on purpose.
const UA =
  "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
  "(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";

let ctxPromise = null;
let idleTimer = null;
let activeCount = 0;
let closing = null;

// Close the resident browser after this many ms with no fetch in flight, so the
// long-lived MCP server does not keep ~350 MB of Chrome resident between lookups.
// The CLI closes explicitly on exit regardless. 0 disables; override with the
// AMAZON_FINDER_IDLE_MS env var. Default 3 minutes.
const IDLE_MS = Number(process.env.AMAZON_FINDER_IDLE_MS) >= 0
  ? Number(process.env.AMAZON_FINDER_IDLE_MS)
  : 180000;

function clearIdle() {
  if (idleTimer) {
    clearTimeout(idleTimer);
    idleTimer = null;
  }
}

function armIdle() {
  clearIdle();
  if (!(IDLE_MS > 0)) return;
  idleTimer = setTimeout(() => {
    if (activeCount === 0) closeBrowser().catch(() => {});
  }, IDLE_MS);
  // Do not let the idle timer by itself keep the process alive (matters for CLI).
  if (idleTimer && typeof idleTimer.unref === "function") idleTimer.unref();
}

function ensureDir(p) {
  try {
    fs.mkdirSync(p, { recursive: true });
  } catch {
    // ignore
  }
}

async function getContext() {
  // If an idle shutdown is in progress, wait for it to finish releasing the
  // persistent-profile lock before launching a fresh context on the same dir.
  if (closing) await closing.catch(() => {});
  if (!ctxPromise) {
    ensureDir(PROFILE_DIR);
    ctxPromise = chromium.launchPersistentContext(PROFILE_DIR, {
      channel: "chrome", // use the installed Google Chrome, not bundled Chromium
      headless: true,
      viewport: { width: 1366, height: 900 },
      userAgent: UA,
      locale: "en-US",
      timezoneId: "America/Chicago",
      args: ["--disable-blink-features=AutomationControlled"],
    });
  }
  return ctxPromise;
}

// Is this URL/title one of Amazon's bot gates rather than the page we asked for?
function isChallenge(url, title) {
  if (/\/(checkpoint|errors\/validateCaptcha)/i.test(url || "")) return true;
  if (/robot check|captcha|type the characters|sorry/i.test(title || "")) return true;
  return false;
}

/**
 * Fetch a URL's fully-rendered HTML.
 * Returns { html, url, blocked }. On a bot gate we retry the same URL up to
 * `retries` times (the first bounce sets a cookie that the retry rides through),
 * then give up and report blocked instead of looping forever.
 */
export async function fetchHtml(url, opts = {}) {
  const { retries = 2, timeout = 35000, diag = true } = opts;
  clearIdle(); // a request arrived: cancel any pending idle shutdown
  activeCount += 1;
  const ctx = await getContext();
  const page = await ctx.newPage();
  // Speed + lower footprint: skip heavy media. We still read image URLs from the
  // DOM attributes, so blocking the bytes costs us nothing.
  await page.route("**/*", (route) => {
    const t = route.request().resourceType();
    if (t === "image" || t === "media" || t === "font") return route.abort();
    return route.continue();
  });

  try {
    let html = "";
    let finalUrl = url;
    let challenged = false;

    for (let attempt = 0; attempt <= retries; attempt++) {
      await page.goto(url, { waitUntil: "domcontentloaded", timeout });
      finalUrl = page.url();
      const title = await page.title().catch(() => "");

      if (isChallenge(finalUrl, title)) {
        challenged = true;
        // Let the checkpoint set its cookie, jitter a little, then re-request.
        await page.waitForTimeout(700 + Math.floor(Math.random() * 700));
        continue;
      }

      html = await page.content();
      finalUrl = page.url();
      challenged = false;
      break;
    }

    const blocked = challenged && !html;
    if (blocked && diag) {
      // Save a diagnostic snapshot so a future break is debuggable.
      ensureDir(DIAG_DIR);
      const stamp = new Date().toISOString().replace(/[:.]/g, "-");
      try {
        fs.writeFileSync(
          path.join(DIAG_DIR, `blocked-${stamp}.html`),
          await page.content(),
        );
      } catch {
        // ignore
      }
    }

    return { html, url: finalUrl, blocked };
  } finally {
    await page.close().catch(() => {});
    activeCount -= 1;
    if (activeCount === 0) armIdle(); // nothing in flight: start the idle countdown
  }
}

export async function closeBrowser() {
  clearIdle();
  if (!ctxPromise) return;
  const p = ctxPromise;
  ctxPromise = null; // free the slot immediately so getContext() waits on `closing`
  closing = (async () => {
    try {
      const c = await p.catch(() => null);
      if (c) await c.close().catch(() => {});
    } finally {
      closing = null;
    }
  })();
  await closing;
}
