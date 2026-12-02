@echo off
rem Greeting Card Maker - double-click to start it.
rem Each time, this makes (or refreshes) the Greeting Card Maker shortcut in this folder and in the Start menu,
rem then starts Greeting Card Maker from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Greeting Card Maker without a console window.
rem The execution-policy bypass applies to Greeting Card Maker's own run only; no Windows settings are changed.
rem If Greeting Card Maker doesn't open, run   "Greeting Card Maker.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Greeting-Card-Maker.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-GreetingCardMakerShortcut.ps1" -Launch
if errorlevel 1 pause
