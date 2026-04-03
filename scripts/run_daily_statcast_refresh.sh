#!/usr/bin/env bash
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
YEAR="${1:-$(date +%Y)}"
TODAY="$(date +%Y-%m-%d)"
ROLLING_SEASONS="${SELFSCOUT_PYBASEBALL_ROLLING_SEASONS:-4}"
CHUNK_DAYS="${SELFSCOUT_STATCAST_CHUNK_DAYS:-7}"
LOOKUP_ACTIVE_WITHIN_YEARS="${SELFSCOUT_MLB_LOOKUP_ACTIVE_WITHIN_YEARS:-1}"
NCAA_DIVISIONS="${SELFSCOUT_NCAA_DIVISIONS:-1,2,3}"
if ! [[ "${ROLLING_SEASONS}" =~ ^[0-9]+$ ]] || [[ "${ROLLING_SEASONS}" -lt 1 ]]; then
  ROLLING_SEASONS=4
fi
if ! [[ "${CHUNK_DAYS}" =~ ^[0-9]+$ ]] || [[ "${CHUNK_DAYS}" -lt 1 ]]; then
  CHUNK_DAYS=7
fi
SEASON_START=$(( YEAR - ROLLING_SEASONS + 1 ))
if [[ "${SEASON_START}" -lt 2015 ]]; then
  SEASON_START=2015
fi
export SELFSCOUT_APP_DIR="${APP_DIR}"
cd "${APP_DIR}"

LOCK_BASE_DIR="${APP_DIR}/logs"
LOCK_PATH="${LOCK_BASE_DIR}/.daily_statcast_refresh.lock"
mkdir -p "${LOCK_BASE_DIR}"
if ! mkdir "${LOCK_PATH}" 2>/dev/null; then
  echo "[selfscout] daily refresh already running; skipping this trigger."
  exit 0
fi
cleanup_lock() {
  rmdir "${LOCK_PATH}" >/dev/null 2>&1 || true
}
trap cleanup_lock EXIT INT TERM

resolve_python_bin() {
  local candidates=()
  if [[ -n "${SELFSCOUT_PYTHON:-}" ]]; then
    candidates+=("${SELFSCOUT_PYTHON}")
  fi
  candidates+=("python3" "python")

  local cand
  for cand in "${candidates[@]}"; do
    if command -v "${cand}" >/dev/null 2>&1; then
      echo "${cand}"
      return 0
    fi
  done
  return 1
}

resolve_rscript_bin() {
  local candidates=()
  if [[ -n "${SELFSCOUT_RSCRIPT:-}" ]]; then
    candidates+=("${SELFSCOUT_RSCRIPT}")
  fi
  candidates+=("Rscript")

  local cand
  for cand in "${candidates[@]}"; do
    if command -v "${cand}" >/dev/null 2>&1; then
      echo "${cand}"
      return 0
    fi
  done
  return 1
}

PYTHON_BIN="$(resolve_python_bin || true)"
if [[ -z "${PYTHON_BIN}" ]]; then
  echo "[selfscout] ERROR: python executable not found (tried SELFSCOUT_PYTHON, python3, python)." >&2
  exit 1
fi

RSCRIPT_BIN="$(resolve_rscript_bin || true)"
if [[ -z "${RSCRIPT_BIN}" ]]; then
  echo "[selfscout] ERROR: Rscript executable not found (tried SELFSCOUT_RSCRIPT, Rscript)." >&2
  exit 1
fi

echo "[selfscout] daily statcast refresh start: $(date)"
echo "[selfscout] app_dir=${APP_DIR}"
echo "[selfscout] rolling_seasons=${ROLLING_SEASONS} (season_start=${SEASON_START}, season_end=${YEAR})"

# Keep lookup universes fresh daily for MLB/MiLB/NCAA.
"${PYTHON_BIN}" "${APP_DIR}/scripts/sync_mlb_players.py" \
  --output-dir "${APP_DIR}/data" \
  --active-within-years "${LOOKUP_ACTIVE_WITHIN_YEARS}"

"${PYTHON_BIN}" "${APP_DIR}/scripts/sync_milb_lookup.py" \
  --output-dir "${APP_DIR}/data" \
  --season "${YEAR}"

