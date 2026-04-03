#!/usr/bin/env python3
"""
Build basic player stat tables from pybaseball for profile display.

Outputs:
  - data/pybaseball_batting_basic.csv
  - data/pybaseball_pitching_basic.csv
"""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
from pathlib import Path

import pandas as pd
import pybaseball as pb


def to_int(series: pd.Series) -> pd.Series:
    return pd.to_numeric(series, errors="coerce").astype("Int64")


def normalize_name(series: pd.Series) -> pd.Series:
    return series.fillna("").astype(str).str.strip()


def safe_col(df: pd.DataFrame, name: str, default=""):
    if name in df.columns:
        return df[name]
    return pd.Series([default] * len(df))


def load_csv_if_exists(path: Path) -> pd.DataFrame:
    if not path.exists():
        return pd.DataFrame()
    try:
        out = pd.read_csv(path)
        if not isinstance(out, pd.DataFrame):
            return pd.DataFrame()
        return out
    except Exception:
        return pd.DataFrame()


def build_fg_to_mlbam_map() -> pd.DataFrame:
    reg = pb.chadwick_register()
    if not isinstance(reg, pd.DataFrame) or reg.empty:
        return pd.DataFrame(columns=["key_fangraphs", "key_mlbam", "player_name"])

    out = pd.DataFrame(
        {
            "name_first": normalize_name(safe_col(reg, "name_first")),
            "name_last": normalize_name(safe_col(reg, "name_last")),
            "key_fangraphs": to_int(safe_col(reg, "key_fangraphs")),
            "key_mlbam": to_int(safe_col(reg, "key_mlbam")),
        }
    )
    out["player_name"] = (out["name_first"] + " " + out["name_last"]).str.replace(r"\s+", " ", regex=True).str.strip()
    out = out[out["key_fangraphs"].notna()].copy()
    out = out.sort_values(["key_fangraphs", "key_mlbam"], na_position="last")
    out = out.drop_duplicates(subset=["key_fangraphs"], keep="first")
    out = out[["key_fangraphs", "key_mlbam", "player_name"]].reset_index(drop=True)
    return out


def build_batting_basic(season: int, fg_map: pd.DataFrame, source_updated_at: str) -> pd.DataFrame:
    raw = pb.batting_stats(season, qual=0)
    if not isinstance(raw, pd.DataFrame) or raw.empty:
        return pd.DataFrame(columns=[
            "season",
            "player_name",
            "key_mlbam",
            "idfg",
            "team",
            "age",
            "g",
            "pa",
            "ab",
            "h",
            "hr",
            "r",
            "rbi",
            "bb",
            "so",
            "avg",
            "obp",
            "slg",
            "ops",
            "bb_pct",
            "k_pct",
            "wrc_plus",
            "war",
            "source",
            "source_updated_at",
        ])

    base = pd.DataFrame(
        {
            "season": int(season),
            "player_name": normalize_name(safe_col(raw, "Name")),
            "idfg": to_int(safe_col(raw, "IDfg")),
            "team": normalize_name(safe_col(raw, "Team")),
            "age": to_int(safe_col(raw, "Age")),
            "g": to_int(safe_col(raw, "G")),
            "pa": to_int(safe_col(raw, "PA")),
            "ab": to_int(safe_col(raw, "AB")),
            "h": to_int(safe_col(raw, "H")),
            "hr": to_int(safe_col(raw, "HR")),
            "r": to_int(safe_col(raw, "R")),
            "rbi": to_int(safe_col(raw, "RBI")),
            "bb": to_int(safe_col(raw, "BB")),
            "so": to_int(safe_col(raw, "SO")),
            "avg": safe_col(raw, "AVG"),
            "obp": safe_col(raw, "OBP"),
            "slg": safe_col(raw, "SLG"),
            "ops": safe_col(raw, "OPS"),
            "bb_pct": safe_col(raw, "BB%"),
            "k_pct": safe_col(raw, "K%"),
            "wrc_plus": safe_col(raw, "wRC+"),
            "war": safe_col(raw, "WAR"),
        }
    )

    out = base.merge(fg_map[["key_fangraphs", "key_mlbam"]], how="left", left_on="idfg", right_on="key_fangraphs")
    out = out.drop(columns=["key_fangraphs"], errors="ignore")
    out["key_mlbam"] = to_int(out["key_mlbam"])
    out["source"] = "pybaseball_batting_stats"
    out["source_updated_at"] = source_updated_at

    dedupe_key = (
        out["player_name"].astype(str).str.lower().str.strip()
        + "|"
        + out["idfg"].astype(str)
        + "|"
        + out["season"].astype(str)
    )
    out = out.loc[~dedupe_key.duplicated()].copy()
    out = out.sort_values(["player_name", "team"], na_position="last").reset_index(drop=True)
    return out


