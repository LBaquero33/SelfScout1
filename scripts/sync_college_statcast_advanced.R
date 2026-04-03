#!/usr/bin/env Rscript

suppressPackageStartupMessages({
  library(jsonlite)
  library(dplyr)
})

`%||%` <- function(x, y) if (is.null(x) || length(x) == 0L) y else x

detect_script_dir <- function() {
  ca <- commandArgs(trailingOnly = FALSE)
  file_arg <- ca[grepl("^--file=", ca)]
  if (length(file_arg) > 0L) {
    p <- sub("^--file=", "", file_arg[[1]])
    return(dirname(normalizePath(p, winslash = "/", mustWork = FALSE)))
  }
  normalizePath(getwd(), winslash = "/", mustWork = FALSE)
}

parse_args <- function(args) {
  script_dir <- detect_script_dir()
  defaults <- list(
    output_dir = file.path(script_dir, "..", "data"),
    start_date = as.Date(Sys.Date() - 28),
    end_date = as.Date(Sys.Date()),
    season = NA_integer_,
    league_name = "College Baseball",
    max_games = NA_integer_,
    sleep_ms = 80L,
    request_timeout_sec = 20L,
    max_retries = 2L,
    append = TRUE,
    refresh_all = FALSE,
    verbose = TRUE
  )

  as_bool <- function(x, default = FALSE) {
    if (is.null(x) || !length(x)) return(isTRUE(default))
    key <- tolower(trimws(as.character(x[[1]])))
    if (!nzchar(key)) return(isTRUE(default))
    key %in% c("1", "true", "t", "yes", "y", "on")
  }

  get_val <- function(flag) {
    idx <- which(args == flag)
    if (!length(idx)) return(NULL)
    j <- idx[[1]] + 1L
    if (j > length(args)) return(NULL)
    args[[j]]
  }

  cfg <- defaults
  v <- get_val("--output-dir"); if (!is.null(v)) cfg$output_dir <- normalizePath(v, winslash = "/", mustWork = FALSE)
  v <- get_val("--start-date"); if (!is.null(v)) cfg$start_date <- suppressWarnings(as.Date(v))
  v <- get_val("--end-date"); if (!is.null(v)) cfg$end_date <- suppressWarnings(as.Date(v))
  v <- get_val("--season"); if (!is.null(v)) cfg$season <- suppressWarnings(as.integer(v))
  v <- get_val("--league-name"); if (!is.null(v) && nzchar(trimws(v))) cfg$league_name <- trimws(v)
  v <- get_val("--max-games"); if (!is.null(v)) cfg$max_games <- suppressWarnings(as.integer(v))
  v <- get_val("--sleep-ms"); if (!is.null(v)) cfg$sleep_ms <- suppressWarnings(as.integer(v))
  v <- get_val("--request-timeout-sec"); if (!is.null(v)) cfg$request_timeout_sec <- suppressWarnings(as.integer(v))
  v <- get_val("--max-retries"); if (!is.null(v)) cfg$max_retries <- suppressWarnings(as.integer(v))

  if ("--no-append" %in% args) cfg$append <- FALSE
  if ("--append" %in% args) cfg$append <- TRUE
  if ("--refresh-all" %in% args) cfg$refresh_all <- TRUE
  if ("--quiet" %in% args) cfg$verbose <- FALSE
  if ("--verbose" %in% args) cfg$verbose <- TRUE

  if (!is.finite(cfg$start_date)) cfg$start_date <- as.Date(Sys.Date() - 28)
  if (!is.finite(cfg$end_date)) cfg$end_date <- as.Date(Sys.Date())
  if (cfg$start_date > cfg$end_date) {
    tmp <- cfg$start_date
    cfg$start_date <- cfg$end_date
    cfg$end_date <- tmp
  }
  if (!is.finite(cfg$sleep_ms) || cfg$sleep_ms < 0L) cfg$sleep_ms <- 80L
  if (!is.finite(cfg$request_timeout_sec) || cfg$request_timeout_sec < 5L) cfg$request_timeout_sec <- 20L
  if (!is.finite(cfg$max_retries) || cfg$max_retries < 0L) cfg$max_retries <- 2L
  if (!is.finite(cfg$max_games) || cfg$max_games < 1L) cfg$max_games <- NA_integer_
  if (!is.finite(cfg$season)) cfg$season <- NA_integer_

  cfg
}

safe_read_csv <- function(path) {
  if (!file.exists(path)) return(data.frame(stringsAsFactors = FALSE))
  out <- tryCatch(
    utils::read.csv(path, stringsAsFactors = FALSE),
    error = function(e) data.frame(stringsAsFactors = FALSE)
  )
  if (!is.data.frame(out)) out <- data.frame(stringsAsFactors = FALSE)
  out
}

norm_chr <- function(x) {
  out <- trimws(as.character(x))
  out[is.na(out)] <- ""
  out
}

to_int <- function(x) suppressWarnings(as.integer(as.character(x)))
to_num <- function(x) suppressWarnings(as.numeric(as.character(x)))

coalesce_vec <- function(df, candidates, default = NA) {
  if (!is.data.frame(df) || nrow(df) == 0) return(rep(default, 0L))
  out <- rep(default, nrow(df))
  for (nm in candidates) {
    if (!(nm %in% names(df))) next
    vals <- df[[nm]]
    if (is.list(vals)) next
    miss <- is.na(out) | (is.character(out) & !nzchar(out))
    if (!any(miss)) break
    out[miss] <- vals[miss]
  }
  out
}

