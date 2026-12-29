# jarvis.ps1 - arm the JARVIS shell in one shot: orb server + floating orb +
# wake listener. Closing the orb (its x) tears the WHOLE shell down (mic off,
# server down). It does NOT touch your Brother terminal or an active voice
# call - those are separate. ASCII only.

$root = Split-Path -Parent $PSScriptRoot
$py   = Join-Path $root "wake\.venv\Scripts\python.exe"
$exe  = Join-Path $root "overlay-app\target\release\orb-overlay.exe"

function Test-Port([int]$p) {
  try { $t = New-Object Net.Sockets.TcpClient; $t.Connect("127.0.0.1", $p); $t.Close(); return $true }
  catch { return $false }
}

function Stop-Listener {
  Get-CimInstance Win32_Process -Filter "Name='python.exe'" |
    Where-Object { $_.CommandLine -like "*listen.py*" } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
}

# fresh start: clear any existing shell pieces (never Brother or the call)
Stop-Listener
Get-Process orb-overlay -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 500

# 1) orb server (only if it isn't already up)
$server = $null
if (-not (Test-Port 4178)) {
  $server = Start-Process "node" -ArgumentList "serve.mjs" -WorkingDirectory $root -WindowStyle Hidden -PassThru
  Start-Sleep -Seconds 1
}

# 2) wake listener (greets on wake + types /voice call into the Brother terminal)
Start-Process $py -ArgumentList "wake\listen.py", "--inject" -WorkingDirectory $root -WindowStyle Hidden
Start-Sleep -Seconds 3

# 3) the floating orb - wait for it to be closed (x), then tear the shell down
$overlay = Start-Process $exe -PassThru
$overlay.WaitForExit()

# 4) off switch: mic listener off, server down (Brother + any call untouched)
Stop-Listener
if ($server) { Stop-Process -Id $server.Id -Force -ErrorAction SilentlyContinue }
