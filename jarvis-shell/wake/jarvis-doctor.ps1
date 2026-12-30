# jarvis-doctor.ps1 - one-shot health check for the whole Jarvis stack. Reports
# OK / FAIL for each piece so a problem is obvious at a glance. ASCII only.

$here = $PSScriptRoot
$pin  = Join-Path $here "target.json"
$log  = Join-Path $here "jarvis.log"
$ok = 0; $fail = 0
function Line($name, $good, $detail) {
  $tag = if ($good) { "OK  "; $script:ok++ } else { "FAIL"; $script:fail++ }
  "{0}  {1,-26} {2}" -f $tag, $name, $detail
}
# Check for a LISTENING socket rather than opening a connection: the lock port
# (:4180) never accept()s, so repeated TcpClient connects saturate its backlog and
# give a false negative. Listen-state check is reliable for all our ports.
function Port($p) { [bool](Get-NetTCPConnection -LocalPort $p -State Listen -ErrorAction SilentlyContinue) }

Add-Type @"
using System; using System.Runtime.InteropServices; using System.Text;
public class Doc { [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n); }
"@

"=============================================="
"           JARVIS  DOCTOR"
"=============================================="

# Brother instances
$c = @(Get-CimInstance Win32_Process -Filter "Name='claude.exe'")
$byId=@{}; $c|%{$byId[[int]$_.ProcessId]=$_}
$bro = @($c | Where-Object { -not $byId.ContainsKey([int]$_.ParentProcessId) }).Count
Line "Brother (Claude Code)" ($bro -ge 1) "$bro running (want >= 1)"

# Pin + targeting
$pinOk = $false; $pinTitle = "no pin"
if (Test-Path $pin) {
  try { $p = Get-Content $pin -Raw | ConvertFrom-Json
    $h = [IntPtr][int64]$p.hwnd
    if ([Doc]::IsWindow($h) -and [Doc]::IsWindowVisible($h)) {
      $sb=New-Object Text.StringBuilder 300; [void][Doc]::GetWindowText($h,$sb,300); $pinTitle=$sb.ToString(); $pinOk=$true
    } else { $pinTitle = "pinned handle is stale (title fallback = '$($p.titleKey)')" }
  } catch { $pinTitle = "target.json unreadable" }
}
Line "Pinned Brother window" $pinOk "$pinTitle"

# Pieces
Line "Wake listener (:4179)" (Port 4179) "mic open + model loaded"
Line "Single-instance lock (:4180)" (Port 4180) "only one listener can run"
Line "Orb server (:4178)" (Port 4178) "serves the orb page"
$orb = Get-Process orb-overlay -ErrorAction SilentlyContinue
Line "Orb overlay" ([bool]$orb) $(if($orb){"PID $($orb.Id)"}else{"not running"})

# Boot autostart
$lnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'Jarvis.lnk'
Line "Boot auto-launch" (Test-Path $lnk) "Startup\\Jarvis.lnk"

# Live targeting resolution (dry run)
$dry = powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here "inject.ps1") -DryRun 2>&1
Line "Targeting resolves" ($dry -match 'DRYRUN ok') "$dry"

""
if ($fail -eq 0) { "RESULT:  ALL GREEN ($ok checks).  Say 'Hey Jarvis'." }
else { "RESULT:  $fail of $($ok+$fail) checks need attention (see FAIL above)." }

if (Test-Path $log) {
  ""; "--- last 5 log lines ---"
  Get-Content $log -Tail 5
}
