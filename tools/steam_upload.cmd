@echo off
rem Export, then upload to Steam. Usage: steam_upload.cmd [beta branch] [-SkipExport]
set BRANCH=%~1
if "%BRANCH%"=="" goto ask
if "%BRANCH:~0,1%"=="-" goto ask
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0steam_release.ps1" -Upload -Branch %*
goto done
:ask
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0steam_release.ps1" -Upload -AskBranch %*
:done
set RESULT=%ERRORLEVEL%
rem Keep the window open when double-clicked. Set NO_PAUSE to skip this.
if not defined NO_PAUSE pause
exit /b %RESULT%
