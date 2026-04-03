#!/usr/bin/env python3
"""
Export a column catalog for common pybaseball datasets.

Outputs:
  - data/pybaseball_column_catalog.csv (long format: dataset + column)
  - data/pybaseball_dataset_status.csv (dataset run status/errors)
"""

from __future__ import annotations

import argparse
from datetime import datetime
from pathlib import Path

import pandas as pd
import pybaseball as pb
from pybaseball.statcast_fielding import (
    statcast_catcher_framing,
    statcast_catcher_poptime,
    statcast_outfield_catch_prob,
    statcast_outfielder_jump,
    statcast_outs_above_average,
)


def coerce_to_dataframe(obj) -> pd.DataFrame:
    if isinstance(obj, pd.DataFrame):
        return obj

    if isinstance(obj, list):
        frames = [x for x in obj if isinstance(x, pd.DataFrame)]
        if len(frames) == 0:
            return pd.DataFrame()
        return pd.concat(frames, ignore_index=True, sort=False)

    if isinstance(obj, dict):
        frames = [x for x in obj.values() if isinstance(x, pd.DataFrame)]
        if len(frames) == 0:
            return pd.DataFrame()
        return pd.concat(frames, ignore_index=True, sort=False)

    return pd.DataFrame()


def build_specs(season: int):
    start_day = f"{season}-04-01"
    end_day = f"{season}-04-01"

    return [
        ("chadwick_register", lambda: pb.chadwick_register()),
        ("playerid_lookup_aaron_judge", lambda: pb.playerid_lookup("judge", "aaron")),
        ("batting_stats", lambda: pb.batting_stats(season, qual=0)),
        ("pitching_stats", lambda: pb.pitching_stats(season, qual=0)),
        ("team_batting", lambda: pb.team_batting(season)),
        ("team_pitching", lambda: pb.team_pitching(season)),
        ("schedule_and_record_NYY", lambda: pb.schedule_and_record(season, "NYY")),
        ("standings", lambda: pb.standings(season)),
        ("statcast", lambda: pb.statcast(start_day, end_day)),
        ("statcast_batter_mike_trout", lambda: pb.statcast_batter(start_day, end_day, 545361)),
        ("statcast_pitcher_gerrit_cole", lambda: pb.statcast_pitcher(start_day, end_day, 543037)),
        ("statcast_outfielder_jump", lambda: statcast_outfielder_jump(season, min_att=0)),
        ("statcast_outfield_catch_prob", lambda: statcast_outfield_catch_prob(season, min_opp=0)),
        ("statcast_catcher_framing", lambda: statcast_catcher_framing(season, min_called_p=0)),
        ("statcast_catcher_poptime", lambda: statcast_catcher_poptime(season, min_2b_att=0, min_3b_att=0)),
        ("statcast_oaa_outfield", lambda: statcast_outs_above_average(season, pos="OF", min_att=0)),
    ]


def main() -> None:
    parser = argparse.ArgumentParser(description="Export pybaseball column catalog to CSV.")
    parser.add_argument("--output-dir", default="data", help="Output folder (default: data)")
    parser.add_argument("--season", type=int, default=datetime.utcnow().year - 1, help="Season for seasonal endpoints (default: current_year-1)")
    args = parser.parse_args()

    output_dir = Path(args.output_dir).resolve()
    output_dir.mkdir(parents=True, exist_ok=True)

    status_rows: list[dict] = []
    catalog_rows: list[dict] = []

    specs = build_specs(int(args.season))
    for dataset_name, fn in specs:
        try:
            obj = fn()
            df = coerce_to_dataframe(obj)
            cols = list(df.columns)
            status_rows.append(
                {
                    "dataset": dataset_name,
                    "status": "ok",
                    "row_count": int(len(df)),
                    "column_count": int(len(cols)),
                    "error": "",
                }
            )
            for i, col in enumerate(cols, start=1):
                catalog_rows.append(
                    {
                        "dataset": dataset_name,
                        "column_index": i,
                        "column_name": str(col),
                    }
                )
        except Exception as exc:
            status_rows.append(
                {
                    "dataset": dataset_name,
                    "status": "error",
                    "row_count": 0,
                    "column_count": 0,
                    "error": f"{type(exc).__name__}: {exc}",
                }
            )

    status_df = pd.DataFrame(status_rows).sort_values(["status", "dataset"], ascending=[True, True])
    catalog_df = pd.DataFrame(catalog_rows)
    if not catalog_df.empty:
        catalog_df = catalog_df.sort_values(["dataset", "column_index"])  # deterministic ordering

    status_path = output_dir / "pybaseball_dataset_status.csv"
    catalog_path = output_dir / "pybaseball_column_catalog.csv"
    status_df.to_csv(status_path, index=False)
    catalog_df.to_csv(catalog_path, index=False)

    print(f"Wrote status:  {len(status_df):,} datasets -> {status_path}")
    print(f"Wrote catalog: {len(catalog_df):,} rows -> {catalog_path}")

    ok_count = int((status_df["status"] == "ok").sum())
    err_count = int((status_df["status"] == "error").sum())
    print(f"Datasets ok={ok_count}, error={err_count}")


if __name__ == "__main__":
    main()