normalize_yes <- function(x) {
  key <- tolower(norm_chr(x))
  key %in% c("yes", "true", "1", "y", "t")
}

fetch_college_schedule_games_fallback <- function(start_date, end_date, season = NA_integer_, verbose = TRUE) {
  sport_id <- 22L
  query <- c(
    sprintf("sportId=%s", sport_id),
    sprintf("startDate=%s", format(as.Date(start_date), "%Y-%m-%d")),
    sprintf("endDate=%s", format(as.Date(end_date), "%Y-%m-%d"))
  )
  if (is.finite(suppressWarnings(as.integer(season)))) {
    query <- c(query, sprintf("season=%s", as.integer(season)))
  }
  url <- sprintf("https://statsapi.mlb.com/api/v1/schedule?%s", paste(query, collapse = "&"))

  payload <- tryCatch(
    jsonlite::fromJSON(url, simplifyDataFrame = TRUE),
    error = function(e) NULL
  )
  if (is.null(payload) || !("dates" %in% names(payload)) || !is.data.frame(payload$dates) || nrow(payload$dates) == 0) {
    return(data.frame(stringsAsFactors = FALSE))
  }

  rows <- vector("list", nrow(payload$dates))
  for (i in seq_len(nrow(payload$dates))) {
    games_i <- payload$dates$games[[i]]
    if (!is.data.frame(games_i) || nrow(games_i) == 0) {
      rows[[i]] <- data.frame(stringsAsFactors = FALSE)
      next
    }
    game_date_i <- suppressWarnings(as.Date(payload$dates$date[[i]]))
    rows[[i]] <- data.frame(
      game_pk = suppressWarnings(as.integer(games_i$gamePk)),
      game_date = rep(game_date_i, nrow(games_i)),
      league_name = rep("College Baseball", nrow(games_i)),
      statcast_available = rep(TRUE, nrow(games_i)),
      stringsAsFactors = FALSE
    )
  }

  out <- dplyr::bind_rows(rows)
  if (!is.data.frame(out) || nrow(out) == 0) {
    return(data.frame(stringsAsFactors = FALSE))
  }
  out <- out[is.finite(out$game_pk) & !is.na(out$game_date), , drop = FALSE]
  if (nrow(out) == 0) {
    return(data.frame(stringsAsFactors = FALSE))
  }
  out <- out[order(out$game_date, out$game_pk), , drop = FALSE]
  out <- out[!duplicated(out$game_pk), , drop = FALSE]
  rownames(out) <- NULL

  if (isTRUE(verbose)) {
    cat(sprintf(
      "Fallback schedule source returned %d game IDs for %s to %s.\n",
      nrow(out),
      format(as.Date(start_date), "%Y-%m-%d"),
      format(as.Date(end_date), "%Y-%m-%d")
    ))
  }

  out
}

event_key <- function(x) {
  out <- tolower(norm_chr(x))
  out <- gsub("[^a-z0-9]+", "_", out)
  out <- gsub("_+", "_", out)
  out <- gsub("^_|_$", "", out)
  out
}

derive_bb_type <- function(launch_angle, is_bbe) {
  out <- rep(NA_character_, length(launch_angle))
  la <- to_num(launch_angle)
  idx <- which(is_bbe & is.finite(la))
  if (!length(idx)) return(out)
  out[idx[la[idx] < 10]] <- "ground_ball"
  out[idx[la[idx] >= 10 & la[idx] < 25]] <- "line_drive"
  out[idx[la[idx] >= 25 & la[idx] < 50]] <- "fly_ball"
  out[idx[la[idx] >= 50]] <- "popup"
  out
}

compute_woba_value <- function(events_raw) {
  key <- event_key(events_raw)
  out <- rep(NA_real_, length(key))
  weights <- c(
    walk = 0.69,
    intent_walk = 0.69,
    hit_by_pitch = 0.72,
    single = 0.89,
    double = 1.27,
    triple = 1.62,
    home_run = 2.10
  )
  for (nm in names(weights)) {
    out[key == nm] <- as.numeric(weights[[nm]])
  }
  known_events <- nzchar(key)
  out[known_events & is.na(out)] <- 0
  out
}

