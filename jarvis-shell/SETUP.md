# Set up Jarvis on a new Windows PC

Written for Claude Code to follow on the new PC. A person can follow it too.

Jarvis is a tray icon and an orb. Say "Hey Jarvis" and it runs `/voice call` in
Claude Code; say "Goodbye Jarvis" and it hangs up. README.md has the full details.

## New PC without Claude Code: one line
Open the Start menu, type `PowerShell`, press Enter, paste this and press Enter:

```powershell
irm https://raw.githubusercontent.com/Silas7458/silas-ai-toolkit/main/jarvis-shell/start.ps1 | iex
```

It installs Claude Code with Anthropic's own installer, opens the browser to sign in,
makes the `claude` command work in the terminal, and sets up Jarvis. The person signs in,
clicks Yes when Windows asks about the taskbar, and answers Claude's first questions
(Enter accepts the suggested answer). If it stops, paste the line again; it continues.

A paid Claude plan is needed (Pro, Max, Ultra, Team or Enterprise). The free plan does
not include Claude Code.

## Claude Code is already there: paste this into it
> Set up Jarvis on this computer by following
> https://github.com/Silas7458/silas-ai-toolkit/blob/main/jarvis-shell/SETUP.md -
> do all of it yourself and only stop if something fails.

## What it needs
- 64-bit Windows 11 (built and tested there; Windows 10 is untested).
- Claude Code, native install (`claude.exe`). The setup installs it if it is missing.
- Claude Code signed in with a Claude account, not an API key.
- A microphone.

Rust, Node and Visual Studio are not needed. They are only for changing the code.

## Steps for Claude
Do these without asking questions. The person's part is one Yes click and the first
"Hey Jarvis".

1. **Say in two or three lines what will change** (the list is below), and that Windows
   will show one prompt about the taskbar, where they should choose **Yes**.
2. **Download the setup, read it, and run it.** Allow it 5 minutes; it normally takes
   well under one.
   ```powershell
   $s = "$env:TEMP\jarvis-setup.ps1"
   Invoke-WebRequest https://raw.githubusercontent.com/Silas7458/silas-ai-toolkit/main/jarvis-shell/setup.ps1 -OutFile $s -UseBasicParsing
   powershell -NoProfile -ExecutionPolicy Bypass -File $s
   ```
   Run it with `powershell` as shown, not `pwsh`. Every line should start with OK. Fix
   any CHECK or FAIL yourself if you can; each says what to do. It is safe to run again.
3. **Tell them it is ready:** click the grey ball in the system tray, then say "Hey
   Jarvis" or "Hello Jarvis". "Goodbye Jarvis" ends the call.
4. **Only if a call does not open.** Expect it to work; do not check for this beforehand or
   warn about it. Jarvis says the reason out loud and writes it in `jarvis.log` (below) on
   the "call NOT started" line. Read that line and fix it yourself:

   | The reason says | Do this |
   |---|---|
   | Unknown command, or unknown mode "call" | Run `claude update`, then have them close and reopen Claude Code and say "Hey Jarvis" again. If it says the same on the newest version, their account does not have voice calls yet. Tell them that; Jarvis will work as is once it does. |
   | Something about signing in or the account | Have them run `/login` with their Claude account, then try again. |
   | Something about the microphone | Fix the Windows microphone setting or the default input, then try again. |
   | "is waiting on something in its window" | A question is open in Claude Code. Have them answer it, then try again. |
   | No reason given | Have them try once more, then type `/voice call` themselves and tell you what it says. |

It is finished when "Hey Jarvis" has opened a real call, not when the script ends.

## What it changes on the PC
- Program files in `%LOCALAPPDATA%\Programs\Jarvis`.
- `Jarvis.lnk` in the Startup folder, so it starts at sign-in with the microphone off.
- A "Claude Code IDE" icon on the desktop, in the Start menu and on the taskbar. An
  icon of that name that is already there is left alone.
- The Windows setting that keeps the Jarvis tray icon in view.
- Claude Code is installed if it is missing, and updated if it is older than 2.1.358, the
  version Jarvis was tested with. Its folder is added to the user PATH.
- A `Claude` folder in the user folder, where the icon opens Claude.
- The Microsoft WebView2 runtime, only if it is missing (Windows 11 has it).

It reads the person's first name, and whether Claude's first questions are answered, from
Claude Code's own file on the PC (`.claude.json`). Nothing is sent anywhere.

## Options
- `-Name "Sam"`: have Jarvis use another name. Later: edit `name.txt` in the folder above.
- `-SkipPermissions`: Claude windows opened from the icon never ask before running
  commands (`--dangerously-skip-permissions`), so Claude can change or delete files
  without checking first. Use it only if the person asks for it. It applies when the
  icon is made, so delete an existing "Claude Code IDE" icon first.

## If something is wrong
- Read `%LOCALAPPDATA%\Programs\Jarvis\jarvis.log` first; it records every step.
- Red orb: hover over the tray icon for the reason.
- It does not hear "Hey Jarvis": run `jarvis.exe --listen 10 | Out-String` from that
  folder and speak. It prints what the microphone picks up and starts nothing.
- No taskbar icon: run the setup again and choose Yes, or drag the desktop icon onto the
  taskbar. Windows allows a program to pin itself only with that Yes.

## Remove it
Right-click the tray icon and choose Quit Jarvis. Delete the `Programs\Jarvis` folder,
`Jarvis.lnk` from the Startup folder (`shell:startup`) and the "Claude Code IDE" icons.

## Build it from source instead
Needs Node, Rust and the Visual Studio C++ build tools. Run `build.cmd`; the program
lands in `bin\`. Put your name in `bin\name.txt`.
