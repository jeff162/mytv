@echo off
:: MyTV Stop Script Wrapper for Windows
:: This calls the PowerShell version for consistent logic.
powershell -ExecutionPolicy Bypass -File "%~dp0stop.ps1"
pause
