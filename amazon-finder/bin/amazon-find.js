#!/usr/bin/env node
// amazon-find - local Amazon product finder CLI. ASCII only.

import { Command } from "commander";
import { search, product, closeBrowser } from "../src/finder.js";

const program = new Command();
program
  .name("amazon-find")
  .description("Find exact Amazon.com products locally (no API, no account, no fee).")
  .version("1.0.0");

function money(n, cur) {
  if (n == null) return "n/a";
  return (cur === "USD" ? "$" : "") + n.toFixed(2);
}

function eta(days) {
  if (days == null) return null;
  if (days === 0) return "arrives today";
  if (days === 1) return "arrives tomorrow";
  return `arrives in ~${days} days`;
}

function ship(item) {
  const s = item.shipping || {};
  const parts = [];
  if (item.isPrime || s.prime) parts.push("Prime");
  const e = eta(s.etaDays);
  if (e) parts.push(e);
  if (s.speed === "fast") parts.push("FAST");
  else if (s.speed === "slow") parts.push("SLOW");
  if (s.overseasRisk) parts.push("!! possible overseas/slow shipping");
  return parts.length ? parts.join("  |  ") : null;
}

function line(ch = "-", n = 72) {
  return ch.repeat(n);
}

program
  .command("search")
  .argument("<query...>", "what to search for")
  .option("-m, --max <n>", "max results to show", "8")
  .option("--json", "raw JSON output")
  .action(async (queryParts, opts) => {
    const query = queryParts.join(" ");
    try {
      const res = await search(query, { max: parseInt(opts.max, 10) || 8 });
      if (opts.json) {
        process.stdout.write(JSON.stringify(res, null, 2) + "\n");
        return;
      }
      if (res.blocked) {
        console.log(`BLOCKED: Amazon served a bot gate for "${query}". Try again shortly.`);
        return;
      }
      console.log(line("="));
      console.log(`Query: ${query}`);
      console.log(`Parsed ${res.count} results (${res.sponsoredCount} sponsored, demoted).`);
      console.log(line("="));

      if (res.topPick) {
        const t = res.topPick;
        console.log("TOP PICK:");
        console.log(`  ${t.title}`);
        console.log(
          `  ${money(t.price, t.currency)}` +
            (t.rating != null ? `  |  ${t.rating} stars` : "") +
            (t.reviewCount ? ` (${t.reviewCount} reviews)` : ""),
        );
        const ts = ship(t);
        if (ts) console.log(`  ${ts}`);
        console.log(`  ASIN ${t.asin}  ->  ${t.url}`);
        console.log(line("-"));
      }

      let i = 0;
      for (const r of res.results) {
        i += 1;
        const tag = r.sponsored ? " [SPONSORED]" : "";
        console.log(
          `${String(i).padStart(2)}. ${money(r.price, r.currency)}` +
            (r.rating != null ? `  ${r.rating}*` : "") +
            (r.reviewCount ? ` (${r.reviewCount})` : "") +
            tag,
        );
        console.log(`    ${r.title}`);
        const rs = ship(r);
        if (rs) console.log(`    ${rs}`);
        console.log(`    ${r.url}`);
      }
    } finally {
      await closeBrowser();
    }
  });

program
  .command("product")
  .argument("<asinOrUrl>", "ASIN or product URL")
  .option("--json", "raw JSON output")
  .action(async (asinOrUrl, opts) => {
    try {
      const p = await product(asinOrUrl, { fresh: true });
      if (opts.json) {
        process.stdout.write(JSON.stringify(p, null, 2) + "\n");
        return;
      }
      if (p.blocked) {
        console.log(`BLOCKED: Amazon served a bot gate for ${p.asin || asinOrUrl}. Try again shortly.`);
        return;
      }
      if (p.error) {
        console.log(p.error);
        return;
      }
      console.log(line("="));
      console.log(p.title || "(no title)");
      console.log(line("="));
      console.log(`Price:        ${money(p.price, p.currency)}` + (p.listPrice ? `  (list ${money(p.listPrice, p.currency)})` : ""));
      console.log(`Availability: ${p.availability || "unknown"}${p.inStock === true ? "  [IN STOCK]" : ""}`);
      console.log(`Ships from:   ${p.shipsFrom || "unknown"}`);
      console.log(`Sold by:      ${p.soldBy || "unknown"}`);
      if (p.delivery) console.log(`Delivery:     ${p.delivery}`);
      const ps = ship(p);
      if (ps) console.log(`Shipping:     ${ps}`);
      console.log(`Brand:        ${p.brand || "unknown"}`);
      console.log(`Rating:       ${p.rating != null ? p.rating + " stars" : "n/a"}${p.reviewCount ? ` (${p.reviewCount} reviews)` : ""}`);
      console.log(`ASIN:         ${p.asin}`);
      console.log(`Link:         ${p.url}`);
      if (p.features && p.features.length) {
        console.log("Features:");
        for (const f of p.features.slice(0, 8)) console.log(`  - ${f}`);
      }
    } finally {
      await closeBrowser();
    }
  });

program.parseAsync(process.argv);
