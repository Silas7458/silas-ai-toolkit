# inject.ps1 - Phase 3: on "Hey Jarvis", start a voice call in the Brother
# terminal by typing the command + Enter into the RIGHT window.
#
# TARGETING (layered, deterministic - never guesses, never spawns):
#   1. Pinned handle from wake\target.json (written when jarvis is armed). If
#      that window still exists, it is the target. This is the reliable path.
#   2. Fallback: the single visible window whose title contains the title key.
#      If TWO windows match -> REFUSE (ambiguous) and name them, never type.
#   3. If nothing resolves -> REFUSE and tell the user to re-arm. Never launch a
#      new Brother (that was the old duplicate-instance bug).
#
# SAFETY: after focusing, it VERIFIES the foreground window handle is EXACTLY the
# target before sending any keystroke. A focus failure aborts. If more than one
# top-level Claude instance is running AND we are not on the pinned path, it
# refuses rather than risk the wrong window.  -DryRun does all but the keystroke.
# ASCII only.

param(
  [string]$Command   = "/voice call",
  [string]$TitleMatch = "",     # overrides the pinned title key when set
  [switch]$DryRun,              # resolve + focus, but do not type
  [switch]$Unsafe,             # testing only: skip the foreground guard
  [switch]$NoLaunch,           # accepted for compat (the orb passes it); we never launch now
  [int]$TargetPid = 0          # accepted for compat; targeting is by window handle now
)

$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Windows.Forms

Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;
using System.Collections.Generic;
public class Inj {
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern int GetWindowTextLength(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetWindowThreadProcessId(IntPtr h, IntPtr pid);
  [DllImport("user32.dll")] public static extern bool AttachThreadInput(IntPtr a, IntPtr b, bool attach);
  [DllImport("kernel32.dll")] public static extern IntPtr GetCurrentThreadId();
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
  [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll", EntryPoint="SystemParametersInfoW")] public static extern bool SpiGet(uint a, uint p, ref uint v, uint w);
  [DllImport("user32.dll", EntryPoint="SystemParametersInfoW")] public static extern bool SpiSet(uint a, uint p, IntPtr v, uint w);
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr p);
  public delegate bool EnumProc(IntPtr h, IntPtr p);
  public static List<IntPtr> H = new List<IntPtr>();
  public static List<string> T = new List<string>();
  public static void Scan() { H.Clear(); T.Clear();
    EnumWindows((h,p) => { if(!IsWindowVisible(h)) return true; int l=GetWindowTextLength(h); if(l==0) return true;
      var sb=new StringBuilder(l+1); GetWindowText(h,sb,sb.Capacity); H.Add(h); T.Add(sb.ToString()); return true; }, IntPtr.Zero); }
  public static string TitleOf(IntPtr h) { int l=GetWindowTextLength(h); if(l==0) return "";
    var sb=new StringBuilder(l+1); GetWindowText(h,sb,sb.Capacity); return sb.ToString(); }
}
"@

$root    = Split-Path -Parent $PSScriptRoot
$pinPath = Join-Path $PSScriptRoot "target.json"
$logPath = Join-Path $PSScriptRoot "jarvis.log"

# Every outcome is logged with a timestamp so a misfire is diagnosable instead of
# a mystery. Say = write to the caller AND to the log.
function Log($m) { try { "$((Get-Date).ToString('yyyy-MM-dd HH:mm:ss')) [inject] $m" | Add-Content -LiteralPath $logPath -Encoding ASCII } catch {} }
function Say($m) { Write-Output $m; Log $m }
Log "invoked: command='$Command' titleMatch='$TitleMatch' dryrun=$DryRun"

# ---- count top-level Claude instances (a child claude.exe has a claude parent) ----
$claude = @(Get-CimInstance Win32_Process -Filter "Name='claude.exe'")
$byId   = @{}; foreach ($c in $claude) { $byId[[int]$c.ProcessId] = $c }
$topClaude = @($claude | Where-Object {
  $pp = [int]$_.ParentProcessId
  -not ($byId.ContainsKey($pp) -and $byId[$pp].Name -eq 'claude.exe')
})
$brotherCount = $topClaude.Count

# No Brother process at all means nothing can receive the call - even if a stale
# terminal window lingers (e.g. the boot Brother's claude exited, leaving a cmd
# prompt titled Brother-Jarvis). Self-heal by launching a Brother instead of
# typing into a dead window. Guarded so a rapid second wake can't stack launches.
if ($brotherCount -eq 0) {
  $boot = Join-Path $PSScriptRoot "boot-jarvis.ps1"
  $bootRunning = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -like '*boot-jarvis.ps1*' }).Count -gt 0
  if ($bootRunning) {
    Say "no Brother yet - one is already starting; say 'Hey Jarvis' again in a moment."
    exit 6
  } elseif (Test-Path $boot) {
    Start-Process powershell -WindowStyle Hidden -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File',$boot
    Say "no Brother running - launched one; say 'Hey Jarvis' again once it is up."
    exit 6
  } else {
    Say "no Brother running and boot-jarvis.ps1 not found - cannot self-heal."
    exit 7
  }
}

