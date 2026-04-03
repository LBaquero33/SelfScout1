# SelfScout Baseball

SelfScout Baseball is a 99% R-based baseball scouting department app built with **R Shiny**.

## Features

- User login and account creation
- Persistent login session restore (reload/back button does not force re-login until session expiry/logout)
- Lost-password recovery using per-account recovery keys
- Main screen after login with 5 workflow buttons:
  - `NEW HITTER REPORT`
  - `NEW PITCHER REPORT`
  - `VIEW HITTER REPORTS`
  - `VIEW PITCHER REPORTS`
- `VIEW BOARDS` screen for drag/drop ranking
- User-isolated hitter reports and pitcher reports
- Separate report forms for hitters and pitchers
- Summary report tables with only key columns (`NAME`, `POSITION`, `ORGANIZATION`, `LEVEL`, `overall_future_Grade`)
- Click any player row to open a dedicated profile page with full report details
- Delete reports from the player profile page and export hitter/pitcher reports independently
- Drag-and-drop player pills (`NAME | POSITION | ORGANIZATION | LEVEL`) into custom tiers
- ARMS-style category rail with lightweight tier controls (`+`, `Edit`, `X`)
- Create, rename, and delete board tiers with custom names
- Insert new tiers at a specific point (add directly after any category)
- Drag to reorder categories from either the sidebar category list or the board column headers
- Current MLB player name lookup/autocomplete in new/edit report forms (fed by pybaseball)
- NCAA team lookup + college player lookup autocomplete (fed by NCAA/team universe sync)
- Media storage abstraction for videos/profile photos (default: `data/media`, outside `www`)
- Database backends:
  - Local SQLite (`data/selfscout.sqlite`) for local/dev
  - Supabase/Postgres via env vars for persistent shared production data

## Required R packages

```r
install.packages(c("shiny", "DBI", "RSQLite", "RPostgres", "dplyr", "DT", "digest", "sortable", "jsonlite", "leaflet", "plotly"))
```

## Run the app

From the `SelfScout` directory:

```r
shiny::runApp()
```

## Hosted installable web app (Electron alternative)

SelfScout now includes PWA metadata (`www/manifest.webmanifest`, `www/service-worker.js`, install icons) so users can install it as a desktop-style app from the browser.

User install flow:

- Windows (Chrome/Edge): open your hosted SelfScout URL, click `Install app` in the address bar/menu.
- Mac Safari: open your hosted URL, choose `File -> Add to Dock`.
- Mac Chrome/Edge: use `Install app` from the address bar/menu.

Important:

- Use HTTPS in production (required for service workers and install prompts).
- Deploy once to your hosted URL; users get app updates automatically when you redeploy.

### Quick hosted container path

Build image:

```bash
bash scripts/build_hosted_container.sh
```

Run image (expects production env vars):

```bash
export SELFSCOUT_DB_BACKEND='postgres'
export SELFSCOUT_DB_URL='postgresql://postgres:<PASSWORD>@<HOST>:5432/postgres?sslmode=require'
export SELFSCOUT_PASSWORD_SALT='replace_with_strong_secret'
export SELFSCOUT_RECOVERY_SALT='replace_with_another_strong_secret'
export SELFSCOUT_SESSION_TOKEN_SALT='replace_with_a_third_strong_secret'
bash scripts/run_hosted_container.sh
```

Or run directly without Docker:

```bash
export HOST='0.0.0.0'
export PORT='3838'
Rscript scripts/run_hosted_selfscout.R
```

### Local hosted stack (Postgres + app via Docker Compose)

```bash
cp .env.hosted.example .env.hosted
# edit .env.hosted salts
bash scripts/start_local_hosted_stack.sh
```

Stop:

```bash
bash scripts/stop_local_hosted_stack.sh
```

### Render blueprint (optional)

A starter Render blueprint is included at `render.yaml` (Docker deployment with required env vars).

After deploy, validate PWA endpoints:

```bash
bash scripts/check_pwa_endpoints.sh https://your-selfscout-domain.com
```

### Hosted rollout checklist

