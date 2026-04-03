param(
    [int]$Year = (Get-Date).Year
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Get-EnvInt {
    param(
        [string]$Name,
        [int]$DefaultValue,
        [int]$MinValue = 1,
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

function Resolve-Command {
    param(
        [string[]]$Candidates
    )
    foreach ($candidate in $Candidates) {
        if ([string]::IsNullOrWhiteSpace($candidate)) {
            continue
        }
        try {
            $cmd = Get-Command $candidate -ErrorAction Stop | Select-Object -First 1
            if ($null -ne $cmd -and -not [string]::IsNullOrWhiteSpace($cmd.Source)) {
                return $cmd.Source
            }
        } catch {
            continue
        }
    }
    return ""
}

function Invoke-External {
    param(
        [string]$Command,
        [string[]]$Arguments = @(),
        [switch]$AllowFailure
    )
    $joinedArgs = ($Arguments | ForEach-Object { """$_""" }) -join " "
    Write-Host "[selfscout] running: $Command $joinedArgs"
    & $Command @Arguments
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0 -and -not $AllowFailure.IsPresent) {
        throw "Command failed with exit code $exitCode: $Command"
    }
    if ($exitCode -ne 0 -and $AllowFailure.IsPresent) {
        Write-Warning "[selfscout] non-fatal command failed with exit code $exitCode: $Command"
    }
}

$appDir = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$today = Get-Date -Format "yyyy-MM-dd"
$rollingSeasons = Get-EnvInt -Name "SELFSCOUT_PYBASEBALL_ROLLING_SEASONS" -DefaultValue 4 -MinValue 1
$chunkDays = Get-EnvInt -Name "SELFSCOUT_STATCAST_CHUNK_DAYS" -DefaultValue 7 -MinValue 1
$lookupActiveWithinYears = Get-EnvInt -Name "SELFSCOUT_MLB_LOOKUP_ACTIVE_WITHIN_YEARS" -DefaultValue 1 -MinValue 0
$seasonStart = [Math]::Max(2015, $Year - $rollingSeasons + 1)
$ncaaDivisions = [Environment]::GetEnvironmentVariable("SELFSCOUT_NCAA_DIVISIONS")
if ([string]::IsNullOrWhiteSpace($ncaaDivisions)) {
    $ncaaDivisions = "1,2,3"
}

$pythonRequested = [Environment]::GetEnvironmentVariable("SELFSCOUT_PYTHON")
$pythonCommand = Resolve-Command -Candidates @($pythonRequested, "python3", "python", "py")
if ([string]::IsNullOrWhiteSpace($pythonCommand)) {
    throw "Python executable not found (tried SELFSCOUT_PYTHON, python3, python, py)."
}
$pythonPrefix = @()
if ([System.IO.Path]::GetFileName($pythonCommand).ToLowerInvariant() -eq "py.exe" -or $pythonCommand.ToLowerInvariant().EndsWith("\py")) {
    $pythonPrefix = @("-3")
}

$rscriptRequested = [Environment]::GetEnvironmentVariable("SELFSCOUT_RSCRIPT")
$rscriptCommand = Resolve-Command -Candidates @($rscriptRequested, "Rscript")
if ([string]::IsNullOrWhiteSpace($rscriptCommand)) {
    throw "Rscript executable not found (tried SELFSCOUT_RSCRIPT, Rscript)."
}

[Environment]::SetEnvironmentVariable("SELFSCOUT_APP_DIR", $appDir)
Set-Location $appDir
$logsDir = Join-Path $appDir "logs"
New-Item -ItemType Directory -Force -Path $logsDir | Out-Null
$lockDir = Join-Path $logsDir ".daily_statcast_refresh.lock"
try {
    New-Item -ItemType Directory -Path $lockDir -ErrorAction Stop | Out-Null
} catch {
    Write-Host "[selfscout] daily refresh already running; skipping this trigger."
    exit 0
}

try {
    Write-Host "[selfscout] daily statcast refresh start: $(Get-Date -Format s)"
    Write-Host "[selfscout] app_dir=$appDir"
    Write-Host "[selfscout] rolling_seasons=$rollingSeasons (season_start=$seasonStart, season_end=$Year)"

Invoke-External -Command $pythonCommand -Arguments ($pythonPrefix + @(
    (Join-Path $appDir "scripts/sync_mlb_players.py"),
    "--output-dir", (Join-Path $appDir "data"),
    "--active-within-years", "$lookupActiveWithinYears"
))

Invoke-External -Command $pythonCommand -Arguments ($pythonPrefix + @(
    (Join-Path $appDir "scripts/sync_milb_lookup.py"),
    "--output-dir", (Join-Path $appDir "data"),
    "--season", "$Year"
))

Invoke-External -Command $rscriptCommand -Arguments @(
    (Join-Path $appDir "scripts/sync_ncaa_lookup.R"),
    "--output-dir", (Join-Path $appDir "data"),
    "--season", "$Year",
    "--divisions", "$ncaaDivisions"
) -AllowFailure

$needsBackfillCheck = @"
import csv
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
season_start = int(sys.argv[2])
season_end = int(sys.argv[3])
required = set(range(season_start, season_end + 1))

if not path.exists():
    print("1")
    raise SystemExit(0)

try:
    with path.open("r", encoding="utf-8", newline="") as f:
        rows = csv.DictReader(f)
        years = set()
        for row in rows:
            raw = str((row or {}).get("season", "")).strip()
            if raw:
                years.add(int(raw))
    print("0" if required.issubset(years) else "1")
except Exception:
    print("1")
"@

$hittingPath = Join-Path $appDir "data/pybaseball_statcast_hitting_advanced.csv"
$backfillOutput = & $pythonCommand @($pythonPrefix + @(
    "-c", $needsBackfillCheck, $hittingPath, "$seasonStart", "$Year"
))
$needsBackfill = ($LASTEXITCODE -ne 0) -or (($backfillOutput -join "").Trim() -eq "1")

if ($needsBackfill) {
    Write-Host "[selfscout] statcast cache missing one or more seasons in ${seasonStart}-${Year}; running full backfill (--no-cache)."
    Invoke-External -Command $pythonCommand -Arguments ($pythonPrefix + @(
        (Join-Path $appDir "scripts/sync_pybaseball_statcast_advanced.py"),
        "--output-dir", (Join-Path $appDir "data"),
        "--season-start", "$seasonStart",
        "--season-end", "$Year",
        "--include-spring-training",
        "--chunk-days", "$chunkDays",
        "--no-cache"
    ))
} else {
    Invoke-External -Command $pythonCommand -Arguments ($pythonPrefix + @(
        (Join-Path $appDir "scripts/sync_pybaseball_statcast_advanced.py"),
        "--output-dir", (Join-Path $appDir "data"),
        "--rolling-seasons", "$rollingSeasons",
        "--include-spring-training",
        "--chunk-days", "$chunkDays"
    ))
}

Invoke-External -Command $pythonCommand -Arguments ($pythonPrefix + @(
    (Join-Path $appDir "scripts/build_pitch_stuff_pool_cache.py"),
    "--pitch-events", (Join-Path $appDir "data/pybaseball_statcast_pitch_events.csv"),
    "--output", (Join-Path $appDir "data/pybaseball_pitch_stuff_pool.csv"),
    "--source", "statcast_cache"
))

Invoke-External -Command $pythonCommand -Arguments ($pythonPrefix + @(
    (Join-Path $appDir "scripts/build_pitch_stuff_pool_cache.py"),
    "--pitch-events", (Join-Path $appDir "data/college_statcast_pitch_events.csv"),
    "--output", (Join-Path $appDir "data/college_pitch_stuff_pool.csv"),
    "--source", "college_statcast_cache"
)) -AllowFailure

Invoke-External -Command $pythonCommand -Arguments ($pythonPrefix + @(
    (Join-Path $appDir "scripts/sync_pybaseball_basic_stats.py"),
    "--season-start", "$seasonStart",
    "--season-end", "$Year"
)) -AllowFailure

Invoke-External -Command $rscriptCommand -Arguments @(
    (Join-Path $appDir "scripts/sync_college_statcast_advanced.R"),
    "--output-dir", (Join-Path $appDir "data"),
    "--season", "$Year",
    "--start-date", "$Year-02-01",
    "--end-date", "$today",
    "--append"
) -AllowFailure

Invoke-External -Command $pythonCommand -Arguments ($pythonPrefix + @(
    (Join-Path $appDir "scripts/build_pitch_stuff_pool_cache.py"),
    "--pitch-events", (Join-Path $appDir "data/college_statcast_pitch_events.csv"),
    "--output", (Join-Path $appDir "data/college_pitch_stuff_pool.csv"),
    "--source", "college_statcast_cache"
)) -AllowFailure

    Invoke-External -Command $rscriptCommand -Arguments @(
        (Join-Path $appDir "scripts/build_zone_export_cache.R")
    )

    Write-Host "[selfscout] daily statcast refresh complete: $(Get-Date -Format s)"
} finally {
    Remove-Item -LiteralPath $lockDir -Recurse -Force -ErrorAction SilentlyContinue
}