# ---- resolve the target window ----
$targetHwnd = [IntPtr]::Zero
$targetTitle = ""
$path = "none"

# key to match on
$key = $TitleMatch
if (-not $key -and (Test-Path $pinPath)) {
  try { $pin = Get-Content $pinPath -Raw | ConvertFrom-Json; if ($pin.titleKey) { $key = $pin.titleKey } } catch {}
}
if (-not $key) { $key = "Jarvis launch" }

# 1) pinned handle
if (-not $TitleMatch -and (Test-Path $pinPath)) {
  try {
    $pin = Get-Content $pinPath -Raw | ConvertFrom-Json
    if ($pin.hwnd) {
      $h = [IntPtr][int64]$pin.hwnd
      if ([Inj]::IsWindow($h) -and [Inj]::IsWindowVisible($h) -and [Inj]::TitleOf($h).Length -gt 0) {
        $targetHwnd = $h; $targetTitle = [Inj]::TitleOf($h); $path = "pinned handle"
      }
    }
  } catch {}
}

# 2) title fallback (only if no valid pin)
if ($targetHwnd -eq [IntPtr]::Zero) {
  [Inj]::Scan()
  $hits = @()
  for ($i=0; $i -lt [Inj]::H.Count; $i++) { if ([Inj]::T[$i] -like "*$key*") { $hits += ,@([Inj]::H[$i], [Inj]::T[$i]) } }
  if ($hits.Count -eq 1) {
    $targetHwnd = $hits[0][0]; $targetTitle = $hits[0][1]; $path = "title match '$key'"
  } elseif ($hits.Count -gt 1) {
    Say "REFUSE: $($hits.Count) windows match '$key' - ambiguous, not typing. Close all but the Brother terminal, then re-arm jarvis."
    foreach ($m in $hits) { Say ("  - " + $m[1]) }
    exit 3
  }
}

# nothing resolved (a Brother process exists but its window can't be identified)
if ($targetHwnd -eq [IntPtr]::Zero) {
  Say "REFUSE: could not identify the Brother terminal (no valid pin, no title match for '$key'). Re-arm jarvis from the Brother window. NOT typing."
  exit 4
}

# safety: on the fallback path, refuse if the machine has >1 Brother open
if ($path -ne "pinned handle" -and $brotherCount -gt 1) {
  Say "REFUSE: $brotherCount Claude instances open and no pinned window - ambiguous. Close the extra(s) and re-arm. NOT typing."
  exit 5
}

# ---- focus, verify by handle, type ----
# Gentle focus: works with NO visible flash when the target is already foreground
# or easy to activate. Zeroes the foreground-lock timeout + attaches input.
function Set-GentleFocus($hwnd) {
  $SPI_GET = 0x2000; $SPI_SET = 0x2001
  $orig = 0
  [void][Inj]::SpiGet($SPI_GET, 0, [ref]$orig, 0)
  [void][Inj]::SpiSet($SPI_SET, 0, [IntPtr]::Zero, 0)   # timeout -> 0
  # Attach the CALLING thread to the foreground thread (and the target thread) so
  # Windows lets this background process steal the foreground. The old code
  # attached foreground<->target, the WRONG pair - proven S#458: it failed to steal
  # from another app, where current<->foreground succeeds.
  $cur = [Inj]::GetCurrentThreadId()
  $fgw = [Inj]::GetForegroundWindow()
  $fgT = [Inj]::GetWindowThreadProcessId($fgw, [IntPtr]::Zero)
  $tgT = [Inj]::GetWindowThreadProcessId($hwnd, [IntPtr]::Zero)
  if ($cur -ne $fgT) { [void][Inj]::AttachThreadInput($cur, $fgT, $true) }
  if ($cur -ne $tgT) { [void][Inj]::AttachThreadInput($cur, $tgT, $true) }
  [Inj]::keybd_event(0x12, 0, 0, [UIntPtr]::Zero)   # ALT tap nudges input state
  [Inj]::keybd_event(0x12, 0, 2, [UIntPtr]::Zero)
  [void][Inj]::BringWindowToTop($hwnd)
  [void][Inj]::SetForegroundWindow($hwnd)
  if ($cur -ne $tgT) { [void][Inj]::AttachThreadInput($cur, $tgT, $false) }
  if ($cur -ne $fgT) { [void][Inj]::AttachThreadInput($cur, $fgT, $false) }
  [void][Inj]::SpiSet($SPI_SET, 0, [IntPtr][int64]$orig, 0)   # restore timeout
}