1. Configure production Postgres (`SELFSCOUT_DB_BACKEND=postgres`, `SELFSCOUT_DB_URL`).
2. Set strong salts (`SELFSCOUT_PASSWORD_SALT`, `SELFSCOUT_RECOVERY_SALT`, `SELFSCOUT_SESSION_TOKEN_SALT`).
3. Deploy to HTTPS host (Render/Railway/Fly/other).
4. Verify:
   - `/manifest.webmanifest`
   - `/service-worker.js`
   - `/icons/icon-192.png`
5. Install app from browser on Windows/Mac and pin to taskbar/dock.

## Optional: create an account from terminal

```bash
Rscript scripts/init_selfscout_db.R your_username your_password
```

## Sync MLB player universe (pybaseball)

Build player lookup files used by the app:

```bash
python3 scripts/sync_mlb_players.py --output-dir data --active-within-years 1
```

This writes:

- `data/mlb_player_universe.csv` (historical MLB universe from Chadwick register)
- `data/mlb_current_players.csv` (current-player subset used for name lookup)

`--active-within-years 1` means current players are defined as `mlb_played_last >= current_year - 1`.

Two-week freshness check is built in:

- `SELFSCOUT_MLB_REFRESH_DAYS` (default `14`) controls stale threshold.
- On login, app warns if lookup is older than threshold.
- Optional auto-refresh on startup when stale:

```bash
export SELFSCOUT_MLB_AUTO_REFRESH='1'
export SELFSCOUT_MLB_REFRESH_DAYS='14'
```

Optional custom Python command:

```bash
export SELFSCOUT_PYTHON='python3'
```

## Sync MiLB teams + players

Build MiLB lookup files used by the app:

```bash
python3 scripts/sync_milb_lookup.py --output-dir data
```

This writes:

- `data/milb_teams.csv` (MiLB teams by level)
- `data/milb_current_players.csv` (MiLB current roster players by team)

Two-week freshness check follows the same pattern as MLB:

- `SELFSCOUT_MILB_REFRESH_DAYS` (default `14`) controls stale threshold.
- On login, app warns if lookup is older than threshold.
- Optional auto-refresh on startup when stale:

```bash
export SELFSCOUT_MILB_AUTO_REFRESH='1'
export SELFSCOUT_MILB_REFRESH_DAYS='14'
```

## Sync PyBaseball basic profile stats

Build basic hitter/pitcher stat tables used in player profile `PyBaseball Data` tabs:

```bash
python3 scripts/sync_pybaseball_basic_stats.py --output-dir data --season-start 2023 --season-end 2025
```

This writes:

- `data/pybaseball_batting_basic.csv`
- `data/pybaseball_pitching_basic.csv`

Notes:

- Profiles can switch between available seasons in the `PyBaseball Data` tab.
- Use `--season 2025` for a single season, or `--season-start/--season-end` for a multi-season range.

## Sync PyBaseball Statcast advanced data

Build advanced Statcast-derived hitter and pitcher tables (swing decisions, contact quality, batted-ball quality, CSW/chase/whiff, etc.) using:

- `pybaseball.statcast`
- `pybaseball.statcast_batter`
- `pybaseball.statcast_pitcher`

Example run for one season plus targeted player pulls:

```bash
python3 scripts/sync_pybaseball_statcast_advanced.py \
  --output-dir data \
  --season 2025 \
  --batter-ids 545361,607208 \
  --pitcher-ids 543037,605483
```

This writes:

- `data/pybaseball_statcast_hitting_advanced.csv`
- `data/pybaseball_statcast_pitching_advanced.csv`
- `data/pybaseball_statcast_bbe_events.csv` (event-level batted-ball coordinates for spray charts)
- `data/pybaseball_statcast_batter_targets_advanced.csv`
- `data/pybaseball_statcast_pitcher_targets_advanced.csv`
- `data/pybaseball_statcast_target_status.csv`

Optional date-range run:

```bash
python3 scripts/sync_pybaseball_statcast_advanced.py \
  --output-dir data \
  --start-date 2025-03-01 \
  --end-date 2025-11-30 \
  --chunk-days 7
```

Fast targeted spray backfill (without league-wide pulls):

