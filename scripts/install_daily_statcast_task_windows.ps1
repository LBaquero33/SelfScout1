param(
    [int]$Hour = -1,
    [int]$Minute = -1
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if ([Environment]::OSVersion.Platform -ne "Win32NT") {
    throw "This installer is for Windows only."
}

function Get-EnvInt {
    param(
        [string]$Name,
        [int]$DefaultValue,
        [int]$MinValue = 0,
        [int]$MaxValue = [int]::MaxValue
    )
    $raw = [Environment]::GetEnvironmentVariable($Name)
    if ([string]::IsNullOrWhiteSpace($raw)) {
        return $DefaultValue
    }
    $parsed = 0
    if (-not [int]::TryParse($raw, [ref]$parsed)) {
        return $DefaultValue
    }
    if ($parsed -lt $MinValue -or $parsed -gt $MaxValue) {
        return $DefaultValue
    }
    return $parsed
}

if ($Hour -lt 0) {
    $Hour = Get-EnvInt -Name "SELFSCOUT_DAILY_REFRESH_HOUR" -DefaultValue 5 -MinValue 0 -MaxValue 23
}
if ($Minute -lt 0) {
    $Minute = Get-EnvInt -Name "SELFSCOUT_DAILY_REFRESH_MINUTE" -DefaultValue 10 -MinValue 0 -MaxValue 59
}
$rollingSeasons = Get-EnvInt -Name "SELFSCOUT_PYBASEBALL_ROLLING_SEASONS" -DefaultValue 4 -MinValue 1

$appDir = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$runner = Join-Path $appDir "scripts/run_daily_statcast_refresh_windows.ps1"
if (-not (Test-Path -LiteralPath $runner)) {
    throw "Runner not found: $runner"
}

$logDir = Join-Path $appDir "logs"
New-Item -ItemType Directory -Force -Path $logDir | Out-Null

$helperDir = Join-Path $env:LOCALAPPDATA "SelfScout"
New-Item -ItemType Directory -Force -Path $helperDir | Out-Null
$helperCmd = Join-Path $helperDir "run_daily_statcast_refresh.cmd"
$stdoutLog = Join-Path $logDir "daily_statcast_refresh.log"
$stderrLog = Join-Path $logDir "daily_statcast_refresh.err.log"

$cmdLines = @(
    "@echo off",
    "setlocal",
    "set ""SELFSCOUT_APP_DIR=$appDir""",
    "set ""SELFSCOUT_PYBASEBALL_ROLLING_SEASONS=$rollingSeasons""",
    "powershell.exe -NoProfile -ExecutionPolicy Bypass -File ""$runner"" >> ""$stdoutLog"" 2>> ""$stderrLog""",
    "endlocal"
)
$cmdLines | Set-Content -Path $helperCmd -Encoding ASCII

$taskName = "SelfScoutDailyStatcastRefresh"
$timeText = "{0:D2}:{1:D2}" -f $Hour, $Minute
$taskRun = "cmd.exe /c ""$helperCmd"""

& schtasks.exe /Create /SC DAILY /TN $taskName /TR $taskRun /ST $timeText /F | Out-Null
if ($LASTEXITCODE -ne 0) {
    throw "Failed to create/update scheduled task '$taskName'."
}

Write-Host "Installed Windows scheduled task:"
Write-Host "  Name: $taskName"
Write-Host "  Time: $timeText"
Write-Host "  Runner: $runner"
Write-Host "  Helper: $helperCmd"
Write-Host "  Logs:"
Write-Host "    $stdoutLog"
Write-Host "    $stderrLog"
