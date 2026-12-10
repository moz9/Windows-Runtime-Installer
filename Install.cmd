@echo off
setlocal DisableDelayedExpansion
set "WinPS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "WinPS=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
"%WinPS%" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install.ps1" -PauseAtEnd
exit /b %errorlevel%
