# MyTV Start Script for Windows PowerShell

Write-Host "Starting MyTV Server..." -ForegroundColor Cyan

# Check if node_modules exists
if (-not (Test-Path "node_modules")) {
    Write-Host "Installing dependencies..." -ForegroundColor Yellow
    npm install
}

# Build the frontend if 'dist' is missing
if (-not (Test-Path "dist")) {
    Write-Host "Building frontend..." -ForegroundColor Yellow
    npm run build
}

# Set environment and run
$env:NODE_ENV = "production"
npm start
