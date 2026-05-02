# MyTV Stop Script for Windows PowerShell

Write-Host "Stopping MyTV Server on port 3000..." -ForegroundColor Cyan

# Find the process ID listening on port 3000
$process = Get-NetTCPConnection -LocalPort 3000 -ErrorAction SilentlyContinue | Select-Object -First 1

if ($process) {
    Write-Host "Killing process PID $($process.OwningProcess)" -ForegroundColor Green
    Stop-Process -Id $process.OwningProcess -Force
} else {
    Write-Host "(!) No process found running on port 3000." -ForegroundColor Yellow
}
