#!/usr/bin/env Rscript

suppressPackageStartupMessages({
  library(jsonlite)
})

args <- commandArgs(trailingOnly = TRUE)

parse_args <- function(argv) {
  out <- list(
    output_dir = "data",
    season = NA_integer_,
    divisions = c(1L, 2L, 3L),
    max_teams = NA_integer_,
    sleep_ms = 0L
  )

  if (length(argv) == 0) {
    return(out)
  }

  i <- 1L
  while (i <= length(argv)) {
    token <- argv[[i]]
    if (!startsWith(token, "--")) {
      stop(sprintf("Unexpected argument: %s", token), call. = FALSE)
    }

    token <- substring(token, 3L)
    key <- token
    value <- NA_character_

    if (grepl("=", token, fixed = TRUE)) {
      key <- sub("=.*$", "", token)
      value <- sub("^[^=]*=", "", token)
    } else {
      next_is_value <- (i < length(argv) && !startsWith(argv[[i + 1L]], "--"))
      if (next_is_value) {
        value <- argv[[i + 1L]]
        i <- i + 1L
      } else {
        value <- "1"
      }
    }

    key <- trimws(tolower(key))
    value <- trimws(as.character(value))

    if (identical(key, "output-dir")) {
      out$output_dir <- value
    } else if (identical(key, "season")) {
      out$season <- suppressWarnings(as.integer(value))
    } else if (identical(key, "divisions")) {
      pieces <- unlist(strsplit(value, ",", fixed = TRUE), use.names = FALSE)
      divs <- suppressWarnings(as.integer(trimws(pieces)))
      divs <- divs[!is.na(divs) & divs %in% c(1L, 2L, 3L)]
      out$divisions <- if (length(divs) > 0) unique(divs) else c(1L, 2L, 3L)
    } else if (identical(key, "max-teams")) {
      out$max_teams <- suppressWarnings(as.integer(value))
    } else if (identical(key, "sleep-ms")) {
      out$sleep_ms <- suppressWarnings(as.integer(value))
    } else if (identical(key, "help")) {
      cat(
        "Usage: Rscript scripts/sync_ncaa_lookup.R [options]\n",
        "\n",
        "Options:\n",
        "  --output-dir PATH   Output directory (default: data)\n",
        "  --season YYYY       Season to sync (default: latest available)\n",
        "  --divisions 1,2,3   NCAA divisions for team lookup (default: 1,2,3)\n",
        "  --max-teams N       Limit team-roster calls for faster test runs\n",
        "  --sleep-ms N        Delay between roster calls in milliseconds (default: 0)\n",
        sep = ""
      )
      quit(save = "no", status = 0L)
    } else {
      stop(sprintf("Unknown option: --%s", key), call. = FALSE)
    }

    i <- i + 1L
  }

  if (is.na(out$max_teams) || out$max_teams < 1L) {
    out$max_teams <- NA_integer_
  }
  if (is.na(out$sleep_ms) || out$sleep_ms < 0L) {
    out$sleep_ms <- 0L
  }

  out
}

cfg <- parse_args(args)
options(timeout = max(60, getOption("timeout", default = 60)))

download_rds <- function(url) {
  readRDS(gzcon(base::url(url)))
}

fetch_roster <- function(team_id, season) {
  endpoint <- sprintf("https://statsapi.mlb.com/api/v1/teams/%s/roster?season=%s", as.integer(team_id), as.integer(season))
  payload <- tryCatch(
    jsonlite::fromJSON(endpoint, simplifyDataFrame = TRUE),
    error = function(e) NULL
  )

  if (is.null(payload) || is.null(payload$roster) || !is.data.frame(payload$roster) || nrow(payload$roster) == 0) {
    return(NULL)
  }
  if (!("person" %in% names(payload$roster)) || !is.data.frame(payload$roster$person)) {
    return(NULL)
  }

  people <- payload$roster$person
  if (!("fullName" %in% names(people))) {
    return(NULL)
  }

  player_name <- trimws(as.character(people$fullName))
  keep <- nzchar(player_name)
  if (!any(keep)) {
    return(NULL)
  }

  key_mlbam <- if ("id" %in% names(people)) suppressWarnings(as.integer(people$id)) else rep(NA_integer_, length(player_name))

  data.frame(
    player_name = player_name[keep],
    key_mlbam = key_mlbam[keep],
    team_id = as.integer(team_id),
    season = as.integer(season),
    stringsAsFactors = FALSE
  )
}

