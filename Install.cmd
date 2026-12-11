@echo off
rem Patches hoi4.exe (backup kept) and installs the Achievements Enabler mod.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0AchievementsEnabler.ps1" %*
pause
