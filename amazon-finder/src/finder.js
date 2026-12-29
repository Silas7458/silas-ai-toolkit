// finder.js - the public API: search(query) and product(asinOrUrl).
// Orchestrates browser fetch -> cheerio parse -> rank. ASCII only.

import { fetchHtml, closeBrowser } from "./browser.js";
import { parseSearch, parseProduct } from "./parse.js";
import { rankResults, pickTop } from "./rank.js";

export { closeBrowser };

const HOST = "www.amazon.com";

// Short in-process cache for product detail, keyed by ASIN, to avoid refetching
// the same page within one session (e.g. search then inspect the top pick).
const productCache = new Map();
const PRODUCT_TTL_MS = 5 * 60 * 1000;

export function extractAsin(input) {
  if (!input) return null;
  const s = String(input).trim();
  // Bare ASIN.
  if (/^[A-Z0-9]{10}$/.test(s)) return s;
  // From a URL (/dp/XXXX, /gp/product/XXXX, ?asin=XXXX).
  const m =
    s.match(/\/(?:dp|gp\/product|gp\/aw\/d)\/([A-Z0-9]{10})/i) ||
    s.match(/[?&]asin=([A-Z0-9]{10})/i);
  return m ? m[1].toUpperCase() : null;
}

export async function search(query, opts = {}) {
  const { max = 8 } = opts;
  const url = `https://${HOST}/s?k=${encodeURIComponent(query)}`;
  const { html, blocked } = await fetchHtml(url);
  if (blocked || !html) {
    return { query, blocked: true, count: 0, sponsoredCount: 0, topPick: null, results: [] };
  }

  const all = parseSearch(html, { host: HOST, limit: 40 });
  const ranked = rankResults(all, query);
  const top = pickTop(ranked);

  return {
    query,
    blocked: false,
    count: all.length,
    sponsoredCount: all.filter((r) => r.sponsored).length,
    topPick: top,
    results: ranked.slice(0, max),
  };
}

export async function product(asinOrUrl, opts = {}) {
  const { fresh = false } = opts;
  const asin = extractAsin(asinOrUrl);
  if (!asin) {
    return { blocked: false, error: `Could not read an ASIN from "${asinOrUrl}"`, asin: null };
  }

  if (!fresh) {
    const hit = productCache.get(asin);
    if (hit && Date.now() - hit.at < PRODUCT_TTL_MS) return hit.data;
  }

  const url = `https://${HOST}/dp/${asin}`;
  const { html, blocked } = await fetchHtml(url);
  if (blocked || !html) return { blocked: true, asin, url };

  const data = { blocked: false, ...parseProduct(html, { asin, host: HOST }) };
  productCache.set(asin, { at: Date.now(), data });
  return data;
}
