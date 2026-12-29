# inject.ps1 - Phase 3: on "Hey Jarvis", start a voice call in the Brother
# terminal. Finds the interactive Claude Code terminal window; if none is open,
# launches it via the pinned launcher (claude-auto.cmd); then focuses it and
# types the command + Enter.
#
# SAFETY: it only sends keystrokes after confirming the FOREGROUND window's
# title contains "Claude" - so a focus failure aborts instead of typing into the
# wrong window. Pass -TargetPid to force a specific window (used for testing).
# ASCII only.

param(
  [string]$Command = "/voice call",
  [int]$TargetPid = 0,
  [switch]$NoLaunch,
  [switch]$Unsafe   # testing only: skip the "foreground must be a Claude window" guard
)

Add-Type -AssemblyName Microsoft.VisualBasic
Add-Type -AssemblyName System.Windows.Forms
Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public class Fg {
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetWindowThreadProcessId(IntPtr h, IntPtr pid);
  [DllImport("user32.dll")] public static extern bool AttachThreadInput(IntPtr a, IntPtr b, bool attach);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
}
"@

# Force focus to a window even when another window (the orb) is foreground.
function Set-HardFocus($hwnd) {
  # do NOT ShowWindow/restore here - it un-maximizes a maximized terminal
  $fgw = [Fg]::GetForegroundWindow()
  $t1 = [Fg]::GetWindowThreadProcessId($fgw, [IntPtr]::Zero)
  $t2 = [Fg]::GetWindowThreadProcessId($hwnd, [IntPtr]::Zero)
  if ($t1 -ne $t2) { [void][Fg]::AttachThreadInput($t1, $t2, $true) }
  [void][Fg]::SetForegroundWindow($hwnd)
  if ($t1 -ne $t2) { [void][Fg]::AttachThreadInput($t1, $t2, $false) }
}

function Get-ForegroundTitle {
  $h = [Fg]::GetForegroundWindow()
  $sb = New-Object System.Text.StringBuilder 512
  [void][Fg]::GetWindowText($h, $sb, 512)
  return $sb.ToString()
}

function Find-ClaudeWindow {
  Get-Process |
    Where-Object { $_.MainWindowTitle -and $_.MainWindowTitle -match 'Claude' -and $_.ProcessName -match 'WindowsTerminal|cmd|conhost|pwsh|powershell' } |
    Select-Object -First 1
}

if ($TargetPid -gt 0) {
  $w = Get-Process -Id $TargetPid -ErrorAction SilentlyContinue
} else {
  $w = Find-ClaudeWindow
}

if (-not $w -and -not $NoLaunch) {
  Write-Output "no Brother terminal open - launching via claude-auto.cmd"
  Start-Process "C:\Users\silas\claude-auto.cmd"
  for ($i = 0; $i -lt 25; $i++) {
    Start-Sleep -Milliseconds 700
    $w = Find-ClaudeWindow
    if ($w) { break }
  }
  Start-Sleep -Seconds 5  # let Claude's prompt finish starting up
}

if (-not $w) { Write-Output "ERROR: no Claude terminal window"; exit 1 }

# focus it, then VERIFY the foreground is actually a Claude window before typing
# steal focus to the terminal (the orb is foreground when its x is clicked);
# retry a few times, then verify a Claude window is actually in front
$focused = $false
for ($k = 0; $k -lt 4; $k++) {
  Set-HardFocus $w.MainWindowHandle
  [void][Microsoft.VisualBasic.Interaction]::AppActivate($w.Id)
  Start-Sleep -Milliseconds 300
  if ((Get-ForegroundTitle) -match 'Claude') { $focused = $true; break }
}
if (-not $focused -and -not $Unsafe) {
  Write-Output "ABORT: could not focus a Claude window - not typing"
  exit 2
}

[System.Windows.Forms.SendKeys]::SendWait("$Command{ENTER}")
Write-Output "injected '$Command' into PID $($w.Id) ('$($w.MainWindowTitle)')"
