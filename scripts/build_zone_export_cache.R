suppressPackageStartupMessages({
  library(data.table)
})

app_dir <- normalizePath(Sys.getenv("SELFSCOUT_APP_DIR", getwd()), winslash = "/", mustWork = TRUE)
if (basename(app_dir) == "scripts") {
  app_dir <- normalizePath(file.path(app_dir, ".."), winslash = "/", mustWork = TRUE)
}

input_path <- file.path(app_dir, "data", "pybaseball_statcast_pitch_events.csv")
out_path <- file.path(app_dir, "data", "pybaseball_zone_export_cache.csv")
if (!file.exists(input_path)) stop("Missing input: ", input_path)

message('Reading pitch events...')
dt <- fread(input_path, select = c(
  'game_year','batter','pitcher','zone','description','woba_value',
  'estimated_woba_using_speedangle','launch_speed_angle','bb_type','strikes'
), showProgress = TRUE)

dt[, game_year := suppressWarnings(as.integer(game_year))]
dt[, batter := suppressWarnings(as.integer(batter))]
dt[, pitcher := suppressWarnings(as.integer(pitcher))]
dt[, zone := suppressWarnings(as.integer(zone))]
dt[, description := tolower(trimws(as.character(description)))]
dt[, woba_value := suppressWarnings(as.numeric(woba_value))]
dt[, estimated_woba_using_speedangle := suppressWarnings(as.numeric(estimated_woba_using_speedangle))]
dt[, launch_speed_angle := suppressWarnings(as.integer(launch_speed_angle))]
dt[, bb_type := tolower(trimws(as.character(bb_type)))]
dt[, strikes := suppressWarnings(as.integer(strikes))]

dt <- dt[is.finite(game_year) & zone %in% 1:9]

swing_desc <- c('swinging_strike','swinging_strike_blocked','foul','foul_tip','foul_bunt','hit_into_play','hit_into_play_no_out','hit_into_play_score','missed_bunt')
whiff_desc <- c('swinging_strike','swinging_strike_blocked','missed_bunt')
bbe_desc <- c('hit_into_play','hit_into_play_no_out','hit_into_play_score')

dt[, is_swing := description %in% swing_desc]
dt[, is_whiff := description %in% whiff_desc]
dt[, is_bbe := description %in% bbe_desc]
dt[, is_barrel := is_bbe & launch_speed_angle == 6L]
dt[, is_gb := is_bbe & grepl('ground', bb_type)]
dt[, is_pop := is_bbe & grepl('popup|pop_up|pop up', bb_type)]
dt[, is_non2 := is.finite(strikes) & strikes < 2L]
dt[, is_two := is.finite(strikes) & strikes == 2L]