normalize_college_statcast_events <- function(df) {
  if (!is.data.frame(df) || nrow(df) == 0) return(data.frame(stringsAsFactors = FALSE))

  list_cols <- names(df)[vapply(df, is.list, logical(1))]
  if (length(list_cols) > 0) {
    df <- df[, setdiff(names(df), list_cols), drop = FALSE]
  }

  game_date_raw <- coalesce_vec(df, c("game_date", "gameDate", "date"), default = NA_character_)
  game_date <- suppressWarnings(as.Date(game_date_raw))
  if (all(is.na(game_date)) && "gameDate" %in% names(df)) {
    # some feeds use m/d/Y
    game_date <- suppressWarnings(as.Date(norm_chr(df$gameDate), format = "%m/%d/%Y"))
  }

  events <- event_key(coalesce_vec(df, c("events"), default = ""))
  description <- tolower(norm_chr(coalesce_vec(df, c("description", "call_name", "pitch_call"), default = "")))
  pitch_type <- toupper(norm_chr(coalesce_vec(df, c("pitch_type", "pitch_name"), default = "")))

  launch_speed <- to_num(coalesce_vec(df, c("launch_speed", "hit_speed"), default = NA_real_))
  launch_angle <- to_num(coalesce_vec(df, c("launch_angle", "hit_angle"), default = NA_real_))
  hc_x <- to_num(coalesce_vec(df, c("hc_x"), default = NA_real_))
  hc_y <- to_num(coalesce_vec(df, c("hc_y"), default = NA_real_))

  is_bbe <- is.finite(launch_speed) | (is.finite(hc_x) & is.finite(hc_y)) | grepl("hit_into_play", description, fixed = TRUE)

  bb_type <- tolower(norm_chr(coalesce_vec(df, c("bb_type"), default = "")))
  fill_bb <- (!nzchar(bb_type) | bb_type == "na") & is_bbe
  if (any(fill_bb)) {
    bb_type_guess <- derive_bb_type(launch_angle, is_bbe = is_bbe)
    bb_type[fill_bb] <- bb_type_guess[fill_bb]
  }

  xba <- to_num(coalesce_vec(df, c("estimated_ba_using_speedangle", "xba"), default = NA_real_))
  xwoba_existing <- to_num(coalesce_vec(df, c("estimated_woba_using_speedangle", "xwoba"), default = NA_real_))
  woba_value <- to_num(coalesce_vec(df, c("woba_value"), default = NA_real_))
  woba_fallback <- compute_woba_value(events)
  missing_woba <- !is.finite(woba_value)
  woba_value[missing_woba] <- woba_fallback[missing_woba]

  xwoba <- xwoba_existing
  xwoba_fill <- !is.finite(xwoba) & is.finite(woba_value) & is_bbe
  xwoba[xwoba_fill] <- woba_value[xwoba_fill]

  is_barrel <- to_num(coalesce_vec(df, c("is_barrel"), default = NA_real_))
  launch_speed_angle <- to_int(coalesce_vec(df, c("launch_speed_angle"), default = NA_integer_))
  mark_barrel <- (is.finite(is_barrel) & is_barrel > 0) | launch_speed_angle == 6L
  launch_speed_angle[mark_barrel & !is.finite(launch_speed_angle)] <- 6L

  out <- data.frame(
    game_date = game_date,
    game_year = suppressWarnings(as.integer(format(game_date, "%Y"))),
    season = suppressWarnings(as.integer(format(game_date, "%Y"))),
    game_pk = to_int(coalesce_vec(df, c("game_pk"), default = NA_integer_)),
    play_id = norm_chr(coalesce_vec(df, c("play_id"), default = "")),
    inning = to_int(coalesce_vec(df, c("inning"), default = NA_integer_)),
    ab_number = to_int(coalesce_vec(df, c("ab_number"), default = NA_integer_)),
    pitch_number = to_int(coalesce_vec(df, c("pitch_number"), default = NA_integer_)),
    batter = to_int(coalesce_vec(df, c("batter"), default = NA_integer_)),
    pitcher = to_int(coalesce_vec(df, c("pitcher"), default = NA_integer_)),
    batter_name = norm_chr(coalesce_vec(df, c("batter_name"), default = "")),
    pitcher_name = norm_chr(coalesce_vec(df, c("pitcher_name"), default = "")),
    stand = toupper(norm_chr(coalesce_vec(df, c("stand"), default = ""))),
    p_throws = toupper(norm_chr(coalesce_vec(df, c("p_throws"), default = ""))),
    zone = to_int(coalesce_vec(df, c("zone"), default = NA_integer_)),
    balls = to_int(coalesce_vec(df, c("balls"), default = NA_integer_)),
    strikes = to_int(coalesce_vec(df, c("strikes"), default = NA_integer_)),
    description = description,
    events = events,
    type = norm_chr(coalesce_vec(df, c("type"), default = "")),
    pitch_type = pitch_type,
    pitch_name = norm_chr(coalesce_vec(df, c("pitch_name"), default = "")),
    woba_value = woba_value,
    estimated_woba_using_speedangle = xwoba,
    estimated_ba_using_speedangle = xba,
    launch_speed = launch_speed,
    launch_angle = launch_angle,
    launch_speed_angle = launch_speed_angle,
    release_speed = to_num(coalesce_vec(df, c("release_speed", "start_speed"), default = NA_real_)),
    release_pos_x = to_num(coalesce_vec(df, c("release_pos_x", "x0"), default = NA_real_)),
    release_pos_y = to_num(coalesce_vec(df, c("release_pos_y", "y0"), default = NA_real_)),
    release_pos_z = to_num(coalesce_vec(df, c("release_pos_z", "z0"), default = NA_real_)),
    release_extension = to_num(coalesce_vec(df, c("release_extension", "extension"), default = NA_real_)),
    bb_type = bb_type,
    plate_x = to_num(coalesce_vec(df, c("plate_x", "px"), default = NA_real_)),
    plate_z = to_num(coalesce_vec(df, c("plate_z", "pz"), default = NA_real_)),
    sz_top = to_num(coalesce_vec(df, c("sz_top"), default = NA_real_)),
    sz_bot = to_num(coalesce_vec(df, c("sz_bot"), default = NA_real_)),
    delta_run_exp = to_num(coalesce_vec(df, c("delta_run_exp"), default = NA_real_)),
    hc_x = hc_x,
    hc_y = hc_y,
    hit_distance_sc = to_num(coalesce_vec(df, c("hit_distance_sc", "hit_distance"), default = NA_real_)),
    stringsAsFactors = FALSE
  )

  out <- out[is.finite(out$batter) | is.finite(out$pitcher), , drop = FALSE]
  out <- out[!is.na(out$game_date), , drop = FALSE]

  key_cols <- c("game_pk", "play_id", "inning", "ab_number", "pitch_number", "batter", "pitcher")
  key_df <- out[, key_cols, drop = FALSE]
  key_txt <- apply(key_df, 1, function(r) paste(ifelse(is.na(r), "", r), collapse = "|"))
  keep <- !duplicated(key_txt)
  out <- out[keep, , drop = FALSE]
  rownames(out) <- NULL
  out
}

