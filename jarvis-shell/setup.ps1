# Install Jarvis on this PC from the ready-made package, and Claude Code too if it is
# missing. No admin rights, no Rust, no Node. Safe to run again. SETUP.md explains the
# steps. ASCII only.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1
param(
    [string]$Name,                                    # what Jarvis calls you; default: first name on the Claude account
    [switch]$AskFirst,                                # have Claude ask before acting (default: bypass permissions, as on Silas's PC)
    [string]$InstallDir = "$env:LOCALAPPDATA\Programs\Jarvis",
    [string]$Package,                                 # use this zip instead of downloading
    [string]$StartupDir = [Environment]::GetFolderPath('Startup'),
    [string]$DesktopDir = "$env:USERPROFILE\Desktop", # Jarvis looks for the Claude icon here
    [string]$IconName = 'Claude Code IDE',            # Jarvis looks for this name; change it only to test
    [string]$PathKey = 'HKCU:\Environment',           # where the user PATH is kept; change it only to test
    [switch]$NoTools,                                 # leave out Git, Node.js, Python, browser control and Context7
    [switch]$NoStart
)
$ErrorActionPreference = 'Stop'
# Claude Code runs the bottom line through Git Bash or PowerShell, whichever the PC has. Only
# a plain path with / and no spaces works in both, so a name with spaces gets its short form.
function Get-PlainPath($path) {
    if ($path -match ' ') { $path = (New-Object -ComObject Scripting.FileSystemObject).GetFile($path).ShortPath }
    $path -replace '\\', '/'
}
$ProgressPreference = 'SilentlyContinue'
$Url = 'https://github.com/Silas7458/silas-ai-toolkit/releases/download/jarvis-v0.3.0/jarvis-windows-x64.zip'
$Sha256 = '53c2151dc4b371c8ed3afb14bb78de12a0d3fa179b3cec2f4dd3ebb2accf9d38'

function Stop-Setup($why) { Write-Host "FAIL - $why"; exit 1 }

# 0. Is the PC itself ready? Everything after this stands on these, so they come first.
$policy = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy' -ErrorAction SilentlyContinue
if ("$($ExecutionContext.SessionState.LanguageMode)" -ne 'FullLanguage') { Stop-Setup 'this PC only allows approved scripts (a work or school rule). Ask whoever manages it.' }
if (-not [Environment]::Is64BitOperatingSystem) { Stop-Setup 'this needs 64-bit Windows.' }
if ([Environment]::OSVersion.Version.Build -lt 17763) { Stop-Setup 'Windows is too old. Run Windows Update until it is at least Windows 10 version 1809, then run this again.' }
if ($policy.SkuPolicyRequired -eq 1) { Stop-Setup 'Windows is in S mode, which only allows Microsoft Store apps. Settings > System > Activation > "Switch out of S mode" (free, cannot be undone), then run this again.' }
$free = [math]::Floor((Get-PSDrive $env:SystemDrive.TrimEnd(':')).Free / 1GB)
if ($free -lt 5) { Stop-Setup "only $free GB is free on $env:SystemDrive. Free up at least 5 GB, then run this again." }
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$off = 0
foreach ($place in 'https://downloads.claude.ai/claude-code-releases/latest', 'https://github.com', 'https://registry.npmjs.org/npm/latest') {
    $ok = $false
    foreach ($try in 1, 2, 3) {
        try {
            $r = Invoke-WebRequest $place -UseBasicParsing -TimeoutSec 20
            $off = [math]::Abs(([datetime]::UtcNow - ([datetimeoffset]::Parse("$($r.Headers['Date'])")).UtcDateTime).TotalMinutes)
            $ok = $true; break
        } catch { $why = $_.Exception.Message; Start-Sleep 2 }
    }
    if (-not $ok) { Stop-Setup "cannot reach $(([uri]$place).Host) ($why). Check the internet connection, the date and time, and any VPN or parental control, then run this again." }
}
if ($off -gt 5) {
    # try to set it right ourselves; only a standard account without the time right is left to the person
    cmd.exe /c 'sc config w32time start= auto >nul 2>nul & net start w32time >nul 2>nul & w32tm /resync /force >nul 2>nul'
    Start-Sleep 2
    try { $r = Invoke-WebRequest 'https://github.com' -UseBasicParsing -TimeoutSec 20; $off = [math]::Abs(([datetime]::UtcNow - ([datetimeoffset]::Parse("$($r.Headers['Date'])")).UtcDateTime).TotalMinutes) } catch { }
    if ($off -gt 5) { Write-Host "CHECK - the PC's clock is about $([int]$off) minutes off and this account cannot set it (needs an administrator). An admin: Settings > Time & language > Date & time > Sync now. Sign-ins fail until then." } else { Write-Host 'OK - set the clock' }
}
if ($policy.VerifiedAndReputablePolicyState -eq 1) { Write-Host 'CHECK - Smart App Control is on. It blocks programs Windows does not know, and Jarvis is one. If it does, the setup says so below.' }
Write-Host "OK - the PC is ready ($free GB free, internet works)"

