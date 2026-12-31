# One line for a new PC, pasted into PowerShell. Installs Claude Code if it is missing,
# signs in, and sets up Jarvis. It only downloads setup.ps1 beside it and runs it. ASCII only.
#
#   irm https://raw.githubusercontent.com/Silas7458/silas-ai-toolkit/main/jarvis-shell/start.ps1 | iex
$jarvisSetup = Join-Path ([IO.Path]::GetTempPath()) 'jarvis-setup.ps1'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
Invoke-WebRequest 'https://raw.githubusercontent.com/Silas7458/silas-ai-toolkit/main/jarvis-shell/setup.ps1' -OutFile $jarvisSetup -UseBasicParsing
powershell.exe -NoProfile -ExecutionPolicy Bypass -File $jarvisSetup