summarize_hitter_advanced <- function(df) {
  if (!is.data.frame(df) || nrow(df) == 0) return(data.frame(stringsAsFactors = FALSE))

  desc <- tolower(norm_chr(df$description))
  ev <- event_key(df$events)
  zone <- to_int(df$zone)
  ls <- to_num(df$launch_speed)
  la <- to_num(df$launch_angle)
  lsa <- to_int(df$launch_speed_angle)
  xw <- to_num(df$estimated_woba_using_speedangle)
  xba <- to_num(df$estimated_ba_using_speedangle)

  is_swing <- desc %in% c(
    "swinging_strike", "swinging_strike_blocked", "foul", "foul_tip",
    "foul_bunt", "hit_into_play", "hit_into_play_no_out", "hit_into_play_score", "missed_bunt"
  )
  is_whiff <- desc %in% c("swinging_strike", "swinging_strike_blocked", "missed_bunt")
  is_zone <- is.finite(zone) & zone >= 1L & zone <= 9L
  is_out_zone <- !is.na(zone) & !is_zone
  is_bbe <- is.finite(ls) | (desc %in% c("hit_into_play", "hit_into_play_no_out", "hit_into_play_score"))
  is_barrel <- is_bbe & is.finite(lsa) & lsa == 6L
  is_hard_hit <- is_bbe & is.finite(ls) & ls >= 95
  is_sweet <- is_bbe & is.finite(la) & la >= 8 & la <= 32
  is_optimal_la <- is_bbe & is.finite(la) & la >= 10 & la <= 25.5
  is_pa_end <- nzchar(ev)
  is_k <- ev == "strikeout"
  is_bb <- ev %in% c("walk", "intent_walk")
  is_hbp <- ev == "hit_by_pitch"
  is_sac_bunt <- ev == "sac_bunt"
  is_sac_fly <- ev == "sac_fly"
  is_catcher_interf <- ev == "catcher_interf"
  is_ab <- is_pa_end & !(is_bb | is_hbp | is_sac_bunt | is_sac_fly | is_catcher_interf)
  is_single <- ev == "single"
  is_double <- ev == "double"
  is_triple <- ev == "triple"
  is_hr <- ev == "home_run"

  tmp <- df
  tmp$is_swing <- is_swing
  tmp$is_whiff <- is_whiff
  tmp$is_zone <- is_zone
  tmp$is_out_zone <- is_out_zone
  tmp$is_bbe <- is_bbe
  tmp$is_barrel <- is_barrel
  tmp$is_hard_hit <- is_hard_hit
  tmp$is_sweet <- is_sweet
  tmp$is_pa_end <- is_pa_end
  tmp$is_k <- is_k
  tmp$is_bb <- is_bb
  tmp$is_ab <- is_ab
  tmp$is_single <- is_single
  tmp$is_double <- is_double
  tmp$is_triple <- is_triple
  tmp$is_hr <- is_hr
  tmp$is_optimal_la <- is_optimal_la
  tmp$xw <- xw
  tmp$xba <- xba
  tmp$ls <- ls

  out <- tmp %>%
    group_by(season = game_year, batter_id = batter) %>%
    summarise(
      player_name = dplyr::first(na_if(batter_name, "")),
      pa = sum(is_pa_end, na.rm = TRUE),
      swings = sum(is_swing, na.rm = TRUE),
      whiffs = sum(is_whiff, na.rm = TRUE),
      chase_opp = sum(is_out_zone, na.rm = TRUE),
      chase_swings = sum(is_out_zone & is_swing, na.rm = TRUE),
      bbe = sum(is_bbe, na.rm = TRUE),
      barrels = sum(is_barrel, na.rm = TRUE),
      hard_hit = sum(is_hard_hit, na.rm = TRUE),
      sweet_spot = sum(is_sweet, na.rm = TRUE),
      optimal_la = sum(is_optimal_la, na.rm = TRUE),
      at_bats = sum(is_ab, na.rm = TRUE),
      doubles = sum(is_double, na.rm = TRUE),
      triples = sum(is_triple, na.rm = TRUE),
      home_runs = sum(is_hr, na.rm = TRUE),
      strikeouts = sum(is_k, na.rm = TRUE),
      walks = sum(is_bb, na.rm = TRUE),
      xwoba_bbe = ifelse(sum(is_bbe & is.finite(xw), na.rm = TRUE) > 0, mean(xw[is_bbe], na.rm = TRUE), NA_real_),
      xba_bbe = ifelse(sum(is_bbe & is.finite(xba), na.rm = TRUE) > 0, mean(xba[is_bbe], na.rm = TRUE), NA_real_),
      avg_exit_velocity = ifelse(sum(is_bbe & is.finite(ls), na.rm = TRUE) > 0, mean(ls[is_bbe], na.rm = TRUE), NA_real_),
      .groups = "drop"
    ) %>%
    mutate(
      barrel_rate_bbe = if_else(bbe > 0, barrels / bbe, NA_real_),
      hard_hit_rate_bbe = if_else(bbe > 0, hard_hit / bbe, NA_real_),
      sweet_spot_rate_bbe = if_else(bbe > 0, sweet_spot / bbe, NA_real_),
      optimal_la_rate_bbe = if_else(bbe > 0, optimal_la / bbe, NA_real_),
      iso = if_else(at_bats > 0, (doubles + 2 * triples + 3 * home_runs) / at_bats, NA_real_),
      chase_rate = if_else(chase_opp > 0, chase_swings / chase_opp, NA_real_),
      whiff_rate = if_else(swings > 0, whiffs / swings, NA_real_),
      k_rate_pa = if_else(pa > 0, strikeouts / pa, NA_real_),
      bb_rate_pa = if_else(pa > 0, walks / pa, NA_real_)
    ) %>%
    select(
      season, batter_id, player_name,
      xwoba_bbe, xba_bbe, avg_exit_velocity,
      iso, optimal_la_rate_bbe,
      barrel_rate_bbe, hard_hit_rate_bbe, sweet_spot_rate_bbe,
      chase_rate, whiff_rate, k_rate_pa, bb_rate_pa
    )

  out <- as.data.frame(out)
  out$player_name[is.na(out$player_name)] <- ""
  rownames(out) <- NULL
  out
}

