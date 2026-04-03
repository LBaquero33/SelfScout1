#!/usr/bin/env python3
"""
Build MLB player lookup CSVs from pybaseball's Chadwick register.

Outputs:
  - data/mlb_player_universe.csv
  - data/mlb_current_players.csv (includes current MLB team assignments when available)
"""

from __future__ import annotations

import argparse
import json
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import datetime, timezone
from pathlib import Path
from typing import Iterable

import pandas as pd
from pybaseball import chadwick_register


UNIVERSE_COLUMNS = [
    "player_name",
    "name_first",
    "name_last",
    "key_mlbam",
    "key_bbref",
    "key_fangraphs",
    "key_retro",
    "mlb_played_first",
    "mlb_played_last",
    "source_updated_at",
]


def to_int_series(series: pd.Series) -> pd.Series:
    return pd.to_numeric(series, errors="coerce").astype("Int64")


def normalize_register(df: pd.DataFrame, source_updated_at: str) -> pd.DataFrame:
    out = df.copy()
    out["name_first"] = out.get("name_first", "").fillna("").astype(str).str.strip()
    out["name_last"] = out.get("name_last", "").fillna("").astype(str).str.strip()
    out["player_name"] = (out["name_first"] + " " + out["name_last"]).str.replace(r"\s+", " ", regex=True).str.strip()
    out = out[out["player_name"].ne("")]

    out["key_mlbam"] = to_int_series(out.get("key_mlbam"))
    out["mlb_played_first"] = to_int_series(out.get("mlb_played_first"))
    out["mlb_played_last"] = to_int_series(out.get("mlb_played_last"))
    out["key_bbref"] = out.get("key_bbref", "").fillna("").astype(str).str.strip()
    out["key_fangraphs"] = out.get("key_fangraphs", "").fillna("").astype(str).str.strip()
    out["key_retro"] = out.get("key_retro", "").fillna("").astype(str).str.strip()
    out["source_updated_at"] = source_updated_at

    out = out[UNIVERSE_COLUMNS]
    out = out.drop_duplicates(subset=["player_name", "key_mlbam"], keep="first")
    out = out.sort_values(["player_name", "key_mlbam"], na_position="last")
    out = out.reset_index(drop=True)
    return out


def build_current_players(universe_df: pd.DataFrame, active_within_years: int) -> pd.DataFrame:
    current_year = datetime.now(timezone.utc).year
    cutoff_year = current_year - max(0, int(active_within_years))

    current = universe_df[universe_df["key_mlbam"].notna()].copy()
    current = current[current["mlb_played_last"].fillna(0) >= cutoff_year]
    # Keep one row per MLBAM id to preserve players with duplicate names.
    current = current.drop_duplicates(subset=["key_mlbam"], keep="first")
    current = current.sort_values(["player_name", "key_mlbam"], na_position="last").reset_index(drop=True)
    return current


def fetch_json(url: str, timeout_sec: int = 20, attempts: int = 3) -> dict:
    last_err: Exception | None = None
    for attempt in range(1, attempts + 1):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "SelfScout-MLB-Lookup/1.0"})
            with urllib.request.urlopen(req, timeout=timeout_sec) as resp:
                payload = resp.read().decode("utf-8")
            return json.loads(payload)
        except (urllib.error.URLError, urllib.error.HTTPError, TimeoutError, json.JSONDecodeError) as err:
            last_err = err
            if attempt < attempts:
                time.sleep(0.35 * attempt)
    if last_err is None:
        raise RuntimeError("Unknown HTTP error while fetching JSON.")
    raise RuntimeError(str(last_err))


