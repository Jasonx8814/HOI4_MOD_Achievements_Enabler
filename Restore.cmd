@echo off
rem Puts the original hoi4.exe back and removes the Achievements Enabler mod.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0AchievementsEnabler.ps1" -Restore %*
pause
