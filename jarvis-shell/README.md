# jarvis-shell

An ambient voice face for **Brother** (Claude Code's `/voice call`): a wake word
plus a live neural orb, so talking to Brother feels like talking to JARVIS — and
it all runs on the **Max subscription**, never API credits.

This is the *skin*, not the brain. Brother's `/voice call` already does the hard
part (two-way voice, reasoning, tools, the whole stack). jarvis-shell only adds
the ambient presence Ultron-style demos sell: a wake word so you don't start the
call by hand, and an orb that shows state.

## Why build it instead of installing OpenUltron
OpenUltron runs arbitrary shell as you with no sandbox, and its "paste the repo
into your AI and let it set itself up" install is a real risk. jarvis-shell lifts
only the **orb renderer** (Apache-2.0, see NOTICE) and builds a thin shell on our
own trusted agent. Confirmed feasible by spike (S#455): `/voice call` exposes an
SDK `control_request` surface (`voice_call_talk_line_v1`, `local_command`) and a
live hook-event stream, and headless sessions authenticate on Max (apiKeySource
`none`) when `ANTHROPIC_API_KEY` is unset.

## Phases
- **Phase 1 - the face (done).** The orb, standalone. `src/orb-host.ts` renders
  the lifted orb and cycles every state; buttons poke each by hand.
- **Phase 2 - the wake word.** openwakeword (free, offline) listens locally for
  "hey jarvis" and fires the orb's wake/listen beat.
- **Phase 3 - wire to `/voice call`.** FINDING (S#455, live test): `/voice` is
  gated to an INTERACTIVE terminal - a headless/SDK session refuses it ("not
  available in this environment"), so the SDK-host approach (src/host.mjs, kept
  as a research artifact) cannot drive voice. Real approach: on wake,
  `wake/inject.ps1` finds the interactive Brother terminal (or launches it via
  claude-auto.cmd), focuses it, and types `/voice call` + Enter. A safety guard
  only sends keystrokes when the foreground window title contains "Claude".
  Enable with `wake/listen.py --inject`. The orb is driven by the wake beat
  (clean per-event state would need the headless stream, which voice can't use).

## Run Phase 1
```
npm install
npm run build      # bundles src/orb-host.ts -> public/bundle.js
npm run serve      # http://localhost:4178/
```
Open the URL. Default accent is JARVIS cyan; the Red/Cyan button toggles it.

## Hard rule
The shell must run under the Max subscription. Launch it with `ANTHROPIC_API_KEY`
unset (it falls back to the claude.ai login) or with a `claude setup-token`
subscription token. If that env var leaks in, Brother silently tries to bill API
credits (which are empty) and fails.

## Attribution
The orb renderer (`src/orb/neuralOrb.ts`, `src/orb/orbStates.ts`) is adapted
under Apache-2.0 from Open Ultron (github.com/codeWithNitish01/OpenUltron), itself
built on Stanford's OpenJarvis. See LICENSE and NOTICE.