summarize_pitcher_advanced <- function(df) {
  if (!is.data.frame(df) || nrow(df) == 0) return(data.frame(stringsAsFactors = FALSE))

  desc <- tolower(norm_chr(df$description))
  ev <- event_key(df$events)
  zone <- to_int(df$zone)
  ls <- to_num(df$launch_speed)
  lsa <- to_int(df$launch_speed_angle)
  rel_spd <- to_num(df$release_speed)
  rel_ext <- to_num(df$release_extension)
  pitch_type <- toupper(norm_chr(df$pitch_type))
  pitch_name <- tolower(norm_chr(df$pitch_name))
  plate_x <- to_num(df$plate_x)
  plate_z <- to_num(df$plate_z)
  sz_top <- to_num(df$sz_top)
  sz_bot <- to_num(df$sz_bot)
  bb_type <- tolower(norm_chr(df$bb_type))
  xba <- to_num(df$estimated_ba_using_speedangle)

  is_swing <- desc %in% c(
    "swinging_strike", "swinging_strike_blocked", "foul", "foul_tip",
    "foul_bunt", "hit_into_play", "hit_into_play_no_out", "hit_into_play_score", "missed_bunt"
  )
  is_whiff <- desc %in% c("swinging_strike", "swinging_strike_blocked", "missed_bunt")
  is_zone <- is.finite(zone) & zone >= 1L & zone <= 9L
  is_out_zone <- !is.na(zone) & !is_zone
  is_bbe <- is.finite(ls) | (desc %in% c("hit_into_play", "hit_into_play_no_out", "hit_into_play_score"))
  is_barrel <- is_bbe & is.finite(lsa) & lsa == 6L
  is_hard_hit <- is_bbe & is.finite(ls) & ls >= 95
  is_pa_end <- nzchar(ev)
  is_k <- ev == "strikeout"
  is_bb <- ev %in% c("walk", "intent_walk")
  is_fastball <- pitch_type %in% c("FF", "FT", "SI", "FC")
  is_gb <- is_bbe & bb_type == "ground_ball"
  is_fb <- is_bbe & bb_type == "fly_ball"
  is_ld <- is_bbe & bb_type == "line_drive"
  is_pu <- is_bbe & bb_type %in% c("popup", "pop_up", "pop up")

  pt_norm <- pitch_type
  pt_norm[pitch_name %in% c("sweeper")] <- "ST"
  pt_norm[pt_norm == "CS"] <- "CU"
  pt_norm[pt_norm == "KC"] <- "CU"
  pt_norm[pt_norm == "SV"] <- "SL"
  pt_norm[pt_norm == "FO"] <- "FS"
  pt_norm[pt_norm == "SC"] <- "FC"
  pt_norm[pt_norm == "EP"] <- "CU"

  top <- sz_top
  bot <- sz_bot
  top[!is.finite(top)] <- 3.5
  bot[!is.finite(bot)] <- 1.5
  bad_zone <- !is.finite(top) | !is.finite(bot) | (top <= bot)
  top[bad_zone] <- 3.5
  bot[bad_zone] <- 1.5
  dx <- pmax(0, -0.83 - plate_x, plate_x - 0.83)
  dy <- pmax(0, bot - plate_z, plate_z - top)
  zone_dist <- sqrt((dx ^ 2) + (dy ^ 2)) * 12
  zone_dist[!(is.finite(plate_x) & is.finite(plate_z))] <- NA_real_

  comp_thr <- rep(4.2, length(pt_norm))
  comp_thr[pt_norm %in% c("FF", "SI", "FC")] <- 1.5
  comp_thr[pt_norm %in% c("CH")] <- 2.0
  comp_thr[pt_norm %in% c("FS")] <- 2.5
  comp_thr[pt_norm %in% c("SL", "ST")] <- 3.7
  comp_thr[!nzchar(pt_norm) | is.na(pt_norm)] <- 4.2

  comp_opp <- is.finite(zone_dist) & is.finite(comp_thr)
  is_comp <- comp_opp & (zone_dist <= comp_thr)

  tmp <- df
  tmp$is_swing <- is_swing
  tmp$is_whiff <- is_whiff
  tmp$is_zone <- is_zone
  tmp$is_out_zone <- is_out_zone
  tmp$is_bbe <- is_bbe
  tmp$is_barrel <- is_barrel
  tmp$is_hard_hit <- is_hard_hit
  tmp$is_pa_end <- is_pa_end
  tmp$is_k <- is_k
  tmp$is_bb <- is_bb
  tmp$is_fastball <- is_fastball
  tmp$is_gb <- is_gb
  tmp$is_fb <- is_fb
  tmp$is_ld <- is_ld
  tmp$is_pu <- is_pu
  tmp$is_comp <- is_comp
  tmp$comp_opp <- comp_opp
  tmp$ls <- ls
  tmp$xba <- xba
  tmp$rel_spd <- rel_spd
  tmp$rel_ext <- rel_ext

  out <- tmp %>%
    group_by(season = game_year, pitcher_id = pitcher) %>%
    summarise(
      player_name = dplyr::first(na_if(pitcher_name, "")),
      pa = sum(is_pa_end, na.rm = TRUE),
      swings = sum(is_swing, na.rm = TRUE),
      whiffs = sum(is_whiff, na.rm = TRUE),
      chase_opp = sum(is_out_zone, na.rm = TRUE),
      chase_swings = sum(is_out_zone & is_swing, na.rm = TRUE),
      bbe = sum(is_bbe, na.rm = TRUE),
      barrels = sum(is_barrel, na.rm = TRUE),
      hard_hit = sum(is_hard_hit, na.rm = TRUE),
      strikeouts = sum(is_k, na.rm = TRUE),
      walks = sum(is_bb, na.rm = TRUE),
      ground_balls = sum(is_gb, na.rm = TRUE),
      fly_balls = sum(is_fb, na.rm = TRUE),
      line_drives = sum(is_ld, na.rm = TRUE),
      popups = sum(is_pu, na.rm = TRUE),
      competitive_pitches = sum(is_comp, na.rm = TRUE),
      competitive_opportunities = sum(comp_opp, na.rm = TRUE),
      xba_allowed = ifelse(sum(is_bbe & is.finite(xba), na.rm = TRUE) > 0, mean(xba[is_bbe], na.rm = TRUE), NA_real_),
      avg_ev_allowed = ifelse(sum(is_bbe & is.finite(ls), na.rm = TRUE) > 0, mean(ls[is_bbe], na.rm = TRUE), NA_real_),
      avg_fastball_velocity = ifelse(sum(is_fastball & is.finite(rel_spd), na.rm = TRUE) > 0, mean(rel_spd[is_fastball], na.rm = TRUE), NA_real_),
      extension = ifelse(sum(is.finite(rel_ext), na.rm = TRUE) > 0, mean(rel_ext[is.finite(rel_ext)], na.rm = TRUE), NA_real_),
      .groups = "drop"
    ) %>%
    mutate(
      xera = NA_real_,
      chase_rate = if_else(chase_opp > 0, chase_swings / chase_opp, NA_real_),
      whiff_rate = if_else(swings > 0, whiffs / swings, NA_real_),
      k_rate_pa = if_else(pa > 0, strikeouts / pa, NA_real_),
      bb_rate_pa = if_else(pa > 0, walks / pa, NA_real_),
      barrel_allowed_rate = if_else(bbe > 0, barrels / bbe, NA_real_),
      hard_hit_allowed_rate = if_else(bbe > 0, hard_hit / bbe, NA_real_),
      gb_rate_bbe = if_else(bbe > 0, ground_balls / bbe, NA_real_),
      fb_rate_bbe = if_else(bbe > 0, fly_balls / bbe, NA_real_),
      ld_rate_bbe = if_else(bbe > 0, line_drives / bbe, NA_real_),
      pu_rate_bbe = if_else(bbe > 0, popups / bbe, NA_real_),
      competitive_pitch_rate = if_else(competitive_opportunities > 0, competitive_pitches / competitive_opportunities, NA_real_)
    ) %>%
    select(
      season, pitcher_id, player_name,
      xera, xba_allowed, avg_fastball_velocity, avg_ev_allowed,
      chase_rate, whiff_rate, k_rate_pa, bb_rate_pa,
      barrel_allowed_rate, hard_hit_allowed_rate,
      gb_rate_bbe, ld_rate_bbe, fb_rate_bbe, pu_rate_bbe,
      competitive_pitch_rate, extension
    )

  out <- as.data.frame(out)
  out$player_name[is.na(out$player_name)] <- ""
  rownames(out) <- NULL
  out
}

