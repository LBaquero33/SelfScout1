#!/usr/bin/env python3
"""
Build MiLB team and player lookup CSVs from MLB Stats API.

Outputs:
  - data/milb_teams.csv
  - data/milb_current_players.csv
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

import pandas as pd


def fetch_json(url: str, timeout_sec: int = 25, attempts: int = 3) -> dict:
    last_err: Exception | None = None
    for attempt in range(1, attempts + 1):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "SelfScout-MiLB-Lookup/1.0"})
            with urllib.request.urlopen(req, timeout=timeout_sec) as resp:
                payload = resp.read().decode("utf-8")
            return json.loads(payload)
        except (urllib.error.URLError, urllib.error.HTTPError, TimeoutError, json.JSONDecodeError) as err:
            last_err = err
            if attempt < attempts:
                time.sleep(0.4 * attempt)
    if last_err is None:
        raise RuntimeError("Unknown HTTP error while fetching JSON.")
    raise RuntimeError(str(last_err))


def to_int(series: pd.Series) -> pd.Series:
    return pd.to_numeric(series, errors="coerce").astype("Int64")


def parse_team_rows(payload: dict, season: int, source_updated_at: str) -> pd.DataFrame:
    teams = payload.get("teams", []) if isinstance(payload, dict) else []
    if not isinstance(teams, list) or len(teams) == 0:
        return pd.DataFrame(
            columns=[
                "team_name",
                "team_id",
                "abbreviation",
                "sport_id",
                "sport_name",
                "league_id",
                "league_name",
                "division_id",
                "division_name",
                "parent_org_id",
                "parent_org_name",
                "season",
                "source",
                "source_updated_at",
            ]
        )

    rows: list[dict] = []
    for team in teams:
        if not isinstance(team, dict):
            continue
        team_name = str(team.get("name", "")).strip()
        if not team_name:
            continue
        try:
            team_id = int(team.get("id"))
        except (TypeError, ValueError):
            continue
        league = team.get("league") or {}
        division = team.get("division") or {}
        sport = team.get("sport") or {}
        rows.append(
            {
                "team_name": team_name,
                "team_id": team_id,
                "abbreviation": str(team.get("abbreviation", "")).strip(),
                "sport_id": sport.get("id"),
                "sport_name": str(sport.get("name", "")).strip(),
                "league_id": league.get("id"),
                "league_name": str(league.get("name", "")).strip(),
                "division_id": division.get("id"),
                "division_name": str(division.get("name", "")).strip(),
                "parent_org_id": team.get("parentOrgId"),
                "parent_org_name": str(team.get("parentOrgName", "")).strip(),
                "season": int(season),
                "source": "mlb_statsapi_milb_rosters",
                "source_updated_at": source_updated_at,
            }
        )

    if not rows:
        return pd.DataFrame(
            columns=[
                "team_name",
                "team_id",
                "abbreviation",
                "sport_id",
                "sport_name",
                "league_id",
                "league_name",
                "division_id",
                "division_name",
                "parent_org_id",
                "parent_org_name",
                "season",
                "source",
                "source_updated_at",
            ]
        )

    out = pd.DataFrame(rows)
    out["team_id"] = to_int(out["team_id"])
    out["sport_id"] = to_int(out["sport_id"])
    out["league_id"] = to_int(out["league_id"])
    out["division_id"] = to_int(out["division_id"])
    out["parent_org_id"] = to_int(out["parent_org_id"])
    out = out.drop_duplicates(subset=["team_id"]).sort_values(["sport_id", "league_name", "team_name"]).reset_index(drop=True)
    return out


def build_player_rows(teams_df: pd.DataFrame, season: int, source_updated_at: str, sleep_ms: int = 0) -> pd.DataFrame:
    if teams_df.empty:
        return pd.DataFrame(
            columns=[
                "player_name",
                "key_mlbam",
                "team_name",
                "team_id",
                "abbreviation",
                "sport_id",
                "sport_name",
                "league_name",
                "parent_org_id",
                "parent_org_name",
                "roster_status",
                "position_abbreviation",
                "position_name",
                "season",
                "source",
                "source_updated_at",
            ]
        )

    rows: list[dict] = []
    sleep_sec = max(0.0, float(sleep_ms) / 1000.0)
    total = len(teams_df)
    for idx, team_row in teams_df.reset_index(drop=True).iterrows():
        if (idx + 1) % 25 == 0 or (idx + 1) == total:
            print(f"  roster {idx + 1}/{total}")

        team_id = int(team_row["team_id"])
        team_name = str(team_row["team_name"])
        roster_url = f"https://statsapi.mlb.com/api/v1/teams/{team_id}/roster?season={int(season)}"
        try:
            payload = fetch_json(roster_url, attempts=2)
        except Exception:
            if sleep_sec > 0:
                time.sleep(sleep_sec)
            continue

        roster_rows = payload.get("roster", []) if isinstance(payload, dict) else []
        if not isinstance(roster_rows, list):
            roster_rows = []

        for row in roster_rows:
            if not isinstance(row, dict):
                continue
            person = row.get("person") or {}
            position = row.get("position") or {}
            status = row.get("status") or {}
            player_name = str(person.get("fullName", "")).strip()
            if not player_name:
                continue
            try:
                key_mlbam = int(person.get("id"))
            except (TypeError, ValueError):
                key_mlbam = None

            rows.append(
                {
                    "player_name": player_name,
                    "key_mlbam": key_mlbam,
                    "team_name": team_name,
                    "team_id": int(team_row["team_id"]),
                    "abbreviation": str(team_row.get("abbreviation", "") or "").strip(),
                    "sport_id": int(team_row["sport_id"]) if pd.notna(team_row["sport_id"]) else None,
                    "sport_name": str(team_row.get("sport_name", "") or "").strip(),
                    "league_name": str(team_row.get("league_name", "") or "").strip(),
                    "parent_org_id": int(team_row["parent_org_id"]) if pd.notna(team_row["parent_org_id"]) else None,
                    "parent_org_name": str(team_row.get("parent_org_name", "") or "").strip(),
                    "roster_status": str(status.get("description", "")).strip(),
                    "position_abbreviation": str(position.get("abbreviation", "")).strip(),
                    "position_name": str(position.get("name", "")).strip(),
                    "season": int(season),
                    "source": "mlb_statsapi_milb_rosters",
                    "source_updated_at": source_updated_at,
                }
            )

        if sleep_sec > 0:
            time.sleep(sleep_sec)

    if not rows:
        return pd.DataFrame(
            columns=[
                "player_name",
                "key_mlbam",
                "team_name",
                "team_id",
                "abbreviation",
                "sport_id",
                "sport_name",
                "league_name",
                "parent_org_id",
                "parent_org_name",
                "roster_status",
                "position_abbreviation",
                "position_name",
                "season",
                "source",
                "source_updated_at",
            ]
        )

    out = pd.DataFrame(rows)
    out["key_mlbam"] = to_int(out["key_mlbam"])
    out["team_id"] = to_int(out["team_id"])
    out["sport_id"] = to_int(out["sport_id"])
    out["parent_org_id"] = to_int(out["parent_org_id"])

    dedupe_key = (
        out["player_name"].astype(str).str.strip().str.lower()
        + "|"
        + out["team_name"].astype(str).str.strip().str.lower()
        + "|"
        + out["key_mlbam"].astype(str)
    )
    out = out.loc[~dedupe_key.duplicated()].copy()
    out = out.sort_values(["player_name", "team_name", "sport_id"], na_position="last").reset_index(drop=True)
    return out


def main() -> None:
    parser = argparse.ArgumentParser(description="Sync MiLB team/player lookup CSVs from MLB StatsAPI.")
    parser.add_argument("--output-dir", default="data", help="Output directory for CSV files (default: data)")
    parser.add_argument(
        "--season",
        type=int,
        default=datetime.now(timezone.utc).year,
        help="Season for MiLB rosters (default: current UTC year).",
    )
    parser.add_argument(
        "--sport-ids",
        default="11,12,13,14,16",
        help="Comma-separated MiLB sport IDs to include (default: 11,12,13,14,16).",
    )
    parser.add_argument(
        "--max-teams",
        type=int,
        default=0,
        help="Optional limit on team count for faster test runs (0 = no limit).",
    )
    parser.add_argument(
        "--sleep-ms",
        type=int,
        default=0,
        help="Delay between roster calls in milliseconds (default: 0).",
    )
    args = parser.parse_args()

    output_dir = Path(args.output_dir).resolve()
    output_dir.mkdir(parents=True, exist_ok=True)

    source_updated_at = datetime.now(timezone.utc).isoformat()
    sport_ids = [part.strip() for part in str(args.sport_ids).split(",") if part.strip()]
    if not sport_ids:
        sport_ids = ["11", "12", "13", "14", "16"]

    teams_url = (
        "https://statsapi.mlb.com/api/v1/teams?"
        + urllib.parse.urlencode({"sportIds": ",".join(sport_ids), "season": int(args.season)})
    )
    print(f"Fetching MiLB teams for season {int(args.season)} (sportIds={','.join(sport_ids)})...")
    teams_payload = fetch_json(teams_url)
    teams_df = parse_team_rows(teams_payload, season=int(args.season), source_updated_at=source_updated_at)
    if teams_df.empty:
        raise RuntimeError("No MiLB teams returned from StatsAPI.")

    if int(args.max_teams) > 0 and int(args.max_teams) < len(teams_df):
        teams_df = teams_df.iloc[: int(args.max_teams)].copy()
        print(f"Limiting to first {len(teams_df)} teams for this run.")

    print(f"Fetching MiLB rosters for {len(teams_df)} teams...")
    players_df = build_player_rows(
        teams_df=teams_df,
        season=int(args.season),
        source_updated_at=source_updated_at,
        sleep_ms=int(args.sleep_ms),
    )

    teams_path = output_dir / "milb_teams.csv"
    players_path = output_dir / "milb_current_players.csv"
    teams_df.to_csv(teams_path, index=False)
    players_df.to_csv(players_path, index=False)

    print(f"Wrote teams:   {len(teams_df):,} -> {teams_path}")
    print(f"Wrote players: {len(players_df):,} -> {players_path}")


if __name__ == "__main__":
    main()