build_side <- function(id_col, report_type_label) {
  message('Aggregating ', report_type_label, '...')
  sub <- dt[is.finite(get(id_col)), .(
    season = game_year,
    player_id = get(id_col),
    zone,
    is_swing,
    is_whiff,
    is_bbe,
    is_barrel,
    is_gb,
    is_pop,
    is_non2,
    is_two,
    woba_value,
    estimated_woba_using_speedangle
  )]

  agg <- sub[, .(
    pitches = .N,
    swings = sum(is_swing, na.rm=TRUE),
    whiffs = sum(is_whiff, na.rm=TRUE),
    bbe = sum(is_bbe, na.rm=TRUE),
    barrels = sum(is_barrel, na.rm=TRUE),
    gb_bbe = sum(is_gb, na.rm=TRUE),
    pop_bbe = sum(is_pop, na.rm=TRUE),
    non2_pitches = sum(is_non2, na.rm=TRUE),
    non2_swings = sum(is_non2 & is_swing, na.rm=TRUE),
    two_pitches = sum(is_two, na.rm=TRUE),
    two_swings = sum(is_two & is_swing, na.rm=TRUE),
    woba_sum = sum(fifelse(is.finite(woba_value), woba_value, 0), na.rm=TRUE),
    woba_n = sum(is.finite(woba_value), na.rm=TRUE),
    xwoba_sum = sum(fifelse(is.finite(estimated_woba_using_speedangle), estimated_woba_using_speedangle, 0), na.rm=TRUE),
    xwoba_n = sum(is.finite(estimated_woba_using_speedangle), na.rm=TRUE)
  ), by = .(season, player_id, zone)]
  agg[, report_type := report_type_label]

  agg[, takes := pitches - swings]
  agg[, woba := fifelse(woba_n > 0, woba_sum / woba_n, NA_real_)]
  agg[, xwoba := fifelse(xwoba_n > 0, xwoba_sum / xwoba_n, NA_real_)]
  agg[, take_pct := fifelse(pitches > 0, takes / pitches, NA_real_)]
  agg[, swing_pct := fifelse(pitches > 0, swings / pitches, NA_real_)]
  agg[, whiff_pct := fifelse(swings > 0, whiffs / swings, NA_real_)]
  agg[, barrel_pct := fifelse(bbe > 0, barrels / bbe, NA_real_)]
  agg[, gb_pct := fifelse(bbe > 0, gb_bbe / bbe, NA_real_)]
  agg[, pop_pct := fifelse(bbe > 0, pop_bbe / bbe, NA_real_)]
  agg[, non2_take_pct := fifelse(non2_pitches > 0, (non2_pitches - non2_swings) / non2_pitches, NA_real_)]
  agg[, two_swing_pct := fifelse(two_pitches > 0, two_swings / two_pitches, NA_real_)]

  agg[, `:=`(p_woba = NA_real_, p_xwoba = NA_real_, p_whiff = NA_real_, p_barrel = NA_real_, p_take_non2 = NA_real_)]

  seasons <- sort(unique(agg$season))
  for (s in seasons) {
    for (z in 1:9) {
      idx <- which(agg$season == s & agg$zone == z)
      if (!length(idx)) next
      sl <- agg[idx]

      pool_woba <- sl[pitches >= 20 & is.finite(woba), woba]
      if (length(pool_woba) >= 10) {
        qidx <- idx[agg$pitches[idx] >= 20 & is.finite(agg$woba[idx])]
        if (length(qidx)) agg$p_woba[qidx] <- vapply(agg$woba[qidx], function(v) 100*mean(pool_woba <= v, na.rm=TRUE), numeric(1))
      }

      pool_xwoba <- sl[pitches >= 20 & is.finite(xwoba), xwoba]
      if (length(pool_xwoba) >= 10) {
        qidx <- idx[agg$pitches[idx] >= 20 & is.finite(agg$xwoba[idx])]
        if (length(qidx)) agg$p_xwoba[qidx] <- vapply(agg$xwoba[qidx], function(v) 100*mean(pool_xwoba <= v, na.rm=TRUE), numeric(1))
      }

      pool_whiff <- sl[swings >= 10 & is.finite(whiff_pct), whiff_pct]
      if (length(pool_whiff) >= 10) {
        qidx <- idx[agg$swings[idx] >= 10 & is.finite(agg$whiff_pct[idx])]
        if (length(qidx)) agg$p_whiff[qidx] <- vapply(agg$whiff_pct[qidx], function(v) 100*mean(pool_whiff <= v, na.rm=TRUE), numeric(1))
      }

      pool_barrel <- sl[bbe >= 5 & is.finite(barrel_pct), barrel_pct]
      if (length(pool_barrel) >= 10) {
        qidx <- idx[agg$bbe[idx] >= 5 & is.finite(agg$barrel_pct[idx])]
        if (length(qidx)) agg$p_barrel[qidx] <- vapply(agg$barrel_pct[qidx], function(v) 100*mean(pool_barrel <= v, na.rm=TRUE), numeric(1))
      }

      pool_take <- sl[non2_pitches >= 20 & is.finite(non2_take_pct), non2_take_pct]
      if (length(pool_take) >= 10) {
        qidx <- idx[agg$non2_pitches[idx] >= 20 & is.finite(agg$non2_take_pct[idx])]
        if (length(qidx)) agg$p_take_non2[qidx] <- vapply(agg$non2_take_pct[qidx], function(v) 100*mean(pool_take <= v, na.rm=TRUE), numeric(1))
      }
    }
  }

  agg[]
}

h <- build_side('batter', 'hitter')
p <- build_side('pitcher', 'pitcher')
out <- rbindlist(list(h, p), use.names=TRUE, fill=TRUE)

setorder(out, report_type, season, player_id, zone)

keep <- c(
  'report_type','season','player_id','zone','pitches','swings','takes','whiffs','bbe','barrels',
  'woba','xwoba','take_pct','swing_pct','whiff_pct','barrel_pct','gb_pct','pop_pct',
  'non2_pitches','non2_take_pct','two_pitches','two_swing_pct',
  'p_woba','p_xwoba','p_whiff','p_barrel','p_take_non2'
)
out <- out[, ..keep]

fwrite(out, out_path)
message('Wrote: ', out_path)
message('Rows: ', format(nrow(out), big.mark=','))
message('Size MB: ', round(file.info(out_path)$size/1024^2, 2))
