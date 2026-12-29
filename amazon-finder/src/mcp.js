#!/usr/bin/env node
// mcp.js - Model Context Protocol server exposing amazon_search and
// amazon_product over stdio. This is the connector Claude Desktop (Proctor) and
// Claude Code (Brother) attach to. ASCII only.
//
// IMPORTANT: stdout is the JSON-RPC channel. Nothing here may write to stdout
// except the transport. Diagnostics go to stderr.

import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { z } from "zod";
import { search, product, closeBrowser } from "./finder.js";

const server = new McpServer({ name: "amazon-finder", version: "1.0.0" });

server.registerTool(
  "amazon_search",
  {
    title: "Amazon product search",
    description:
      "Search Amazon.com and return ranked product candidates, each with its exact ASIN, current price, rating and review count, Prime status, delivery ETA, and a fast/slow shipping verdict (with an overseas/slow-shipping warning). Sponsored placements are detected and demoted so the top result is the real best match, not a paid slot. 'topPick' is the single best guess. Use this to find the product the user means, then call amazon_product on one ASIN for full detail before recommending a purchase.",
    inputSchema: {
      query: z
        .string()
        .describe("What to search for, e.g. '15 inch usb-c touchscreen monitor with speakers'"),
      max: z
        .number()
        .int()
        .min(1)
        .max(20)
        .optional()
        .describe("Maximum results to return (default 8)"),
    },
  },
  async ({ query, max }) => {
    const res = await search(query, { max: max ?? 8 });
    return { content: [{ type: "text", text: JSON.stringify(res, null, 2) }] };
  },
);

server.registerTool(
  "amazon_product",
  {
    title: "Amazon product detail",
    description:
      "Fetch full current detail for ONE Amazon product by ASIN or product URL: title, current price and list price, in-stock availability, seller ('sold by'), fulfiller ('ships from'), brand, rating, review count, the quoted delivery date(s), a fast/slow shipping verdict with an overseas warning, and the feature bullets. Use after amazon_search to confirm the exact item, price, stock, and how fast it will arrive before telling the user to buy it.",
    inputSchema: {
      asinOrUrl: z
        .string()
        .describe("An ASIN (e.g. B0CQC2WSVJ) or a full amazon.com product URL"),
    },
  },
  async ({ asinOrUrl }) => {
    const res = await product(asinOrUrl, { fresh: true });
    return { content: [{ type: "text", text: JSON.stringify(res, null, 2) }] };
  },
);

async function shutdown() {
  try {
    await closeBrowser();
  } catch {
    // ignore
  }
  process.exit(0);
}
process.on("SIGINT", shutdown);
process.on("SIGTERM", shutdown);

const transport = new StdioServerTransport();
await server.connect(transport);
process.stderr.write("amazon-finder MCP server ready (stdio)\n");
