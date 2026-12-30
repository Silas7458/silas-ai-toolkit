# test-capture.ps1 - a throwaway target used by test-jarvis.ps1. It reads the line
# the injector types and appends it to a marker file, so the suite can PROVE the
# keystrokes landed in THIS window and nowhere else. ASCII only.
param([string]$Marker)
Set-Content -Path $Marker -Value "WAITING"
while ($true) {
  $line = Read-Host
  if ($line) { Add-Content -Path $Marker -Value ("GOT:" + $line) }
}
