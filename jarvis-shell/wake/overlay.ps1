# overlay.ps1 - launch the orb as a small floating window (Chrome --app) and hand
# positioning + always-on-top to pin.ps1 (DPI-aware, continuous keeper). ASCII only.

param([string]$Url = "http://localhost:4178/overlay.html")

$chrome = $null
foreach ($p in @(
  "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
  "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
  "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe"
)) { if (Test-Path $p) { $chrome = $p; break } }
if (-not $chrome) { $c = Get-Command chrome.exe -ErrorAction SilentlyContinue; if ($c) { $chrome = $c.Source } }
if (-not $chrome) { Write-Output "ERROR: chrome.exe not found"; exit 1 }

$prof = Join-Path $env:TEMP "brother-orb-profile"
Start-Process $chrome -ArgumentList @(
  "--app=$Url", "--window-size=240,240",
  "--user-data-dir=$prof", "--no-first-run", "--no-default-browser-check"
)

# Positioning + always-on-top is one job, done in one place: pin.ps1 (DPI-aware,
# re-asserts topmost without stealing focus, restores if minimized).
$pin = Join-Path $PSScriptRoot "pin.ps1"
Start-Process powershell -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-WindowStyle", "Hidden", "-File", $pin)
Write-Output "orb overlay launched; pin keeper started"
