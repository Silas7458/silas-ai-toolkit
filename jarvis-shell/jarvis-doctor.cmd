@echo off
REM One-click Jarvis health check. Double-click to see OK/FAIL for every piece.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0wake\jarvis-doctor.ps1"
echo.
pause
