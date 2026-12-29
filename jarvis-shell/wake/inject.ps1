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
}
"@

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
[void][Microsoft.VisualBasic.Interaction]::AppActivate($w.Id)
Start-Sleep -Milliseconds 450
$fg = Get-ForegroundTitle
if (-not $Unsafe -and $fg -notmatch 'Claude') {
  Write-Output "ABORT: foreground is '$fg', not a Claude window - not typing"
  exit 2
}

[System.Windows.Forms.SendKeys]::SendWait("$Command{ENTER}")
Write-Output "injected '$Command' into PID $($w.Id) ('$($w.MainWindowTitle)')"
