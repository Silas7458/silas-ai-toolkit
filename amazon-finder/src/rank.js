// rank.js - turn a raw result list into a ranked one that puts the item you
// actually searched for on top, and pushes paid placements down. This is the
// piece that answers "which one was I supposed to get". ASCII only.

function tokenize(s) {
  return String(s || "")
    .toLowerCase()
    .replace(/[^a-z0-9\s.+-]/g, " ")
    .split(/\s+/)
    .filter(Boolean);
}

export function scoreItem(item, queryTokens) {
  const title = (item.title || "").toLowerCase();
  let score = 0;

  // Query-term coverage: how many of the user's words are in the title.
  let hits = 0;
  for (const tok of queryTokens) {
    if (title.includes(tok)) hits += 1;
  }
  const coverage = queryTokens.length ? hits / queryTokens.length : 0;
  score += coverage * 10; // 0..10, the dominant signal

  // Social proof.
  if (item.rating != null) score += item.rating; // 0..5
  if (item.reviewCount) score += Math.min(Math.log10(item.reviewCount + 1), 3); // 0..3

  // Buyable and Prime are mild positives.
  if (item.price != null) score += 1;
  if (item.isPrime) score += 0.5;

  // Shipping speed: a 2-day Prime item should beat an identical one that is
  // three weeks out from overseas. Meaningful, but below query relevance.
  const sh = item.shipping || {};
  if (sh.speed === "fast") score += 3;
  else if (sh.speed === "slow") score -= 3;
  if (sh.overseasRisk) score -= 2;
  if (sh.etaDays != null) score += Math.max(0, 2 - sh.etaDays * 0.2); // sooner is better

  // Paid placement is a strong negative: it is why the real item is hard to spot.
  if (item.sponsored) score -= 6;

  return Number(score.toFixed(3));
}

export function rankResults(items, query) {
  const q = tokenize(query);
  const scored = items
    .map((it) => ({ ...it, score: scoreItem(it, q) }))
    .sort((a, b) => b.score - a.score);
  return scored;
}

// The single best guess, with why. Prefer an in-stock, priced, organic match.
export function pickTop(rankedItems) {
  const organic = rankedItems.filter((r) => !r.sponsored);
  const buyable = organic.filter((r) => r.price != null);
  const pick = buyable[0] || organic[0] || rankedItems[0] || null;
  return pick || null;
}
