# Set up Jarvis on a new Windows PC

Written for Claude Code to follow on the new PC. A person can follow it too.

Jarvis is a tray icon and an orb. Say "Hey Jarvis" and it runs `/voice call` in
Claude Code; say "Goodbye Jarvis" and it hangs up. README.md has the full details.

## Paste this into Claude Code
> Set up Jarvis on this computer. The instructions are at
> https://github.com/Silas7458/silas-ai-toolkit/blob/main/jarvis-shell/SETUP.md -
> read them and setup.ps1 beside them, tell me what they will change, then do it.

## What it needs
- 64-bit Windows 11 (built and tested there; Windows 10 is untested).
- Claude Code, native install, so that `claude.exe` exists:
  `irm https://claude.ai/install.ps1 | iex` in PowerShell. Tested with 2.1.358.
- Claude Code signed in with a Claude account, not an API key.
- A microphone.

Rust, Node and Visual Studio are not needed. They are only for changing the code.

## Steps
1. **Check that calls work without Jarvis.** Have the person type `/voice call` in
   Claude Code (you cannot run it for them), say hello, then press Ctrl+X and H to
   hang up. If the command is not there, run `claude update`, reopen Claude Code and
   try again. If it is still missing, their account does not have it yet, and Jarvis
   cannot start a call until it does. Say so and stop here.
2. **Ask two questions.**
   - What should Jarvis call you?
   - Should Claude windows that Jarvis opens ask before running commands (the normal
     way, recommended), or never ask? "Never ask" adds
     `--dangerously-skip-permissions`: Claude can then change or delete files without
     checking first. Use it only if they choose it.
3. **Download and run the setup** in PowerShell. Add `-SkipPermissions` only if they
   chose "never ask".
   ```powershell
   $s = "$env:TEMP\jarvis-setup.ps1"
   Invoke-WebRequest https://raw.githubusercontent.com/Silas7458/silas-ai-toolkit/main/jarvis-shell/setup.ps1 -OutFile $s -UseBasicParsing
   powershell -NoProfile -ExecutionPolicy Bypass -File $s -Name "THEIR NAME"
   ```
   Every line should start with OK. Deal with any CHECK or FAIL line; each says what
   to do. It is safe to run again.
4. **Open the "Claude Code IDE" desktop icon once** and answer anything it asks, such
   as whether to trust the folder. Jarvis cannot answer those questions.
5. **Try it for real.** Click the grey ball in the system tray. The orb appears. Say
   "Hey Jarvis": it greets them by name and a call opens. Say "Goodbye Jarvis": the
   call ends and the orb goes away. Then close every Claude window and do it once
   more; this time Jarvis opens Claude by itself first.

It is finished when step 5 works both ways, not when the setup script ends.

## What it changes on the PC
- Program files in `%LOCALAPPDATA%\Programs\Jarvis`.
- `Jarvis.lnk` in the Startup folder, so it starts at sign-in with the microphone off.
- A "Claude Code IDE" desktop icon, unless there is one already.
- The Windows setting that keeps its tray icon in view.
- The Microsoft WebView2 runtime, only if it is missing (Windows 11 has it).

Optional: to keep Claude on the taskbar, open the desktop icon, right-click it in the
taskbar and pin it. Windows does not let a script do that. Jarvis does not need it.

## If something is wrong
- Read `%LOCALAPPDATA%\Programs\Jarvis\jarvis.log` first; it records every step.
- Red orb: hover over the tray icon for the reason.
- It does not hear "Hey Jarvis": run `jarvis.exe --listen 10 | Out-String` from that
  folder and speak. It prints what the microphone picks up and starts nothing.
- To change the name, edit `name.txt` in that folder.

## Remove it
Right-click the tray icon and choose Quit Jarvis. Delete the `Programs\Jarvis` folder
and `Jarvis.lnk` from the Startup folder (`shell:startup`).

## Build it from source instead
Needs Node, Rust and the Visual Studio C++ build tools. Run `build.cmd`; the program
lands in `bin\`. Put your name in `bin\name.txt`.