```bash
python3 scripts/sync_pybaseball_statcast_advanced.py \
  --output-dir data \
  --season 2025 \
  --skip-league-statcast \
  --batter-ids 571970
```

Cache behavior:

- By default, the script uses a local raw pitch cache (`data/pybaseball_statcast_pitch_events.csv`).
- Each run fetches only new dates, then recomputes all derived outputs from cache.
- Use `--no-cache` to force a non-cached rebuild for the requested range only.

Weekly incremental refresh (recommended):

```bash
python3 scripts/sync_pybaseball_statcast_advanced.py \
  --output-dir data \
  --rolling-seasons 2 \
  --chunk-days 7
```

## Daily automated refresh (all data)

Use the daily runner to refresh lookup universes + pybaseball/NCAA caches automatically:

- MLB lookup (`mlb_player_universe.csv`, `mlb_current_players.csv`)
- MiLB lookup (`milb_teams.csv`, `milb_current_players.csv`)
- NCAA lookup (`ncaa_teams.csv`, `ncaa_players.csv`)
- pybaseball Statcast advanced (rolling seasons, with one-time backfill if seasons are missing)
- pybaseball basic batting/pitching season tables
- NCAA Savant Statcast + zone export caches

Designated-time settings (local machine time):

```bash
export SELFSCOUT_DAILY_REFRESH_HOUR='5'
export SELFSCOUT_DAILY_REFRESH_MINUTE='10'
export SELFSCOUT_PYBASEBALL_ROLLING_SEASONS='4'
export SELFSCOUT_DAILY_REFRESH_USE_TERMINAL='auto'
```

`SELFSCOUT_DAILY_REFRESH_USE_TERMINAL` values:

- `auto` (default): uses Terminal mode when app path is under `~/Documents` or `~/Desktop`, otherwise background mode
- `1`: always run through Terminal
- `0`: always run in background (no Terminal window)

Run once manually:

```bash
bash scripts/run_daily_statcast_refresh.sh
```

Install scheduler on macOS (LaunchAgent):

```bash
bash scripts/install_daily_statcast_launchagent.sh
```

Install scheduler on Windows (Task Scheduler):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/install_daily_statcast_task_windows.ps1
```

Windows runner script used by the task:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/run_daily_statcast_refresh_windows.ps1
```

## Sync NCAA teams + college players

Build lookup files used by the app for NCAA/college autocomplete:

```bash
Rscript scripts/sync_ncaa_lookup.R --output-dir data
```

This writes:

- `data/ncaa_teams.csv` (NCAA team lookup for the latest available season)
- `data/ncaa_players.csv` (college player lookup from current college rosters tracked by MLB Stats API)

Optional flags:

```bash
Rscript scripts/sync_ncaa_lookup.R \
  --output-dir data \
  --season 2025 \
  --divisions 1,2,3 \
  --max-teams 100 \
  --sleep-ms 25
```

Two-week freshness check follows the same pattern as MLB/MiLB:

- `SELFSCOUT_NCAA_REFRESH_DAYS` (default `14`) controls stale threshold.
- On login, app warns if lookup is older than threshold.
- Optional auto-refresh on startup when stale:

```bash
export SELFSCOUT_NCAA_AUTO_REFRESH='1'
export SELFSCOUT_NCAA_REFRESH_DAYS='14'
```

## Sync NCAA Savant Statcast models

Build NCAA pitch-level and batted-ball model tables from Baseball Savant college game feeds:

```bash
Rscript scripts/sync_college_statcast_advanced.R \
  --output-dir data \
  --season 2025 \
  --start-date 2025-01-01 \
  --end-date 2025-12-31
```

This writes:

- `data/college_statcast_pitch_events.csv`
- `data/college_statcast_bbe_events.csv`
- `data/college_statcast_hitting_advanced.csv`
- `data/college_statcast_pitching_advanced.csv`
- `data/college_statcast_sync_status.csv`

Weekly incremental refresh (recommended):

```bash
Rscript scripts/sync_college_statcast_advanced.R \
  --output-dir data \
  --start-date "$(date -v-8d +%F 2>/dev/null || date -d '8 days ago' +%F)" \
  --end-date "$(date +%F)" \
  --request-timeout-sec 10 \
  --max-retries 0
```

