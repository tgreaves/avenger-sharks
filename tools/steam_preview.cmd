@echo off
rem Export, then a SteamPipe dry run. Uploads nothing.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0steam_release.ps1" -Preview %*
set RESULT=%ERRORLEVEL%
rem Keep the window open when double-clicked. Set NO_PAUSE to skip this.
if not defined NO_PAUSE pause
exit /b %RESULT%
