@echo off
REM Arm the JARVIS shell with one double-click: orb server + floating orb + wake
REM listener. x on the orb hangs up the call; right-click the orb closes it all.
powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0wake\jarvis.ps1"