def build_pitching_basic(season: int, fg_map: pd.DataFrame, source_updated_at: str) -> pd.DataFrame:
    raw = pb.pitching_stats(season, qual=0)
    if not isinstance(raw, pd.DataFrame) or raw.empty:
        return pd.DataFrame(columns=[
            "season",
            "player_name",
            "key_mlbam",
            "idfg",
            "team",
            "age",
            "g",
            "gs",
            "w",
            "l",
            "sv",
            "hld",
            "ip",
            "h",
            "er",
            "bb",
            "so",
            "era",
            "fip",
            "xfip",
            "whip",
            "k_per_9",
            "bb_per_9",
            "k_minus_bb_pct",
            "war",
            "source",
            "source_updated_at",
        ])

    base = pd.DataFrame(
        {
            "season": int(season),
            "player_name": normalize_name(safe_col(raw, "Name")),
            "idfg": to_int(safe_col(raw, "IDfg")),
            "team": normalize_name(safe_col(raw, "Team")),
            "age": to_int(safe_col(raw, "Age")),
            "g": to_int(safe_col(raw, "G")),
            "gs": to_int(safe_col(raw, "GS")),
            "w": to_int(safe_col(raw, "W")),
            "l": to_int(safe_col(raw, "L")),
            "sv": to_int(safe_col(raw, "SV")),
            "hld": to_int(safe_col(raw, "HLD")),
            "ip": safe_col(raw, "IP"),
            "h": to_int(safe_col(raw, "H")),
            "er": to_int(safe_col(raw, "ER")),
            "bb": to_int(safe_col(raw, "BB")),
            "so": to_int(safe_col(raw, "SO")),
            "era": safe_col(raw, "ERA"),
            "fip": safe_col(raw, "FIP"),
            "xfip": safe_col(raw, "xFIP"),
            "whip": safe_col(raw, "WHIP"),
            "k_per_9": safe_col(raw, "K/9"),
            "bb_per_9": safe_col(raw, "BB/9"),
            "k_minus_bb_pct": safe_col(raw, "K-BB%"),
            "war": safe_col(raw, "WAR"),
        }
    )

    out = base.merge(fg_map[["key_fangraphs", "key_mlbam"]], how="left", left_on="idfg", right_on="key_fangraphs")
    out = out.drop(columns=["key_fangraphs"], errors="ignore")
    out["key_mlbam"] = to_int(out["key_mlbam"])
    out["source"] = "pybaseball_pitching_stats"
    out["source_updated_at"] = source_updated_at

    dedupe_key = (
        out["player_name"].astype(str).str.lower().str.strip()
        + "|"
        + out["idfg"].astype(str)
        + "|"
        + out["season"].astype(str)
    )
    out = out.loc[~dedupe_key.duplicated()].copy()
    out = out.sort_values(["player_name", "team"], na_position="last").reset_index(drop=True)
    return out


def main() -> None:
    parser = argparse.ArgumentParser(description="Sync pybaseball basic stat CSVs.")
    parser.add_argument("--output-dir", default="data", help="Output directory (default: data)")
    parser.add_argument(
        "--season",
        type=int,
        default=None,
        help="Single season to sync (overrides --season-start/--season-end)",
    )
    parser.add_argument(
        "--season-start",
        type=int,
        default=datetime.now(timezone.utc).year - 3,
        help="Start season for range sync (default: current_year-3)",
    )
    parser.add_argument(
        "--season-end",
        type=int,
        default=datetime.now(timezone.utc).year - 1,
        help="End season for range sync (default: current_year-1)",
    )
    args = parser.parse_args()

    output_dir = Path(args.output_dir).resolve()
    output_dir.mkdir(parents=True, exist_ok=True)
    batting_path = output_dir / "pybaseball_batting_basic.csv"
    pitching_path = output_dir / "pybaseball_pitching_basic.csv"
    existing_batting = load_csv_if_exists(batting_path)
    existing_pitching = load_csv_if_exists(pitching_path)

    source_updated_at = datetime.now(timezone.utc).isoformat()
    if args.season is not None:
        season_start = int(args.season)
        season_end = int(args.season)
    else:
        season_start = int(args.season_start)
        season_end = int(args.season_end)

    if season_start > season_end:
        season_start, season_end = season_end, season_start

    seasons = list(range(season_start, season_end + 1))
    print(f"Building pybaseball basic stats for seasons {season_start}-{season_end}...")
    fg_map = build_fg_to_mlbam_map()

    batting_frames = []
    pitching_frames = []

    for season in seasons:
        print(f"  syncing season {season}...")
        try:
            batting_frames.append(build_batting_basic(season=season, fg_map=fg_map, source_updated_at=source_updated_at))
        except Exception as exc:
            print(f"  WARNING batting season {season} failed: {type(exc).__name__}: {exc}")
        try:
            pitching_frames.append(build_pitching_basic(season=season, fg_map=fg_map, source_updated_at=source_updated_at))
        except Exception as exc:
            print(f"  WARNING pitching season {season} failed: {type(exc).__name__}: {exc}")

    batting = pd.concat(batting_frames, ignore_index=True, sort=False) if len(batting_frames) > 0 else pd.DataFrame()
    pitching = pd.concat(pitching_frames, ignore_index=True, sort=False) if len(pitching_frames) > 0 else pd.DataFrame()

    if isinstance(batting, pd.DataFrame) and not batting.empty:
        batting = batting.sort_values(["season", "player_name", "team"], ascending=[False, True, True], na_position="last").reset_index(drop=True)
    if isinstance(pitching, pd.DataFrame) and not pitching.empty:
        pitching = pitching.sort_values(["season", "player_name", "team"], ascending=[False, True, True], na_position="last").reset_index(drop=True)

    if (not isinstance(batting, pd.DataFrame) or batting.empty) and isinstance(existing_batting, pd.DataFrame) and not existing_batting.empty:
        print("WARNING batting sync produced 0 rows; preserving existing pybaseball_batting_basic.csv")
        batting = existing_batting
    if (not isinstance(pitching, pd.DataFrame) or pitching.empty) and isinstance(existing_pitching, pd.DataFrame) and not existing_pitching.empty:
        print("WARNING pitching sync produced 0 rows; preserving existing pybaseball_pitching_basic.csv")
        pitching = existing_pitching

    batting.to_csv(batting_path, index=False)
    pitching.to_csv(pitching_path, index=False)

    print(f"Wrote batting basics:  {len(batting):,} -> {batting_path}")
    print(f"Wrote pitching basics: {len(pitching):,} -> {pitching_path}")


if __name__ == "__main__":
    main()
