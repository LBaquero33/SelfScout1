#!/usr/bin/env python3
"""
Build advanced Statcast-derived hitter and pitcher tables for SelfScout.

Uses:
  - pybaseball.statcast (league-wide pull by date range)
  - pybaseball.statcast_batter (optional targeted batter pulls)
  - pybaseball.statcast_pitcher (optional targeted pitcher pulls)

Outputs:
  - data/pybaseball_statcast_hitting_advanced.csv
  - data/pybaseball_statcast_pitching_advanced.csv
  - data/pybaseball_statcast_batter_percentiles.csv
  - data/pybaseball_statcast_pitcher_percentiles.csv
  - data/pybaseball_statcast_batter_expected.csv
  - data/pybaseball_statcast_pitcher_expected.csv
  - data/pybaseball_statcast_batter_targets_advanced.csv
  - data/pybaseball_statcast_pitcher_targets_advanced.csv
  - data/pybaseball_statcast_target_status.csv
"""

from __future__ import annotations

import argparse
import time
from datetime import date, datetime, timedelta, timezone
import json
from pathlib import Path
from typing import Callable, Iterable, Sequence
from urllib.request import urlopen

import numpy as np
import pandas as pd
import pybaseball as pb


SWING_DESCRIPTIONS = {
    "swinging_strike",
    "swinging_strike_blocked",
    "foul",
    "foul_tip",
    "foul_bunt",
    "hit_into_play",
    "hit_into_play_no_out",
    "hit_into_play_score",
}
WHIFF_DESCRIPTIONS = {"swinging_strike", "swinging_strike_blocked"}
CONTACT_DESCRIPTIONS = {
    "foul",
    "foul_tip",
    "foul_bunt",
    "hit_into_play",
    "hit_into_play_no_out",
    "hit_into_play_score",
}
CALLED_STRIKE_DESCRIPTIONS = {"called_strike"}
WALK_EVENTS = {"walk", "intent_walk"}
HIT_EVENTS = {"single", "double", "triple", "home_run"}
FASTBALL_TYPES = {"FF", "FT", "SI", "FC"}
SAC_BUNT_EVENTS = {"sac_bunt"}
SAC_FLY_EVENTS = {"sac_fly"}
CATCHER_INTERF_EVENTS = {"catcher_interf"}


def normalize_pitch_movement_type_series(pitch_type: pd.Series, pitch_name: pd.Series) -> pd.Series:
    pt = pitch_type.fillna("").astype(str).str.strip().str.upper()
    pn = pitch_name.fillna("").astype(str).str.strip().str.lower()
    out = pt.copy()
    out = out.mask(out.eq("CS"), "CU")
    out = out.mask(out.eq("KC"), "CU")
    out = out.mask(out.eq("SV"), "SL")
    out = out.mask(out.eq("FO"), "FS")
    out = out.mask(out.eq("SC"), "FC")
    out = out.mask(out.eq("EP"), "CU")
    out = out.mask(pn.str.contains("sweeper", na=False), "ST")
    return out


def statcast_zone_distance_inches(plate_x: pd.Series, plate_z: pd.Series, sz_top: pd.Series, sz_bot: pd.Series) -> pd.Series:
    px = to_float(plate_x)
    pz = to_float(plate_z)
    top = to_float(sz_top)
    bot = to_float(sz_bot)

    top = top.where(top.notna(), 3.50)
    bot = bot.where(bot.notna(), 1.50)
    bad_zone = top.isna() | bot.isna() | (top <= bot)
    top = top.where(~bad_zone, 3.50)
    bot = bot.where(~bad_zone, 1.50)

    dx = pd.concat([pd.Series(0.0, index=px.index), -0.83 - px, px - 0.83], axis=1).max(axis=1)
    dy = pd.concat([pd.Series(0.0, index=pz.index), bot - pz, pz - top], axis=1).max(axis=1)
    dist = np.sqrt((dx * dx) + (dy * dy)) * 12.0
    dist = dist.where(px.notna() & pz.notna(), np.nan)
    return dist


def competitive_threshold_inches_for_pitch(pt: pd.Series) -> pd.Series:
    key = pt.fillna("").astype(str).str.strip().str.upper()
    out = pd.Series(4.2, index=key.index, dtype="float64")
    out = out.where(~key.isin(["FF", "SI", "FC"]), 1.5)
    out = out.where(~key.isin(["CH"]), 2.0)
    out = out.where(~key.isin(["FS"]), 2.5)
    out = out.where(~key.isin(["SL", "ST"]), 3.7)
    out = out.where(key.ne(""), 4.2)
    return out


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Build advanced Statcast summary CSVs for SelfScout.")
    parser.add_argument("--output-dir", default="data", help="Output folder (default: data)")
    parser.add_argument("--season", type=int, default=None, help="Single season (ex: 2025)")
    parser.add_argument("--season-start", type=int, default=None, help="Season range start (used with --season-end)")
    parser.add_argument("--season-end", type=int, default=None, help="Season range end (used with --season-start)")
    parser.add_argument(
        "--rolling-seasons",
        type=int,
        default=None,
        help="Dynamic season window ending at current year (ex: 2 = current year + previous year)",
    )
    parser.add_argument("--start-date", default=None, help="Explicit start date YYYY-MM-DD (overrides season flags)")
    parser.add_argument("--end-date", default=None, help="Explicit end date YYYY-MM-DD (overrides season flags)")
    parser.add_argument(
        "--include-spring-training",
        action="store_true",
        help="When season flags are used, include Spring Training window (starts Feb 15 instead of Mar 1).",
    )
    parser.add_argument("--chunk-days", type=int, default=7, help="Days per statcast pull chunk (default: 7)")
    parser.add_argument("--sleep-ms", type=int, default=0, help="Sleep between API pulls in milliseconds")
    parser.add_argument(
        "--no-cache",
        action="store_true",
        help="Disable cache/resume behavior and rebuild outputs from requested ranges only",
    )
    parser.add_argument(
        "--skip-league-statcast",
        action="store_true",
        help="Skip league-wide statcast pulls and only run targeted batter/pitcher pulls",
    )
    parser.add_argument(
        "--batter-ids",
        default="",
        help="Optional comma-separated MLBAM batter IDs for targeted statcast_batter pulls",
    )
    parser.add_argument(
        "--pitcher-ids",
        default="",
        help="Optional comma-separated MLBAM pitcher IDs for targeted statcast_pitcher pulls",
    )
    return parser.parse_args()


def parse_iso_date(value: str) -> date:
    return datetime.strptime(value, "%Y-%m-%d").date()


def season_date_bounds(season: int, include_spring_training: bool = False) -> tuple[date, date]:
    start = date(int(season), 2, 15) if bool(include_spring_training) else date(int(season), 3, 1)
    end = date(int(season), 11, 30)
    today = datetime.now(timezone.utc).date()
    if end > today:
        end = today
    if start > end:
        start = end
    return start, end


