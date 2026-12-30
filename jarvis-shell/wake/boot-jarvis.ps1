# boot-jarvis.ps1 - run at login. Make sure the Brother terminal (Claude Code)
# is running with a stable, injectable identity, then arm Jarvis (orb + wake
# listener + server). Idempotent and safe to run repeatedly: it NEVER creates a
# duplicate Brother and never double-arms. ASCII only.
#
# Identity: the boot Brother is a Windows Terminal window with a FIXED title
# ("Brother-Jarvis") that Claude cannot overwrite (--suppressApplicationTitle),
# so inject.ps1 can always find it by both its pinned handle and its title.

param(
  [switch]$DummyBrother,   # testing: launch a fake Brother instead of claude
  [switch]$ForceLaunch     # testing: exercise the fresh-boot launch path directly
)

$ErrorActionPreference = "Stop"
$here = $PSScriptRoot
$root = Split-Path -Parent $here
$pin  = Join-Path $here "target.json"
$jarvisCmd = Join-Path $root "jarvis.cmd"
$BROTHER_TITLE = "Brother-Jarvis"   # no spaces: survives arg quoting cleanly
$HOME_DIR = "C:\Users\silas"
$logPath = Join-Path $here "jarvis.log"
function Log($m) { try { "$((Get-Date).ToString('yyyy-MM-dd HH:mm:ss')) [boot] $m" | Add-Content -LiteralPath $logPath -Encoding ASCII } catch {} }
Log "boot-jarvis start (dummy=$DummyBrother force=$ForceLaunch)"

# Single-instance: never let two boot-jarvis runs (Startup + a self-heal, say)
# race two Brothers into existence. The mutex is held until this process exits.
$__bootMtx = New-Object System.Threading.Mutex($false, "Local\JarvisBoot")
$gotLock = $false
try { $gotLock = $__bootMtx.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $gotLock = $true }
if (-not $gotLock) {
  Log "another boot-jarvis is already running - exiting"
  Write-Output "boot-jarvis: another instance already running - exit"
  exit 0
}

Add-Type @"
using System; using System.Runtime.InteropServices; using System.Text; using System.Collections.Generic;
public class BJ {
  [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr p);
  [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern int GetWindowTextLength(IntPtr h);
  public delegate bool EnumProc(IntPtr h, IntPtr p);
  public static List<IntPtr> H = new List<IntPtr>();
  public static List<string> T = new List<string>();
  public static void Scan() { H.Clear(); T.Clear();
    EnumWindows((h,p) => { if(!IsWindowVisible(h)) return true; int l=GetWindowTextLength(h); if(l==0) return true;
      var sb=new StringBuilder(l+1); GetWindowText(h,sb,sb.Capacity); H.Add(h); T.Add(sb.ToString()); return true; }, IntPtr.Zero); }
}
"@

function Get-WindowByTitle($match) {
  [BJ]::Scan()
  for ($i=0; $i -lt [BJ]::H.Count; $i++) {
    if ([BJ]::T[$i] -like "*$match*") { return [pscustomobject]@{ Hwnd=[BJ]::H[$i].ToInt64(); Title=[BJ]::T[$i] } }
  }
  return $null
}

function Get-TopClaudeCount {
  $c = @(Get-CimInstance Win32_Process -Filter "Name='claude.exe'")
  $byId=@{}; $c | ForEach-Object { $byId[[int]$_.ProcessId]=$_ }
  return @($c | Where-Object { -not $byId.ContainsKey([int]$_.ParentProcessId) }).Count
}

function Write-Pin($hwnd, $titleKey, $title) {
  ([ordered]@{ hwnd=$hwnd; titleKey=$titleKey; capturedTitle=$title; capturedAt=(Get-Date).ToString('o') } |
    ConvertTo-Json) | Set-Content $pin -Encoding ASCII
}

function Test-PinValid {
  if (-not (Test-Path $pin)) { return $false }
  try { $p = Get-Content $pin -Raw | ConvertFrom-Json } catch { return $false }
  if (-not $p.hwnd) { return $false }
  $h = [IntPtr][int64]$p.hwnd
  return ([BJ]::IsWindow($h) -and [BJ]::IsWindowVisible($h))
}

function Test-JarvisArmed {
  $listener = $false
  try { $t=[Net.Sockets.TcpClient]::new(); $t.Connect('127.0.0.1',4179); $t.Close(); $listener=$true } catch {}
  $orb = [bool](Get-Process orb-overlay -ErrorAction SilentlyContinue)
  # also require a live supervisor, so a dead supervisor (orb unmanaged) re-arms
  $supervisor = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -like '*\jarvis.ps1*' }).Count -gt 0
  return ($listener -and $orb -and $supervisor)
}