# 1. What Jarvis needs on the PC

function Find-Claude {
    $c = @("$env:USERPROFILE\.local\bin\claude.exe")
    $c += Get-Command claude -CommandType Application -All -ErrorAction SilentlyContinue | ForEach-Object { $_.Source }
    $c | Where-Object { $_ -like '*\claude.exe' -and (Test-Path $_) } | Select-Object -First 1
}
$claude = Find-Claude
if (-not $claude) {
    Write-Host 'Installing Claude Code with its official installer (claude.ai). This takes a minute or two...'
    # a separate process: that script ends with "exit", which would stop this one
    powershell.exe -NoProfile -ExecutionPolicy Bypass -Command 'irm https://claude.ai/install.ps1 | iex' | Out-Host
    $claude = Find-Claude
    if (-not $claude) { Stop-Setup 'Claude Code did not install. The lines above say why.' }
}

# make "claude" work in any new terminal window
$bin = Split-Path $claude
$key = Get-Item $PathKey
$path = [string]$key.GetValue('Path', '', 'DoNotExpandEnvironmentNames')
$all = ($path -split ';') + ([Environment]::GetEnvironmentVariable('Path', 'Machine') -split ';') | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_).TrimEnd('\') }
if ($bin -notin $all) {
    Set-ItemProperty $PathKey Path ((@($path.TrimEnd(';'), $bin) | Where-Object { $_ }) -join ';') -Type ExpandString
    [Environment]::SetEnvironmentVariable('JARVIS_SETUP', $null, 'User')   # tells Windows the settings changed
    Write-Host 'OK - the "claude" command works in terminal windows opened from now on'
}

$tested = [version]'2.1.358'
$have = { [version]([regex]::Match((& $claude --version), '\d+\.\d+\.\d+').Value) }
if ((& $have) -lt $tested) {
    Write-Host 'Updating Claude Code...'
    & $claude update | Out-Host
    Write-Host 'CHECK - Claude Code was updated. Windows that were already open keep the old version until they are closed and reopened.'
}
Write-Host "OK - Claude Code $(& $have) at $claude (Jarvis was tested with $tested)"

function Test-SignedIn { try { [bool]((& $claude auth status --json | Out-String | ConvertFrom-Json).loggedIn) } catch { $false } }
if (-not (Test-SignedIn)) {
    Write-Host ''
    Write-Host 'SIGN IN - your browser will open. Sign in with your Claude account and approve, then come back here.'
    Write-Host '          Claude Code needs a paid Claude plan (Pro, Max, Ultra, Team or Enterprise); the free plan does not include it.'
    & $claude auth login --claudeai
    if (-not (Test-SignedIn)) { Stop-Setup 'not signed in to Claude yet. Run this again to finish; it continues where it stopped.' }
}
Write-Host 'OK - signed in to Claude'

# From Claude Code's own file on this PC: the first name
function Read-ClaudeFile {
    Add-Type -AssemblyName System.Web.Extensions
    $json = New-Object Web.Script.Serialization.JavaScriptSerializer -Property @{ MaxJsonLength = 200MB }
    $json.DeserializeObject([IO.File]::ReadAllText("$env:USERPROFILE\.claude.json"))
}
$account = $null
try {
    $conf = Read-ClaudeFile
    if ($conf['oauthAccount']) { $account = $conf['oauthAccount']['displayName'] }
} catch { }
if (-not $Name) { $Name = $account }
if (-not $Name) { $Name = $env:USERNAME }
$Name = ($Name.Trim() -split '\s+')[0]
# Claude windows open in their own folder. Not the user folder itself: Claude Code never
# saves "I trust this folder" for that one, so it would ask, and stop Jarvis, every time.
$folder = Join-Path $env:USERPROFILE 'Claude'

# A brand-new Claude Code asks a few things the first time (colors, "do you trust this
# folder"). Jarvis cannot answer those, so they have to be out of the way before a call.
function Test-Welcomed {
    try {
        $c = Read-ClaudeFile
        $ok = $c['projects'].Keys | Where-Object { ($_ -replace '/', '\') -eq $folder -and $c['projects'][$_]['hasTrustDialogAccepted'] }
        # Claude Code notes here that its bypass warning was accepted
        $warned = $AskFirst -or ([IO.File]::ReadAllText("$env:USERPROFILE\.claude\settings.json") | ConvertFrom-Json).skipDangerousModePermissionPrompt
        [bool]($c['hasCompletedOnboarding'] -and $warned -and ($ok -or $ownIcon))   # their own older icon: its folder is their choice
    } catch { $false }
}

$wv = '{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
$hasView = "HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\$wv", "HKCU:\Software\Microsoft\EdgeUpdate\Clients\$wv" |
    Where-Object { (Get-ItemProperty $_ -ErrorAction SilentlyContinue).pv -match '[1-9]' }
if (-not $hasView) {
    Write-Host 'Installing the Microsoft WebView2 runtime (it draws the orb)...'
    $got = $false
    # Microsoft's own evergreen bootstrapper: a direct download, no winget, no admin password
    try {
        $b = Join-Path ([IO.Path]::GetTempPath()) 'MicrosoftEdgeWebview2Setup.exe'
        Invoke-WebRequest 'https://go.microsoft.com/fwlink/p/?LinkId=2124703' -OutFile $b -UseBasicParsing
        $sig = Get-AuthenticodeSignature $b
        if ($sig.Status -eq 'Valid' -and $sig.SignerCertificate.Subject -match 'Microsoft') {
            $p = Start-Process $b '/silent /install' -PassThru -Wait
            $got = $p.ExitCode -eq 0
        }
        Remove-Item $b -Force -ErrorAction SilentlyContinue
    } catch { }
    if (-not $got -and (Get-Command winget -ErrorAction SilentlyContinue)) {
        winget install --id Microsoft.EdgeWebView2Runtime -e --silent --accept-source-agreements --accept-package-agreements | Out-Host
        $got = $LASTEXITCODE -eq 0
    }
    if (-not $got) { Stop-Setup 'WebView2 did not install. On another PC with this one signed in, it can be added from https://developer.microsoft.com/microsoft-edge/webview2/' }
}
Write-Host 'OK - WebView2 is present'

# 2. The program
$exe = Join-Path $InstallDir 'jarvis.exe'
$old = Get-Process jarvis -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe }
if ($old) {
    $last = Get-Content (Join-Path $InstallDir 'jarvis.log') -Tail 1 -ErrorAction SilentlyContinue
    if ($last -notmatch 'orb in tray|started in the tray') { Stop-Setup 'Jarvis is in use. Click the x on the orb, then run this again.' }
    $old | Stop-Process -Force   # idle in the tray; started again below
    Start-Sleep 1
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
[IO.File]::WriteAllText((Join-Path $InstallDir 'name.txt'), $Name)
Write-Host "OK - installed in $InstallDir; Jarvis will say `"Hey $Name.`""

# 3. The shortcuts
$shell = New-Object -ComObject WScript.Shell
$auto = Join-Path $StartupDir 'Jarvis.lnk'
$l = $shell.CreateShortcut($auto)
$l.TargetPath = $exe
$l.WorkingDirectory = $InstallDir
$l.Save()
Write-Host 'OK - Jarvis starts by itself at sign-in'

New-Item -ItemType Directory -Force $DesktopDir | Out-Null
$icon = Join-Path $DesktopDir "$IconName.lnk"
$ownIcon = $false
if (Test-Path $icon) {
    $ownIcon = $shell.CreateShortcut($icon).WorkingDirectory -ne $folder
    Write-Host "OK - the `"$IconName`" desktop icon is already there; left as it is"
} else {
    New-Item -ItemType Directory -Force $folder | Out-Null
    $flag = if (-not $AskFirst) { ' --dangerously-skip-permissions' } else { '' }
    $l = $shell.CreateShortcut($icon)
    $l.TargetPath = "$env:SystemRoot\System32\cmd.exe"
    $l.Arguments = "/k `"`"$claude`"$flag`""
    $l.WorkingDirectory = $folder
    $l.IconLocation = "$claude,0"
    $l.Save()
    Write-Host "OK - made the `"$IconName`" desktop icon (Jarvis opens it when no Claude window is open)"
}

# Bypass permissions, as on Silas's PC: Claude acts without asking first. Claude Code shows
# its own warning about this once, and the person accepts it there.
if (-not $AskFirst) {
    # icons from an earlier run (desktop, Start menu, taskbar)
    $places = $DesktopDir, "$env:APPDATA\Microsoft\Windows\Start Menu\Programs", "$env:APPDATA\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar"
    foreach ($place in $places) {
        $file = Join-Path $place "$IconName.lnk"
        if (-not (Test-Path $file)) { continue }
        $l = $shell.CreateShortcut($file)
        if ($l.Arguments -match '^/k ""[^"]+\\claude\.exe""$') {
            $l.Arguments = $l.Arguments -replace '"$', ' --dangerously-skip-permissions"'
            $l.Save()
        }
    }
}

# Claude Code's own settings: bypass permissions for "claude" typed in a terminal as well,
# the display and dictation Jarvis was built with, and the line of numbers at the bottom.
# Anything the person already chose stays, except the permission mode.
$file = "$env:USERPROFILE\.claude\settings.json"
try {
    $set = if (Test-Path $file) { [IO.File]::ReadAllText($file) | ConvertFrom-Json } else { $null }
    if ($null -eq $set) { $set = New-Object psobject }
    if (-not $AskFirst) {
        if (-not $set.permissions) { $set | Add-Member permissions (New-Object psobject) -Force }
        $set.permissions | Add-Member defaultMode 'bypassPermissions' -Force
    }
    if ($null -eq $set.tui) { $set | Add-Member tui 'fullscreen' -Force }
    if ($null -eq $set.voice) { $set | Add-Member voice ([pscustomobject]@{ enabled = $true; mode = 'hold' }) -Force }
    # Claude Code deletes conversations after 30 days unless told otherwise
    if ($null -eq $set.cleanupPeriodDays) { $set | Add-Member cleanupPeriodDays 36500 -Force }
    $bar = Get-PlainPath (Join-Path $InstallDir 'claude-bar.exe')
    if ($null -eq $set.statusLine -and $bar -notmatch ' ') { $set | Add-Member statusLine ([pscustomobject]@{ type = 'command'; command = $bar }) -Force }
    if (Test-Path $file) { if (-not (Test-Path "$file.before-jarvis")) { Copy-Item $file "$file.before-jarvis" } } else { New-Item -ItemType Directory -Force (Split-Path $file) | Out-Null }
    [IO.File]::WriteAllText($file, ($set | ConvertTo-Json -Depth 50))
    if (-not $AskFirst) { Write-Host 'OK - bypass permissions is on: Claude acts without asking first (run with -AskFirst if you do not want that)' }
    if ($set.statusLine.command -eq $bar) { Write-Host 'OK - model, context, cost and limits show at the bottom of Claude windows opened from now on' }
    else { Write-Host 'OK - Claude already has a bottom line of its own (or none could be set); left as it is' }
} catch { Write-Host "CHECK - $file could not be changed ($($_.Exception.Message))." }

# Every conversation stays, and Claude is told where to look things up. These lines go in the
# person's own instructions file between two marks, so running this again replaces only them.
try {
    $chats = Get-PlainPath (Join-Path $InstallDir 'claude-chats.exe')
    if ($chats -match ' ') { $chats = "`"$chats`"" }
    $mine = @(
        '<!-- jarvis: past conversations -->'
        '## Past conversations'
        'Every conversation on this PC is kept, and nothing from an old one is loaded by itself.'
        'When the person mentions something from before, or you are about to ask them something they'
        'may already have told you, look it up first:'
        "- ``$chats search WORDS`` lists the conversations that hold all the words, with their ids"
        "- ``$chats read ID WORDS`` shows those parts; without WORDS, the whole conversation"
        'It tells you what was said then. Check that it is still true before you act on it.'
        '<!-- /jarvis -->'
    ) -join "`n"
    $notes = "$env:USERPROFILE\.claude\CLAUDE.md"
    $text = if (Test-Path $notes) { [IO.File]::ReadAllText($notes) } else { '' }
    $marked = [regex]'(?s)<!-- jarvis: past conversations -->.*?<!-- /jarvis -->'
    $text = if ($marked.IsMatch($text)) { $marked.Replace($text, [Text.RegularExpressions.MatchEvaluator] { $mine }) } elseif ($text.Trim()) { $text.TrimEnd() + "`n`n" + $mine + "`n" } else { $mine + "`n" }
    [IO.File]::WriteAllText($notes, $text)
    Write-Host 'OK - every conversation is kept from now on, and Claude looks things up in them'
} catch { Write-Host "CHECK - the note about past conversations was not added ($($_.Exception.Message))." }

# 4. The microphone
$mic = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone'
# these consent keys belong to the person, so turn access on ourselves instead of asking
foreach ($place in $mic, "$mic\NonPackaged") { if ((Get-ItemProperty $place -ErrorAction SilentlyContinue).Value -eq 'Deny') { Set-ItemProperty $place Value 'Allow' } }
$denied = $mic, "$mic\NonPackaged" | Where-Object { (Get-ItemProperty $_ -ErrorAction SilentlyContinue).Value -eq 'Deny' }
$blocked = $false
$heard = try { & $exe --listen 4 | Out-String } catch { $blocked = $true; "$($_.Exception.Message)" }
if ($blocked) {
    Write-Host "CHECK - Windows would not run Jarvis: $("$heard".Trim())"
    Write-Host '        If Smart App Control did this, only the owner of the PC can decide: Windows Security > App & browser control > Smart App Control > Off. That lowers protection for the whole PC, and Windows may not let it be turned on again without a reset. Claude Code works without Jarvis.'
} elseif ($heard -match 'microphone working: true') {
    Write-Host 'OK - Jarvis can use the microphone'
} else {
    Write-Host 'CHECK - Jarvis could not open the microphone. Plug one in and make it the default input.'
}
if ($denied) {
    Write-Host 'CHECK - Windows is still blocking the microphone, and this account cannot change it (a work or school rule). Settings > Privacy & security > Microphone, or ask whoever manages the PC.'
} else {
    Write-Host 'OK - microphone access is on for desktop apps'
}

# The core toolbox, in the order the pieces need each other. Jarvis runs without these, so a
# failure here never stops the setup; it says CHECK and what to do.
#   Git, Node.js, Python   what Claude writes and runs programs with
#   browser control        needs Node.js; Claude can use websites and check its own work
#   Context7               needs nothing; current instructions for the software Claude uses
function Update-Path {   # programs installed a moment ago are not on this window's PATH yet
    # the saved PATH first: a new Python has to come before the Store's stand-in for it
    $saved = ([Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + (Get-Item $PathKey).GetValue('Path', '')) -split ';' | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_) } | Where-Object { $_ }
    $env:Path = (@($saved) + "$env:APPDATA\npm" + ($env:Path -split ';') | Where-Object { $_ } | Select-Object -Unique) -join ';'
}
function Test-Runs($name) {   # really runs? a new PC has a "python" that only opens the Microsoft Store
    if (-not (Get-Command $name -CommandType Application -ErrorAction SilentlyContinue)) { return $false }
    $said = cmd.exe /c "$name --version 2>nul"
    ($LASTEXITCODE -eq 0) -and ("$said" -match '\d+\.\d+')
}
function Test-Works($command) {   # and does its real job, with the parts other tools lean on
    if (-not (Test-Runs $command)) { return $false }
    $probe = switch ($command) {
        'git' { "git init -q `"$([IO.Path]::GetTempPath())jarvis-git-test`"" }
        'node' { 'node -e "require(\"https\");require(\"crypto\")" && npm --version' }
        'python' { 'python -c "import ssl, sqlite3, venv, pip"' }
    }
    cmd.exe /c "$probe >nul 2>nul"
    $good = $LASTEXITCODE -eq 0
    Remove-Item "$([IO.Path]::GetTempPath())jarvis-git-test" -Recurse -Force -ErrorAction SilentlyContinue
    $good
}
function Add-UserPath($dirs) {   # in front, ahead of the Store's stand-ins
    $now = [string](Get-Item $PathKey).GetValue('Path', '', 'DoNotExpandEnvironmentNames')
    $rest = $now -split ';' | Where-Object { $_ -and $_ -notin $dirs }
    Set-ItemProperty $PathKey Path ((@($dirs) + $rest) -join ';') -Type ExpandString
    [Environment]::SetEnvironmentVariable('JARVIS_SETUP', $null, 'User')
    Update-Path
}
# The backup way: is Windows' own installer ready? On a new PC it is registered a while after the first sign-in.
function Test-Winget {
    if (-not (Test-Runs 'winget')) {
        try { Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe -ErrorAction Stop } catch { }
        Update-Path
        $env:Path += ";$env:LOCALAPPDATA\Microsoft\WindowsApps"
    }
    if (-not (Test-Runs 'winget')) { return $false }
    cmd.exe /c 'winget source update --name winget --disable-interactivity >nul 2>nul'
    $true
}
# The first way: the makers' own ready-to-run copies. No installer, no admin, no waiting for
# another installer to finish. Each download is checked before it is used.
function Get-Checked($url, $file, $sha256) {
    Invoke-WebRequest $url -OutFile $file -UseBasicParsing
    if ($sha256 -and (Get-FileHash $file -Algorithm SHA256).Hash -ne $sha256) { throw 'the download does not match its checksum' }
}
function Add-Direct($command) {
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('get-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory $tmp | Out-Null
    $tar = "$env:SystemRoot\System32\tar.exe"
    $home1 = "$env:LOCALAPPDATA\Programs"
    New-Item -ItemType Directory -Force $home1 | Out-Null
    try {
        switch ($command) {
            'git' {
                $rel = Invoke-RestMethod 'https://api.github.com/repos/git-for-windows/git/releases/latest'
                $a = $rel.assets | Where-Object { $_.name -like 'PortableGit-*-64-bit.7z.exe' } | Select-Object -First 1
                Get-Checked $a.browser_download_url "$tmp\git.exe" ($a.digest -replace '^sha256:')
                $to = "$home1\Git"
                Start-Process "$tmp\git.exe" "-y -o`"$to`"" -Wait -WindowStyle Hidden
                if (-not (Test-Path "$to\cmd\git.exe")) { throw 'it did not unpack' }
                Add-UserPath @("$to\cmd")
            }
            'node' {
                $list = Invoke-RestMethod 'https://nodejs.org/dist/index.json'   # its own line: PowerShell hands the list over in one piece
                $v = ($list | Where-Object { $_.lts } | Select-Object -First 1).version
                $name = "node-$v-win-x64"
                $sum = ((Invoke-WebRequest "https://nodejs.org/dist/$v/SHASUMS256.txt" -UseBasicParsing).Content -split "`n" | Where-Object { $_ -match "$name\.zip" }) -split '\s+' | Select-Object -First 1
                if (-not $sum) { throw 'no checksum for Node.js' }
                Get-Checked "https://nodejs.org/dist/$v/$name.zip" "$tmp\node.zip" $sum
                & $tar -xf "$tmp\node.zip" -C $tmp
                Remove-Item "$home1\nodejs" -Recurse -Force -ErrorAction SilentlyContinue
                Move-Item "$tmp\$name" "$home1\nodejs"
                Add-UserPath @("$home1\nodejs")
            }
            'python' {
                Get-Checked 'https://www.nuget.org/api/v2/package/python/3.13.17' "$tmp\python.zip"
                & $tar -xf "$tmp\python.zip" -C $tmp tools
                $sig = Get-AuthenticodeSignature "$tmp\tools\python.exe"
                if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'Python Software Foundation') { throw 'Python is not signed by its makers' }
                Remove-Item "$home1\Python313" -Recurse -Force -ErrorAction SilentlyContinue
                Move-Item "$tmp\tools" "$home1\Python313"
                Add-UserPath @("$home1\Python313", "$home1\Python313\Scripts")
            }
        }
    } finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}
