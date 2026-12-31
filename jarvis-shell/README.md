# Jarvis

A tray icon that brings up an animated orb. The orb starts and ends Claude Code's
own `/voice call`, by voice or by click. Claude Code does the real work; this is
the hands-free switch and the face.

## Put it on another PC
Follow [SETUP.md](./SETUP.md): one line in PowerShell on a new PC (it installs Claude Code
too), or one message pasted into Claude Code if it is already there. It uses a
ready-made package, so nothing has to be built.

## Using it
| Do this | What happens |
|---|---|
| Sign in to Windows | One icon in the system tray. No orb, **microphone off**. |
| Click the tray icon | The orb appears and listens for "Hey Jarvis" or "Hello Jarvis". |
| Say **"Hey Jarvis"** or **"Hello Jarvis"**, or click the orb | Runs `/voice call` in the Claude Code window you used last. If none is open, it opens the taskbar icon "Claude Code IDE (2)" first. |
| Say **"Goodbye Jarvis"**, "Jarvis goodbye", "Jarvis shut down", or click the **x** | Hangs up the voice call, puts the orb back in the tray, turns the microphone off. |
| Click the tray icon with no call on | Puts the orb away. |
| Right-click the tray icon | Menu, including Quit. |

If terminal calls are not switched on for the account (`Unknown mode: "call"`), Jarvis opens
the Claude desktop app and makes the call there, with its Talk to Claude button
(`overlay-app/src/desktop.rs`).

Goodbye ends the **call** only. Jarvis cannot close a Claude Code window or end its
session.

The orb is dim while waiting, lit on a call, and red if it cannot hear the
microphone or could not start the call (hover the tray icon for the reason).

## How it works
One program, `bin\jarvis.exe` (Rust), and no helpers:
- `overlay-app/src/main.rs` - tray icon, orb window, and what each action does.
- `overlay-app/src/ears.rs` - microphone and phrase spotting (sherpa-onnx, a 5 MB
  offline model). Open only while the orb is out. Nothing is recorded or sent. The
  speaker output is checked too, so a phrase played by the computer is ignored.
- `overlay-app/src/claude.rs` - attaches to Claude Code's console, reads the prompt
  box, and types into it directly. No window is focused or moved, and it works
  while minimized. It presses Enter only when the box shows exactly
  `/voice call`; a half-written message is set aside (Ctrl+S) and put back.
- `src/orb-host.ts`, `public/overlay.html` - the animation.

Events are logged to `bin\jarvis.log`. Build with `build.cmd`. Automatic start is
the shortcut `shell:startup\Jarvis.lnk`; delete it to turn that off.

## Checks (start nothing by themselves)
Send the output to a file or pipe; the program has no console of its own.
- `jarvis.exe --listen 10` - what the microphone and speakers pick up.
- `jarvis.exe --spot a.wav ...` - phrases found in recordings.
- `jarvis.exe --which` / `--screen PID` - the window it would use, and its text.
- `jarvis.exe --type "/context" PID ...` - run a command, leaving those process ids
  alone; opens a new window if no other is open.

## Findings
- `/voice` works only in an interactive terminal, so the trigger has to be typed.
- Claude Code draws its prompt arrow as a plain `>` when `WT_SESSION` is not set, which
  is the case in any window Windows opens from an icon. Both arrows are recognized.
  Test cold starts from explorer, not from a shell that already has that setting.
- Hang up is Ctrl+X then H. With no call on, those keys do nothing.
- `GetConsoleWindow` after `AttachConsole` gives a hidden window whose root owner is
  the real Windows Terminal window. That ties a claude.exe to its window with no
  titles or saved handles.
- Claude's voice can end a call by itself when it hears a goodbye, so Jarvis follows
  the "Call" line Claude Code shows under the prompt box; when it goes, the orb goes.
- Phrase spotting on one long stream missed 7 of 24 phrases after other talking.
  Overlapping 2.5-second streams caught all 24. Test on continuous speech, not clips.
- The voiceprint gate and the "hey_jarvis" wake model were dropped: the gate
  rejected its owner (0.24-0.30 against 0.45), and that model also fires on
  "Goodbye Jarvis".

## Attribution
The orb renderer (`src/orb/`) is adapted under Apache-2.0 from Open Ultron
(github.com/codeWithNitish01/OpenUltron), itself built on Stanford's OpenJarvis.
See LICENSE and NOTICE.
