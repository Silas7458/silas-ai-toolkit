@echo off
REM One-click Jarvis regression suite: runs every eventuality test and reports
REM PASS/FAIL. Safe - it saves/restores your window pin and cleans up test windows.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0wake\test-jarvis.ps1"
echo.
pause
