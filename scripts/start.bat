@echo off
:: MyTV Start Script Wrapper for Windows
:: This calls the PowerShell version for consistent logic.
powershell -ExecutionPolicy Bypass -File "%~dp0start.ps1"
pause
