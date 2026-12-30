// orb-host.ts - draws the orb and passes clicks to the Jarvis program.
// The program calls window.jarvisMode(...) and window.jarvisSound(...); the page
// has no microphone, network, or timers of its own beyond drawing. ASCII only.

import { NeuralOrb } from "./orb/neuralOrb";
import { OrbParams, resolveOrbState, PARAM_INDEX, type OrbState } from "./orb/orbStates";

// idle = listening for the phrase (dim), starting = opening the call,
// call = on a call (lit), nomic = cannot hear, error = the call did not start
type Mode = "idle" | "starting" | "call" | "nomic" | "error";

const canvas = document.getElementById("orb") as HTMLCanvasElement;
const BLUE = "#3bb0ff";
const RED = "#ff3b2f";

function fit() {
  const dpr = Math.min(window.devicePixelRatio || 1, 2);
  const size = Math.min(canvas.clientWidth, canvas.clientHeight);
  canvas.width = Math.floor(size * dpr);
  canvas.height = Math.floor(size * dpr);
}
fit();
window.addEventListener("resize", fit);

const orb = NeuralOrb.create(canvas);
const params = new OrbParams();
const I = PARAM_INDEX;

let mode: Mode = "idle";
let modeAt = 0;
let mic = 0;
let out = 0;
let wakeAt = -Infinity;

const clock = () => performance.now() / 1000;
const start = clock();
let last = start;
let curState: OrbState = "idle";
let stateStart = start;

const w = window as any;
w.jarvisMode = (m: Mode) => {
  if (m === mode) return;
  if (m === "starting") wakeAt = clock();
  mode = m;
  modeAt = clock();
};
w.jarvisSound = (m: number, o: number) => {
  mic = Math.max(m, mic * 0.6);
  out = Math.max(o, out * 0.6);
};

function frame(nowMs: number) {
  if (!orb) return;
  const now = nowMs / 1000;
  const dt = now - last;
  last = now;
  if (mode === "error" && now - modeAt > 6) mode = "idle";

  const lit = mode === "call" || mode === "starting";
  const amp = lit ? out : 0;
  const listen = lit ? mic : mic * 0.35; // a faint ripple shows it can hear
  const phase = !lit ? "idle" : out > 0.07 ? "speaking" : "listening";
  const state = resolveOrbState({
    phase, effort: "normal", tools: 0, wakeAt, doneAt: -Infinity, errorAt: -Infinity, now,
  });
  if (state !== curState) {
    curState = state;
    stateStart = now;
  }

  const p = params.step(state, dt).slice(); // a copy, so the easing is not disturbed
  if (state === "idle") {
    p[I.spin] *= 0.55;
    p[I.pulse] *= 0.55;
    p[I.flow] *= 0.6;
    p[I.bright] *= mode === "idle" ? 0.78 : 1;
    p[I.core] *= 0.65;
    p[I.energy] *= 0.5;
  } else if (state === "listen") {
    p[I.bright] = Math.max(p[I.bright], 1.2);
    p[I.ripple] = Math.max(p[I.ripple], 1.3);
    p[I.core] = Math.max(p[I.core], 0.45);
    p[I.energy] = Math.max(p[I.energy], 0.35);
  }
  orb.render({
    t: now - start, dt, params: p, stateAge: now - stateStart, amp, listen,
    sinceWake: now - wakeAt, sinceDone: Infinity,
    accent: mode === "nomic" || mode === "error" ? RED : BLUE,
  });
  requestAnimationFrame(frame);
}
requestAnimationFrame(frame);

// Clicks: press and move = drag the orb; press and release = start talking.
const send = (m: string) => w.ipc && w.ipc.postMessage(m);
const x = document.getElementById("x") as HTMLElement;
let press: { x: number; y: number } | null = null;
x.addEventListener("mousedown", (e) => e.stopPropagation());
x.addEventListener("click", (e) => { e.stopPropagation(); send("goodbye"); });
document.addEventListener("contextmenu", (e) => e.preventDefault());
document.addEventListener("mousedown", (e) => { if (e.button === 0) press = { x: e.screenX, y: e.screenY }; });
document.addEventListener("mousemove", (e) => {
  if (press && Math.hypot(e.screenX - press.x, e.screenY - press.y) > 4) {
    press = null;
    send("drag");
  }
});
document.addEventListener("mouseup", (e) => {
  if (press && e.button === 0) send("talk");
  press = null;
});
send("ready");