def has_regular_season_started(season: int) -> bool:
    """Returns True once MLB regular season games for `season` have reached/started."""
    today = datetime.now(timezone.utc).date()
    endpoint = (
        "https://statsapi.mlb.com/api/v1/schedule"
        f"?sportId=1&gameType=R&season={int(season)}&startDate={int(season)}-03-01&endDate={int(season)}-05-15"
    )
    try:
        with urlopen(endpoint, timeout=8) as resp:
            payload = json.loads(resp.read().decode("utf-8"))
        dates = payload.get("dates", []) if isinstance(payload, dict) else []
        first_game_date: date | None = None
        for item in dates:
            ds = str(item.get("date", "")).strip()
            if not ds:
                continue
            try:
                dt = parse_iso_date(ds)
            except Exception:
                continue
            if first_game_date is None or dt < first_game_date:
                first_game_date = dt
        if first_game_date is None:
            return False
        return today >= first_game_date
    except Exception:
        # Network failures should not break sync; keep conservative default.
        return False


def resolve_date_ranges(args: argparse.Namespace) -> list[tuple[date, date]]:
    if args.rolling_seasons is not None:
        n = int(args.rolling_seasons)
        if n < 1:
            raise ValueError("--rolling-seasons must be >= 1")
        current_year = datetime.now(timezone.utc).year
        years = range(current_year - n + 1, current_year + 1)
        return [season_date_bounds(season, include_spring_training=bool(args.include_spring_training)) for season in years]

    if args.start_date and args.end_date:
        start = parse_iso_date(args.start_date)
        end = parse_iso_date(args.end_date)
        if start > end:
            raise ValueError("--start-date must be <= --end-date")
        return [(start, end)]

    if args.season is not None:
        return [season_date_bounds(int(args.season), include_spring_training=bool(args.include_spring_training))]

    if args.season_start is not None or args.season_end is not None:
        if args.season_start is None or args.season_end is None:
            raise ValueError("Use --season-start and --season-end together.")
        lo = int(args.season_start)
        hi = int(args.season_end)
        if lo > hi:
            raise ValueError("--season-start must be <= --season-end")
        return [
            season_date_bounds(season, include_spring_training=bool(args.include_spring_training))
            for season in range(lo, hi + 1)
        ]

    # Default: current season once regular season starts; otherwise previous completed season.
    current_year = datetime.now(timezone.utc).year
    default_season = current_year if has_regular_season_started(current_year) else (current_year - 1)
    return [season_date_bounds(default_season, include_spring_training=False)]


def parse_id_list(raw: str) -> list[int]:
    if not raw:
        return []
    out: list[int] = []
    for piece in str(raw).split(","):
        txt = piece.strip()
        if not txt:
            continue
        try:
            out.append(int(txt))
        except ValueError:
            continue
    deduped = sorted(set(out))
    return deduped


def load_csv_if_exists(path: Path) -> pd.DataFrame:
    if not path.exists():
        return pd.DataFrame()
    try:
        out = pd.read_csv(path)
        if not isinstance(out, pd.DataFrame):
            return pd.DataFrame()
        return out
    except Exception:  # noqa: BLE001
        return pd.DataFrame()


def dedupe_pitch_events(df: pd.DataFrame) -> pd.DataFrame:
    if not isinstance(df, pd.DataFrame) or df.empty:
        return pd.DataFrame()

    out = df.copy()
    if "game_date" in out.columns:
        out["game_date"] = pd.to_datetime(out["game_date"], errors="coerce").dt.strftime("%Y-%m-%d")

    # `sv_id` is globally unique when present; fallback to game-level pitch keys.
    subset = [k for k in ["sv_id", "game_pk", "at_bat_number", "pitch_number", "pitcher", "batter"] if k in out.columns]
    if subset:
        out = out.drop_duplicates(subset=subset, keep="first")
    if "season" in out.columns and "game_date" in out.columns:
        out = out.sort_values(["season", "game_date"], ascending=[False, False])
    elif "game_date" in out.columns:
        out = out.sort_values(["game_date"], ascending=[False])
    out = out.reset_index(drop=True)
    return out


def safe_col(df: pd.DataFrame, name: str, default="") -> pd.Series:
    if name in df.columns:
        return df[name]
    return pd.Series([default] * len(df), index=df.index)


def to_int(series: pd.Series) -> pd.Series:
    return pd.to_numeric(series, errors="coerce").astype("Int64")


def to_float(series: pd.Series) -> pd.Series:
    return pd.to_numeric(series, errors="coerce")


def safe_rate(num: pd.Series, den: pd.Series) -> pd.Series:
    den2 = den.where(den > 0, pd.NA)
    return num / den2


def empty_statcast_frame() -> pd.DataFrame:
    return pd.DataFrame()


def pull_statcast_range(
    start: date,
    end: date,
    chunk_days: int,
    sleep_ms: int = 0,
    attempts: int = 3,
) -> pd.DataFrame:
    if start > end:
        return empty_statcast_frame()
    if chunk_days < 1:
        chunk_days = 7

    frames: list[pd.DataFrame] = []
    cursor = start
    one_day = timedelta(days=1)
    step = timedelta(days=int(chunk_days) - 1)

    while cursor <= end:
        chunk_end = min(end, cursor + step)
        last_err: Exception | None = None
        pulled: pd.DataFrame | None = None

        for attempt in range(1, attempts + 1):
            try:
                df = pb.statcast(cursor.isoformat(), chunk_end.isoformat())
                if isinstance(df, pd.DataFrame):
                    pulled = df
                    break
            except Exception as exc:  # noqa: BLE001
                last_err = exc
                if attempt < attempts:
                    time.sleep(0.45 * attempt)

        if pulled is None:
            msg = str(last_err) if last_err is not None else "Unknown statcast pull failure."
            raise RuntimeError(f"statcast pull failed for {cursor}..{chunk_end}: {msg}")

        if not pulled.empty:
            frames.append(pulled)

        if sleep_ms > 0:
            time.sleep(max(0.0, float(sleep_ms) / 1000.0))
        cursor = chunk_end + one_day

    if not frames:
        return empty_statcast_frame()
    return pd.concat(frames, ignore_index=True, sort=False)


