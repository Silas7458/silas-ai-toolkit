// Bundle the orb host (TypeScript) into a single browser script. ASCII only.
import { build } from "esbuild";

await build({
  entryPoints: ["src/orb-host.ts"],
  bundle: true,
  format: "iife",
  target: "es2020",
  outfile: "public/bundle.js",
  logLevel: "info",
});

console.log("built -> public/bundle.js");
