# jarvis.ps1 - arm the JARVIS shell in one shot: re-pin the Brother window, orb
# server + floating orb + wake listener (with greeting).
#
# Controls (set in overlay.html):
#   x on the orb      = hang up the CALL ONLY. Orb + mic stay armed; "Hey Jarvis"
#                       re-wakes. A stray click can never tear Jarvis down.
#   right-click orb   = deliberate FULL shutdown (orb + mic + server).
#
# This script tears the shell down ONLY when the orb exits, which now happens
# only on a deliberate right-click (or a repeated startup crash). ASCII only.

$root = Split-Path -Parent $PSScriptRoot
$py   = Join-Path $root "wake\.venv\Scripts\python.exe"
$exe  = Join-Path $root "overlay-app\target\release\orb-overlay.exe"
$pin  = Join-Path $root "wake\target.json"

Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;
using System.Collections.Generic;
public class W {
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

function Test-Port([int]$p) {
  try { $t = New-Object Net.Sockets.TcpClient; $t.Connect("127.0.0.1", $p); $t.Close(); return $true }
  catch { return $false }
}

function Stop-Listener {
  Get-CimInstance Win32_Process -Filter "Name='python.exe'" |
    Where-Object { $_.CommandLine -like "*listen.py*" } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

function Stop-OldSupervisor {
  # Kill any PREVIOUS jarvis.ps1 supervisor so a relaunch cleanly supersedes it;
  # otherwise the old supervisor would treat this launch's orb-kill as a crash and
  # restart it (two supervisors fighting). The "*\jarvis.ps1*" pattern matches
  # jarvis.ps1 but NOT boot-jarvis.ps1.
  Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
    Where-Object { $_.CommandLine -like "*\jarvis.ps1*" -and [int]$_.ProcessId -ne $PID } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

# Re-pin the Brother window ONLY if the stored handle has gone stale. Never
# clobber a pin that still points at a live window.
function Repin {
  if (-not (Test-Path $pin)) { return }
  try { $p = Get-Content $pin -Raw | ConvertFrom-Json } catch { return }
  if ($p.hwnd) {
    $h = [IntPtr][int64]$p.hwnd
    if ([W]::IsWindow($h) -and [W]::IsWindowVisible($h)) { return }  # still valid
  }
  $key = if ($p.titleKey) { $p.titleKey } else { "Jarvis launch" }
  [W]::Scan()
  for ($i = 0; $i -lt [W]::H.Count; $i++) {
    if ([W]::T[$i] -like "*$key*") {
      $p.hwnd = [W]::H[$i].ToInt64()
      $p.capturedTitle = [W]::T[$i]
      $p.capturedAt = (Get-Date).ToString('o')
      ($p | ConvertTo-Json) | Set-Content $pin -Encoding ASCII
      return
    }
  }
  # no match: leave the old pin alone (inject.ps1 will refuse rather than misfire)
}

# fresh start: supersede any old supervisor, then clear existing shell pieces
# (never Brother or the call)
Stop-OldSupervisor
Stop-Listener
Get-Process orb-overlay -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 500

Repin

# 1) orb server, and WAIT until it is actually serving (the orb loads
#    overlay.html from it; launching the orb against a dead port blanks it)
$server = $null
if (-not (Test-Port 4178)) {
  $server = Start-Process "node" -ArgumentList "serve.mjs" -WorkingDirectory $root -WindowStyle Hidden -PassThru
}
for ($i = 0; $i -lt 30; $i++) { if (Test-Port 4178) { break }; Start-Sleep -Milliseconds 200 }

# 2) wake listener: greets ("Hey Silas"), then types /voice call into the pinned
#    Brother window. The greeting finishes before the call starts.
Start-Process $py -ArgumentList "wake\listen.py", "--inject", "--greet" -WorkingDirectory $root -WindowStyle Hidden
Start-Sleep -Seconds 3

# 3) the floating orb, SUPERVISED. A deliberate right-click writes wake\.orb-close
#    then exits -> tear the shell down. ANY other exit is treated as a CRASH ->
#    restart the orb and KEEP the mic listening (the orb is the face; the mic is
#    the job). A fast crash loop gives up so it can't spin forever.
$closeFlag = Join-Path $PSScriptRoot ".orb-close"
Remove-Item $closeFlag -Force -ErrorAction SilentlyContinue
$crashes = 0
while ($true) {
  if (-not (Test-Port 4178)) {
    # the orb loads its page from :4178 - make sure the server is up before we
    # (re)start the orb, so a restarted orb never loads a dead page
    if ($server) { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue }
    $server = Start-Process "node" -ArgumentList "serve.mjs" -WorkingDirectory $root -WindowStyle Hidden -PassThru
    for ($j = 0; $j -lt 20; $j++) { if (Test-Port 4178) { break }; Start-Sleep -Milliseconds 150 }
  }
  $t0 = Get-Date
  $overlay = Start-Process $exe -PassThru
  $overlay.WaitForExit()
  if (Test-Path $closeFlag) { Remove-Item $closeFlag -Force -ErrorAction SilentlyContinue; break }  # deliberate close
  $up = ((Get-Date) - $t0).TotalSeconds
  if ($up -ge 5) { $crashes = 0 }                 # a healthy run resets the counter
  else { $crashes++ }
  if ($crashes -ge 5) { break }                   # 5 CONSECUTIVE fast crashes - give up
  Start-Sleep -Milliseconds 800                   # crashed - restart the orb; mic stays up
}

# 4) off switch (deliberate close, or a crash loop): mic off, server down
Stop-Listener
if ($server) { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue }
