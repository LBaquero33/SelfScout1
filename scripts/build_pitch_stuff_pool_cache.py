#!/usr/bin/env python3
"""
Build cached pitcher pitch-stuff pool from local Statcast pitch events.

Output columns match the app loader expectations:
  season, pitcher_id, pitch_type, p_throws, n, swings, whiffs,
  whiff_rate, competitive_rate, avg_ivb, avg_hb_hand, avg_velo, avg_spin,
  source, source_updated_at
"""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
from pathlib import Path

import numpy as np
import pandas as pd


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


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Build cached pitch-stuff pool CSV.")
    parser.add_argument("--pitch-events", default="data/pybaseball_statcast_pitch_events.csv", help="Input pitch-events CSV")
    parser.add_argument("--output", default="data/pybaseball_pitch_stuff_pool.csv", help="Output CSV path")
    parser.add_argument("--source", default="statcast_cache", help="Source label in output")
    parser.add_argument("--chunksize", type=int, default=250000, help="Chunk rows per read (default: 250000)")
    return parser.parse_args()


def col_series(df: pd.DataFrame, name: str, default: str = "") -> pd.Series:
    if name in df.columns:
        return df[name]
    return pd.Series([default] * len(df), index=df.index)


def normalize_pitch_type(pitch_type: pd.Series, pitch_name: pd.Series) -> pd.Series:
    pt = pitch_type.fillna("").astype(str).str.strip().str.upper()
    pn = pitch_name.fillna("").astype(str).str.strip().str.lower()
    out = pt.copy()
    out = out.mask(out.eq(""), "UNK")
    out = out.mask(pn.str.contains("sweeper", na=False), "ST")
    out = out.mask(out.eq("CS"), "CU")
    out = out.mask(out.eq("KC"), "CU")
    out = out.mask(out.eq("SV"), "SL")
    out = out.mask(out.eq("FO"), "FS")
    out = out.mask(out.eq("EP"), "CU")
    out = out.mask(out.eq("SC"), "FC")
    return out


def competitive_threshold_inches(pt: pd.Series) -> np.ndarray:
    arr = np.full(len(pt), 4.2, dtype=np.float64)
    key = pt.astype(str).str.upper().to_numpy()
    arr[np.isin(key, np.array(["FF", "SI", "FC"]))] = 1.5
    arr[np.isin(key, np.array(["CH"]))] = 2.0
    arr[np.isin(key, np.array(["FS"]))] = 2.5
    arr[np.isin(key, np.array(["SL", "ST"]))] = 3.7
    return arr


def statcast_zone_distance_inches(
    plate_x: np.ndarray,
    plate_z: np.ndarray,
    sz_top: np.ndarray,
    sz_bot: np.ndarray,
) -> np.ndarray:
    px = plate_x.astype(np.float64, copy=False)
    pz = plate_z.astype(np.float64, copy=False)
    top = sz_top.astype(np.float64, copy=False)
    bot = sz_bot.astype(np.float64, copy=False)

    top = np.where(np.isfinite(top), top, 3.50)
    bot = np.where(np.isfinite(bot), bot, 1.50)
    bad_zone = (~np.isfinite(top)) | (~np.isfinite(bot)) | (top <= bot)
    top = np.where(bad_zone, 3.50, top)
    bot = np.where(bad_zone, 1.50, bot)

    dx = np.maximum.reduce([np.zeros_like(px), -0.83 - px, px - 0.83])
    dy = np.maximum.reduce([np.zeros_like(pz), bot - pz, pz - top])
    dist = np.sqrt(dx * dx + dy * dy) * 12.0
    dist[~(np.isfinite(px) & np.isfinite(pz))] = np.nan
    return dist