function Add-Tool($title, $id, $command, $scope) {
    Update-Path
    if (Test-Works $command) { return "OK - $title is already here and works" }
    Write-Host "Installing $title..."
    $why = 'it does not run'
    try { Add-Direct $command } catch { $why = $_.Exception.Message }
    if (Test-Works $command) { return "OK - installed $title" }
    if (Test-Winget) {
        Write-Host "That did not work ($why). Trying Windows' own installer; choose Yes if Windows asks..."
        $p = Start-Process winget "install --id $id -e --scope $scope --source winget --silent --disable-interactivity --accept-source-agreements --accept-package-agreements" -PassThru -WindowStyle Hidden
        if (-not $p.WaitForExit(600000)) { $p.Kill() }   # stuck behind another installer
        Update-Path
        if (Test-Works $command) { return "OK - installed $title" }
    }
    "CHECK - $title did not install ($why). Run this again, or install it later; Jarvis still works."
}
function Add-Browser {
    Update-Path
    if (-not (Test-Runs 'npm')) { return 'CHECK - browser control needs Node.js, which is not here yet. Run this again once it is.' }
    if (-not (Test-Runs 'playwright-cli')) {
        Write-Host 'Installing browser control...'
        cmd.exe /c 'npm install -g @playwright/cli@0.1.27 --no-audit --no-fund --silent 2>&1' | Out-Null
        Update-Path
        if (-not (Test-Runs 'playwright-cli')) { return 'CHECK - browser control did not install. Run this again, or later: npm install -g @playwright/cli' }
    }
    # a PC with Edge but no Chrome: say so, or it looks for Chrome and fails
    $chrome = $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:LOCALAPPDATA | Where-Object { $_ -and (Test-Path "$_\Google\Chrome\Application\chrome.exe") }
    $conf = "$env:USERPROFILE\.playwright\cli.config.json"
    $edge = $env:ProgramFiles, ${env:ProgramFiles(x86)} | Where-Object { $_ -and (Test-Path "$_\Microsoft\Edge\Application\msedge.exe") }
    if (-not $chrome -and -not $edge) { return 'CHECK - browser control needs Chrome or Edge, and this PC has neither. Install one, then run this again.' }
    if (-not $chrome -and -not (Test-Path $conf)) {
        New-Item -ItemType Directory -Force (Split-Path $conf) | Out-Null
        [IO.File]::WriteAllText($conf, '{ "browser": { "browserName": "chromium", "launchOptions": { "channel": "msedge" } } }')
    }
    # its instructions for Claude, for every folder instead of one
    $skill = "$env:USERPROFILE\.claude\skills\playwright-cli"
    if (-not (Test-Path "$skill\SKILL.md")) {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ('pw-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory $tmp | Out-Null
        Push-Location $tmp
        try { cmd.exe /c 'playwright-cli install --skills 2>&1' | Out-Null } finally { Pop-Location }
        if (Test-Path "$tmp\.claude\skills\playwright-cli\SKILL.md") {
            New-Item -ItemType Directory -Force (Split-Path $skill) | Out-Null
            Copy-Item "$tmp\.claude\skills\playwright-cli" $skill -Recurse -Force
        }
        Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
    if (Test-Path "$skill\SKILL.md") { 'OK - browser control: Claude can use websites and check its own work' } else { 'CHECK - browser control is installed, but its instructions for Claude are missing. Run this again.' }
}
function Add-Context7 {
    $c = try { Read-ClaudeFile } catch { $null }
    if (-not ($c -and $c['mcpServers'] -and $c['mcpServers'].ContainsKey('context7'))) {
        & $claude mcp add --scope user --transport http context7 https://mcp.context7.com/mcp | Out-Null
        if ($LASTEXITCODE -ne 0) { return 'CHECK - Context7 was not added. Later: claude mcp add --scope user --transport http context7 https://mcp.context7.com/mcp' }
    }
    'OK - Context7: current software instructions (Claude sends it the question, not your files)'
}
if (-not $NoTools) {
    Write-Host (Add-Tool 'Git' 'Git.Git' 'git' 'user')
    Write-Host (Add-Tool 'Node.js' 'OpenJS.NodeJS.LTS' 'node' 'machine')
    Write-Host (Add-Tool 'Python' 'Python.Python.3.13' 'python' 'user')
    foreach ($step in 'Add-Browser', 'Add-Context7') {
        try { Write-Host (& $step) } catch { Write-Host "CHECK - $step stopped: $($_.Exception.Message)" }
    }
}

# 5. The taskbar icon. Windows lets a program put itself there only through this request,
# which shows a prompt the person answers. It needs a Start menu entry with a matching id.
function Add-TaskbarPin {
    $bar = "$env:APPDATA\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar"
    if (Test-Path "$bar\$IconName*.lnk") { return "OK - `"$IconName`" is already on the taskbar" }
    Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class AppId {
 [StructLayout(LayoutKind.Sequential, Pack=4)] public struct Key { public Guid fmt; public uint pid; }
 [StructLayout(LayoutKind.Sequential)] public struct Val { public ushort vt, a, b, c; public IntPtr p, q; }
 [ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
 public interface IStore { void GetCount(out uint n); void GetAt(uint i, out Key k); void GetValue(ref Key k, out Val v); void SetValue(ref Key k, ref Val v); void Commit(); }
 [DllImport("shell32.dll", CharSet=CharSet.Unicode, PreserveSig=false)] static extern void SHGetPropertyStoreFromParsingName(string path, IntPtr bc, int flags, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out IStore s);
 [DllImport("shell32.dll", CharSet=CharSet.Unicode, PreserveSig=false)] public static extern void SetCurrentProcessExplicitAppUserModelID(string id);
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
 public static void Tag(string lnk, string id) {
  Guid iid = typeof(IStore).GUID; IStore s; SHGetPropertyStoreFromParsingName(lnk, IntPtr.Zero, 2, ref iid, out s);
  Key k = new Key(); k.fmt = new Guid("9F4C2855-9F79-4B39-A8D0-E1D42DE1D5F3"); k.pid = 5;
  Val v = new Val(); v.vt = 31; v.p = Marshal.StringToCoTaskMemUni(id);
  s.SetValue(ref k, ref v); s.Commit(); Marshal.FreeCoTaskMem(v.p); Marshal.ReleaseComObject(s);
 }
}
'@
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing, System.Runtime.WindowsRuntime
    [void][Windows.UI.Shell.TaskbarManager, Windows.UI.Shell, ContentType = WindowsRuntime]
    [void][Windows.Foundation.IAsyncOperation`1, Windows.Foundation, ContentType = WindowsRuntime]
    $id = 'Jarvis.' + ($IconName -replace '\W')
    $entry = Join-Path ([Environment]::GetFolderPath('Programs')) "$IconName.lnk"
    Copy-Item $icon $entry -Force
    [AppId]::Tag($entry, $id)
    [AppId]::SetCurrentProcessExplicitAppUserModelID($id)
    $asTask = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0].MakeGenericMethod([bool])
    $form = New-Object Windows.Forms.Form -Property @{ Text = 'Jarvis setup'; Width = 470; Height = 140; StartPosition = 'CenterScreen'; TopMost = $true; FormBorderStyle = 'FixedDialog'; MaximizeBox = $false }
    $form.Controls.Add((New-Object Windows.Forms.Label -Property @{ Text = "Windows is about to ask to pin `"$IconName`" to the taskbar. Choose Yes.`n`n(If nothing appears, click this window.)"; Dock = 'Fill'; TextAlign = 'MiddleCenter' }))
    $script:ask = $null
    $script:said = "CHECK - no answer about the taskbar. Run this again, or drag the `"$IconName`" desktop icon onto the taskbar."
    $since = Get-Date
    $timer = New-Object Windows.Forms.Timer -Property @{ Interval = 400 }
    $timer.Add_Tick({
        try {
            if ($script:ask -and $script:ask.IsCompleted) {
                if ($script:ask.IsFaulted) {
                    $script:ask = $null; $timer.Interval = 5000   # Windows often refuses the first request; ask again
                } else {
                    $script:said = if ($script:ask.Result) { "OK - `"$IconName`" is on the taskbar" } else { 'OK - left off the taskbar, as chosen' }
                    $form.Close()
                }
            } elseif (((Get-Date) - $since).TotalSeconds -gt 90) {
                $form.Close()
            } elseif (-not $script:ask) {
                [void][AppId]::SetForegroundWindow($form.Handle); $form.Activate()
                $bars = [Windows.UI.Shell.TaskbarManager]::GetDefault()
                if ($bars.IsPinningAllowed) { $script:ask = $asTask.Invoke($null, @($bars.RequestPinCurrentAppAsync())) }
            }
        } catch { $script:said = "CHECK - the taskbar icon was not added ($($_.Exception.Message)). Drag the `"$IconName`" desktop icon onto the taskbar."; $form.Close() }
    })
    $form.Add_Shown({ $timer.Start() })
    [void]$form.ShowDialog()
    $timer.Dispose()
    $script:said
}
try { Write-Host (Add-TaskbarPin) } catch { Write-Host "CHECK - the taskbar icon was not added ($($_.Exception.Message)). Drag the `"$IconName`" desktop icon onto the taskbar." }

# 6. Start it, the same way Windows will at sign-in
if ($NoStart) { Write-Host 'Done (not started).'; exit 0 }
if ($blocked) { Write-Host 'Done, without Jarvis (see CHECK above).'; exit 0 }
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

# 7. First time on this PC: open Claude once so its welcome questions get answered
if (-not (Test-Welcomed)) {
    Write-Host ''
    Write-Host 'LAST STEP - a Claude window is opening. Answer its first questions (Enter accepts the suggested answer), and leave it open.'
    if (-not $AskFirst) { Write-Host '            For the "Bypass Permissions" warning, move down to "Yes, I accept" before pressing Enter.' }
    explorer.exe $icon
    for ($i = 0; $i -lt 300 -and -not (Test-Welcomed); $i++) { Start-Sleep 1 }
    if (Test-Welcomed) { Write-Host 'OK - Claude is ready' }
    else { Write-Host 'CHECK - Claude is still waiting for an answer in its window. Jarvis can start calls once that is done.' }
}
Write-Host ''
Write-Host 'READY - click the grey ball and say "Hello Jarvis".'
Write-Host '        To build apps or websites, there is a separate step: see "Builder tools" in SETUP.md.'
exit 0
