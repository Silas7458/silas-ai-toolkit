# Install Jarvis on this PC from the ready-made package. No admin rights, no Rust,
# no Node. Safe to run again. SETUP.md explains the steps. ASCII only.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Name "Sam"
param(
    [Parameter(Mandatory = $true)][string]$Name,      # what Jarvis calls you
    [switch]$SkipPermissions,                         # new Claude windows never ask before acting
    [string]$InstallDir = "$env:LOCALAPPDATA\Programs\Jarvis",
    [string]$Package,                                 # use this zip instead of downloading
    [string]$StartupDir = [Environment]::GetFolderPath('Startup'),
    [string]$DesktopDir = "$env:USERPROFILE\Desktop", # Jarvis looks for the Claude icon here
    [switch]$NoStart
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Url = 'https://github.com/Silas7458/silas-ai-toolkit/releases/download/jarvis-v0.2.1/jarvis-windows-x64.zip'
$Sha256 = '899eb8f4df71a066910856195250394eacb765c322c58a0b796a7f63907bd5a5'

function Stop-Setup($why) { Write-Host "FAIL - $why"; exit 1 }

# 1. What Jarvis needs on the PC
if (-not [Environment]::Is64BitOperatingSystem) { Stop-Setup 'Jarvis needs 64-bit Windows.' }

$claude = @(Get-Command claude -CommandType Application -All -ErrorAction SilentlyContinue | ForEach-Object { $_.Source })
$claude += "$env:USERPROFILE\.local\bin\claude.exe"
$claude = $claude | Where-Object { $_ -like '*\claude.exe' -and (Test-Path $_) } | Select-Object -First 1
if (-not $claude) {
    Stop-Setup 'claude.exe was not found. Install the native Claude Code (irm https://claude.ai/install.ps1 | iex), then run this again.'
}
Write-Host "OK - Claude Code $(& $claude --version) at $claude (Jarvis was tested with 2.1.358)"

$wv = '{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
$hasView = "HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\$wv", "HKCU:\Software\Microsoft\EdgeUpdate\Clients\$wv" |
    Where-Object { (Get-ItemProperty $_ -ErrorAction SilentlyContinue).pv -match '[1-9]' }
if (-not $hasView) {
    Write-Host 'Installing the Microsoft WebView2 runtime (it draws the orb)...'
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        Stop-Setup 'WebView2 is missing. Install it from https://developer.microsoft.com/microsoft-edge/webview2/ and run this again.'
    }
    winget install --id Microsoft.EdgeWebView2Runtime -e --silent --accept-source-agreements --accept-package-agreements | Out-Host
    if ($LASTEXITCODE -ne 0) { Stop-Setup 'WebView2 did not install.' }
}
Write-Host 'OK - WebView2 is present'

# 2. The program
$exe = Join-Path $InstallDir 'jarvis.exe'
if (Get-Process jarvis -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe }) {
    Stop-Setup 'Jarvis is running. Right-click its tray icon, choose Quit Jarvis, then run this again.'
}
$work = Join-Path ([IO.Path]::GetTempPath()) ('jarvis-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $work | Out-Null
try {
    $zip = $Package
    if (-not $zip) {
        $zip = Join-Path $work 'jarvis.zip'
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest $Url -OutFile $zip -UseBasicParsing
    }
    if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne $Sha256) { Stop-Setup 'the package does not match its checksum; nothing was installed.' }
    New-Item -ItemType Directory -Force $InstallDir | Out-Null
    Expand-Archive $zip -DestinationPath $InstallDir -Force
} finally {
    Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
}
[IO.File]::WriteAllText((Join-Path $InstallDir 'name.txt'), $Name.Trim())
Write-Host "OK - installed in $InstallDir"

# 3. The two shortcuts
$shell = New-Object -ComObject WScript.Shell
$auto = Join-Path $StartupDir 'Jarvis.lnk'
$l = $shell.CreateShortcut($auto)
$l.TargetPath = $exe
$l.WorkingDirectory = $InstallDir
$l.Save()
Write-Host 'OK - Jarvis starts by itself at sign-in'

New-Item -ItemType Directory -Force $DesktopDir | Out-Null
$icon = Join-Path $DesktopDir 'Claude Code IDE.lnk'
if (Test-Path $icon) {
    Write-Host 'OK - the "Claude Code IDE" desktop icon is already there; left as it is'
} else {
    $flag = if ($SkipPermissions) { ' --dangerously-skip-permissions' } else { '' }
    $l = $shell.CreateShortcut($icon)
    $l.TargetPath = "$env:SystemRoot\System32\cmd.exe"
    $l.Arguments = "/k `"`"$claude`"$flag`""
    $l.WorkingDirectory = $env:USERPROFILE
    $l.IconLocation = "$claude,0"
    $l.Save()
    Write-Host 'OK - made the "Claude Code IDE" desktop icon (Jarvis opens it when no Claude window is open)'
}

# 4. The microphone
$mic = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone'
$denied = $mic, "$mic\NonPackaged" | Where-Object { (Get-ItemProperty $_ -ErrorAction SilentlyContinue).Value -eq 'Deny' }
$heard = & $exe --listen 4 | Out-String
if ($heard -match 'microphone working: true') {
    Write-Host 'OK - Jarvis can use the microphone'
} else {
    Write-Host 'CHECK - Jarvis could not open the microphone. Plug one in and make it the default input.'
}
if ($denied) {
    Write-Host 'CHECK - Windows is blocking the microphone. Settings > Privacy & security > Microphone: turn on access, and "Let desktop apps access your microphone".'
}

# 5. Start it, the same way Windows will at sign-in
if ($NoStart) { Write-Host 'Done (not started).'; exit 0 }
explorer.exe $auto
$running = $false
for ($i = 0; $i -lt 20 -and -not $running; $i++) {
    Start-Sleep -Milliseconds 500
    $running = [bool](Get-Process jarvis -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe })
}
if (-not $running) { Stop-Setup "Jarvis did not start. See $InstallDir\jarvis.log" }

# Windows 11 hides new tray icons behind the ^ arrow; keep this one in view
for ($i = 0; $i -lt 10; $i++) {
    $k = Get-ChildItem 'HKCU:\Control Panel\NotifyIconSettings' -ErrorAction SilentlyContinue |
        Where-Object { (Get-ItemProperty $_.PSPath).ExecutablePath -eq $exe }
    if ($k) { $k | ForEach-Object { Set-ItemProperty $_.PSPath IsPromoted 1 -Type DWord }; break }
    Start-Sleep -Milliseconds 500
}
Write-Host 'OK - Jarvis is running: a small grey ball in the system tray (look behind the ^ arrow if it is not in view)'
exit 0