cat("Downloading NCAA team lookup...\n")
ncaa_lookup_url <- "https://raw.githubusercontent.com/robert-frey/college-baseball/main/ncaa_team_lookup.rds"
ncaa_lookup <- download_rds(ncaa_lookup_url)

if (!is.data.frame(ncaa_lookup) || nrow(ncaa_lookup) == 0) {
  stop("Could not load NCAA team lookup data.", call. = FALSE)
}

available_seasons <- sort(unique(suppressWarnings(as.integer(ncaa_lookup$year))))
available_seasons <- available_seasons[!is.na(available_seasons)]
if (length(available_seasons) == 0) {
  stop("NCAA team lookup is missing valid season values.", call. = FALSE)
}

season <- cfg$season
if (is.na(season)) {
  season <- max(available_seasons)
}
if (!(season %in% available_seasons)) {
  nearest <- max(available_seasons[available_seasons <= season], na.rm = TRUE)
  if (!is.finite(nearest)) {
    nearest <- max(available_seasons)
  }
  cat(sprintf("Requested season %s not available in NCAA lookup; using %s.\n", season, nearest))
  season <- as.integer(nearest)
}

ncaa_teams <- ncaa_lookup[ncaa_lookup$year == season & ncaa_lookup$division %in% cfg$divisions, , drop = FALSE]
if (nrow(ncaa_teams) == 0) {
  stop(sprintf("No NCAA teams found for season %s and divisions %s.", season, paste(cfg$divisions, collapse = ",")), call. = FALSE)
}

source_updated_at <- format(Sys.time(), tz = "UTC", usetz = TRUE)

ncaa_teams_out <- data.frame(
  team_name = trimws(as.character(ncaa_teams$team_name)),
  team_id = suppressWarnings(as.integer(ncaa_teams$team_id)),
  division = suppressWarnings(as.integer(ncaa_teams$division)),
  conference = trimws(as.character(ncaa_teams$conference)),
  conference_id = suppressWarnings(as.integer(ncaa_teams$conference_id)),
  season = suppressWarnings(as.integer(ncaa_teams$year)),
  season_id = suppressWarnings(as.integer(ncaa_teams$season_id)),
  source = "robert-frey/ncaa_team_lookup.rds",
  source_updated_at = source_updated_at,
  stringsAsFactors = FALSE
)

ncaa_teams_out <- ncaa_teams_out[nzchar(ncaa_teams_out$team_name), , drop = FALSE]
ncaa_teams_out <- ncaa_teams_out[!duplicated(tolower(ncaa_teams_out$team_name)), , drop = FALSE]
ncaa_teams_out <- ncaa_teams_out[order(ncaa_teams_out$team_name), , drop = FALSE]
rownames(ncaa_teams_out) <- NULL

cat("Downloading college team universe for player lookup...\n")
amateur_teams_url <- "https://raw.githubusercontent.com/robert-frey/college-baseball/main/amateur_teams.rds"
amateur_teams <- download_rds(amateur_teams_url)

build_roster_teams_from_ncaa_lookup <- function(ncaa_df, season_val) {
  if (!is.data.frame(ncaa_df) || nrow(ncaa_df) == 0) {
    return(data.frame(team_id = integer(0), team_name = character(0), season = integer(0), fallback_season = integer(0), stringsAsFactors = FALSE))
  }
  out <- data.frame(
    team_id = suppressWarnings(as.integer(ncaa_df$team_id)),
    team_name = trimws(as.character(ncaa_df$team_name)),
    season = as.integer(season_val),
    fallback_season = NA_integer_,
    stringsAsFactors = FALSE
  )
  out <- out[!is.na(out$team_id) & nzchar(out$team_name), , drop = FALSE]
  out <- out[!duplicated(out$team_id), , drop = FALSE]
  rownames(out) <- NULL
  out
}

