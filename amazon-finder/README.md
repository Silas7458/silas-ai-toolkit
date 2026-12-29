# amazon-finder

Find the *exact* Amazon.com product to buy - real listing, current price, stock,
seller, and how fast it will actually arrive - from the terminal or as an MCP
connector for Claude. No third-party API, no account, no fee.

## Why this exists

Asking Claude to "find me a replacement touchscreen monitor" used to return a
search-results URL, where SEO and sponsored placements make it impossible to
tell which item was meant. And Claude's own browser is blocked from amazon.com.

amazon-finder solves both:

- It runs a **local real Chrome** (via Playwright) that fetches Amazon pages and
  clears Amazon's soft "continue" checkpoint, so it never touches Claude's
  blocked browser - the data comes back as structured JSON, like any connector.
- It returns the **one product you meant**: sponsored tiles are detected and
  demoted, results are ranked by how well they match your query, their rating,
  and **shipping speed**, and each answer is a specific `/dp/<ASIN>` link, not a
  search page.

## What it returns

Search results and the single `topPick`, each with:

- `asin`, `title`, `price`, `listPrice`, `url` (the exact product page)
- `rating`, `reviewCount`, `isPrime`
- `sponsored` (true = paid placement, demoted in ranking)
- `delivery` (the quoted delivery text) and `shipping`:
  - `speed`: `fast` (<= 4 days) | `standard` (5-9) | `slow` (>= 10) | `unknown`
  - `etaDays`: days until the soonest delivery
  - `overseasRisk`: true when it looks like a slow/overseas shipment (the
    3-weeks-from-China trap)

Product detail adds `availability` / `inStock`, `shipsFrom`, `soldBy`, `brand`,
and `features`.

## CLI

```
node bin/amazon-find.js search "15 inch usb-c touchscreen monitor" --max 8
node bin/amazon-find.js search "<query>" --json
node bin/amazon-find.js product B0CQC2WSVJ
node bin/amazon-find.js product https://www.amazon.com/dp/B0CQC2WSVJ --json
```

## MCP server (Claude Desktop / Claude Code)

`src/mcp.js` exposes two tools over stdio: `amazon_search` and `amazon_product`.

```json
{
  "mcpServers": {
    "amazon-finder": {
      "command": "node",
      "args": ["C:/Users/silas/silas-ai-toolkit/amazon-finder/src/mcp.js"]
    }
  }
}
```

## How it works

- `src/browser.js` - persistent-profile Chrome fetch; detects Amazon's
  checkpoint/CAPTCHA and retries once (the first bounce sets the clearance
  cookie), then reports `blocked` instead of looping. Blocks image/media/font
  bytes for speed while still reading image URLs from the DOM.
- `src/parse.js` - pure Cheerio parsers with fallback selector chains (adapted
  from `JanNafta/amazon-mcp` and verified against live markup 2026-12-29), plus
  sponsored detection.
- `src/shipping.js` - turns delivery phrases into day counts and a fast/slow
  verdict.
- `src/rank.js` - relevance + rating + shipping scoring; demotes sponsored.
- `src/finder.js` - orchestrates fetch -> parse -> rank; short ASIN cache.

## Limits (the price of free)

- Scraping is against Amazon's Terms of Service; intended for low-volume
  personal research, run from a residential connection.
- Amazon changes its markup and runs layout A/B tests; a parser field can go
  null until its selector is refreshed. Failed fetches save a diagnostic HTML
  snapshot under `~/.amazon-finder/diag/`.
- A real browser fetch takes a few seconds; fine at a few dozen lookups a day.