def parse_mlb_teams(teams_payload: dict) -> pd.DataFrame:
    teams = teams_payload.get("teams", []) if isinstance(teams_payload, dict) else []
    if not isinstance(teams, list) or len(teams) == 0:
        return pd.DataFrame(columns=["team_id", "team_name", "team_abbreviation"])

    rows = []
    for team in teams:
        if not isinstance(team, dict):
            continue
        team_id_raw = team.get("id")
        team_name = str(team.get("name", "")).strip()
        team_abbr = str(team.get("abbreviation", "")).strip()
        sport_id = (team.get("sport") or {}).get("id")
        league_id = (team.get("league") or {}).get("id")
        active = bool(team.get("active", True))

        if sport_id not in (None, 1):
            continue
        if league_id not in (None, 103, 104):
            continue
        if not active or not team_name or "all-star" in team_name.lower():
            continue

        try:
            team_id = int(team_id_raw)
        except (TypeError, ValueError):
            continue
        rows.append({"team_id": team_id, "team_name": team_name, "team_abbreviation": team_abbr})

    if not rows:
        return pd.DataFrame(columns=["team_id", "team_name", "team_abbreviation"])

    out = pd.DataFrame(rows).drop_duplicates(subset=["team_id"]).sort_values("team_id").reset_index(drop=True)
    return out


def fetch_mlb_roster_assignments(season: int, roster_types: Iterable[str], source_updated_at: str) -> pd.DataFrame:
    teams_url = f"https://statsapi.mlb.com/api/v1/teams?sportId=1&season={int(season)}"
    teams_payload = fetch_json(teams_url)
    teams_df = parse_mlb_teams(teams_payload)
    if teams_df.empty:
        raise RuntimeError("Could not load MLB teams from StatsAPI.")

    assignments_by_player: dict[int, dict] = {}
    roster_types_clean = [str(rt).strip() for rt in roster_types if str(rt).strip()]
    if not roster_types_clean:
        roster_types_clean = ["40Man", "active"]

    for roster_type in roster_types_clean:
        print(f"Fetching rosterType={roster_type} for {len(teams_df)} teams...")
        for _, team_row in teams_df.iterrows():
            team_id = int(team_row["team_id"])
            team_name = str(team_row["team_name"])
            team_abbr = str(team_row["team_abbreviation"])
            roster_url = (
                f"https://statsapi.mlb.com/api/v1/teams/{team_id}/roster"
                f"?rosterType={urllib.parse.quote(roster_type)}&season={int(season)}"
            )
            try:
                roster_payload = fetch_json(roster_url)
            except Exception:
                continue

            roster_rows = roster_payload.get("roster", []) if isinstance(roster_payload, dict) else []
            if not isinstance(roster_rows, list):
                continue

            for row in roster_rows:
                if not isinstance(row, dict):
                    continue
                person = row.get("person") or {}
                player_id_raw = person.get("id")
                try:
                    player_id = int(player_id_raw)
                except (TypeError, ValueError):
                    continue
                # Keep first assignment according to roster_type priority order.
                if player_id in assignments_by_player:
                    continue
                assignments_by_player[player_id] = {
                    "key_mlbam": player_id,
                    "team_id": team_id,
                    "team_name": team_name,
                    "team_abbreviation": team_abbr,
                    "team_roster_type": roster_type,
                    "team_source_updated_at": source_updated_at,
                }

    if not assignments_by_player:
        return pd.DataFrame(
            columns=[
                "key_mlbam",
                "team_id",
                "team_name",
                "team_abbreviation",
                "team_roster_type",
                "team_source_updated_at",
            ]
        )

    out = (
        pd.DataFrame(assignments_by_player.values())
        .drop_duplicates(subset=["key_mlbam"])
        .sort_values(["team_name", "key_mlbam"], na_position="last")
        .reset_index(drop=True)
    )
    out["key_mlbam"] = to_int_series(out["key_mlbam"])
    out["team_id"] = to_int_series(out["team_id"])
    return out