if (!is.data.frame(amateur_teams) || nrow(amateur_teams) == 0) {
  warning("Could not load amateur team universe; falling back to NCAA team lookup for roster fetch.", call. = FALSE)
  teams_for_rosters <- build_roster_teams_from_ncaa_lookup(ncaa_teams_out, season)
} else {
  amateur_seasons <- sort(unique(suppressWarnings(as.integer(amateur_teams$year))))
  amateur_seasons <- amateur_seasons[!is.na(amateur_seasons)]

  if (season %in% amateur_seasons) {
    teams_for_rosters <- amateur_teams[amateur_teams$year == season, c("team_id", "team_name", "year"), drop = FALSE]
    names(teams_for_rosters)[names(teams_for_rosters) == "year"] <- "season"
    teams_for_rosters$team_id <- suppressWarnings(as.integer(teams_for_rosters$team_id))
    teams_for_rosters$season <- suppressWarnings(as.integer(teams_for_rosters$season))
    teams_for_rosters$fallback_season <- teams_for_rosters$season
    teams_for_rosters$team_name <- trimws(as.character(teams_for_rosters$team_name))
    teams_for_rosters <- teams_for_rosters[!is.na(teams_for_rosters$team_id) & nzchar(teams_for_rosters$team_name), , drop = FALSE]
    teams_for_rosters <- teams_for_rosters[!duplicated(teams_for_rosters$team_id), , drop = FALSE]
  } else {
    fallback_season <- max(amateur_seasons[amateur_seasons <= season], na.rm = TRUE)
    if (!is.finite(fallback_season)) {
      fallback_season <- max(amateur_seasons, na.rm = TRUE)
    }
    fallback_season <- suppressWarnings(as.integer(fallback_season))
    cat(sprintf("Season %s is not available in amateur_teams.rds; using NCAA team lookup IDs for roster fetch (fallback roster season: %s).\n", season, fallback_season))
    teams_for_rosters <- build_roster_teams_from_ncaa_lookup(ncaa_teams_out, season)
    teams_for_rosters$fallback_season <- fallback_season
  }
}

if (!is.na(cfg$max_teams) && cfg$max_teams < nrow(teams_for_rosters)) {
  teams_for_rosters <- teams_for_rosters[seq_len(cfg$max_teams), , drop = FALSE]
  cat(sprintf("Limiting roster fetch to first %d teams for this run.\n", nrow(teams_for_rosters)))
}

rosters <- vector("list", nrow(teams_for_rosters))
if (nrow(teams_for_rosters) > 0) {
  cat(sprintf("Fetching player rosters from MLB Stats API (%d teams)...\n", nrow(teams_for_rosters)))
}

for (i in seq_len(nrow(teams_for_rosters))) {
  if (i %% 25L == 0L || i == nrow(teams_for_rosters)) {
    cat(sprintf("  roster %d/%d\n", i, nrow(teams_for_rosters)))
  }
  team_id_i <- teams_for_rosters$team_id[[i]]
  target_season_i <- suppressWarnings(as.integer(teams_for_rosters$season[[i]]))
  fallback_season_i <- suppressWarnings(as.integer(teams_for_rosters$fallback_season[[i]]))

  roster_i <- fetch_roster(team_id_i, target_season_i)
  roster_source_season_i <- target_season_i

  if (is.null(roster_i) && is.finite(fallback_season_i) && fallback_season_i != target_season_i) {
    roster_i <- fetch_roster(team_id_i, fallback_season_i)
    roster_source_season_i <- fallback_season_i
    if (!is.null(roster_i) && nrow(roster_i) > 0) {
      roster_i$season <- target_season_i
    }
  }

  if (!is.null(roster_i) && nrow(roster_i) > 0) {
    roster_i$roster_source_season <- as.integer(roster_source_season_i)
  }
  rosters[[i]] <- roster_i
  if (cfg$sleep_ms > 0L) {
    Sys.sleep(cfg$sleep_ms / 1000)
  }
}