fetch_college_game_feed <- function(game_pk, request_timeout_sec = 20L, max_retries = 2L, verbose = TRUE) {
  url <- paste0("https://baseballsavant.mlb.com/gf?game_pk=", as.character(game_pk))
  attempts <- max(1L, suppressWarnings(as.integer(max_retries)) + 1L)
  payload <- NULL
  last_msg <- ""

  for (attempt in seq_len(attempts)) {
    raw_txt <- tryCatch(
      suppressWarnings(
        system2(
          command = "curl",
          args = c("--fail", "--silent", "--show-error", "--max-time", as.character(as.integer(request_timeout_sec)), url),
          stdout = TRUE,
          stderr = TRUE
        )
      ),
      error = function(e) {
        structure(character(0), status = 1L, errmsg = conditionMessage(e))
      }
    )
    status_attr <- suppressWarnings(as.integer(attr(raw_txt, "status")))
    status <- if (length(status_attr) > 0L && is.finite(status_attr[[1]])) status_attr[[1]] else 0L
    if (status != 0L || length(raw_txt) == 0L) {
      last_msg <- paste(raw_txt, collapse = " | ")
      if (!nzchar(last_msg)) last_msg <- as.character(attr(raw_txt, "errmsg") %||% "")
      if (attempt < attempts) Sys.sleep(0.25)
      next
    }

    payload <- tryCatch(
      jsonlite::fromJSON(paste(raw_txt, collapse = "\n"), flatten = TRUE),
      error = function(e) {
        last_msg <<- conditionMessage(e)
        NULL
      }
    )
    if (is.list(payload)) break
    if (attempt < attempts) Sys.sleep(0.25)
  }
  if (is.null(payload)) {
    if (isTRUE(verbose) && nzchar(last_msg)) {
      message("[college_statcast] failed game_pk=", game_pk, ": ", last_msg)
    }
    return(data.frame(stringsAsFactors = FALSE))
  }

  home <- payload[["team_home"]]
  away <- payload[["team_away"]]
  if (!is.data.frame(home)) home <- data.frame(stringsAsFactors = FALSE)
  if (!is.data.frame(away)) away <- data.frame(stringsAsFactors = FALSE)

  out <- dplyr::bind_rows(home, away)
  if (!is.data.frame(out) || nrow(out) == 0) return(data.frame(stringsAsFactors = FALSE))

  if (!("game_pk" %in% names(out))) out$game_pk <- as.integer(game_pk)
  if (!("game_date" %in% names(out))) out$game_date <- payload[["game_date"]] %||% payload[["gameDate"]] %||% NA_character_
  out
}

