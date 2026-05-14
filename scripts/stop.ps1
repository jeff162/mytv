# MyTV Stop Script for Windows PowerShell
#
# Reads the pidfile the server wrote on startup (next to the DB,
# derived from DB_NAME) rather than probing a hardcoded port. The
# server only writes the pidfile after `app.listen` binds, so the
# file always names a process that was successfully serving traffic.
#
# Under PM2, `pm2 stop mytv` is the right command — PM2 will just
# restart whatever this script kills.

$ProjectRoot = (Get-Item $PSScriptRoot).Parent.FullName

# Match dotenv.config() semantics in server.ts: existing env wins,
# .env fills in anything missing. Use $env:DB_NAME if set, otherwise
# parse it out of .env, otherwise fall back to the default.
$dbName = $env:DB_NAME
if (-not $dbName) {
    $dbName = "mytv.db"
    $envFile = Join-Path $ProjectRoot ".env"
    if (Test-Path $envFile) {
        Get-Content $envFile | ForEach-Object {
            if ($_ -match '^\s*DB_NAME\s*=\s*(.+?)\s*$') {
                $dbName = $matches[1].Trim('"').Trim("'")
            }
        }
    }
}

$pidName = [System.IO.Path]::ChangeExtension($dbName, "pid")
if ([System.IO.Path]::IsPathRooted($pidName)) {
    $pidFile = $pidName
} else {
    $pidFile = Join-Path $ProjectRoot $pidName
}

if (-not (Test-Path $pidFile)) {
    Write-Host "(!) No pidfile at $pidFile — MyTV doesn't appear to be running." -ForegroundColor Yellow
    return
}

$pidVal = (Get-Content $pidFile -First 1).Trim()

if (-not $pidVal) {
    Write-Host "(!) Pidfile is empty; removing." -ForegroundColor Yellow
    Remove-Item $pidFile -Force
    return
}

$proc = Get-Process -Id $pidVal -ErrorAction SilentlyContinue
if (-not $proc) {
    Write-Host "(!) Pidfile points at PID $pidVal but no such process exists; removing stale pidfile." -ForegroundColor Yellow
    Remove-Item $pidFile -Force
    return
}

Write-Host "Stopping MyTV (PID $pidVal)..." -ForegroundColor Cyan
Stop-Process -Id $pidVal -Force
Write-Host "Stopped." -ForegroundColor Green