def enrich_common_flags(df: pd.DataFrame) -> pd.DataFrame:
    if df.empty:
        return df.copy()

    out = df.copy()
    out["game_date"] = pd.to_datetime(safe_col(out, "game_date"), errors="coerce")
    out["season"] = to_int(out["game_date"].dt.year)

    out["description"] = safe_col(out, "description").fillna("").astype(str).str.strip().str.lower()
    out["events"] = safe_col(out, "events").fillna("").astype(str).str.strip().str.lower()
    out["bb_type"] = safe_col(out, "bb_type").fillna("").astype(str).str.strip().str.lower()
    out["pitch_type"] = safe_col(out, "pitch_type").fillna("").astype(str).str.strip().str.upper()
    out["pitch_name"] = safe_col(out, "pitch_name").fillna("").astype(str).str.strip()

    out["zone"] = to_int(safe_col(out, "zone"))
    out["release_speed"] = to_float(safe_col(out, "release_speed"))
    out["release_spin_rate"] = to_float(safe_col(out, "release_spin_rate"))
    out["plate_x"] = to_float(safe_col(out, "plate_x"))
    out["plate_z"] = to_float(safe_col(out, "plate_z"))
    out["sz_top"] = to_float(safe_col(out, "sz_top"))
    out["sz_bot"] = to_float(safe_col(out, "sz_bot"))
    out["launch_speed"] = to_float(safe_col(out, "launch_speed"))
    out["launch_angle"] = to_float(safe_col(out, "launch_angle"))
    out["barrel"] = to_int(safe_col(out, "barrel"))
    out["estimated_woba_using_speedangle"] = to_float(safe_col(out, "estimated_woba_using_speedangle"))
    out["estimated_ba_using_speedangle"] = to_float(safe_col(out, "estimated_ba_using_speedangle"))

    out["is_swing"] = out["description"].isin(SWING_DESCRIPTIONS)
    out["is_whiff"] = out["description"].isin(WHIFF_DESCRIPTIONS)
    out["is_contact"] = out["description"].isin(CONTACT_DESCRIPTIONS)
    out["is_called_strike"] = out["description"].isin(CALLED_STRIKE_DESCRIPTIONS)

    out["is_zone"] = out["zone"].between(1, 9, inclusive="both")
    out["is_out_zone"] = out["zone"].notna() & (~out["is_zone"])

    out["is_bbe"] = out["launch_speed"].notna() | out["description"].str.contains("hit_into_play")
    out["is_pa_terminal"] = out["events"].ne("")

    out["is_walk"] = out["events"].isin(WALK_EVENTS)
    out["is_strikeout"] = out["events"].eq("strikeout")
    out["is_hbp"] = out["events"].eq("hit_by_pitch")
    out["is_sac_bunt"] = out["events"].isin(SAC_BUNT_EVENTS)
    out["is_sac_fly"] = out["events"].isin(SAC_FLY_EVENTS)
    out["is_catcher_interf"] = out["events"].isin(CATCHER_INTERF_EVENTS)
    out["is_hit"] = out["events"].isin(HIT_EVENTS)
    out["is_hr"] = out["events"].eq("home_run")
    out["is_single"] = out["events"].eq("single")
    out["is_double"] = out["events"].eq("double")
    out["is_triple"] = out["events"].eq("triple")
    out["is_at_bat"] = out["is_pa_terminal"] & (~(out["is_walk"] | out["is_hbp"] | out["is_sac_bunt"] | out["is_sac_fly"] | out["is_catcher_interf"]))

    out["is_hard_hit"] = out["is_bbe"] & (out["launch_speed"] >= 95.0)
    out["is_sweet_spot"] = out["is_bbe"] & out["launch_angle"].between(8.0, 32.0, inclusive="both")
    out["is_optimal_la"] = out["is_bbe"] & out["launch_angle"].between(10.0, 25.5, inclusive="both")
    # Statcast pitch events expose barrel classification via launch_speed_angle == 6.
    out["is_barrel_bbe"] = out["is_bbe"] & (to_int(safe_col(out, "launch_speed_angle")).fillna(0) == 6)
    out["is_fastball"] = out["pitch_type"].isin(FASTBALL_TYPES)

    out["is_ground_ball"] = out["bb_type"].eq("ground_ball")
    out["is_fly_ball"] = out["bb_type"].eq("fly_ball")
    out["is_line_drive"] = out["bb_type"].eq("line_drive")
    out["is_popup"] = out["bb_type"].eq("popup")

    out["launch_speed_bbe"] = out["launch_speed"].where(out["is_bbe"])
    out["launch_angle_bbe"] = out["launch_angle"].where(out["is_bbe"])
    out["xwoba_bbe"] = out["estimated_woba_using_speedangle"].where(out["is_bbe"])
    out["xba_bbe"] = out["estimated_ba_using_speedangle"].where(out["is_bbe"])
    out["fastball_velocity"] = out["release_speed"].where(out["is_fastball"])

    out["pt_norm"] = normalize_pitch_movement_type_series(out["pitch_type"], out["pitch_name"])
    out["zone_distance_in"] = statcast_zone_distance_inches(out["plate_x"], out["plate_z"], out["sz_top"], out["sz_bot"])
    out["competitive_threshold_in"] = competitive_threshold_inches_for_pitch(out["pt_norm"])
    out["is_competitive_pitch"] = out["zone_distance_in"].notna() & out["competitive_threshold_in"].notna() & (out["zone_distance_in"] <= out["competitive_threshold_in"])

    return out


def infer_name_map(df: pd.DataFrame, id_col: str, name_cols: Sequence[str]) -> pd.DataFrame:
    if df.empty or id_col not in df.columns:
        return pd.DataFrame(columns=[id_col, "player_name"])

    ident = to_int(safe_col(df, id_col))
    work = pd.DataFrame({id_col: ident})
    for col in name_cols:
        if col in df.columns:
            work[col] = safe_col(df, col).fillna("").astype(str).str.strip()

    if len(work.columns) <= 1:
        return pd.DataFrame(columns=[id_col, "player_name"])

    rows: list[dict] = []
    grouped = work[work[id_col].notna()].groupby(id_col, dropna=False)
    for key, part in grouped:
        chosen = ""
        for col in name_cols:
            if col not in part.columns:
                continue
            vals = part[col]
            vals = vals[vals.ne("")]
            if not vals.empty:
                chosen = vals.mode().iat[0]
                break
        rows.append({id_col: int(key), "player_name": chosen})

    return pd.DataFrame(rows)


