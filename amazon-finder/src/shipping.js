// shipping.js - turn Amazon delivery phrases into day counts and a speed verdict.
// This is the piece that separates "here in 2 days with Prime" from "3 weeks
// from overseas". ASCII only.

const MONTHS = {
  jan: 0, feb: 1, mar: 2, apr: 3, may: 4, jun: 5,
  jul: 6, aug: 7, sep: 8, oct: 9, nov: 10, dec: 11,
};

function squish(s) {
  return s ? String(s).replace(/\s+/g, " ").trim() : "";
}

// Convert one date token ("Today", "Tomorrow", "Dec 30", "January 3") to the
// number of days from `now`. Amazon omits the year, so we pick the next
// occurrence (a parsed date in the past rolls forward a year).
export function daysUntil(token, now = new Date()) {
  if (!token) return null;
  const s = token.toLowerCase();
  if (/\btoday\b/.test(s)) return 0;
  if (/\btomorrow\b|\bovernight\b/.test(s)) return 1;
  const m = s.match(/\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+(\d{1,2})\b/);
  if (!m) return null;
  const mon = MONTHS[m[1]];
  const day = parseInt(m[2], 10);
  if (mon == null || !day) return null;
  const base = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  let target = new Date(now.getFullYear(), mon, day);
  let diff = Math.round((target - base) / 86400000);
  if (diff < 0) {
    target = new Date(now.getFullYear() + 1, mon, day);
    diff = Math.round((target - base) / 86400000);
  }
  return diff;
}

// Scan a delivery blurb for every date token, returning fastest/standard day
// counts and whether Prime is mentioned.
export function extractDelivery(text, now = new Date()) {
  const clean = squish(text);
  if (!clean) return { raw: null, fastestDays: null, standardDays: null, prime: false };
  const prime = /\bprime\b/i.test(clean);
  const re = /\b(?:today|tomorrow|overnight)\b|\b(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+\d{1,2}\b/gi;
  const days = [];
  let m;
  while ((m = re.exec(clean))) {
    const d = daysUntil(m[0], now);
    if (d != null) days.push(d);
  }
  return {
    raw: clean,
    fastestDays: days.length ? Math.min(...days) : null,
    standardDays: days.length ? Math.max(...days) : null,
    prime,
  };
}

// Combine delivery timing, Prime, and fulfiller into a single verdict.
// speed: fast (<= 4 days) | standard (5-9) | slow (>= 10) | unknown
export function classifyShipping(info) {
  const { prime = false, shipsFrom = null, fastestDays = null, standardDays = null, globalNotice = false } = info || {};
  const amazonFulfilled = /amazon/i.test(shipsFrom || "");
  const eta = fastestDays != null ? fastestDays : standardDays;

  let speed = "unknown";
  if (eta != null) {
    if (eta <= 4) speed = "fast";
    else if (eta >= 10) speed = "slow";
    else speed = "standard";
  } else if (prime || amazonFulfilled) {
    speed = "fast";
  }

  // Overseas / slow-boat risk: long ETA, no date at all with a third-party
  // seller, an import/global-store notice, or an explicit slow verdict from a
  // non-Amazon fulfiller.
  let overseasRisk = false;
  if (globalNotice) overseasRisk = true;
  if (eta != null && eta >= 10 && !amazonFulfilled) overseasRisk = true;
  if (eta == null && !prime && !amazonFulfilled) overseasRisk = true;

  return { speed, overseasRisk, etaDays: eta, standardDays, prime: prime || amazonFulfilled };
}
