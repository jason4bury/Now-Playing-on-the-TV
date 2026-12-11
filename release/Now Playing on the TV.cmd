@echo off
rem Now Playing on the TV - double-click to start it.
rem Each time, this makes (or refreshes) the Now Playing on the TV shortcut in this folder and in the Start menu,
rem then starts Now Playing on the TV from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Now Playing on the TV without a console window.
rem The execution-policy bypass applies to Now Playing on the TV's own run only; no Windows settings are changed.
rem If Now Playing on the TV doesn't open, run   "Now Playing on the TV.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Now-Playing-on-the-TV.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-NowPlayingOnTheTVShortcut.ps1" -Launch
if errorlevel 1 pause