def summarize_hitters(df: pd.DataFrame, id_col: str = "batter", source: str = "statcast") -> pd.DataFrame:
    columns = [
        "season",
        "batter_id",
        "player_name",
        "pitches_seen",
        "pa",
        "swings",
        "whiffs",
        "contacts",
        "zone_pitches",
        "zone_swings",
        "zone_contacts",
        "chase_opportunities",
        "chase_swings",
        "bbe",
        "hits",
        "hr",
        "at_bats",
        "singles",
        "doubles",
        "triples",
        "so",
        "bb",
        "hbp",
        "hard_hit_bbe",
        "sweet_spot_bbe",
        "optimal_la_bbe",
        "barrels_bbe",
        "avg_exit_velocity",
        "max_exit_velocity",
        "avg_launch_angle",
        "xwoba_bbe",
        "xba_bbe",
        "whiff_rate",
        "contact_rate",
        "zone_contact_rate",
        "chase_rate",
        "k_rate_pa",
        "bb_rate_pa",
        "hard_hit_rate_bbe",
        "sweet_spot_rate_bbe",
        "optimal_la_rate_bbe",
        "barrel_rate_bbe",
        "iso",
        "hr_rate_pa",
        "source",
        "source_updated_at",
    ]
    if df.empty or id_col not in df.columns:
        return pd.DataFrame(columns=columns)

    work = enrich_common_flags(df)
    work["batter_id"] = to_int(safe_col(work, id_col))
    work = work[work["batter_id"].notna() & work["season"].notna()].copy()
    if work.empty:
        return pd.DataFrame(columns=columns)

    grp = work.groupby(["season", "batter_id"], dropna=False)
    out = grp.agg(
        pitches_seen=("description", "size"),
        pa=("is_pa_terminal", "sum"),
        swings=("is_swing", "sum"),
        whiffs=("is_whiff", "sum"),
        contacts=("is_contact", "sum"),
        zone_pitches=("is_zone", "sum"),
        zone_swings=("is_swing", lambda x: ((x) & work.loc[x.index, "is_zone"]).sum()),
        zone_contacts=("is_contact", lambda x: ((x) & work.loc[x.index, "is_zone"]).sum()),
        chase_opportunities=("is_out_zone", "sum"),
        chase_swings=("is_swing", lambda x: ((x) & work.loc[x.index, "is_out_zone"]).sum()),
        bbe=("is_bbe", "sum"),
        hits=("is_hit", "sum"),
        hr=("is_hr", "sum"),
        at_bats=("is_at_bat", "sum"),
        singles=("is_single", "sum"),
        doubles=("is_double", "sum"),
        triples=("is_triple", "sum"),
        so=("is_strikeout", "sum"),
        bb=("is_walk", "sum"),
        hbp=("is_hbp", "sum"),
        hard_hit_bbe=("is_hard_hit", "sum"),
        sweet_spot_bbe=("is_sweet_spot", "sum"),
        optimal_la_bbe=("is_optimal_la", "sum"),
        barrels_bbe=("is_barrel_bbe", "sum"),
        avg_exit_velocity=("launch_speed_bbe", "mean"),
        max_exit_velocity=("launch_speed_bbe", "max"),
        avg_launch_angle=("launch_angle_bbe", "mean"),
        xwoba_bbe=("xwoba_bbe", "mean"),
        xba_bbe=("xba_bbe", "mean"),
    ).reset_index()

    out["whiff_rate"] = safe_rate(out["whiffs"], out["swings"])
    out["contact_rate"] = safe_rate(out["contacts"], out["swings"])
    out["zone_contact_rate"] = safe_rate(out["zone_contacts"], out["zone_swings"])
    out["chase_rate"] = safe_rate(out["chase_swings"], out["chase_opportunities"])
    out["k_rate_pa"] = safe_rate(out["so"], out["pa"])
    out["bb_rate_pa"] = safe_rate(out["bb"], out["pa"])
    out["hard_hit_rate_bbe"] = safe_rate(out["hard_hit_bbe"], out["bbe"])
    out["sweet_spot_rate_bbe"] = safe_rate(out["sweet_spot_bbe"], out["bbe"])
    out["optimal_la_rate_bbe"] = safe_rate(out["optimal_la_bbe"], out["bbe"])
    out["barrel_rate_bbe"] = safe_rate(out["barrels_bbe"], out["bbe"])
    out["iso"] = safe_rate(out["doubles"] + (2.0 * out["triples"]) + (3.0 * out["hr"]), out["at_bats"])
    out["hr_rate_pa"] = safe_rate(out["hr"], out["pa"])

    name_map = infer_name_map(work, "batter_id", ["batter_name"])
    if name_map.empty:
        out["player_name"] = ""
    else:
        out = out.merge(name_map, how="left", on="batter_id")
        out["player_name"] = out["player_name"].fillna("")

    out["source"] = source
    out["source_updated_at"] = datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")
    out = out[columns].sort_values(["season", "pa", "bbe", "player_name"], ascending=[False, False, False, True])
    out = out.reset_index(drop=True)
    return out


def summarize_pitchers(df: pd.DataFrame, id_col: str = "pitcher", source: str = "statcast") -> pd.DataFrame:
    columns = [
        "season",
        "pitcher_id",
        "player_name",
        "pitches_thrown",
        "pa_against",
        "swings_against",
        "whiffs",
        "contacts",
        "called_strikes",
        "csw_count",
        "zone_pitches",
        "zone_swings",
        "zone_contacts",
        "chase_opportunities",
        "chase_swings",
        "bbe_allowed",
        "hits_allowed",
        "hr_allowed",
        "k_against",
        "bb_against",
        "hbp_against",
        "hard_hit_allowed",
        "barrels_allowed",
        "ground_balls_allowed",
        "fly_balls_allowed",
        "line_drives_allowed",
        "popups_allowed",
        "avg_release_speed",
        "avg_fastball_velocity",
        "avg_spin_rate",
        "avg_ev_allowed",
        "max_ev_allowed",
        "avg_launch_angle_allowed",
        "xwoba_allowed",
        "xba_allowed",
        "whiff_rate",
        "contact_rate",
        "csw_rate",
        "zone_contact_rate",
        "chase_rate",
        "k_rate_pa",
        "bb_rate_pa",
        "hard_hit_allowed_rate",
        "barrel_allowed_rate",
        "gb_rate_bbe",
        "ld_rate_bbe",
        "pu_rate_bbe",
        "competitive_pitch_rate",
        "fb_rate_bbe",
        "hr_rate_pa",
        "source",
        "source_updated_at",
    ]
    if df.empty or id_col not in df.columns:
        return pd.DataFrame(columns=columns)

    work = enrich_common_flags(df)
    work["pitcher_id"] = to_int(safe_col(work, id_col))
    work = work[work["pitcher_id"].notna() & work["season"].notna()].copy()
    if work.empty:
        return pd.DataFrame(columns=columns)

    grp = work.groupby(["season", "pitcher_id"], dropna=False)
    out = grp.agg(
        pitches_thrown=("description", "size"),
        pa_against=("is_pa_terminal", "sum"),
        swings_against=("is_swing", "sum"),
        whiffs=("is_whiff", "sum"),
        contacts=("is_contact", "sum"),
        called_strikes=("is_called_strike", "sum"),
        csw_count=("is_whiff", lambda x: (x | work.loc[x.index, "is_called_strike"]).sum()),
        zone_pitches=("is_zone", "sum"),
        zone_swings=("is_swing", lambda x: ((x) & work.loc[x.index, "is_zone"]).sum()),
        zone_contacts=("is_contact", lambda x: ((x) & work.loc[x.index, "is_zone"]).sum()),
        chase_opportunities=("is_out_zone", "sum"),
        chase_swings=("is_swing", lambda x: ((x) & work.loc[x.index, "is_out_zone"]).sum()),
        bbe_allowed=("is_bbe", "sum"),
        hits_allowed=("is_hit", "sum"),
        hr_allowed=("is_hr", "sum"),
        k_against=("is_strikeout", "sum"),
        bb_against=("is_walk", "sum"),
        hbp_against=("is_hbp", "sum"),
        hard_hit_allowed=("is_hard_hit", "sum"),
        barrels_allowed=("is_barrel_bbe", "sum"),
        ground_balls_allowed=("is_ground_ball", "sum"),
        fly_balls_allowed=("is_fly_ball", "sum"),
        line_drives_allowed=("is_line_drive", "sum"),
        popups_allowed=("is_popup", "sum"),
        competitive_pitches=("is_competitive_pitch", "sum"),
        competitive_opportunities=("zone_distance_in", lambda x: x.notna().sum()),
        avg_release_speed=("release_speed", "mean"),
        avg_fastball_velocity=("fastball_velocity", "mean"),
        avg_spin_rate=("release_spin_rate", "mean"),
        avg_ev_allowed=("launch_speed_bbe", "mean"),
        max_ev_allowed=("launch_speed_bbe", "max"),
        avg_launch_angle_allowed=("launch_angle_bbe", "mean"),
        xwoba_allowed=("xwoba_bbe", "mean"),
        xba_allowed=("xba_bbe", "mean"),
    ).reset_index()

    out["whiff_rate"] = safe_rate(out["whiffs"], out["swings_against"])
    out["contact_rate"] = safe_rate(out["contacts"], out["swings_against"])
    out["csw_rate"] = safe_rate(out["csw_count"], out["pitches_thrown"])
    out["zone_contact_rate"] = safe_rate(out["zone_contacts"], out["zone_swings"])
    out["chase_rate"] = safe_rate(out["chase_swings"], out["chase_opportunities"])
    out["k_rate_pa"] = safe_rate(out["k_against"], out["pa_against"])
    out["bb_rate_pa"] = safe_rate(out["bb_against"], out["pa_against"])
    out["hard_hit_allowed_rate"] = safe_rate(out["hard_hit_allowed"], out["bbe_allowed"])
    out["barrel_allowed_rate"] = safe_rate(out["barrels_allowed"], out["bbe_allowed"])
    out["gb_rate_bbe"] = safe_rate(out["ground_balls_allowed"], out["bbe_allowed"])
    out["ld_rate_bbe"] = safe_rate(out["line_drives_allowed"], out["bbe_allowed"])
    out["pu_rate_bbe"] = safe_rate(out["popups_allowed"], out["bbe_allowed"])
    out["competitive_pitch_rate"] = safe_rate(out["competitive_pitches"], out["competitive_opportunities"])
    out["fb_rate_bbe"] = safe_rate(out["fly_balls_allowed"], out["bbe_allowed"])
    out["hr_rate_pa"] = safe_rate(out["hr_allowed"], out["pa_against"])

    name_map = infer_name_map(work, "pitcher_id", ["player_name", "pitcher_name"])
    if name_map.empty:
        out["player_name"] = ""
    else:
        out = out.merge(name_map, how="left", on="pitcher_id")
        out["player_name"] = out["player_name"].fillna("")

    out["source"] = source
    out["source_updated_at"] = datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")
    out = out[columns].sort_values(["season", "pa_against", "bbe_allowed", "player_name"], ascending=[False, False, False, True])
    out = out.reset_index(drop=True)
    return out


def build_bbe_events(df: pd.DataFrame) -> pd.DataFrame:
    columns = [
        "season",
        "game_date",
        "game_pk",
        "batter",
        "pitcher",
        "player_name",
        "events",
        "bb_type",
        "stand",
        "p_throws",
        "pitch_type",
        "hc_x",
        "hc_y",
        "hit_distance_sc",
        "launch_speed",
        "launch_angle",
        "estimated_woba_using_speedangle",
        "estimated_ba_using_speedangle",
    ]
    if df.empty:
        return pd.DataFrame(columns=columns)

    work = enrich_common_flags(df)
    work["batter"] = to_int(safe_col(work, "batter"))
    work["pitcher"] = to_int(safe_col(work, "pitcher"))
    work["hc_x"] = to_float(safe_col(work, "hc_x"))
    work["hc_y"] = to_float(safe_col(work, "hc_y"))
    work["hit_distance_sc"] = to_float(safe_col(work, "hit_distance_sc"))
    work["game_pk"] = to_int(safe_col(work, "game_pk"))
    work["stand"] = safe_col(work, "stand").fillna("").astype(str).str.strip().str.upper()
    work["p_throws"] = safe_col(work, "p_throws").fillna("").astype(str).str.strip().str.upper()

    keep = work["is_bbe"] & work["hc_x"].notna() & work["hc_y"].notna() & work["season"].notna()
    work = work[keep].copy()
    if work.empty:
        return pd.DataFrame(columns=columns)

    out = pd.DataFrame(
        {
            "season": work["season"],
            "game_date": work["game_date"].dt.strftime("%Y-%m-%d"),
            "game_pk": work["game_pk"],
            "batter": work["batter"],
            "pitcher": work["pitcher"],
            "player_name": safe_col(work, "player_name").fillna("").astype(str).str.strip(),
            "events": work["events"],
            "bb_type": work["bb_type"],
            "stand": work["stand"],
            "p_throws": work["p_throws"],
            "pitch_type": work["pitch_type"],
            "hc_x": work["hc_x"],
            "hc_y": work["hc_y"],
            "hit_distance_sc": work["hit_distance_sc"],
            "launch_speed": work["launch_speed"],
            "launch_angle": work["launch_angle"],
            "estimated_woba_using_speedangle": work["estimated_woba_using_speedangle"],
            "estimated_ba_using_speedangle": work["estimated_ba_using_speedangle"],
        }
    )
    out = out[columns].sort_values(["season", "game_date", "game_pk"], ascending=[False, False, False]).reset_index(drop=True)
    return out