def aggregate_partial(chunk: pd.DataFrame) -> pd.DataFrame:
    if chunk.empty:
        return pd.DataFrame()

    work = chunk.copy()
    work["season"] = pd.to_numeric(work.get("game_year"), errors="coerce").astype("Int64")
    work["pitcher_id"] = pd.to_numeric(work.get("pitcher"), errors="coerce").astype("Int64")
    work = work[work["season"].notna() & work["pitcher_id"].notna()].copy()
    if work.empty:
        return pd.DataFrame()

    work["pitch_type_norm"] = normalize_pitch_type(col_series(work, "pitch_type", ""), col_series(work, "pitch_name", ""))
    work["p_throws"] = col_series(work, "p_throws", "R").fillna("R").astype(str).str.strip().str.upper()
    work.loc[~work["p_throws"].isin(["L", "R"]), "p_throws"] = "R"

    desc = col_series(work, "description", "").fillna("").astype(str).str.strip().str.lower()
    work["is_swing"] = desc.isin(SWING_DESCRIPTIONS)
    work["is_whiff"] = desc.isin(WHIFF_DESCRIPTIONS)

    pfx_x = pd.to_numeric(col_series(work, "pfx_x", np.nan), errors="coerce").to_numpy(dtype=np.float64, copy=False)
    pfx_z = pd.to_numeric(col_series(work, "pfx_z", np.nan), errors="coerce").to_numpy(dtype=np.float64, copy=False)
    ivb = 12.0 * pfx_z
    hb = -12.0 * pfx_x
    throw_l = work["p_throws"].eq("L").to_numpy()
    hb_hand = np.where(throw_l, -hb, hb)

    px = pd.to_numeric(col_series(work, "plate_x", np.nan), errors="coerce").to_numpy(dtype=np.float64, copy=False)
    pz = pd.to_numeric(col_series(work, "plate_z", np.nan), errors="coerce").to_numpy(dtype=np.float64, copy=False)
    sz_top = pd.to_numeric(col_series(work, "sz_top", np.nan), errors="coerce").to_numpy(dtype=np.float64, copy=False)
    sz_bot = pd.to_numeric(col_series(work, "sz_bot", np.nan), errors="coerce").to_numpy(dtype=np.float64, copy=False)
    zone_dist = statcast_zone_distance_inches(px, pz, sz_top, sz_bot)
    comp_thr = competitive_threshold_inches(work["pitch_type_norm"])
    comp_den = np.isfinite(zone_dist) & np.isfinite(comp_thr)
    comp_num = comp_den & (zone_dist <= comp_thr)

    velo = pd.to_numeric(col_series(work, "release_speed", np.nan), errors="coerce").to_numpy(dtype=np.float64, copy=False)
    spin = pd.to_numeric(col_series(work, "release_spin_rate", np.nan), errors="coerce").to_numpy(dtype=np.float64, copy=False)

    work["n"] = 1
    work["swings"] = work["is_swing"].astype(np.int64)
    work["whiffs"] = work["is_whiff"].astype(np.int64)
    work["comp_num"] = comp_num.astype(np.int64)
    work["comp_den"] = comp_den.astype(np.int64)
    work["sum_ivb"] = np.where(np.isfinite(ivb), ivb, 0.0)
    work["n_ivb"] = np.isfinite(ivb).astype(np.int64)
    work["sum_hb_hand"] = np.where(np.isfinite(hb_hand), hb_hand, 0.0)
    work["n_hb_hand"] = np.isfinite(hb_hand).astype(np.int64)
    work["sum_velo"] = np.where(np.isfinite(velo), velo, 0.0)
    work["n_velo"] = np.isfinite(velo).astype(np.int64)
    work["sum_spin"] = np.where(np.isfinite(spin), spin, 0.0)
    work["n_spin"] = np.isfinite(spin).astype(np.int64)
    work["l_count"] = (work["p_throws"] == "L").astype(np.int64)
    work["r_count"] = (work["p_throws"] == "R").astype(np.int64)

    grouped = (
        work.groupby(["season", "pitcher_id", "pitch_type_norm"], dropna=False, as_index=False)[
            [
                "n",
                "swings",
                "whiffs",
                "comp_num",
                "comp_den",
                "sum_ivb",
                "n_ivb",
                "sum_hb_hand",
                "n_hb_hand",
                "sum_velo",
                "n_velo",
                "sum_spin",
                "n_spin",
                "l_count",
                "r_count",
            ]
        ]
        .sum()
    )
    grouped = grouped.rename(columns={"pitch_type_norm": "pitch_type"})
    return grouped


def finalize_pool(partials: list[pd.DataFrame], source: str) -> pd.DataFrame:
    columns = [
        "season",
        "pitcher_id",
        "pitch_type",
        "p_throws",
        "n",
        "swings",
        "whiffs",
        "whiff_rate",
        "competitive_rate",
        "avg_ivb",
        "avg_hb_hand",
        "avg_velo",
        "avg_spin",
        "source",
        "source_updated_at",
    ]
    if not partials:
        return pd.DataFrame(columns=columns)

    merged = pd.concat(partials, ignore_index=True, sort=False)
    merged = (
        merged.groupby(["season", "pitcher_id", "pitch_type"], dropna=False, as_index=False)[
            [
                "n",
                "swings",
                "whiffs",
                "comp_num",
                "comp_den",
                "sum_ivb",
                "n_ivb",
                "sum_hb_hand",
                "n_hb_hand",
                "sum_velo",
                "n_velo",
                "sum_spin",
                "n_spin",
                "l_count",
                "r_count",
            ]
        ]
        .sum()
    )

    merged["p_throws"] = np.where(merged["l_count"] > merged["r_count"], "L", "R")
    merged["whiff_rate"] = np.where(merged["swings"] > 0, merged["whiffs"] / merged["swings"], np.nan)
    merged["competitive_rate"] = np.where(merged["comp_den"] > 0, merged["comp_num"] / merged["comp_den"], np.nan)
    merged["avg_ivb"] = np.where(merged["n_ivb"] > 0, merged["sum_ivb"] / merged["n_ivb"], np.nan)
    merged["avg_hb_hand"] = np.where(merged["n_hb_hand"] > 0, merged["sum_hb_hand"] / merged["n_hb_hand"], np.nan)
    merged["avg_velo"] = np.where(merged["n_velo"] > 0, merged["sum_velo"] / merged["n_velo"], np.nan)
    merged["avg_spin"] = np.where(merged["n_spin"] > 0, merged["sum_spin"] / merged["n_spin"], np.nan)
    merged["source"] = str(source).strip() or "statcast_cache"
    merged["source_updated_at"] = datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")

    out = merged[columns].copy()
    out["season"] = pd.to_numeric(out["season"], errors="coerce").astype("Int64")
    out["pitcher_id"] = pd.to_numeric(out["pitcher_id"], errors="coerce").astype("Int64")
    out["pitch_type"] = out["pitch_type"].fillna("").astype(str).str.strip().str.upper()
    out["p_throws"] = out["p_throws"].fillna("R").astype(str).str.strip().str.upper()
    out["n"] = pd.to_numeric(out["n"], errors="coerce").fillna(0).astype(int)
    out["swings"] = pd.to_numeric(out["swings"], errors="coerce").fillna(0).astype(int)
    out["whiffs"] = pd.to_numeric(out["whiffs"], errors="coerce").fillna(0).astype(int)
    out = out[(out["season"].notna()) & (out["pitcher_id"].notna()) & (out["n"] > 0) & out["pitch_type"].ne("")]
    out = out.sort_values(["season", "pitcher_id", "n", "pitch_type"], ascending=[False, True, False, True]).reset_index(drop=True)
    return out


def main() -> None:
    args = parse_args()
    src_path = Path(args.pitch_events).resolve()
    out_path = Path(args.output).resolve()
    out_path.parent.mkdir(parents=True, exist_ok=True)

    columns = [
        "game_year",
        "pitcher",
        "pitch_type",
        "pitch_name",
        "p_throws",
        "description",
        "plate_x",
        "plate_z",
        "sz_top",
        "sz_bot",
        "pfx_x",
        "pfx_z",
        "release_speed",
        "release_spin_rate",
    ]

    if not src_path.exists():
        finalize_pool([], source=args.source).to_csv(out_path, index=False)
        print(f"Input not found. Wrote empty pitch-stuff pool -> {out_path}")
        return

    partials: list[pd.DataFrame] = []
    for chunk in pd.read_csv(src_path, usecols=lambda c: c in columns, chunksize=max(50000, int(args.chunksize))):
        part = aggregate_partial(chunk)
        if not part.empty:
            partials.append(part)

    out_df = finalize_pool(partials, source=args.source)
    out_df.to_csv(out_path, index=False)
    print(f"Wrote {len(out_df):,} rows -> {out_path}")


if __name__ == "__main__":
    main()
