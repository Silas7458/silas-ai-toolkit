// parse.js - pure Cheerio parsers for Amazon search and product pages.
// No network here: takes HTML in, returns structured data out, so it is unit
// testable against saved fixtures. Selector fallback chains are adapted from
// JanNafta/amazon-mcp and verified against live markup on 2026-12-29.
// ASCII only (no-unicode-in-scripts hook).

import * as cheerio from "cheerio";
import { extractDelivery, classifyShipping } from "./shipping.js";

// ---- small helpers -------------------------------------------------------

// text() of an element with <script>/<style> descendants removed first, so
// Amazon's inline Prime-signup script doesn't pollute delivery strings.
function textNoScript($, sels) {
  for (const sel of Array.isArray(sels) ? sels : [sels]) {
    const el = $(sel).first();
    if (!el.length) continue;
    const t = el.clone().find("script,style,noscript").remove().end().text();
    if (t && t.trim()) return t.trim();
  }
  return null;
}

function firstText($, sels) {
  for (const s of sels) {
    const t = $(s).first().text().trim();
    if (t) return t;
  }
  return null;
}
function firstAttr($, sels, attr) {
  for (const s of sels) {
    const v = $(s).first().attr(attr);
    if (v && v.trim()) return v.trim();
  }
  return null;
}
function scopedText($card, sels) {
  for (const s of sels) {
    const t = $card.find(s).first().text().trim();
    if (t) return t;
  }
  return null;
}
function scopedAttr($card, sels, attr) {
  for (const s of sels) {
    const v = $card.find(s).first().attr(attr);
    if (v && v.trim()) return v.trim();
  }
  return null;
}

export function parsePrice(raw) {
  if (raw == null) return null;
  const m = String(raw).replace(/,/g, "").match(/(\d+(?:\.\d+)?)/);
  if (!m) return null;
  const n = parseFloat(m[1]);
  return Number.isFinite(n) ? n : null;
}

function parseRating(raw) {
  if (!raw) return null;
  const m = String(raw).match(/(\d+(?:[.,]\d+)?)/);
  if (!m) return null;
  const n = parseFloat(m[1].replace(",", "."));
  if (!Number.isFinite(n) || n > 5) return null;
  return n;
}

function parseCount(raw) {
  if (!raw) return null;
  const digits = String(raw).replace(/[^\d]/g, "");
  if (!digits) return null;
  const n = parseInt(digits, 10);
  return Number.isFinite(n) ? n : null;
}

function squish(s) {
  return s ? String(s).replace(/\s+/g, " ").trim() : s;
}

// "In Stock {json...}" -> "In Stock"
function cleanAvailability(raw) {
  if (!raw) return null;
  let t = String(raw);
  const brace = t.indexOf("{");
  if (brace >= 0) t = t.slice(0, brace);
  t = squish(t);
  return t || null;
}

// "Ships from\nAmazon" -> "Amazon"
function stripLabel(raw, label) {
  if (!raw) return null;
  const t = squish(String(raw).replace(new RegExp("^\\s*" + label + "\\s*", "i"), ""));
  return t || null;
}

// Scan the product detail tables / bullets for a labeled value e.g. "Brand".
function findSpecValue($, labels) {
  let found = null;
  const wanted = labels.map((l) => l.toLowerCase());
  // Two-column spec tables.
  $("#productDetails_techSpec_section_1 tr, #productDetails_detailBullets_sections1 tr, table.prodDetTable tr").each(
    (_i, el) => {
      if (found) return;
      const key = $(el).find("th").first().text().trim().toLowerCase();
      if (wanted.some((w) => key.includes(w))) {
        const val = squish($(el).find("td").first().text());
        if (val) found = val;
      }
    },
  );
  if (found) return found;
  // Detail-bullets list ("Brand : Foo").
  $("#detailBullets_feature_div li").each((_i, el) => {
    if (found) return;
    const label = $(el).find("span.a-text-bold").first().text().replace(/[:\u200e\u200f\s]+$/g, "").trim().toLowerCase();
    if (wanted.some((w) => label.includes(w))) {
      const spans = $(el).find("span");
      const val = squish($(spans[spans.length - 1]).text());
      if (val) found = val;
    }
  });
  return found;
}

// ---- search results ------------------------------------------------------

