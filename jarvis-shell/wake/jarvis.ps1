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

# fresh start: clear any existing shell pieces (never Brother or the call)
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

# 3) the floating orb. Startup-crash guard: if it dies within 3s it never really
#    came up (e.g. a server race) - retry up to twice. Once it has been up, an
#    exit is a deliberate right-click close.
$tries = 0
while ($true) {
  $t0 = Get-Date
  $overlay = Start-Process $exe -PassThru
  $overlay.WaitForExit()
  $up = ((Get-Date) - $t0).TotalSeconds
  if ($up -lt 3 -and $tries -lt 2) { $tries++; Start-Sleep -Milliseconds 600; continue }
  break
}

# 4) off switch (reached only on a deliberate close): mic off, server down
Stop-Listener
if ($server) { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue }
