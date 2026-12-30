# jarvis-shell

An ambient voice face for **Brother** (Claude Code's `/voice call`): say **"Hey
Jarvis"** and you get a spoken "Hey Silas" greeting, a live neural orb, and a
two-way voice call with Brother — all on the **Max subscription**, never API
credits. It launches itself at login, so the moment your machine is up you can
just talk.

This is the *skin*, not the brain. Brother's `/voice call` already does the hard
part (two-way voice, reasoning, tools). jarvis-shell adds the ambient presence: a
wake word so you don't start the call by hand, an orb that shows state, and the
plumbing to make it reliable.

## How it runs
- **At login (automatic):** `shell:startup\Jarvis.lnk` runs `boot-jarvis.ps1`,
  which makes sure a Brother terminal is open (a Windows Terminal window with the
  fixed title **Brother-Jarvis**), pins its window, and arms the orb + wake
  listener. Idempotent — it never creates a duplicate Brother. Remove that
  shortcut to turn boot-launch off.
- **By hand:** double-click `jarvis.cmd` to arm it against the current Brother
  terminal.
- **Health check:** double-click `jarvis-doctor.cmd` for an OK/FAIL report of
  every piece, plus the last log lines.
- **Stop it:** double-click `jarvis-stop.cmd` for a clean shutdown (doesn't need
  the orb at all). Hang up a call with Ctrl+X H in the terminal.
- **Test it:** double-click `test-jarvis.cmd` to run the full regression suite
  (targeting, refuse-on-ambiguity, single-instance lock, boot launch + key-clear
  + mutex, end-to-end keystroke delivery, and more).

## Only wakes for your voice (speaker gate)
So the TV, music, or someone else in the room can't open a call, the wake word is
gated by a local/offline **speaker check** (sherpa-onnx + a CAM++ voxceleb
embedding, no torch). Enroll once:
1. `fetch-speaker-model.cmd` (one time - downloads the ~29 MB model; gitignored).
2. `enroll.cmd` - talk naturally for ~15 seconds when it says SPEAK.
After that, "Hey Jarvis" only opens a call when the voice that said it matches your
voiceprint (measured: your voice ~0.8, other voices ~0.3; threshold 0.5, override
with `JARVIS_SPEAKER_THRESHOLD`). **Fail-open:** if you haven't enrolled or the
model is missing, it behaves as before and never blocks the wake word. Disable the
gate with `--no-speaker`. Note: this gates *opening* a call; once a call is open,
the continuous listening is Claude Code's `/voice`, not jarvis-shell.

## Controls (the orb)
- **x on the orb** = hang up the call only (sends Ctrl+X H). The orb + mic stay
  armed, so "Hey Jarvis" re-wakes it. A stray click can never tear Jarvis down.
- **Right-click the orb** = full shutdown (orb + mic + server).
- The orb is a no-activate window: always on top, but it never steals keyboard
  focus (if it did, the call could never land in the terminal).

## When something's off
Everything logs to `wake/jarvis.log` with timestamps — every wake, inject,
refuse, hangup and boot. Start there. `jarvis-doctor.cmd` summarizes live state.

## Reliability (what's built in)
- Targeting is by the **pinned window handle** (`wake/target.json`) with a title
  fallback; it **refuses** rather than type into the wrong window, and never
  spawns a duplicate Brother.
- The orb is **crash-supervised**: if it dies it restarts and the mic keeps
  listening; only a deliberate right-click tears the shell down.
- A **single-instance lock** (:4180) means a second listener can't double-fire.
- The mic listener **retries** if the audio device isn't ready at boot.
- The boot Brother launches with `ANTHROPIC_API_KEY` cleared for that process, so
  it always authenticates on Max.

## Key findings (don't re-derive)
- `/voice` is INTERACTIVE-terminal-only; a headless/SDK session refuses it. So the
  trigger is terminal keystroke injection, not a headless host.
- Windows Terminal runs several windows under ONE process, so target by a
  top-level-window enumeration + handle, never `Get-Process` `MainWindowTitle`.
- A background trigger can't `SetForegroundWindow` past the foreground lock; a
  minimize/restore kick (preserving the maximized state) is what actually works.
- Hang up with the **Ctrl+X H hotkey**, not by typing `/voice hangup` (the hotkey
  works regardless of prompt state).
- Build pair: Rust `tao 0.30` + `wry 0.46` (the gdk-sys-safe combination).

## Attribution
The orb renderer (`src/orb/neuralOrb.ts`, `src/orb/orbStates.ts`) is adapted under
Apache-2.0 from Open Ultron (github.com/codeWithNitish01/OpenUltron), itself built
on Stanford's OpenJarvis. See LICENSE and NOTICE.
