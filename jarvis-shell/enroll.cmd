@echo off
REM Enroll your voice so "Hey Jarvis" only wakes for YOU (not the TV, music, or
REM other people). Talk naturally for about 15 seconds when it says SPEAK.
"%~dp0wake\.venv\Scripts\python.exe" "%~dp0wake\enroll-voice.py"
echo.
pause
