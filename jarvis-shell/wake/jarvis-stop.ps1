# jarvis-stop.ps1 - cleanly stop the whole Jarvis stack: supervisor first (so it
# won't "restart" the orb as it dies), then the orb, the wake listener, and the
# orb server. A reliable off-switch that never depends on clicking the orb. ASCII only.

# 1) the supervisor FIRST (otherwise it treats the orb kill as a crash and restarts it)
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" |
  Where-Object { $_.CommandLine -like '*\jarvis.ps1*' } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Milliseconds 400
# 2) the orb
Get-Process orb-overlay -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
# 3) the wake listener (mic)
Get-CimInstance Win32_Process -Filter "Name='python.exe'" |
  Where-Object { $_.CommandLine -like '*listen.py*' } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
# 4) the orb server (node serve.mjs)
Get-CimInstance Win32_Process -Filter "Name='node.exe'" |
  Where-Object { $_.CommandLine -like '*serve.mjs*' } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

$log = Join-Path $PSScriptRoot "jarvis.log"
try { "$((Get-Date).ToString('yyyy-MM-dd HH:mm:ss')) [stop] jarvis stopped by jarvis-stop" | Add-Content -LiteralPath $log -Encoding ASCII } catch {}
Write-Output "Jarvis stopped: orb, mic listener, server, and supervisor are down."
Write-Output "Run jarvis.cmd to arm it again (or just reboot - it auto-arms at login)."