def attach_team_assignments(current_df: pd.DataFrame, assignments_df: pd.DataFrame) -> pd.DataFrame:
    if current_df.empty:
        return current_df

    if assignments_df is None or assignments_df.empty:
        out = current_df.copy()
        out["team_name"] = ""
        out["team_id"] = pd.Series([pd.NA] * len(out), dtype="Int64")
        out["team_abbreviation"] = ""
        out["team_roster_type"] = ""
        out["team_source_updated_at"] = ""
        return out

    out = current_df.merge(assignments_df, on="key_mlbam", how="left")
    if "team_name" not in out.columns:
        out["team_name"] = ""
    if "team_id" not in out.columns:
        out["team_id"] = pd.Series([pd.NA] * len(out), dtype="Int64")
    if "team_abbreviation" not in out.columns:
        out["team_abbreviation"] = ""
    if "team_roster_type" not in out.columns:
        out["team_roster_type"] = ""
    if "team_source_updated_at" not in out.columns:
        out["team_source_updated_at"] = ""

    out["team_name"] = out["team_name"].fillna("").astype(str).str.strip()
    out["team_id"] = to_int_series(out["team_id"])
    out["team_abbreviation"] = out["team_abbreviation"].fillna("").astype(str).str.strip()
    out["team_roster_type"] = out["team_roster_type"].fillna("").astype(str).str.strip()
    out["team_source_updated_at"] = out["team_source_updated_at"].fillna("").astype(str).str.strip()
    return out


def main() -> None:
    parser = argparse.ArgumentParser(description="Sync MLB player universe/current lookup CSVs from pybaseball.")
    parser.add_argument("--output-dir", default="data", help="Output directory for CSV files (default: data)")
    parser.add_argument(
        "--active-within-years",
        type=int,
        default=1,
        help="Current-player filter: keep players with mlb_played_last >= (current_year - N). Default: 1",
    )
    parser.add_argument(
        "--season",
        type=int,
        default=datetime.now(timezone.utc).year,
        help="Season for MLB roster assignment lookup (default: current UTC year).",
    )
    parser.add_argument(
        "--roster-types",
        default="40Man,active",
        help="Comma-separated roster types to try in priority order (default: 40Man,active).",
    )
    parser.add_argument(
        "--skip-team-sync",
        action="store_true",
        help="Skip MLB StatsAPI roster fetch and output only pybaseball fields.",
    )
    args = parser.parse_args()

    output_dir = Path(args.output_dir).resolve()
    output_dir.mkdir(parents=True, exist_ok=True)

    source_updated_at = datetime.now(timezone.utc).isoformat()
    print("Fetching Chadwick register via pybaseball...")
    raw = chadwick_register()

    universe = normalize_register(raw, source_updated_at=source_updated_at)
    current = build_current_players(universe, active_within_years=args.active_within_years)

    if args.skip_team_sync:
        print("Skipping MLB team assignment sync (--skip-team-sync).")
        current = attach_team_assignments(current, assignments_df=pd.DataFrame())
    else:
        roster_types = [part.strip() for part in str(args.roster_types).split(",") if part.strip()]
        try:
            assignments = fetch_mlb_roster_assignments(
                season=int(args.season),
                roster_types=roster_types,
                source_updated_at=source_updated_at,
            )
            current = attach_team_assignments(current, assignments_df=assignments)
            assigned_count = int(current["team_name"].astype(str).str.len().gt(0).sum())
            print(f"Attached MLB team assignments for {assigned_count:,} current players.")
        except Exception as exc:
            print(f"WARNING: MLB team assignment sync failed: {exc}")
            current = attach_team_assignments(current, assignments_df=pd.DataFrame())

    universe_path = output_dir / "mlb_player_universe.csv"
    current_path = output_dir / "mlb_current_players.csv"
    universe.to_csv(universe_path, index=False)
    current.to_csv(current_path, index=False)

    print(f"Wrote universe: {len(universe):,} players -> {universe_path}")
    print(f"Wrote current:  {len(current):,} players -> {current_path}")
    print(f"Current cutoff uses mlb_played_last >= current_year - {max(0, int(args.active_within_years))}")


if __name__ == "__main__":
    main()