def pull_targeted(
    kind: str,
    ids: Iterable[int],
    start: date,
    end: date,
    cache_df: pd.DataFrame | None = None,
    use_cache: bool = True,
    sleep_ms: int = 0,
    attempts: int = 3,
) -> tuple[pd.DataFrame, pd.DataFrame]:
    """
    kind: 'batter' or 'pitcher'
    """
    frames: list[pd.DataFrame] = []
    status_rows: list[dict] = []

    if kind not in {"batter", "pitcher"}:
        raise ValueError("kind must be 'batter' or 'pitcher'")

    fn: Callable[[str, str, int], pd.DataFrame]
    id_col: str
    if kind == "batter":
        fn = pb.statcast_batter
        id_col = "batter"
    else:
        fn = pb.statcast_pitcher
        id_col = "pitcher"

    cache_max_by_id: dict[int, date] = {}
    if use_cache and isinstance(cache_df, pd.DataFrame) and not cache_df.empty and id_col in cache_df.columns and "game_date" in cache_df.columns:
        cache_work = cache_df[[id_col, "game_date"]].copy()
        cache_work[id_col] = to_int(cache_work[id_col])
        cache_work["game_date"] = pd.to_datetime(cache_work["game_date"], errors="coerce").dt.date
        cache_work = cache_work[cache_work[id_col].notna() & cache_work["game_date"].notna()]
        if not cache_work.empty:
            grouped = cache_work.groupby(id_col, dropna=False)["game_date"].max()
            cache_max_by_id = {int(k): v for k, v in grouped.to_dict().items() if isinstance(v, date)}

    for mlbam_id in ids:
        start_eff = start
        if use_cache and int(mlbam_id) in cache_max_by_id:
            start_eff = max(start, cache_max_by_id[int(mlbam_id)] + timedelta(days=1))
        if start_eff > end:
            status_rows.append(
                {
                    "target_type": kind,
                    "mlbam_id": int(mlbam_id),
                    "status": "cached_up_to_date",
                    "rows": 0,
                    "error": "",
                }
            )
            continue

        pulled: pd.DataFrame | None = None
        last_err: Exception | None = None
        for attempt in range(1, attempts + 1):
            try:
                out = fn(start_eff.isoformat(), end.isoformat(), int(mlbam_id))
                if isinstance(out, pd.DataFrame):
                    pulled = out
                    break
            except Exception as exc:  # noqa: BLE001
                last_err = exc
                if attempt < attempts:
                    time.sleep(0.4 * attempt)

        if pulled is None:
            status_rows.append(
                {
                    "target_type": kind,
                    "mlbam_id": int(mlbam_id),
                    "status": "error",
                    "rows": 0,
                    "error": str(last_err) if last_err is not None else "Unknown error",
                }
            )
        else:
            if id_col not in pulled.columns:
                pulled[id_col] = int(mlbam_id)
            else:
                pulled[id_col] = to_int(pulled[id_col]).fillna(int(mlbam_id))
            frames.append(pulled)
            status_rows.append(
                {
                    "target_type": kind,
                    "mlbam_id": int(mlbam_id),
                    "status": "ok",
                    "rows": int(len(pulled)),
                    "error": "",
                }
            )

        if sleep_ms > 0:
            time.sleep(max(0.0, float(sleep_ms) / 1000.0))

    pulls_df = pd.concat(frames, ignore_index=True, sort=False) if frames else pd.DataFrame()
    status_df = pd.DataFrame(status_rows)
    return pulls_df, status_df


def run_with_retries(fetcher: Callable[[], pd.DataFrame], attempts: int = 3, sleep_s: float = 0.5) -> pd.DataFrame:
    last_err: Exception | None = None
    for attempt in range(1, attempts + 1):
        try:
            out = fetcher()
            if isinstance(out, pd.DataFrame):
                return out
        except Exception as exc:  # noqa: BLE001
            last_err = exc
        if attempt < attempts:
            time.sleep(sleep_s * attempt)
    if last_err is not None:
        print(f"Warning: fetch failed after retries: {last_err}")
    return pd.DataFrame()


def normalize_savant_percentiles(df: pd.DataFrame, season: int, source: str) -> pd.DataFrame:
    columns = [
        "season",
        "player_id",
        "player_name",
        "xwoba",
        "xba",
        "exit_velocity",
        "brl_percent",
        "hard_hit_percent",
        "k_percent",
        "bb_percent",
        "whiff_percent",
        "chase_percent",
        "xera",
        "fb_velocity",
        "source",
        "source_updated_at",
    ]
    if not isinstance(df, pd.DataFrame) or df.empty:
        return pd.DataFrame(columns=columns)

    out = pd.DataFrame(
        {
            "season": to_int(safe_col(df, "year")).fillna(int(season)),
            "player_id": to_int(safe_col(df, "player_id")),
            "player_name": safe_col(df, "player_name").fillna("").astype(str).str.strip(),
            "xwoba": to_float(safe_col(df, "xwoba")),
            "xba": to_float(safe_col(df, "xba")),
            "exit_velocity": to_float(safe_col(df, "exit_velocity")),
            "brl_percent": to_float(safe_col(df, "brl_percent")),
            "hard_hit_percent": to_float(safe_col(df, "hard_hit_percent")),
            "k_percent": to_float(safe_col(df, "k_percent")),
            "bb_percent": to_float(safe_col(df, "bb_percent")),
            "whiff_percent": to_float(safe_col(df, "whiff_percent")),
            "chase_percent": to_float(safe_col(df, "chase_percent")),
            "xera": to_float(safe_col(df, "xera")),
            "fb_velocity": to_float(safe_col(df, "fb_velocity")),
        }
    )
    out = out[out["player_id"].notna()].copy()
    out["source"] = source
    out["source_updated_at"] = datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")
    out = out[columns].drop_duplicates(subset=["season", "player_id"], keep="first")
    out = out.sort_values(["season", "player_name"], ascending=[False, True]).reset_index(drop=True)
    return out


def normalize_savant_expected(df: pd.DataFrame, season: int, source: str) -> pd.DataFrame:
    columns = [
        "season",
        "player_id",
        "player_name",
        "pa",
        "bip",
        "est_woba",
        "est_ba",
        "xera",
        "source",
        "source_updated_at",
    ]
    if not isinstance(df, pd.DataFrame) or df.empty:
        return pd.DataFrame(columns=columns)

    out = pd.DataFrame(
        {
            "season": to_int(safe_col(df, "year")).fillna(int(season)),
            "player_id": to_int(safe_col(df, "player_id")),
            "player_name": safe_col(df, "last_name, first_name").fillna("").astype(str).str.strip(),
            "pa": to_int(safe_col(df, "pa")),
            "bip": to_int(safe_col(df, "bip")),
            "est_woba": to_float(safe_col(df, "est_woba")),
            "est_ba": to_float(safe_col(df, "est_ba")),
            "xera": to_float(safe_col(df, "xera")),
        }
    )
    out = out[out["player_id"].notna()].copy()
    out["source"] = source
    out["source_updated_at"] = datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")
    out = out[columns].drop_duplicates(subset=["season", "player_id"], keep="first")
    out = out.sort_values(["season", "player_name"], ascending=[False, True]).reset_index(drop=True)
    return out