"${RSCRIPT_BIN}" "${APP_DIR}/scripts/sync_ncaa_lookup.R" \
  --output-dir "${APP_DIR}/data" \
  --season "${YEAR}" \
  --divisions "${NCAA_DIVISIONS}" || true

# If historical seasons are missing from cache, do a one-time full backfill.
NEEDS_BACKFILL="$(
APP_DIR="${APP_DIR}" YEAR="${YEAR}" ROLLING_SEASONS="${ROLLING_SEASONS}" SEASON_START="${SEASON_START}" "${PYTHON_BIN}" - <<'PY'
import os
from datetime import datetime, timezone
from pathlib import Path
import pandas as pd

current_year = int(os.environ.get("YEAR", datetime.now(timezone.utc).year))
rolling = int(os.environ.get("ROLLING_SEASONS", "4"))
season_start = int(os.environ.get("SEASON_START", max(2015, current_year - rolling + 1)))
required = set(range(season_start, current_year + 1))
path = Path(os.environ["APP_DIR"]) / "data" / "pybaseball_statcast_hitting_advanced.csv"

if not path.exists():
    print("1")
else:
    try:
        years = set(int(y) for y in pd.read_csv(path, usecols=["season"])["season"].dropna().astype(int).tolist())
        print("1" if not required.issubset(years) else "0")
    except Exception:
        print("1")
PY
)"

if [[ "${NEEDS_BACKFILL}" == "1" ]]; then
  echo "[selfscout] statcast cache missing one or more seasons in ${SEASON_START}-${YEAR}; running full backfill (--no-cache)."
  "${PYTHON_BIN}" "${APP_DIR}/scripts/sync_pybaseball_statcast_advanced.py" \
    --output-dir "${APP_DIR}/data" \
    --season-start "${SEASON_START}" \
    --season-end "${YEAR}" \
    --include-spring-training \
    --chunk-days "${CHUNK_DAYS}" \
    --no-cache
else
  "${PYTHON_BIN}" "${APP_DIR}/scripts/sync_pybaseball_statcast_advanced.py" \
    --output-dir "${APP_DIR}/data" \
    --rolling-seasons "${ROLLING_SEASONS}" \
    --include-spring-training \
    --chunk-days "${CHUNK_DAYS}"
fi

"${PYTHON_BIN}" "${APP_DIR}/scripts/build_pitch_stuff_pool_cache.py" \
  --pitch-events "${APP_DIR}/data/pybaseball_statcast_pitch_events.csv" \
  --output "${APP_DIR}/data/pybaseball_pitch_stuff_pool.csv" \
  --source "statcast_cache"

"${PYTHON_BIN}" "${APP_DIR}/scripts/build_pitch_stuff_pool_cache.py" \
  --pitch-events "${APP_DIR}/data/college_statcast_pitch_events.csv" \
  --output "${APP_DIR}/data/college_pitch_stuff_pool.csv" \
  --source "college_statcast_cache" || true

# Keep basic pybaseball season tables fresh as regular season progresses.
"${PYTHON_BIN}" "${APP_DIR}/scripts/sync_pybaseball_basic_stats.py" \
  --season-start "${SEASON_START}" \
  --season-end "${YEAR}" || true

# NCAA Statcast refresh (incremental append over current season window).
"${RSCRIPT_BIN}" "${APP_DIR}/scripts/sync_college_statcast_advanced.R" \
  --output-dir "${APP_DIR}/data" \
  --season "${YEAR}" \
  --start-date "${YEAR}-02-01" \
  --end-date "${TODAY}" \
  --append || true

# Rebuild college pitch-stuff pool after NCAA refresh.
"${PYTHON_BIN}" "${APP_DIR}/scripts/build_pitch_stuff_pool_cache.py" \
  --pitch-events "${APP_DIR}/data/college_statcast_pitch_events.csv" \
  --output "${APP_DIR}/data/college_pitch_stuff_pool.csv" \
  --source "college_statcast_cache" || true

"${RSCRIPT_BIN}" "${APP_DIR}/scripts/build_zone_export_cache.R"

echo "[selfscout] daily statcast refresh complete: $(date)"
