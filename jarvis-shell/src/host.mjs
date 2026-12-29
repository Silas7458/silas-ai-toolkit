// host.mjs - Phase 3 scaffold: spawn Brother as a PERSISTENT stream-json SDK
// session on the MAX subscription (ANTHROPIC_API_KEY stripped), stream its
// events, inject a message. Proves the host foundation before /voice call.
// ASCII only. Run: node src/host.mjs

import { spawn } from "node:child_process";
import { homedir } from "node:os";
import { join } from "node:path";

const CLAUDE = join(homedir(), ".local", "bin", "claude.exe");

const env = { ...process.env };
delete env.ANTHROPIC_API_KEY; // force Max subscription auth, never API credits

const args = [
  "-p",
  "--input-format", "stream-json",
  "--output-format", "stream-json",
  "--include-hook-events",
  "--verbose",
  "--model", "sonnet",
];

console.log("[host] spawning", CLAUDE);
const child = spawn(CLAUDE, args, { env, stdio: ["pipe", "pipe", "pipe"] });
child.on("error", (e) => console.log("[host] spawn error:", e.message));

// The turn (and the init event) only begin once a user message is submitted,
// so send one proactively rather than waiting for init. Content from argv[2].
const CONTENT = process.argv[2] || "Reply with exactly: HOST-OK";
setTimeout(() => {
  if (!sentTest) { sentTest = true; send({ type: "user", message: { role: "user", content: CONTENT } }); }
}, 600);

function send(obj) {
  const line = JSON.stringify(obj) + "\n";
  console.log("[host] -> send:", line.slice(0, 80));
  child.stdin.write(line);
}

let buf = "";
let sentTest = false;
child.stdout.on("data", (chunk) => {
  buf += chunk.toString();
  let nl;
  while ((nl = buf.indexOf("\n")) >= 0) {
    const line = buf.slice(0, nl);
    buf = buf.slice(nl + 1);
    if (!line.trim()) continue;
    let ev;
    try { ev = JSON.parse(line); } catch { console.log("[raw]", line.slice(0, 100)); continue; }
    if (ev.type === "system" && ev.subtype === "init") {
      console.log("[init] model:", ev.model, "| apiKeySource:", ev.apiKeySource);
      console.log("[init] voice caps:", (ev.capabilities || []).filter((c) => /voice/i.test(c)).join(", ") || "(none)");
    } else if (ev.type === "assistant") {
      const txt = (ev.message?.content || []).filter((c) => c.type === "text").map((c) => c.text).join("");
      if (txt) console.log("[assistant]", txt.slice(0, 120));
    } else if (ev.type === "result") {
      console.log("[result]", ev.subtype, "| is_error:", ev.is_error, "|", String(ev.result || "").slice(0, 80));
      done();
    } else {
      console.log("[" + ev.type + (ev.subtype ? ":" + ev.subtype : "") + "]");
    }
  }
});
child.stderr.on("data", (d) => process.stderr.write("[stderr] " + d.toString().slice(0, 200)));
child.on("exit", (code) => { console.log("[child exit]", code); process.exit(0); });

function done() {
  try { child.stdin.end(); } catch {}
  setTimeout(() => { try { child.kill(); } catch {} process.exit(0); }, 1500);
}

// hard self-timeout so this returns even if the child hangs
setTimeout(() => { console.log("[host] self-timeout (no result in 30s)"); try { child.kill(); } catch {} process.exit(0); }, 30000);