def upsert_cached_rows(existing: pd.DataFrame, latest: pd.DataFrame, keys: Sequence[str]) -> pd.DataFrame:
    if not isinstance(latest, pd.DataFrame) or latest.empty:
        return existing if isinstance(existing, pd.DataFrame) else pd.DataFrame()
    if not isinstance(existing, pd.DataFrame) or existing.empty:
        out = latest.copy()
        out = out.drop_duplicates(subset=[k for k in keys if k in out.columns], keep="first")
        return out.reset_index(drop=True)

    merged = existing.copy()
    if "season" in merged.columns and "season" in latest.columns:
        seasons = latest["season"].dropna().astype(int).unique().tolist()
        if seasons:
            merged = merged[~merged["season"].isin(seasons)].copy()
    merged = pd.concat([merged, latest], ignore_index=True, sort=False)
    dedupe_keys = [k for k in keys if k in merged.columns]
    if dedupe_keys:
        merged = merged.drop_duplicates(subset=dedupe_keys, keep="first")
    merged = merged.reset_index(drop=True)
    return merged


def main() -> None:
    args = parse_args()
    output_dir = Path(args.output_dir).resolve()
    output_dir.mkdir(parents=True, exist_ok=True)
    use_cache = not bool(args.no_cache)

    ranges = resolve_date_ranges(args)
    chunk_days = int(args.chunk_days) if int(args.chunk_days) > 0 else 7
    sleep_ms = max(0, int(args.sleep_ms))

    pitch_cache_path = output_dir / "pybaseball_statcast_pitch_events.csv"
    bbe_events_path = output_dir / "pybaseball_statcast_bbe_events.csv"
    existing_pitch_cache = load_csv_if_exists(pitch_cache_path) if use_cache else pd.DataFrame()
    existing_pitch_cache = dedupe_pitch_events(existing_pitch_cache)
    existing_bbe_events = load_csv_if_exists(bbe_events_path) if use_cache else pd.DataFrame()
    if "game_date" in existing_bbe_events.columns:
        existing_bbe_events["game_date"] = pd.to_datetime(existing_bbe_events["game_date"], errors="coerce").dt.strftime("%Y-%m-%d")

    cache_max_date: date | None = None
    cache_df_for_dates = existing_pitch_cache if (isinstance(existing_pitch_cache, pd.DataFrame) and not existing_pitch_cache.empty) else pd.DataFrame()
    if use_cache and isinstance(cache_df_for_dates, pd.DataFrame) and not cache_df_for_dates.empty and "game_date" in cache_df_for_dates.columns:
        cache_dates = pd.to_datetime(cache_df_for_dates["game_date"], errors="coerce").dropna()
        if len(cache_dates) > 0:
            cache_max_date = cache_dates.max().date()

    adjusted_ranges: list[tuple[date, date]] = []
    for start, end in ranges:
        start_eff = start
        if use_cache and cache_max_date is not None:
            start_eff = max(start_eff, cache_max_date + timedelta(days=1))
        if start_eff <= end:
            adjusted_ranges.append((start_eff, end))

    league_frames: list[pd.DataFrame] = []
    if not bool(args.skip_league_statcast):
        for start, end in adjusted_ranges:
            league_df = pull_statcast_range(start=start, end=end, chunk_days=chunk_days, sleep_ms=sleep_ms)
            if not league_df.empty:
                league_frames.append(league_df)

    all_statcast = pd.concat(league_frames, ignore_index=True, sort=False) if league_frames else pd.DataFrame()
    hitter_advanced = summarize_hitters(all_statcast, id_col="batter", source="statcast")
    pitcher_advanced = summarize_pitchers(all_statcast, id_col="pitcher", source="statcast")

    batter_ids = parse_id_list(args.batter_ids)
    pitcher_ids = parse_id_list(args.pitcher_ids)

    targeted_batter_df = pd.DataFrame()
    targeted_pitcher_df = pd.DataFrame()
    status_frames: list[pd.DataFrame] = []

    # Targeted pulls use the requested date span and can resume from cached player dates.
    date_min = min(x[0] for x in ranges)
    date_max = max(x[1] for x in ranges)
    target_cache_df = existing_pitch_cache if (isinstance(existing_pitch_cache, pd.DataFrame) and not existing_pitch_cache.empty) else existing_bbe_events

    target_raw_frames: list[pd.DataFrame] = []

    if batter_ids:
        batter_raw, batter_status = pull_targeted(
            kind="batter",
            ids=batter_ids,
            start=date_min,
            end=date_max,
            cache_df=target_cache_df,
            use_cache=use_cache,
            sleep_ms=sleep_ms,
        )
        if isinstance(batter_raw, pd.DataFrame) and not batter_raw.empty:
            target_raw_frames.append(batter_raw)
        targeted_batter_df = summarize_hitters(batter_raw, id_col="batter", source="statcast_batter")
        if not batter_status.empty:
            status_frames.append(batter_status)

    if pitcher_ids:
        pitcher_raw, pitcher_status = pull_targeted(
            kind="pitcher",
            ids=pitcher_ids,
            start=date_min,
            end=date_max,
            cache_df=target_cache_df,
            use_cache=use_cache,
            sleep_ms=sleep_ms,
        )
        if isinstance(pitcher_raw, pd.DataFrame) and not pitcher_raw.empty:
            target_raw_frames.append(pitcher_raw)
        targeted_pitcher_df = summarize_pitchers(pitcher_raw, id_col="pitcher", source="statcast_pitcher")
        if not pitcher_status.empty:
            status_frames.append(pitcher_status)

    new_raw_frames: list[pd.DataFrame] = []
    if isinstance(all_statcast, pd.DataFrame) and not all_statcast.empty:
        new_raw_frames.append(all_statcast)
    if target_raw_frames:
        new_raw_frames.extend(target_raw_frames)
    new_raw = pd.concat(new_raw_frames, ignore_index=True, sort=False) if new_raw_frames else pd.DataFrame()

    if use_cache and isinstance(existing_pitch_cache, pd.DataFrame) and not existing_pitch_cache.empty:
        full_raw = pd.concat([existing_pitch_cache, new_raw], ignore_index=True, sort=False)
    else:
        full_raw = new_raw
    full_raw = dedupe_pitch_events(full_raw)

    # Recompute all outputs from the local raw cache so data stays fully updated.
    hitter_advanced = summarize_hitters(full_raw, id_col="batter", source="statcast_cache")
    pitcher_advanced = summarize_pitchers(full_raw, id_col="pitcher", source="statcast_cache")
    bbe_events = build_bbe_events(full_raw)

    status_df = pd.concat(status_frames, ignore_index=True, sort=False) if status_frames else pd.DataFrame(
        columns=["target_type", "mlbam_id", "status", "rows", "error"]
    )

    hitter_path = output_dir / "pybaseball_statcast_hitting_advanced.csv"
    pitcher_path = output_dir / "pybaseball_statcast_pitching_advanced.csv"
    batter_percentiles_path = output_dir / "pybaseball_statcast_batter_percentiles.csv"
    pitcher_percentiles_path = output_dir / "pybaseball_statcast_pitcher_percentiles.csv"
    batter_expected_path = output_dir / "pybaseball_statcast_batter_expected.csv"
    pitcher_expected_path = output_dir / "pybaseball_statcast_pitcher_expected.csv"
    batter_target_path = output_dir / "pybaseball_statcast_batter_targets_advanced.csv"
    pitcher_target_path = output_dir / "pybaseball_statcast_pitcher_targets_advanced.csv"
    status_path = output_dir / "pybaseball_statcast_target_status.csv"

    seasons = sorted({int(start.year) for start, _ in ranges} | {int(end.year) for _, end in ranges})
    batter_pct_frames: list[pd.DataFrame] = []
    pitcher_pct_frames: list[pd.DataFrame] = []
    batter_exp_frames: list[pd.DataFrame] = []
    pitcher_exp_frames: list[pd.DataFrame] = []

    for season in seasons:
        batter_pct_raw = run_with_retries(lambda: pb.statcast_batter_percentile_ranks(int(season)))
        pitcher_pct_raw = run_with_retries(lambda: pb.statcast_pitcher_percentile_ranks(int(season)))
        batter_exp_raw = run_with_retries(lambda: pb.statcast_batter_expected_stats(int(season), minPA=0))
        pitcher_exp_raw = run_with_retries(lambda: pb.statcast_pitcher_expected_stats(int(season), minPA=0))

        batter_pct_frames.append(normalize_savant_percentiles(batter_pct_raw, season=season, source="statcast_batter_percentile_ranks"))
        pitcher_pct_frames.append(normalize_savant_percentiles(pitcher_pct_raw, season=season, source="statcast_pitcher_percentile_ranks"))
        batter_exp_frames.append(normalize_savant_expected(batter_exp_raw, season=season, source="statcast_batter_expected_stats"))
        pitcher_exp_frames.append(normalize_savant_expected(pitcher_exp_raw, season=season, source="statcast_pitcher_expected_stats"))

    batter_percentiles = pd.concat(batter_pct_frames, ignore_index=True, sort=False) if batter_pct_frames else pd.DataFrame()
    pitcher_percentiles = pd.concat(pitcher_pct_frames, ignore_index=True, sort=False) if pitcher_pct_frames else pd.DataFrame()
    batter_expected = pd.concat(batter_exp_frames, ignore_index=True, sort=False) if batter_exp_frames else pd.DataFrame()
    pitcher_expected = pd.concat(pitcher_exp_frames, ignore_index=True, sort=False) if pitcher_exp_frames else pd.DataFrame()

    if use_cache:
        batter_percentiles = upsert_cached_rows(load_csv_if_exists(batter_percentiles_path), batter_percentiles, keys=["season", "player_id"])
        pitcher_percentiles = upsert_cached_rows(load_csv_if_exists(pitcher_percentiles_path), pitcher_percentiles, keys=["season", "player_id"])
        batter_expected = upsert_cached_rows(load_csv_if_exists(batter_expected_path), batter_expected, keys=["season", "player_id"])
        pitcher_expected = upsert_cached_rows(load_csv_if_exists(pitcher_expected_path), pitcher_expected, keys=["season", "player_id"])

    full_raw.to_csv(pitch_cache_path, index=False)
    hitter_advanced.to_csv(hitter_path, index=False)
    pitcher_advanced.to_csv(pitcher_path, index=False)
    bbe_events.to_csv(bbe_events_path, index=False)
    batter_percentiles.to_csv(batter_percentiles_path, index=False)
    pitcher_percentiles.to_csv(pitcher_percentiles_path, index=False)
    batter_expected.to_csv(batter_expected_path, index=False)
    pitcher_expected.to_csv(pitcher_expected_path, index=False)

    if use_cache and batter_target_path.exists():
        try:
            existing_target_h = pd.read_csv(batter_target_path)
            targeted_batter_df = pd.concat([existing_target_h, targeted_batter_df], ignore_index=True, sort=False)
        except Exception:  # noqa: BLE001
            pass
    if not targeted_batter_df.empty:
        dedupe_h = [k for k in ["season", "batter_id"] if k in targeted_batter_df.columns]
        if dedupe_h:
            targeted_batter_df = targeted_batter_df.sort_values(["season"], ascending=[False]).drop_duplicates(subset=dedupe_h, keep="first")
    targeted_batter_df.to_csv(batter_target_path, index=False)

    if use_cache and pitcher_target_path.exists():
        try:
            existing_target_p = pd.read_csv(pitcher_target_path)
            targeted_pitcher_df = pd.concat([existing_target_p, targeted_pitcher_df], ignore_index=True, sort=False)
        except Exception:  # noqa: BLE001
            pass
    if not targeted_pitcher_df.empty:
        dedupe_p = [k for k in ["season", "pitcher_id"] if k in targeted_pitcher_df.columns]
        if dedupe_p:
            targeted_pitcher_df = targeted_pitcher_df.sort_values(["season"], ascending=[False]).drop_duplicates(subset=dedupe_p, keep="first")
    targeted_pitcher_df.to_csv(pitcher_target_path, index=False)
    status_df.to_csv(status_path, index=False)

    pulled_ranges_txt = ", ".join([f"{s}..{e}" for s, e in adjusted_ranges]) if adjusted_ranges else "(no league range needed; cache up to date)"
    print(f"Requested date ranges: {', '.join([f'{s}..{e}' for s, e in ranges])}")
    print(f"League pull ranges: {pulled_ranges_txt}")
    print(f"Cache mode: {'on' if use_cache else 'off'}")
    print(f"Wrote {len(full_raw):,} rows -> {pitch_cache_path}")
    print(f"Wrote {len(hitter_advanced):,} rows -> {hitter_path}")
    print(f"Wrote {len(pitcher_advanced):,} rows -> {pitcher_path}")
    print(f"Wrote {len(bbe_events):,} rows -> {bbe_events_path}")
    print(f"Wrote {len(batter_percentiles):,} rows -> {batter_percentiles_path}")
    print(f"Wrote {len(pitcher_percentiles):,} rows -> {pitcher_percentiles_path}")
    print(f"Wrote {len(batter_expected):,} rows -> {batter_expected_path}")
    print(f"Wrote {len(pitcher_expected):,} rows -> {pitcher_expected_path}")
    print(f"Wrote {len(targeted_batter_df):,} rows -> {batter_target_path}")
    print(f"Wrote {len(targeted_pitcher_df):,} rows -> {pitcher_target_path}")
    print(f"Wrote {len(status_df):,} rows -> {status_path}")


if __name__ == "__main__":
    main()