# Focus kick: the reliable fallback a BACKGROUND process is actually allowed to
# use when SetForegroundWindow is blocked by the foreground lock (proven S#458 -
# this is the only thing that steals focus from another app). Minimize then
# restore, preserving the window's maximized state so the terminal does not shrink.
function Set-FocusKick($hwnd) {
  # Minimize then RESTORE: the restore is what actually steals the foreground from
  # a background trigger. For a maximized window, restore (to steal focus) THEN
  # re-maximize - SW_MAXIMIZE straight from minimized does not reliably grab the
  # foreground (proven S#458: a maximized terminal behind another app aborted).
  $wasMax = [Inj]::IsZoomed($hwnd)
  [void][Inj]::ShowWindow($hwnd, 6)                      # SW_MINIMIZE
  Start-Sleep -Milliseconds 150
  [void][Inj]::ShowWindow($hwnd, 9)                      # SW_RESTORE (steals the foreground)
  if ($wasMax) { Start-Sleep -Milliseconds 120; [void][Inj]::ShowWindow($hwnd, 3) }  # re-maximize
}

# If the target is MINIMIZED, restore it up front and let it settle. A window
# brought back from minimized is not input-ready for several hundred ms, and the
# focus kick alone does not wait long enough (proven S#458: keystrokes were
# silently dropped into a just-restored window).
if ([Inj]::IsIconic($targetHwnd)) {
  [void][Inj]::ShowWindow($targetHwnd, 9)   # SW_RESTORE
  Start-Sleep -Milliseconds 650
}

$focused = $false
# 1) gentle attempts first - no visible flash, wins when the terminal is already
#    foreground (the common case) or easy to activate
for ($k=0; $k -lt 3; $k++) {
  Set-GentleFocus $targetHwnd
  Start-Sleep -Milliseconds 220
  if ([Inj]::GetForegroundWindow() -eq $targetHwnd) { $focused = $true; break }
}
# 2) fallback: the minimize/restore kick, which a background trigger is allowed
#    to use even when another app holds the foreground
if (-not $focused) {
  for ($k=0; $k -lt 3; $k++) {
    Set-FocusKick $targetHwnd
    Start-Sleep -Milliseconds 300
    if ([Inj]::GetForegroundWindow() -eq $targetHwnd) { $focused = $true; break }
  }
}
if (-not $focused -and -not $Unsafe) {
  Say "ABORT: could not bring the target to the foreground ('$targetTitle') - not typing."
  exit 2
}

# Let a just-focused window settle before typing. A window restored from
# minimized (or freshly brought forward by the focus kick) is not ready to
# receive input the instant it is focused, and drops the first keystrokes.
Start-Sleep -Milliseconds 450

# Hangup is the Ctrl+X H HOTKEY, not a typed command (ruling S#455 FIX #1):
# Claude Code intercepts it regardless of whether the prompt is ready, so it is
# far more reliable than typing /voice hangup. Any "hangup" command maps to it.
$isHangup = ($Command -match 'hangup')

if ($DryRun) {
  $action = if ($isHangup) { "send Ctrl+X H (hang up the call)" } else { "type '$Command' + Enter" }
  Write-Output "DRYRUN ok: via $path -> '$targetTitle' (brothers=$brotherCount, focused=$focused). Would $action."
  exit 0
}

if ($isHangup) {
  [System.Windows.Forms.SendKeys]::SendWait("^x")   # Ctrl+X (hangup prefix)
  Start-Sleep -Milliseconds 90
  [System.Windows.Forms.SendKeys]::SendWait("h")    # then H
  Say "hung up (Ctrl+X H) via $path -> '$targetTitle'"
} else {
  [System.Windows.Forms.SendKeys]::SendWait("$Command{ENTER}")
  Say "injected '$Command' via $path -> '$targetTitle'"
}

# call-active marker: set when a call actually starts (so the wake listener
# suppresses re-triggers during the call), cleared on hangup.
$callFlag = Join-Path $PSScriptRoot ".call-active"
if ($isHangup) {
  if (Test-Path $callFlag) { Remove-Item $callFlag -Force -ErrorAction SilentlyContinue }
} elseif ($Command -match 'voice call') {
  New-Item -Path $callFlag -ItemType File -Force | Out-Null
}