## Media storage (faster deploys / external hosting-friendly)

SelfScout now stores new uploads under `data/media` by default (not `www/uploads`), which keeps deploy bundles smaller.

Optional settings:

```bash
export SELFSCOUT_MEDIA_ROOT='/absolute/path/to/media'
export SELFSCOUT_MEDIA_RESOURCE_PREFIX='selfscout-media'
export SELFSCOUT_MEDIA_BASE_URL=''
```

- `SELFSCOUT_MEDIA_ROOT`: filesystem location for uploaded files.
- `SELFSCOUT_MEDIA_RESOURCE_PREFIX`: Shiny route prefix used to serve local media.
- `SELFSCOUT_MEDIA_BASE_URL`: optional external CDN/base URL for media links.

## Production notes

- Set a strong salt in your environment:

```bash
export SELFSCOUT_PASSWORD_SALT='replace_with_strong_secret'
export SELFSCOUT_RECOVERY_SALT='replace_with_another_strong_secret'
export SELFSCOUT_SESSION_TOKEN_SALT='replace_with_a_third_strong_secret'
export SELFSCOUT_SESSION_TTL_DAYS='30'
```

Optional DB-cap warning controls (shows in-app warning when approaching/over cap):

```bash
export SELFSCOUT_DB_CAP_MB='500'
export SELFSCOUT_DB_CAP_WARN_PCT='0.85'
export SELFSCOUT_DB_CAP_CACHE_SEC='300'
```

- SQLite mode (default) optionally set a custom database location:

```bash
export SELFSCOUT_DB_BACKEND='sqlite'
export SELFSCOUT_DB_PATH='/absolute/path/to/selfscout.sqlite'
```

- Supabase/Postgres mode (recommended for persistent multi-user accounts):

```bash
export SELFSCOUT_DB_BACKEND='postgres'
export SELFSCOUT_DB_URL='postgresql://postgres:<PASSWORD>@<HOST>:5432/postgres?sslmode=require'
```

You can also use the standard:

```bash
export DATABASE_URL='postgresql://postgres:<PASSWORD>@<HOST>:5432/postgres?sslmode=require'
```

If you do not use `SELFSCOUT_DB_URL`/`DATABASE_URL`, set:

```bash
export SELFSCOUT_DB_HOST='<HOST>'
export SELFSCOUT_DB_PORT='5432'
export SELFSCOUT_DB_NAME='postgres'
export SELFSCOUT_DB_USER='postgres'
export SELFSCOUT_DB_PASSWORD='<PASSWORD>'
export SELFSCOUT_DB_SSLMODE='require'
export SELFSCOUT_DB_GSSENCMODE='disable'
```

### shinyapps.io deploy checklist (persistent logins)

`shinyapps.io` may not support managed env vars for your account plan.
Use a bundled local secrets file instead:

1. Copy `selfscout-secrets.example.R` to `selfscout-secrets.R`
2. Fill your real Postgres URL and password salt
3. Run the auth/account resilience gate:

```bash
Rscript scripts/smoke_auth_account_resilience.R
```

4. Deploy the app

Example `selfscout-secrets.R` (recommended format):

```r
Sys.setenv(
  SELFSCOUT_DB_BACKEND = "postgres",
  SELFSCOUT_DB_URL = "",
  SELFSCOUT_DB_HOST = "db.<PROJECT_REF>.supabase.co",
  SELFSCOUT_DB_PORT = "5432",
  SELFSCOUT_DB_NAME = "postgres",
  SELFSCOUT_DB_USER = "postgres",
  SELFSCOUT_DB_PASSWORD = "<PASSWORD>",
  SELFSCOUT_DB_SSLMODE = "require",
  SELFSCOUT_DB_GSSENCMODE = "disable",
  SELFSCOUT_PASSWORD_SALT = "<LONG_RANDOM_SECRET>"
)
```

Deploy command:

```r
rsconnect::deployApp(
  appDir = ".",
  appName = "SelfScout",
  account = "ltbaquero",
  server = "shinyapps.io"
)
```
