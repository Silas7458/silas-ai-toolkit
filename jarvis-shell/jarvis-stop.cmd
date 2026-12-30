@echo off
REM Reliable off-switch for Jarvis (does not depend on the orb). Stops the orb,
REM the wake listener, the server, and the supervisor.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0wake\jarvis-stop.ps1"
echo.
pause
