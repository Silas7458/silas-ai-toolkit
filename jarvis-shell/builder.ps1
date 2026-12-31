# Builder tools, for someone who wants to make apps or websites with Claude. Run setup.ps1
# (or start.ps1) first. Asks before each one; each can be run again safely. ASCII only.
#
#   irm https://raw.githubusercontent.com/Silas7458/silas-ai-toolkit/main/jarvis-shell/builder.ps1 | iex
#
# Without questions: save the file, then  builder.ps1 -Only github, vercel, database, gsd
param([string[]]$Only)
$ErrorActionPreference = 'Stop'

function Update-Path {
    # the saved PATH first: a new Python has to come before the Store's stand-in for it
    $saved = ([Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')) -split ';' | ForEach-Object { [Environment]::ExpandEnvironmentVariables($_) } | Where-Object { $_ }
    $env:Path = (@($saved) + "$env:APPDATA\npm" + ($env:Path -split ';') | Where-Object { $_ } | Select-Object -Unique) -join ';'
}
function Test-Runs($name) {
    if (-not (Get-Command $name -CommandType Application -ErrorAction SilentlyContinue)) { return $false }
    $said = cmd.exe /c "$name --version 2>nul"
    ($LASTEXITCODE -eq 0) -and ("$said" -match '\d+\.\d+')
}
function Test-Wanted($key, $question, $default) {
    if ($Only) { return $key -in $Only }
    Write-Host ''
    $a = Read-Host "$question [$(if ($default) { 'Y/n' } else { 'y/N' })]"
    if ($a.Trim()) { $a -match '^\s*y' } else { $default }
}
function Test-SignedIn($command) { cmd.exe /c "$command >nul 2>nul <nul"; $LASTEXITCODE -eq 0 }
function Add-Npm($package, $command) {
    if (Test-Runs $command) { return }
    Write-Host "Installing $package..."
    cmd.exe /c "npm install -g $package --no-audit --no-fund --silent 2>&1" | Out-Null
    Update-Path
    if (-not (Test-Runs $command)) { throw "$package did not install" }
}

function Add-GitHub {
    if (-not (Test-Runs 'gh')) {
        Write-Host 'Installing the GitHub tool...'
        if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { throw "this Windows has no winget; update 'App Installer' in the Microsoft Store" }
        winget install --id GitHub.cli -e --scope user --source winget --silent --disable-interactivity --accept-source-agreements --accept-package-agreements | Out-Null
        Update-Path
        if (-not (Test-Runs 'gh')) { throw 'the GitHub tool did not install' }
    }
    if (-not (Test-SignedIn 'gh auth status')) {
        Write-Host 'SIGN IN - a code appears here and your browser opens. Make a free GitHub account there if you have none.'
        gh auth login --hostname github.com --git-protocol https --web
        if ($LASTEXITCODE -ne 0) { throw 'not signed in to GitHub yet' }
    }
    gh auth setup-git
    # the name on saved work; GitHub's own private address, so a real e-mail is never published
    if (-not (git config --global user.email)) {
        $me = gh api user | ConvertFrom-Json
        git config --global user.name $(if ($me.name) { $me.name } else { $me.login })
        git config --global user.email "$($me.id)+$($me.login)@users.noreply.github.com"
    }
    'OK - GitHub: Claude can save projects online. Tell it "private" or "public" for each new one.'
}
function Add-Vercel {
    Add-Npm 'vercel' 'vercel'
    if (-not (Test-SignedIn 'vercel whoami')) {
        Write-Host 'SIGN IN - Vercel opens in your browser. "Continue with GitHub" is the easiest.'
        cmd.exe /c 'vercel login'
        if (-not (Test-SignedIn 'vercel whoami')) { throw 'not signed in to Vercel yet' }
    }
    'OK - Vercel: Claude can put a website online'
}
function Add-Database {
    Add-Npm 'neonctl' 'neonctl'
    if (-not (Test-SignedIn 'neonctl me --no-analytics')) {
        Write-Host 'SIGN IN - Neon opens in your browser. It has a free plan.'
        cmd.exe /c 'neonctl auth'
        if (-not (Test-SignedIn 'neonctl me --no-analytics')) { throw 'not signed in to Neon yet' }
    }
    'OK - Neon database: apps can remember things'
}
function Add-Gsd {
    Write-Host 'Installing GSD...'
    cmd.exe /c 'npx -y get-shit-done-cc@1.42.3 --claude --global <nul 2>&1' | Out-Null
    if (-not (Test-Path "$env:USERPROFILE\.claude\get-shit-done\VERSION")) { throw 'GSD did not install' }
    'OK - GSD: in Claude, type /gsd-new-project. To take it out: npx get-shit-done-cc --claude --global --uninstall'
}

$steps = @(
    @{ key = 'github'; run = 'Add-GitHub'; default = $true; ask = 'GitHub: save projects online, with every version kept. Free account. Add it?' }
    @{ key = 'vercel'; run = 'Add-Vercel'; default = $true; ask = 'Vercel: put websites online. Free account. Add it?' }
    @{ key = 'database'; run = 'Add-Database'; default = $false; ask = 'Neon database: only for apps that store information. Add it?' }
    @{ key = 'gsd'; run = 'Add-Gsd'; default = $false; ask = 'GSD: plans big projects in stages. It adds checks that run before every edit. Add it?' }
)
$ready = $true
foreach ($need in 'git', 'npm') { if (-not (Test-Runs $need)) { $ready = $false; Write-Host "FAIL - $need is missing. Run the main setup first: it installs it." } }
if ($ready) {
    foreach ($s in $steps) {
        if (-not (Test-Wanted $s.key $s.ask $s.default)) { continue }
        try { Write-Host (& $s.run) } catch { Write-Host "CHECK - $($s.key): $($_.Exception.Message). Run this again to finish it." }
    }
    Write-Host ''
    Write-Host 'Done. Close Claude windows and open a new one, so Claude sees the new tools.'
}
