@echo off
REM Boot/login launcher for JARVIS. Ensures the Brother terminal (Claude Code) is
REM running with a stable identity, then arms the orb + wake listener. Idempotent:
REM safe to run any time; never creates a duplicate Brother. Runs hidden.
powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0wake\boot-jarvis.ps1"