players_out <- if (length(rosters) == 0) {
  data.frame(
    player_name = character(0),
    team_name = character(0),
    team_id = integer(0),
    season = integer(0),
    key_mlbam = integer(0),
    source = character(0),
    source_updated_at = character(0),
    stringsAsFactors = FALSE
  )
} else {
  rosters_df <- dplyr::bind_rows(rosters)
  if (!is.data.frame(rosters_df) || nrow(rosters_df) == 0) {
    data.frame(
      player_name = character(0),
      team_name = character(0),
      team_id = integer(0),
      season = integer(0),
      key_mlbam = integer(0),
      source = character(0),
      source_updated_at = character(0),
      stringsAsFactors = FALSE
    )
  } else {
    rosters_df$team_id <- suppressWarnings(as.integer(rosters_df$team_id))
    rosters_df$season <- suppressWarnings(as.integer(rosters_df$season))
    rosters_df$key_mlbam <- suppressWarnings(as.integer(rosters_df$key_mlbam))

    idx <- match(rosters_df$team_id, teams_for_rosters$team_id)
    rosters_df$team_name <- as.character(teams_for_rosters$team_name[idx])
    rosters_df$team_name[is.na(rosters_df$team_name)] <- ""

    rosters_df$player_name <- trimws(as.character(rosters_df$player_name))
    rosters_df <- rosters_df[nzchar(rosters_df$player_name), , drop = FALSE]

    rosters_df <- rosters_df[!duplicated(tolower(paste(rosters_df$player_name, rosters_df$team_name, sep = "|"))), , drop = FALSE]
    rosters_df <- rosters_df[order(rosters_df$player_name, rosters_df$team_name), , drop = FALSE]
    rownames(rosters_df) <- NULL

    data.frame(
      player_name = as.character(rosters_df$player_name),
      team_name = as.character(rosters_df$team_name),
      team_id = as.integer(rosters_df$team_id),
      season = as.integer(rosters_df$season),
      key_mlbam = as.integer(rosters_df$key_mlbam),
      roster_source_season = suppressWarnings(as.integer(rosters_df$roster_source_season)),
      source = ifelse(
        suppressWarnings(as.integer(rosters_df$roster_source_season)) == suppressWarnings(as.integer(rosters_df$season)),
        "mlb_statsapi_college_rosters",
        "mlb_statsapi_college_rosters_carryforward"
      ),
      source_updated_at = source_updated_at,
      stringsAsFactors = FALSE
    )
  }
}

output_dir <- normalizePath(cfg$output_dir, winslash = "/", mustWork = FALSE)
dir.create(output_dir, recursive = TRUE, showWarnings = FALSE)

teams_path <- file.path(output_dir, "ncaa_teams.csv")
players_path <- file.path(output_dir, "ncaa_players.csv")

if (!is.data.frame(players_out) || nrow(players_out) == 0) {
  existing_players <- tryCatch(
    utils::read.csv(players_path, stringsAsFactors = FALSE),
    error = function(e) data.frame(stringsAsFactors = FALSE)
  )
  if (is.data.frame(existing_players) && nrow(existing_players) > 0 && all(c("player_name", "team_name", "team_id", "season", "key_mlbam") %in% names(existing_players))) {
    existing_players$season <- suppressWarnings(as.integer(existing_players$season))
    latest_existing_season <- suppressWarnings(max(existing_players$season, na.rm = TRUE))
    if (is.finite(latest_existing_season)) {
      carry <- existing_players[existing_players$season == latest_existing_season, c("player_name", "team_name", "team_id", "season", "key_mlbam"), drop = FALSE]
      carry$team_id <- suppressWarnings(as.integer(carry$team_id))
      carry$key_mlbam <- suppressWarnings(as.integer(carry$key_mlbam))
      carry$season <- as.integer(season)
      carry$roster_source_season <- as.integer(latest_existing_season)
      carry$source <- "carryforward_existing_ncaa_players"
      carry$source_updated_at <- source_updated_at
      carry <- carry[nzchar(trimws(as.character(carry$player_name))), , drop = FALSE]
      carry <- carry[!duplicated(tolower(paste(trimws(as.character(carry$player_name)), trimws(as.character(carry$team_name)), sep = "|"))), , drop = FALSE]
      rownames(carry) <- NULL
      players_out <- carry
      warning(
        sprintf(
          "No live roster rows were returned for season %s. Carrying forward %d players from season %s.",
          season,
          nrow(players_out),
          latest_existing_season
        ),
        call. = FALSE
      )
    }
  }
}

utils::write.csv(ncaa_teams_out, teams_path, row.names = FALSE, na = "")
utils::write.csv(players_out, players_path, row.names = FALSE, na = "")

cat(sprintf("Wrote NCAA teams:   %d rows -> %s\n", nrow(ncaa_teams_out), teams_path))
cat(sprintf("Wrote NCAA players: %d rows -> %s\n", nrow(players_out), players_path))