function Start-BootBrother {
  # Clear ANTHROPIC_API_KEY for THIS child cmd only (user-scope key untouched) so
  # the boot Brother always authenticates on the Max subscription, never empty API
  # credits (the build's hard rule). Verified it only affects this process.
  $keyClear = 'set ANTHROPIC_API_KEY='
  $cmdline = if ($DummyBrother) {
    "$keyClear& cmd /c set ANTHROPIC_API_KEY> `"%TEMP%\jarvis-keytest.txt`" 2>&1& echo FAKE BROTHER test window& pause"
  } else {
    "$keyClear& claude --dangerously-skip-permissions"
  }
  [BJ]::Scan(); $before=@{}; for($i=0;$i -lt [BJ]::H.Count;$i++){ $before[[BJ]::H[$i].ToInt64()]=$true }
  # one explicitly-quoted argument string: Start-Process array quoting is
  # unreliable and silently split the title before (S#458). This is robust.
  $argstr = '-w new nt --title "{0}" --suppressApplicationTitle -d "{1}" cmd.exe /k "{2}"' -f $BROTHER_TITLE, $HOME_DIR, $cmdline
  Start-Process wt.exe -ArgumentList $argstr
  for ($i=0; $i -lt 60; $i++) {
    Start-Sleep -Milliseconds 800
    $w = Get-WindowByTitle $BROTHER_TITLE
    if ($w -and -not $before.ContainsKey($w.Hwnd)) { Write-Pin $w.Hwnd $BROTHER_TITLE $w.Title; return $w }
  }
  return $null
}

# ===== STEP 1: ensure a Brother terminal exists and is pinned =====
$status = ""
if ($ForceLaunch) {
  $w = Start-BootBrother
  $status = if ($w) { "FORCELAUNCH: launched + pinned (hwnd $($w.Hwnd))" } else { "FORCELAUNCH: capture FAILED" }
} else {
  $bw = Get-WindowByTitle $BROTHER_TITLE
  if ($bw) {
    Write-Pin $bw.Hwnd $BROTHER_TITLE $bw.Title
    $status = "existing boot Brother found + pinned (hwnd $($bw.Hwnd))"
  } elseif ((Get-TopClaudeCount) -ge 1) {
    if (Test-PinValid) { $status = "a Brother is already running; existing pin is valid - kept" }
    else { $status = "a Brother is already running but no valid pin; left target.json as-is (inject will refuse rather than misfire)" }
  } else {
    $w = Start-BootBrother
    if ($w) { $status = "fresh boot: launched + pinned Brother (hwnd $($w.Hwnd))" }
    else { $status = "fresh boot: launched Brother but could not capture its window in time" }
  }
}

# ===== STEP 2: arm Jarvis if it is not already up =====
if (Test-JarvisArmed) {
  $armed = "Jarvis already armed - left running"
} else {
  Start-Process $jarvisCmd -WindowStyle Hidden
  $armed = "armed Jarvis (started jarvis.cmd)"
}

Write-Output "BOOT-JARVIS: $status | $armed"
Log "$status | $armed"
