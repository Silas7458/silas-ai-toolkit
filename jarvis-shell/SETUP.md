# Set up Jarvis on a new Windows PC

**Giving this to someone?** Send them this one link and nothing else - the page tells them what to do:
https://github.com/Silas7458/silas-ai-toolkit/blob/main/jarvis-shell/SETUP.md

Or send them this message to paste into PowerShell on their PC (Start menu, type PowerShell, Enter):

> irm https://raw.githubusercontent.com/Silas7458/silas-ai-toolkit/main/jarvis-shell/start.ps1 | iex

They need a paid Claude plan (Pro, Max, Ultra or Team). Everything else installs itself.

---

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
(Enter accepts the suggested answer; for the Bypass Permissions warning, move down to
"Yes, I accept"). If it stops, paste the line again; it continues.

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

Rust and Visual Studio are not needed. They are only for changing the code.

## What has to be true first
The setup checks all of this before it changes anything, and says what to do if it is not.

| For | It needs |
|---|---|
| Everything | 64-bit Windows 10 (1809) or 11, not in S mode; 5 GB free; internet that reaches claude.ai, github.com and npmjs.org; a clock that is right; permission to run scripts |
| Claude Code | A paid Claude plan and a browser to sign in with |
| Jarvis | WebView2, a microphone, and Smart App Control not blocking it. A call also needs `/voice call` to be on for the account |
| Git, Node.js, Python | Nothing more: no admin password, no Microsoft Store |
| Browser control | Node.js, and Chrome or Edge |
| Builder tools | Git, Node.js, winget for GitHub's tool, and a free account for each service |

## Steps for Claude
Do these without asking questions. The person's part is one Yes click and the first
"Hey Jarvis".

1. **Say in two or three lines what will change** (the list is below), including that
   bypass permissions will be on, so Claude acts without asking first, and that Windows
   will show one prompt about the taskbar, where they should choose **Yes**.
2. **Download the setup, read it, and run it.** Allow it 15 minutes when Git,
   Node.js and Python have to be installed; without them it takes under one.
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
   | Unknown command | Run `claude update`, then have them close and reopen Claude Code and say "Hey Jarvis" again. |
   | Unknown mode "call" | Run `claude update`, close every Claude window, open a new one and type `/voice call`. If it still says this on the newest version, Anthropic has not switched terminal calls on for their account yet; it is done account by account, and nothing on the PC changes it ([reports](https://github.com/anthropics/claude-code/issues/118885)). Jarvis needs `/voice call`, so it works from the day that is on, with nothing to set up again. |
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
- **Bypass permissions is turned on** (`~/.claude/settings.json` and the icon): Claude runs
  commands and changes or deletes files without asking first. Claude Code shows its own
  warning once, which the person accepts. Use `-AskFirst` to leave this out.
- In the same file, only if not set already: full-screen display, dictation by holding the
  space bar, and the line at the bottom with the model, context, cost, and how much of the
  5-hour and 7-day limits is used (`claude-bar.exe`, in the Jarvis folder). The old file is kept as `settings.json.before-jarvis`.
- The Windows setting that keeps the Jarvis tray icon in view.
- Claude Code is installed if it is missing, and updated if it is older than 2.1.358, the
  version Jarvis was tested with. Its folder is added to the user PATH.
- A `Claude` folder in the user folder, where the icon opens Claude.
- The core toolbox, each piece only if missing (`-NoTools` leaves it out). Jarvis works
  without it.
  - Git, Node.js and Python: what Claude writes and runs programs with. They come straight
    from their makers into `%LOCALAPPDATA%\Programs`, checked before use, with no admin
    password. Windows' own installer (winget) is the backup.
  - Browser control ([Playwright CLI](https://github.com/microsoft/playwright-cli)) and its
    skill: Claude can use websites and check its own work. Uses Chrome, or Edge without it.
  - [Context7](https://context7.com): current instructions for the software Claude uses.
    Claude sends it the question, not files.
- **Every conversation is kept.** Claude Code deletes them after 30 days by default; this
  sets `cleanupPeriodDays`. A short note in `~/.claude/CLAUDE.md` tells Claude to look things
  up in them with `claude-chats.exe`, which only reads them, on this PC. Anything else in
  that file is left as it is.
- The Microsoft WebView2 runtime, only if it is missing (Windows 11 has it).

It reads the person's first name, and whether Claude's first questions are answered, from
Claude Code's own file on the PC (`.claude.json`). Nothing is sent anywhere.

## Options
- `-Name "Sam"`: have Jarvis use another name. Later: edit `name.txt` in the folder above.
- `-AskFirst`: leave Claude asking before it acts. Without it, bypass permissions is on.

## Builder tools (optional)
Only for someone who wants to make apps or websites. In PowerShell, after the main setup:

```powershell
irm https://raw.githubusercontent.com/Silas7458/silas-ai-toolkit/main/jarvis-shell/builder.ps1 | iex
```

It asks before each one: GitHub (save projects online), Vercel (put websites online), a Neon
database (apps that store information) and GSD (plans big projects in stages; adds checks
that run before every edit). The first three need a free account, and the person signs in.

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
