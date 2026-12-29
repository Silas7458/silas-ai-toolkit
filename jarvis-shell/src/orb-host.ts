// orb-host.ts - Phase 1 of the Brother/JARVIS voice shell: the FACE, standalone.
// Renders the lifted neural orb to a canvas. Default "demo" mode auto-cycles
// every state; the buttons poke one state by hand. No voice, no mic yet - this
// is just the presence layer so we can see it before wiring /voice call.
// ASCII only (no-unicode-in-scripts hook).

import { NeuralOrb } from "./orb/neuralOrb";
import {
  OrbParams,
  resolveOrbState,
  demoFrame,
  PARAM_INDEX,
  type HudPhase,
  type OrbState,
  type Effort,
} from "./orb/orbStates";

const canvas = document.getElementById("orb") as HTMLCanvasElement;
const label = document.getElementById("state") as HTMLElement | null;
// Overlay mode (the always-on-top floating orb): start idle, hold the glow
// during a call. Set by <body data-overlay="1"> in overlay.html.
const OVERLAY = document.body.dataset.overlay === "1";

function fit() {
  const dpr = Math.min(window.devicePixelRatio || 1, 2);
  const size = Math.min(canvas.clientWidth, canvas.clientHeight);
  canvas.width = Math.floor(size * dpr);
  canvas.height = Math.floor(size * dpr);
}
fit();
window.addEventListener("resize", fit);

const orb = NeuralOrb.create(canvas);
if (!orb && label) {
  label.textContent = "WebGL2 / float render targets unavailable here";
}

const params = new OrbParams();

let mode: "demo" | "manual" = OVERLAY ? "manual" : "demo";
let phase: HudPhase = "idle";
let effort: Effort = "normal";
let accent = "#3bb0ff"; // JARVIS cyan for Brother; toggles to Ultron red
let wakeAt = -Infinity;
let doneAt = -Infinity;
const errorAt = -Infinity;
// Live audio levels (0..1) from the listener: your mic and Brother's speaker.
let audioMic = 0;
let audioOut = 0;
let lastLoud = 0; // last time real audio was active; drives the reactive glow

const start = performance.now() / 1000;
let last = start;
let curState: OrbState = "idle";
let stateStart = start;

// A strong animated envelope so manual listen/speak visibly pulse.
function manualVoice(now: number) {
  const s = Math.abs(Math.sin(now * 7)) * 0.6 + Math.abs(Math.sin(now * 11 + 1)) * 0.4;
  if (phase === "speaking") return { amp: 0.35 + 0.65 * s, listen: 0 };
  if (phase === "listening") return { amp: 0, listen: 0.45 + 0.55 * s };
  return { amp: 0, listen: 0 };
}

// Presence tweaks: pull idle / listen / thinking visibly apart. Applied to a
// COPY of the eased row so the easing itself is never corrupted.
const I = PARAM_INDEX;
function presenceTweak(p: Float32Array, state: OrbState) {
  if (state === "idle") {
    p[I.spin] *= 0.55;   // slower, calmer
    p[I.pulse] *= 0.55;
    p[I.flow] *= 0.6;
    p[I.bright] *= 0.78; // dimmer, resting
    p[I.core] *= 0.65;
    p[I.energy] *= 0.5;
  } else if (state === "listen") {
    p[I.bright] = Math.max(p[I.bright], 1.2); // lights up
    p[I.ripple] = Math.max(p[I.ripple], 1.3); // stronger voice ripples
    p[I.core] = Math.max(p[I.core], 0.45);
    p[I.energy] = Math.max(p[I.energy], 0.35);
  }
}

function frame(nowMs: number) {
  const now = nowMs / 1000;
  const dt = now - last;
  last = now;
  if (!orb) return;

  let state: OrbState;
  let amp: number;
  let listen: number;
  let sinceWake: number;
  let sinceDone: number;

  if (mode === "demo") {
    const d = demoFrame(now - start);
    state = d.state;
    amp = d.amp;
    listen = d.listen;
    sinceWake = d.sinceWake;
    sinceDone = d.sinceDone;
  } else {
    if (OVERLAY && now - lastLoud < 8) {
      // Recent real audio: ripple on your voice, pulse on Brother's.
      // Speaking wins when his output is loud; decays to idle after 8s quiet.
      amp = audioOut;
      listen = audioMic;
      phase = audioOut > 0.07 ? "speaking" : "listening";
    } else if (OVERLAY) {
      phase = "idle";
      amp = 0;
      listen = 0;
    } else {
      const v = manualVoice(now);
      amp = v.amp;
      listen = v.listen;
    }
    state = resolveOrbState({ phase, effort, tools: 0, wakeAt, doneAt, errorAt, now });
    sinceWake = now - wakeAt;
    sinceDone = now - doneAt;
  }

  if (state !== curState) {
    curState = state;
    stateStart = now;
  }
  if (label) label.textContent = (mode === "demo" ? "demo tour - " : "") + state;

  const eased = params.step(state, dt);
  const p = eased.slice(); // copy so presenceTweak never mutates the easing state
  presenceTweak(p, state);
  orb.render({
    t: now - start,
    dt,
    params: p,
    stateAge: now - stateStart,
    amp,
    listen,
    sinceWake,
    sinceDone,
    accent,
  });
  requestAnimationFrame(frame);
}
requestAnimationFrame(frame);

function on(id: string, fn: () => void) {
  document.getElementById(id)?.addEventListener("click", fn);
}
on("btn-demo", () => { mode = "demo"; });
on("btn-idle", () => { mode = "manual"; phase = "idle"; });
on("btn-listen", () => { mode = "manual"; phase = "listening"; });
on("btn-think", () => { mode = "manual"; phase = "thinking"; effort = "hard"; });
on("btn-speak", () => { mode = "manual"; phase = "speaking"; });
on("btn-wake", () => { mode = "manual"; wakeAt = performance.now() / 1000; });
on("btn-done", () => { mode = "manual"; doneAt = performance.now() / 1000; });
on("btn-color", () => { accent = accent === "#3bb0ff" ? "#ff3b2f" : "#3bb0ff"; });

// Phase 2: react to the local wake-word listener. On "wake": pulse, then listen
// for a few seconds, then settle back to idle. Retries if the listener restarts.
function connectWake() {
  let ws: WebSocket;
  try {
    ws = new WebSocket("ws://127.0.0.1:4179");
  } catch {
    window.setTimeout(connectWake, 1500);
    return;
  }
  ws.onmessage = (ev) => {
    try {
      const msg = JSON.parse(ev.data);
      const t = performance.now() / 1000;
      if (msg.type === "wake") {
        mode = "manual";
        wakeAt = t;
        phase = "listening";
        if (OVERLAY) {
          lastLoud = t; // the wake lights it up too
        } else {
          window.setTimeout(() => { if (phase === "listening") phase = "idle"; }, 4000);
        }
      } else if (msg.type === "audio") {
        audioMic = typeof msg.mic === "number" ? msg.mic : 0;
        audioOut = typeof msg.out === "number" ? msg.out : 0;
        if (audioMic > 0.05 || audioOut > 0.05) lastLoud = t;
      }
    } catch { /* ignore malformed */ }
  };
  ws.onclose = () => { window.setTimeout(connectWake, 1500); };
  ws.onerror = () => { /* not running yet; onclose will retry */ };
}
connectWake();