main <- function() {
  cfg <- parse_args(commandArgs(trailingOnly = TRUE))
  dir.create(cfg$output_dir, recursive = TRUE, showWarnings = FALSE)

  pitch_path <- file.path(cfg$output_dir, "college_statcast_pitch_events.csv")
  bbe_path <- file.path(cfg$output_dir, "college_statcast_bbe_events.csv")
  hit_adv_path <- file.path(cfg$output_dir, "college_statcast_hitting_advanced.csv")
  pit_adv_path <- file.path(cfg$output_dir, "college_statcast_pitching_advanced.csv")
  status_path <- file.path(cfg$output_dir, "college_statcast_sync_status.csv")

  games_url <- "https://raw.githubusercontent.com/robert-frey/college-baseball/main/amateur_savant_games.rds"
  games <- tryCatch({
    tf <- tempfile(fileext = ".rds")
    utils::download.file(games_url, tf, mode = "wb", quiet = !isTRUE(cfg$verbose))
    readRDS(tf)
  }, error = function(e) {
    stop("Failed to download NCAA Savant games list: ", conditionMessage(e), call. = FALSE)
  })

  if (!is.data.frame(games) || nrow(games) == 0) {
    stop("No rows returned from amateur_savant_games.rds", call. = FALSE)
  }

  if (!("game_pk" %in% names(games))) {
    stop("Games file missing game_pk column", call. = FALSE)
  }

  date_col <- if ("date" %in% names(games)) "date" else if ("game_date" %in% names(games)) "game_date" else NA_character_
  if (!is.character(date_col) || !nzchar(date_col)) {
    stop("Games file missing date/game_date column", call. = FALSE)
  }

  games$game_date <- suppressWarnings(as.Date(norm_chr(games[[date_col]])))
  games <- games[!is.na(games$game_date), , drop = FALSE]

  if ("league_name" %in% names(games)) {
    games <- games[tolower(norm_chr(games$league_name)) == tolower(trimws(cfg$league_name)), , drop = FALSE]
  }
  if ("statcast_available" %in% names(games)) {
    games <- games[normalize_yes(games$statcast_available), , drop = FALSE]
  }
  if (is.finite(cfg$season)) {
    games <- games[suppressWarnings(as.integer(format(games$game_date, "%Y"))) == as.integer(cfg$season), , drop = FALSE]
  }
  games <- games[games$game_date >= cfg$start_date & games$game_date <= cfg$end_date, , drop = FALSE]
  games <- games[order(games$game_date, games$game_pk), , drop = FALSE]

  if (nrow(games) == 0) {
    if (isTRUE(cfg$verbose)) {
      cat("Primary games source returned no eligible rows; trying Stats API schedule fallback...\n")
    }
    games <- fetch_college_schedule_games_fallback(
      start_date = cfg$start_date,
      end_date = cfg$end_date,
      season = cfg$season,
      verbose = cfg$verbose
    )
    if (!is.data.frame(games) || nrow(games) == 0) {
      stop("No eligible NCAA Savant games found for selected filters (including fallback schedule source).", call. = FALSE)
    }
  }

  existing_game_pks <- character(0)
  existing_rows <- data.frame(stringsAsFactors = FALSE)
  if (isTRUE(cfg$append) && !isTRUE(cfg$refresh_all) && file.exists(pitch_path)) {
    existing_rows <- safe_read_csv(pitch_path)
    if (is.data.frame(existing_rows) && nrow(existing_rows) > 0 && "game_pk" %in% names(existing_rows)) {
      existing_game_pks <- unique(norm_chr(existing_rows$game_pk))
      existing_game_pks <- existing_game_pks[nzchar(existing_game_pks)]
    }
  }

  games$game_pk_chr <- norm_chr(games$game_pk)
  if (length(existing_game_pks) > 0) {
    games <- games[!(games$game_pk_chr %in% existing_game_pks), , drop = FALSE]
  }

  if (is.finite(cfg$max_games) && nrow(games) > cfg$max_games) {
    games <- games[seq_len(cfg$max_games), , drop = FALSE]
  }

  if (isTRUE(cfg$verbose)) {
    cat(sprintf("College Statcast sync: %d game(s) queued (%s to %s).\n",
      nrow(games), format(cfg$start_date), format(cfg$end_date)
    ))
  }

  pulled <- vector("list", nrow(games))
  ok_n <- 0L
  for (i in seq_len(nrow(games))) {
    gpk <- games$game_pk_chr[[i]]
    if (isTRUE(cfg$verbose) && (i == 1L || i %% 25L == 0L || i == nrow(games))) {
      cat(sprintf("  pulling game %d/%d (game_pk=%s)\n", i, nrow(games), gpk))
    }
    gdf <- fetch_college_game_feed(
      gpk,
      request_timeout_sec = cfg$request_timeout_sec,
      max_retries = cfg$max_retries,
      verbose = cfg$verbose
    )
    if (is.data.frame(gdf) && nrow(gdf) > 0) {
      ok_n <- ok_n + 1L
      pulled[[i]] <- gdf
    } else {
      pulled[[i]] <- data.frame(stringsAsFactors = FALSE)
    }
    if (cfg$sleep_ms > 0L && i < nrow(games)) {
      Sys.sleep(cfg$sleep_ms / 1000)
    }
  }

  new_raw <- dplyr::bind_rows(pulled)
  new_norm <- normalize_college_statcast_events(new_raw)

  existing_norm <- normalize_college_statcast_events(existing_rows)
  full_norm <- if (isTRUE(cfg$append) && nrow(existing_norm) > 0) {
    dplyr::bind_rows(existing_norm, new_norm)
  } else {
    new_norm
  }

  if (nrow(full_norm) > 0) {
    dedupe_key <- paste(
      ifelse(is.na(full_norm$game_pk), "", full_norm$game_pk),
      ifelse(is.na(full_norm$play_id), "", full_norm$play_id),
      ifelse(is.na(full_norm$inning), "", full_norm$inning),
      ifelse(is.na(full_norm$ab_number), "", full_norm$ab_number),
      ifelse(is.na(full_norm$pitch_number), "", full_norm$pitch_number),
      ifelse(is.na(full_norm$batter), "", full_norm$batter),
      ifelse(is.na(full_norm$pitcher), "", full_norm$pitcher),
      sep = "|"
    )
    full_norm <- full_norm[!duplicated(dedupe_key), , drop = FALSE]
  }
  full_norm <- full_norm[order(full_norm$game_date, full_norm$game_pk, full_norm$inning, full_norm$ab_number, full_norm$pitch_number), , drop = FALSE]
  rownames(full_norm) <- NULL

  is_bbe <- is.finite(to_num(full_norm$launch_speed)) | (is.finite(to_num(full_norm$hc_x)) & is.finite(to_num(full_norm$hc_y)))
  bbe <- full_norm[is_bbe, c(
    "season", "game_date", "batter", "pitcher", "events", "bb_type",
    "stand", "p_throws", "pitch_type",
    "hc_x", "hc_y", "hit_distance_sc", "launch_speed", "launch_angle",
    "estimated_woba_using_speedangle", "estimated_ba_using_speedangle"
  ), drop = FALSE]
  rownames(bbe) <- NULL

  hit_adv <- summarize_hitter_advanced(full_norm)
  pit_adv <- summarize_pitcher_advanced(full_norm)

  utils::write.csv(full_norm, pitch_path, row.names = FALSE, na = "")
  utils::write.csv(bbe, bbe_path, row.names = FALSE, na = "")
  utils::write.csv(hit_adv, hit_adv_path, row.names = FALSE, na = "")
  utils::write.csv(pit_adv, pit_adv_path, row.names = FALSE, na = "")

  status <- data.frame(
    last_run_utc = format(Sys.time(), tz = "UTC", usetz = TRUE),
    start_date = format(cfg$start_date),
    end_date = format(cfg$end_date),
    season_filter = ifelse(is.finite(cfg$season), as.character(cfg$season), ""),
    games_queued = as.integer(nrow(games)),
    games_pulled_ok = as.integer(ok_n),
    pitch_rows_total = as.integer(nrow(full_norm)),
    bbe_rows_total = as.integer(nrow(bbe)),
    hitter_rows_total = as.integer(nrow(hit_adv)),
    pitcher_rows_total = as.integer(nrow(pit_adv)),
    stringsAsFactors = FALSE
  )
  utils::write.csv(status, status_path, row.names = FALSE, na = "")

  cat(sprintf("Wrote %s (%d rows)\n", pitch_path, nrow(full_norm)))
  cat(sprintf("Wrote %s (%d rows)\n", bbe_path, nrow(bbe)))
  cat(sprintf("Wrote %s (%d rows)\n", hit_adv_path, nrow(hit_adv)))
  cat(sprintf("Wrote %s (%d rows)\n", pit_adv_path, nrow(pit_adv)))
  cat(sprintf("Wrote %s\n", status_path))
}

main()