export function parseSearch(html, opts = {}) {
  const { host = "www.amazon.com", limit = 40 } = opts;
  const $ = cheerio.load(html);
  const items = [];
  const seen = new Set();

  $('div[data-component-type="s-search-result"][data-asin]').each((_i, el) => {
    if (items.length >= limit) return;
    const $c = $(el);
    const asin = ($c.attr("data-asin") || "").trim();
    if (!asin || seen.has(asin)) return;

    const title = scopedText($c, [
      "h2 a span",
      "h2 span",
      '[data-cy="title-recipe"] span',
      "h2.a-size-mini span",
      "h2",
    ]);
    if (!title) return;

    const sponsored =
      $c.find('.puis-sponsored-label-text, .s-sponsored-label-info-icon, [aria-label="View Sponsored information"]').length > 0 ||
      /sponsored/i.test(scopedText($c, [".puis-label-text", ".a-color-secondary"]) || "");

    const price = parsePrice(
      scopedText($c, ["span.a-price:not(.a-text-price) .a-offscreen", ".a-price .a-offscreen"]),
    );
    const listPrice = parsePrice(
      scopedText($c, [".a-text-price .a-offscreen", 'span[data-a-strike="true"] .a-offscreen']),
    );

    const ratingRaw =
      scopedAttr($c, ["i.a-icon-star-small", "i.a-icon-star"], "aria-label") ||
      scopedText($c, ["i.a-icon-star-small .a-icon-alt", ".a-icon-alt"]);
    const rating = parseRating(ratingRaw);

    const reviewCount = parseCount(
      scopedText($c, [".a-size-base.s-underline-text", "span.s-underline-text"]) ||
        scopedAttr($c, ['a[aria-label*=" rating"]', 'a[href*="customerReviews"]'], "aria-label"),
    );

    const image = scopedAttr($c, ["img.s-image"], "src");

    const deliveryText =
      scopedText($c, ['[data-cy="delivery-recipe"]']) ||
      ($c.text().match(
        /(?:FREE |)delivery[^|]*?(?:today|tomorrow|overnight|(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?\s+\d{1,2})[^|]*/i,
      ) || [null])[0];
    const del = extractDelivery(deliveryText);
    const isPrime =
      $c.find('i.a-icon-prime, [aria-label="Amazon Prime"], .s-prime').length > 0 || del.prime;
    const shipping = classifyShipping({
      prime: isPrime,
      fastestDays: del.fastestDays,
      standardDays: del.standardDays,
    });

    seen.add(asin);
    items.push({
      asin,
      title: squish(title),
      url: `https://${host}/dp/${asin}`,
      price,
      listPrice,
      currency: "USD",
      rating,
      reviewCount,
      image,
      isPrime,
      sponsored,
      delivery: del.raw,
      shipping,
    });
  });

  return items;
}

// ---- product detail ------------------------------------------------------

export function parseProduct(html, opts = {}) {
  const { asin = null, host = "www.amazon.com" } = opts;
  const $ = cheerio.load(html);

  const title = squish(firstText($, ["#productTitle", "#title", "h1#title span"]));

  let price = parsePrice(
    firstText($, [
      "#corePriceDisplay_desktop_feature_div span.a-price:not(.a-text-price) .a-offscreen",
      "#corePrice_feature_div .a-offscreen",
      "#corePriceDisplay_desktop_feature_div .a-offscreen",
      ".a-price .a-offscreen",
      "#priceblock_ourprice",
      "#priceblock_dealprice",
      "#price_inside_buybox",
    ]),
  );
  if (price == null) {
    for (const scope of [
      "#corePrice_desktop",
      "#corePriceDisplay_desktop_feature_div",
      "#corePrice_feature_div",
      "#apex_desktop",
    ]) {
      const whole = $(`${scope} .a-price-whole`).first().text().replace(/[^\d]/g, "");
      const frac = $(`${scope} .a-price-fraction`).first().text().replace(/[^\d]/g, "");
      if (whole) {
        const n = parseFloat(`${whole}.${frac || "0"}`);
        if (Number.isFinite(n)) {
          price = n;
          break;
        }
      }
    }
  }

  const listPrice = parsePrice(
    firstText($, [
      ".basisPrice .a-offscreen",
      "#corePriceDisplay_desktop_feature_div .a-text-price .a-offscreen",
      ".a-text-price .a-offscreen",
    ]),
  );

  const availability = cleanAvailability(firstText($, ["#availability span", "#availability"]));

  // Ships from / sold by: the value lives in .offer-display-feature-text-message
  // inside each feature div (the div's full text also pulls in the label and an
  // offscreen copy, so target the message span). Fall back to the tabular-buybox
  // block, the seller-profile link, then the legacy #merchant-info.
  const shipsFrom =
    squish(firstText($, ["#fulfillerInfoFeature_feature_div .offer-display-feature-text-message"])) ||
    buyboxRow($, "Ships from") ||
    stripLabel(firstText($, ["#fulfillerInfoFeature_feature_div"]), "Ships from");
  const soldBy =
    squish(firstText($, ["#merchantInfoFeature_feature_div .offer-display-feature-text-message"])) ||
    squish(firstText($, ["#sellerProfileTriggerId"])) ||
    buyboxRow($, "Sold by") ||
    stripLabel(firstText($, ["#merchantInfoFeature_feature_div"]), "Sold by") ||
    stripLabel(firstText($, ["#merchant-info"]), "Sold by");

  const rating = parseRating(
    firstAttr($, ["#acrPopover"], "title") ||
      firstText($, ['span[data-hook="rating-out-of-text"]', "#acrPopover .a-icon-alt", "i.a-icon-star .a-icon-alt"]),
  );
  const reviewCount = parseCount(firstText($, ["#acrCustomerReviewText", '[data-hook="total-review-count"]']));

  const image =
    firstAttr($, ["#landingImage"], "data-old-hires") ||
    firstAttr($, ["#landingImage", "#imgBlkFront", "#main-image"], "src");

  let brand = squish(firstText($, ["#bylineInfo"]));
  if (brand) brand = brand.replace(/^(visit the|brand:)\s*/i, "").replace(/\s*store$/i, "").trim();
  if (!brand) brand = findSpecValue($, ["brand"]);

  const features = [];
  $("#feature-bullets ul li span").each((_i, el) => {
    const t = squish($(el).text());
    if (t) features.push(t);
  });

  const inStock = availability ? /in stock|only \d+ left|usually ships|available|ships within/i.test(availability) : null;

  // Delivery: primary (standard) and secondary (Prime-fast) messages, scripts
  // stripped. Combine both so extractDelivery sees every quoted date.
  const deliveryPrimary = textNoScript($, [
    "#mir-layout-DELIVERY_BLOCK-slot-PRIMARY_DELIVERY_MESSAGE_LARGE",
    "#mir-layout-DELIVERY_BLOCK",
    "#deliveryBlockMessage",
    "#amazonGlobal_feature_div",
  ]);
  const deliverySecondary = textNoScript($, [
    "#mir-layout-DELIVERY_BLOCK-slot-SECONDARY_DELIVERY_MESSAGE_LARGE",
  ]);
  const deliveryText = [deliveryPrimary, deliverySecondary].filter(Boolean).join(" | ");
  const del = extractDelivery(deliveryText);
  const primeBadge = $('#primeBadge_feature_div, #isPrimeBadge_feature_div, i.a-icon-prime').length > 0;
  const globalNotice = /import|global store|ships internationally|customs|import fees/i.test(
    (textNoScript($, ["#amazonGlobal_feature_div", "#globalStoreBadgePopoverInsert"]) || "") + " " + (del.raw || ""),
  );
  const shipping = classifyShipping({
    prime: primeBadge || del.prime,
    shipsFrom,
    fastestDays: del.fastestDays,
    standardDays: del.standardDays,
    globalNotice,
  });

  return {
    asin,
    title,
    url: asin ? `https://${host}/dp/${asin}` : null,
    price,
    listPrice,
    currency: "USD",
    availability,
    inStock,
    shipsFrom,
    soldBy,
    brand,
    rating,
    reviewCount,
    image,
    delivery: del.raw,
    shipping,
    features,
  };
}

// Pull a labeled value out of the tabular buybox ("Ships from", "Sold by").
function buyboxRow($, label) {
  let out = null;
  $("#tabular-buybox .tabular-buybox-text, #tabular-buybox-container .tabular-buybox-text").each((_i, el) => {
    if (out) return;
    const txt = $(el).text();
    const re = new RegExp(label + "\\s*:?\\s*(.+)", "i");
    const m = txt.match(re);
    if (m && m[1]) out = squish(m[1]);
  });
  return out;
}
