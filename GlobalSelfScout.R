suppressPackageStartupMessages({
  library(shiny)
  library(DBI)
  library(dplyr)
  library(DT)
  library(digest)
  library(sortable)
  library(leaflet)
})

# Optional local secrets bootstrap for hosts that do not support managed env vars.
# Desktop wrapper sets SELFSCOUT_DISABLE_LOCAL_SECRETS=1 by default to avoid
# bundling/deploying machine-specific credentials into end-user apps.
disable_local_secrets <- identical(trimws(Sys.getenv("SELFSCOUT_DISABLE_LOCAL_SECRETS", "0")), "1")
bootstrap_paths <- unique(c(
  trimws(Sys.getenv("SELFSCOUT_CONFIG_FILE", "")),
  if (isTRUE(disable_local_secrets)) NULL else c("selfscout-secrets.R", "selfscout-secrets.local.R")
))
bootstrap_paths <- bootstrap_paths[nzchar(bootstrap_paths)]

for (cfg_path in bootstrap_paths) {
  if (file.exists(cfg_path)) {
    tryCatch(
      source(cfg_path, local = TRUE),
      error = function(e) {
        stop(sprintf("Failed loading config file '%s': %s", cfg_path, e$message))
      }
    )
    break
  }
}

raw_backend <- tolower(trimws(Sys.getenv("SELFSCOUT_DB_BACKEND", "")))
db_url <- trimws(Sys.getenv("SELFSCOUT_DB_URL", Sys.getenv("DATABASE_URL", "")))
if (!nzchar(raw_backend)) {
  raw_backend <- if (nzchar(db_url)) "postgres" else "sqlite"
}

db_backend <- if (raw_backend %in% c("postgres", "postgresql", "supabase")) "postgres" else "sqlite"

is_postgres_backend <- function() {
  identical(db_backend, "postgres")
}

deployment_env <- tolower(trimws(Sys.getenv("R_CONFIG_ACTIVE", "")))
is_noninteractive_runtime <- !interactive()
is_shinyapps_runtime <- identical(deployment_env, "shinyapps")
if ((is_noninteractive_runtime || is_shinyapps_runtime) && !is_postgres_backend() && !identical(Sys.getenv("SELFSCOUT_ALLOW_EPHEMERAL", "0"), "1")) {
  stop(
    "SelfScout Baseball is running in a non-interactive runtime with SQLite (ephemeral storage).\n",
    "Set SELFSCOUT_DB_BACKEND=postgres and SELFSCOUT_DB_URL (or DATABASE_URL) to prevent account/report loss.\n",
    "Set SELFSCOUT_ALLOW_EPHEMERAL=1 only if you intentionally accept temporary data."
  )
}

message(
  sprintf(
    "SelfScout Baseball DB backend: %s%s",
    db_backend,
    if (is_postgres_backend()) " (persistent external DB)" else " (local/ephemeral DB)"
  )
)

required_pkgs <- c("shiny", "DBI", "dplyr", "DT", "digest", "sortable", "jsonlite", "leaflet", "plotly")
if (is_postgres_backend()) {
  required_pkgs <- c(required_pkgs, "RPostgres")
} else {
  required_pkgs <- c(required_pkgs, "RSQLite")
}
missing_pkgs <- required_pkgs[!vapply(required_pkgs, requireNamespace, logical(1), quietly = TRUE)]

if (length(missing_pkgs) > 0) {
  stop(
    "Missing required packages: ",
    paste(missing_pkgs, collapse = ", "),
    "\nInstall them in R before starting SelfScout Baseball."
  )
}

app_dir <- normalizePath(getwd(), winslash = "/", mustWork = TRUE)
db_path <- Sys.getenv("SELFSCOUT_DB_PATH", file.path(app_dir, "data", "selfscout.sqlite"))
password_salt <- Sys.getenv("SELFSCOUT_PASSWORD_SALT", "change_me_for_production")
recovery_key_salt <- Sys.getenv("SELFSCOUT_RECOVERY_SALT", paste0(password_salt, "::recovery"))
session_token_salt <- Sys.getenv("SELFSCOUT_SESSION_TOKEN_SALT", paste0(password_salt, "::session"))
session_ttl_days <- suppressWarnings(as.integer(trimws(Sys.getenv("SELFSCOUT_SESSION_TTL_DAYS", "30"))))
if (is.na(session_ttl_days) || session_ttl_days < 1L) {
  session_ttl_days <- 30L
}
media_storage_root <- normalizePath(Sys.getenv("SELFSCOUT_MEDIA_ROOT", file.path(app_dir, "data", "media")), winslash = "/", mustWork = FALSE)
media_resource_prefix <- trimws(Sys.getenv("SELFSCOUT_MEDIA_RESOURCE_PREFIX", "selfscout-media"))
if (!nzchar(media_resource_prefix)) {
  media_resource_prefix <- "selfscout-media"
}
media_base_url <- trimws(Sys.getenv("SELFSCOUT_MEDIA_BASE_URL", ""))
mlb_current_players_path <- Sys.getenv("SELFSCOUT_MLB_CURRENT_PATH", file.path(app_dir, "data", "mlb_current_players.csv"))
milb_current_players_path <- Sys.getenv("SELFSCOUT_MILB_CURRENT_PATH", file.path(app_dir, "data", "milb_current_players.csv"))
milb_teams_path <- Sys.getenv("SELFSCOUT_MILB_TEAMS_PATH", file.path(app_dir, "data", "milb_teams.csv"))
ncaa_players_path <- Sys.getenv("SELFSCOUT_NCAA_PLAYERS_PATH", file.path(app_dir, "data", "ncaa_players.csv"))
ncaa_teams_path <- Sys.getenv("SELFSCOUT_NCAA_TEAMS_PATH", file.path(app_dir, "data", "ncaa_teams.csv"))
lookup_file_cache <- new.env(parent = emptyenv())
lookup_status_cache <- new.env(parent = emptyenv())
selfscout_pg_schema_bootstrap_version <- "2026.03.26.1"

dir.create(media_storage_root, recursive = TRUE, showWarnings = FALSE)
try(shiny::addResourcePath(media_resource_prefix, media_storage_root), silent = TRUE)

trim_leading_slashes <- function(x) {
  sub("^/+", "", as.character(x))
}

media_rel_path <- function(...) {
  rel <- file.path(...)
  rel <- gsub("\\\\", "/", rel)
  trim_leading_slashes(rel)
}

media_abs_path <- function(path) {
  if (is.null(path) || length(path) == 0 || is.na(path)) {
    return("")
  }

  raw <- trimws(as.character(path))
  if (!nzchar(raw)) {
    return("")
  }

  if (grepl("^https?://", raw, ignore.case = TRUE)) {
    return("")
  }

  if (grepl("^(/|[A-Za-z]:[/\\\\])", raw)) {
    return(raw)
  }

  rel <- trim_leading_slashes(raw)
  resource_prefix <- paste0(media_resource_prefix, "/")
  if (startsWith(rel, resource_prefix)) {
    rel <- substring(rel, nchar(resource_prefix) + 1L)
  }

  if (startsWith(rel, "uploads/")) {
    return(file.path(app_dir, "www", rel))
  }

  modern_abs <- file.path(media_storage_root, rel)
  if (file.exists(modern_abs)) {
    return(modern_abs)
  }

  file.path(app_dir, "www", rel)
}

media_public_url <- function(path) {
  if (is.null(path) || length(path) == 0 || is.na(path)) {
    return("")
  }

  raw <- trimws(as.character(path))
  if (!nzchar(raw)) {
    return("")
  }

  if (grepl("^https?://", raw, ignore.case = TRUE)) {
    return(raw)
  }

  rel <- trim_leading_slashes(raw)
  resource_prefix <- paste0(media_resource_prefix, "/")

  if (startsWith(rel, resource_prefix)) {
    return(paste0("/", rel))
  }

  if (startsWith(rel, "uploads/")) {
    return(paste0("/", rel))
  }

  if (nzchar(media_base_url)) {
    return(paste0(sub("/+$", "", media_base_url), "/", rel))
  }

  paste0("/", media_resource_prefix, "/", rel)
}

lookup_file_stamp <- function(path) {
  finfo <- suppressWarnings(file.info(path))
  if (is.null(finfo) || nrow(finfo) != 1 || is.na(finfo$mtime[[1]])) {
    return("")
  }
  paste(as.numeric(finfo$mtime[[1]]), as.numeric(finfo$size[[1]]), sep = "::")
}

cached_lookup_csv <- function(path, parser, empty_df) {
  candidate <- trimws(as.character(path))
  if (!nzchar(candidate) || !file.exists(candidate)) {
    return(empty_df)
  }

  cache_key <- normalizePath(candidate, winslash = "/", mustWork = FALSE)
  stamp <- lookup_file_stamp(candidate)

  if (nzchar(stamp) && exists(cache_key, envir = lookup_file_cache, inherits = FALSE)) {
    entry <- get(cache_key, envir = lookup_file_cache, inherits = FALSE)
    if (is.list(entry) && identical(entry$stamp, stamp) && is.data.frame(entry$data)) {
      return(entry$data)
    }
  }

  out <- tryCatch(
    parser(candidate),
    error = function(e) NULL
  )
  if (!is.data.frame(out)) {
    out <- empty_df
  }

  if (nzchar(stamp)) {
    assign(cache_key, list(stamp = stamp, data = out), envir = lookup_file_cache)
  }

  out
}

empty_mlb_players_df <- function() {
  data.frame(
    player_name = character(0),
    key_mlbam = integer(0),
    mlb_played_last = integer(0),
    team_name = character(0),
    team_id = integer(0),
    team_abbreviation = character(0),
    team_roster_type = character(0),
    team_source_updated_at = character(0),
    stringsAsFactors = FALSE
  )
}

load_current_mlb_players <- function(path = mlb_current_players_path) {
  cached_lookup_csv(
    path = path,
    parser = function(candidate) {
      out <- tryCatch(
        utils::read.csv(candidate, stringsAsFactors = FALSE),
        error = function(e) NULL
      )

      if (is.null(out) || !is.data.frame(out) || nrow(out) == 0 || !("player_name" %in% names(out))) {
        return(empty_mlb_players_df())
      }

      out$player_name <- trimws(as.character(out$player_name))
      out <- out[nzchar(out$player_name), , drop = FALSE]

      if (!("key_mlbam" %in% names(out))) {
        out$key_mlbam <- NA_integer_
      }
      if (!("mlb_played_last" %in% names(out))) {
        out$mlb_played_last <- NA_integer_
      }
      if (!("team_name" %in% names(out))) {
        out$team_name <- ""
      }
      if (!("team_id" %in% names(out))) {
        out$team_id <- NA_integer_
      }
      if (!("team_abbreviation" %in% names(out))) {
        out$team_abbreviation <- ""
      }
      if (!("team_roster_type" %in% names(out))) {
        out$team_roster_type <- ""
      }
      if (!("team_source_updated_at" %in% names(out))) {
        out$team_source_updated_at <- ""
      }

      out$key_mlbam <- suppressWarnings(as.integer(out$key_mlbam))
      out$mlb_played_last <- suppressWarnings(as.integer(out$mlb_played_last))
      out$team_name <- trimws(as.character(out$team_name))
      out$team_id <- suppressWarnings(as.integer(out$team_id))
      out$team_abbreviation <- trimws(as.character(out$team_abbreviation))
      out$team_roster_type <- trimws(as.character(out$team_roster_type))
      out$team_source_updated_at <- trimws(as.character(out$team_source_updated_at))
      dedupe_key <- ifelse(
        is.na(out$key_mlbam),
        paste0("name::", tolower(out$player_name)),
        paste0("mlbam::", as.character(out$key_mlbam))
      )
      out <- out[!duplicated(dedupe_key), , drop = FALSE]
      out <- out[order(out$player_name), , drop = FALSE]
      rownames(out) <- NULL
      out
    },
    empty_df = empty_mlb_players_df()
  )
}

get_current_mlb_player_names <- function(path = mlb_current_players_path) {
  players <- load_current_mlb_players(path = path)
  if (!is.data.frame(players) || nrow(players) == 0) {
    return(character(0))
  }
  sort(unique(trimws(as.character(players$player_name))))
}

empty_milb_players_df <- function() {
  data.frame(
    player_name = character(0),
    key_mlbam = integer(0),
    team_name = character(0),
    team_id = integer(0),
    abbreviation = character(0),
    sport_id = integer(0),
    sport_name = character(0),
    league_name = character(0),
    parent_org_id = integer(0),
    parent_org_name = character(0),
    roster_status = character(0),
    position_abbreviation = character(0),
    position_name = character(0),
    season = integer(0),
    source = character(0),
    source_updated_at = character(0),
    stringsAsFactors = FALSE
  )
}

empty_milb_teams_df <- function() {
  data.frame(
    team_name = character(0),
    team_id = integer(0),
    abbreviation = character(0),
    sport_id = integer(0),
    sport_name = character(0),
    league_id = integer(0),
    league_name = character(0),
    division_id = integer(0),
    division_name = character(0),
    parent_org_id = integer(0),
    parent_org_name = character(0),
    season = integer(0),
    source = character(0),
    source_updated_at = character(0),
    stringsAsFactors = FALSE
  )
}

load_current_milb_players <- function(path = milb_current_players_path) {
  cached_lookup_csv(
    path = path,
    parser = function(candidate) {
      out <- tryCatch(
        utils::read.csv(candidate, stringsAsFactors = FALSE),
        error = function(e) NULL
      )
      if (is.null(out) || !is.data.frame(out) || nrow(out) == 0 || !("player_name" %in% names(out))) {
        return(empty_milb_players_df())
      }

      out$player_name <- trimws(as.character(out$player_name))
      out <- out[nzchar(out$player_name), , drop = FALSE]

      if (!("key_mlbam" %in% names(out))) out$key_mlbam <- NA_integer_
      if (!("team_name" %in% names(out))) out$team_name <- ""
      if (!("team_id" %in% names(out))) out$team_id <- NA_integer_
      if (!("abbreviation" %in% names(out))) out$abbreviation <- ""
      if (!("sport_id" %in% names(out))) out$sport_id <- NA_integer_
      if (!("sport_name" %in% names(out))) out$sport_name <- ""
      if (!("league_name" %in% names(out))) out$league_name <- ""
      if (!("parent_org_id" %in% names(out))) out$parent_org_id <- NA_integer_
      if (!("parent_org_name" %in% names(out))) out$parent_org_name <- ""
      if (!("roster_status" %in% names(out))) out$roster_status <- ""
      if (!("position_abbreviation" %in% names(out))) out$position_abbreviation <- ""
      if (!("position_name" %in% names(out))) out$position_name <- ""
      if (!("season" %in% names(out))) out$season <- NA_integer_
      if (!("source" %in% names(out))) out$source <- ""
      if (!("source_updated_at" %in% names(out))) out$source_updated_at <- ""

      out$key_mlbam <- suppressWarnings(as.integer(out$key_mlbam))
      out$team_name <- trimws(as.character(out$team_name))
      out$team_id <- suppressWarnings(as.integer(out$team_id))
      out$abbreviation <- trimws(as.character(out$abbreviation))
      out$sport_id <- suppressWarnings(as.integer(out$sport_id))
      out$sport_name <- trimws(as.character(out$sport_name))
      out$league_name <- trimws(as.character(out$league_name))
      out$parent_org_id <- suppressWarnings(as.integer(out$parent_org_id))
      out$parent_org_name <- trimws(as.character(out$parent_org_name))
      out$roster_status <- trimws(as.character(out$roster_status))
      out$position_abbreviation <- trimws(as.character(out$position_abbreviation))
      out$position_name <- trimws(as.character(out$position_name))
      out$season <- suppressWarnings(as.integer(out$season))
      out$source <- trimws(as.character(out$source))
      out$source_updated_at <- trimws(as.character(out$source_updated_at))

      dedupe_key <- paste(
        tolower(out$player_name),
        ifelse(is.na(out$key_mlbam), "", as.character(out$key_mlbam)),
        tolower(out$team_name),
        sep = "||"
      )
      out <- out[!duplicated(dedupe_key), , drop = FALSE]
      out <- out[order(out$player_name, out$team_name), , drop = FALSE]
      rownames(out) <- NULL
      out
    },
    empty_df = empty_milb_players_df()
  )
}

load_current_milb_teams <- function(path = milb_teams_path) {
  cached_lookup_csv(
    path = path,
    parser = function(candidate) {
      out <- tryCatch(
        utils::read.csv(candidate, stringsAsFactors = FALSE),
        error = function(e) NULL
      )
      if (is.null(out) || !is.data.frame(out) || nrow(out) == 0 || !("team_name" %in% names(out))) {
        return(empty_milb_teams_df())
      }

      out$team_name <- trimws(as.character(out$team_name))
      out <- out[nzchar(out$team_name), , drop = FALSE]

      if (!("team_id" %in% names(out))) out$team_id <- NA_integer_
      if (!("abbreviation" %in% names(out))) out$abbreviation <- ""
      if (!("sport_id" %in% names(out))) out$sport_id <- NA_integer_
      if (!("sport_name" %in% names(out))) out$sport_name <- ""
      if (!("league_id" %in% names(out))) out$league_id <- NA_integer_
      if (!("league_name" %in% names(out))) out$league_name <- ""
      if (!("division_id" %in% names(out))) out$division_id <- NA_integer_
      if (!("division_name" %in% names(out))) out$division_name <- ""
      if (!("parent_org_id" %in% names(out))) out$parent_org_id <- NA_integer_
      if (!("parent_org_name" %in% names(out))) out$parent_org_name <- ""
      if (!("season" %in% names(out))) out$season <- NA_integer_
      if (!("source" %in% names(out))) out$source <- ""
      if (!("source_updated_at" %in% names(out))) out$source_updated_at <- ""

      out$team_id <- suppressWarnings(as.integer(out$team_id))
      out$abbreviation <- trimws(as.character(out$abbreviation))
      out$sport_id <- suppressWarnings(as.integer(out$sport_id))
      out$sport_name <- trimws(as.character(out$sport_name))
      out$league_id <- suppressWarnings(as.integer(out$league_id))
      out$league_name <- trimws(as.character(out$league_name))
      out$division_id <- suppressWarnings(as.integer(out$division_id))
      out$division_name <- trimws(as.character(out$division_name))
      out$parent_org_id <- suppressWarnings(as.integer(out$parent_org_id))
      out$parent_org_name <- trimws(as.character(out$parent_org_name))
      out$season <- suppressWarnings(as.integer(out$season))
      out$source <- trimws(as.character(out$source))
      out$source_updated_at <- trimws(as.character(out$source_updated_at))

      out <- out[!duplicated(tolower(out$team_name)), , drop = FALSE]
      out <- out[order(out$team_name), , drop = FALSE]
      rownames(out) <- NULL
      out
    },
    empty_df = empty_milb_teams_df()
  )
}

get_current_milb_player_names <- function(path = milb_current_players_path) {
  players <- load_current_milb_players(path = path)
  if (!is.data.frame(players) || nrow(players) == 0) {
    return(character(0))
  }
  sort(unique(trimws(as.character(players$player_name))))
}

get_current_milb_team_names <- function(path = milb_teams_path) {
  teams <- load_current_milb_teams(path = path)
  if (!is.data.frame(teams) || nrow(teams) == 0) {
    return(character(0))
  }
  sort(unique(trimws(as.character(teams$team_name))))
}

empty_ncaa_players_df <- function() {
  data.frame(
    player_name = character(0),
    team_name = character(0),
    team_id = integer(0),
    season = integer(0),
    key_mlbam = integer(0),
    stringsAsFactors = FALSE
  )
}

empty_ncaa_teams_df <- function() {
  data.frame(
    team_name = character(0),
    team_id = integer(0),
    division = integer(0),
    conference = character(0),
    season = integer(0),
    stringsAsFactors = FALSE
  )
}

load_current_ncaa_players <- function(path = ncaa_players_path) {
  cached_lookup_csv(
    path = path,
    parser = function(candidate) {
      out <- tryCatch(
        utils::read.csv(candidate, stringsAsFactors = FALSE),
        error = function(e) NULL
      )
      if (is.null(out) || !is.data.frame(out) || nrow(out) == 0 || !("player_name" %in% names(out))) {
        return(empty_ncaa_players_df())
      }

      out$player_name <- trimws(as.character(out$player_name))
      out <- out[nzchar(out$player_name), , drop = FALSE]

      if (!("team_name" %in% names(out))) {
        out$team_name <- ""
      }
      if (!("team_id" %in% names(out))) {
        out$team_id <- NA_integer_
      }
      if (!("season" %in% names(out))) {
        out$season <- NA_integer_
      }
      if (!("key_mlbam" %in% names(out))) {
        out$key_mlbam <- NA_integer_
      }

      out$team_name <- trimws(as.character(out$team_name))
      out$team_id <- suppressWarnings(as.integer(out$team_id))
      out$season <- suppressWarnings(as.integer(out$season))
      out$key_mlbam <- suppressWarnings(as.integer(out$key_mlbam))
      out <- out[!duplicated(tolower(out$player_name)), c("player_name", "team_name", "team_id", "season", "key_mlbam"), drop = FALSE]
      out <- out[order(out$player_name), , drop = FALSE]
      rownames(out) <- NULL
      out
    },
    empty_df = empty_ncaa_players_df()
  )
}

load_current_ncaa_teams <- function(path = ncaa_teams_path) {
  cached_lookup_csv(
    path = path,
    parser = function(candidate) {
      out <- tryCatch(
        utils::read.csv(candidate, stringsAsFactors = FALSE),
        error = function(e) NULL
      )
      if (is.null(out) || !is.data.frame(out) || nrow(out) == 0 || !("team_name" %in% names(out))) {
        return(empty_ncaa_teams_df())
      }

      out$team_name <- trimws(as.character(out$team_name))
      out <- out[nzchar(out$team_name), , drop = FALSE]

      if (!("team_id" %in% names(out))) {
        out$team_id <- NA_integer_
      }
      if (!("division" %in% names(out))) {
        out$division <- NA_integer_
      }
      if (!("conference" %in% names(out))) {
        out$conference <- ""
      }
      if (!("season" %in% names(out))) {
        out$season <- NA_integer_
      }

      out$team_id <- suppressWarnings(as.integer(out$team_id))
      out$division <- suppressWarnings(as.integer(out$division))
      out$conference <- trimws(as.character(out$conference))
      out$season <- suppressWarnings(as.integer(out$season))
      out <- out[!duplicated(tolower(out$team_name)), c("team_name", "team_id", "division", "conference", "season"), drop = FALSE]
      out <- out[order(out$team_name), , drop = FALSE]
      rownames(out) <- NULL
      out
    },
    empty_df = empty_ncaa_teams_df()
  )
}

get_current_ncaa_player_names <- function(path = ncaa_players_path) {
  players <- load_current_ncaa_players(path = path)
  if (!is.data.frame(players) || nrow(players) == 0) {
    return(character(0))
  }
  sort(unique(trimws(as.character(players$player_name))))
}

get_current_ncaa_team_names <- function(path = ncaa_teams_path) {
  teams <- load_current_ncaa_teams(path = path)
  if (!is.data.frame(teams) || nrow(teams) == 0) {
    return(character(0))
  }
  sort(unique(trimws(as.character(teams$team_name))))
}

parse_iso_utc_time <- function(x) {
  txt <- trimws(as.character(x))
  if (!nzchar(txt)) {
    return(as.POSIXct(NA, tz = "UTC"))
  }

  # Handle "2026-03-07T05:12:34.123456+00:00" and similar.
  txt <- sub("([+-][0-9]{2}):([0-9]{2})$", "\\1\\2", txt)
  out <- suppressWarnings(as.POSIXct(txt, format = "%Y-%m-%dT%H:%M:%OS%z", tz = "UTC"))
  if (length(out) == 0 || is.na(out)) {
    out <- suppressWarnings(as.POSIXct(txt, tz = "UTC"))
  }
  out
}

get_lookup_csv_status <- function(path, refresh_days = 14L, timestamp_columns = c("source_updated_at", "team_source_updated_at")) {
  candidate <- trimws(as.character(path))
  refresh_days <- suppressWarnings(as.integer(refresh_days))
  if (is.na(refresh_days) || refresh_days < 1L) {
    refresh_days <- 14L
  }

  if (!nzchar(candidate) || !file.exists(candidate)) {
    return(list(
      exists = FALSE,
      stale = TRUE,
      refresh_days = refresh_days,
      age_days = Inf,
      row_count = 0L,
      last_updated = as.POSIXct(NA, tz = "UTC")
    ))
  }

  cache_path <- normalizePath(candidate, winslash = "/", mustWork = FALSE)
  cache_stamp <- lookup_file_stamp(candidate)
  cache_key <- paste(
    cache_path,
    cache_stamp,
    refresh_days,
    paste(as.character(timestamp_columns), collapse = "|"),
    sep = "::"
  )
  if (nzchar(cache_stamp) && exists(cache_key, envir = lookup_status_cache, inherits = FALSE)) {
    cache_entry <- get(cache_key, envir = lookup_status_cache, inherits = FALSE)
    if (is.list(cache_entry) && identical(cache_entry$stamp, cache_stamp) && is.list(cache_entry$status)) {
      return(cache_entry$status)
    }
  }

  last_updated <- as.POSIXct(NA, tz = "UTC")
  row_count <- 0L

  lookup_df <- tryCatch(
    utils::read.csv(candidate, stringsAsFactors = FALSE),
    error = function(e) NULL
  )

  if (is.data.frame(lookup_df)) {
    row_count <- as.integer(nrow(lookup_df))
    ts_cols <- intersect(as.character(timestamp_columns), names(lookup_df))
    if (length(ts_cols) > 0 && nrow(lookup_df) > 0) {
      parsed_all <- c()
      for (ts_col in ts_cols) {
        raw_times <- as.character(lookup_df[[ts_col]])
        parsed <- suppressWarnings(vapply(raw_times, function(v) as.numeric(parse_iso_utc_time(v)), numeric(1)))
        parsed <- parsed[!is.na(parsed) & is.finite(parsed)]
        if (length(parsed) > 0) {
          parsed_all <- c(parsed_all, parsed)
        }
      }
      if (length(parsed_all) > 0) {
        last_updated <- as.POSIXct(max(parsed_all), origin = "1970-01-01", tz = "UTC")
      }
    }
  }

  if (is.na(last_updated)) {
    finfo <- suppressWarnings(file.info(candidate))
    if (!is.null(finfo) && nrow(finfo) == 1 && !is.na(finfo$mtime[[1]])) {
      last_updated <- as.POSIXct(finfo$mtime[[1]], tz = "UTC")
    }
  }

  age_days <- if (is.na(last_updated)) Inf else as.numeric(difftime(Sys.time(), last_updated, units = "days"))
  stale <- !is.finite(age_days) || is.na(age_days) || (age_days > refresh_days)

  out <- list(
    exists = TRUE,
    stale = isTRUE(stale),
    refresh_days = refresh_days,
    age_days = age_days,
    row_count = row_count,
    last_updated = last_updated
  )
  if (nzchar(cache_stamp)) {
    assign(cache_key, list(stamp = cache_stamp, status = out), envir = lookup_status_cache)
  }
  out
}

get_current_mlb_lookup_status <- function(path = mlb_current_players_path, refresh_days = 14L) {
  get_lookup_csv_status(
    path = path,
    refresh_days = refresh_days,
    timestamp_columns = c("source_updated_at", "team_source_updated_at")
  )
}

get_current_milb_lookup_status <- function(path = milb_current_players_path, refresh_days = 14L) {
  get_lookup_csv_status(
    path = path,
    refresh_days = refresh_days,
    timestamp_columns = c("source_updated_at")
  )
}

get_current_ncaa_lookup_status <- function(path = ncaa_players_path, refresh_days = 14L) {
  get_lookup_csv_status(
    path = path,
    refresh_days = refresh_days,
    timestamp_columns = c("source_updated_at")
  )
}

resolve_lookup_output_dir <- function(dir_hint, path_hint) {
  candidate <- trimws(as.character(dir_hint))
  if (nzchar(candidate)) {
    return(normalizePath(candidate, winslash = "/", mustWork = FALSE))
  }
  path_txt <- trimws(as.character(path_hint))
  if (nzchar(path_txt)) {
    return(normalizePath(dirname(path_txt), winslash = "/", mustWork = FALSE))
  }
  normalizePath(file.path(app_dir, "data"), winslash = "/", mustWork = FALSE)
}

resolve_python_invocation <- function() {
  env_cmd <- trimws(Sys.getenv("SELFSCOUT_PYTHON", ""))
  candidates <- unique(c(env_cmd, "python3", "python", "py"))
  candidates <- candidates[nzchar(candidates)]
  for (cmd in candidates) {
    bin <- Sys.which(cmd)
    if (!nzchar(bin)) next
    if (tolower(basename(bin)) == "py.exe" || identical(cmd, "py")) {
      return(list(bin = bin, prefix_args = c("-3"), candidate = cmd))
    }
    return(list(bin = bin, prefix_args = character(0), candidate = cmd))
  }
  list(bin = "", prefix_args = character(0), candidate = if (length(candidates) > 0) candidates[[1]] else "python3")
}

run_python_lookup_script <- function(script_path, script_args) {
  if (!file.exists(script_path)) {
    return(list(ok = FALSE, msg = sprintf("%s not found.", basename(script_path)), output = character(0)))
  }
  py <- resolve_python_invocation()
  if (!nzchar(py$bin)) {
    return(list(ok = FALSE, msg = sprintf("Python executable not found (tried %s).", py$candidate), output = character(0)))
  }

  args <- c(py$prefix_args, script_path, script_args)
  cmd_out <- tryCatch(
    system2(py$bin, args = args, stdout = TRUE, stderr = TRUE),
    error = function(e) {
      structure(character(0), status = 1L, condition_msg = e$message)
    }
  )
  status <- attr(cmd_out, "status")
  if (is.null(status)) {
    status <- 0L
  }
  ok <- identical(as.integer(status), 0L)
  condition_msg <- attr(cmd_out, "condition_msg")
  if (is.null(condition_msg) || !nzchar(trimws(as.character(condition_msg)))) {
    condition_msg <- paste(cmd_out, collapse = " | ")
  }
  list(ok = ok, msg = trimws(as.character(condition_msg)), output = as.character(cmd_out))
}

refresh_current_mlb_lookup <- function(output_dir = dirname(mlb_current_players_path), active_within_years = 1L) {
  output_dir <- resolve_lookup_output_dir(output_dir, mlb_current_players_path)
  script_path <- file.path(app_dir, "scripts", "sync_mlb_players.py")
  run <- run_python_lookup_script(
    script_path = script_path,
    script_args = c(
      "--output-dir", output_dir,
      "--active-within-years", as.character(as.integer(active_within_years))
    )
  )
  if (isTRUE(run$ok)) {
    return(list(ok = TRUE, msg = "MLB lookup refreshed.", output = run$output))
  }
  list(ok = FALSE, msg = paste("MLB lookup refresh failed:", run$msg), output = run$output)
}

refresh_current_milb_lookup <- function(output_dir = dirname(milb_current_players_path), season = suppressWarnings(as.integer(trimws(Sys.getenv("SELFSCOUT_MILB_SEASON", ""))))) {
  script_path <- file.path(app_dir, "scripts", "sync_milb_lookup.py")
  output_dir <- normalizePath(output_dir, winslash = "/", mustWork = FALSE)
  args <- c(
    "--output-dir", output_dir
  )
  if (!is.na(season) && is.finite(season)) {
    args <- c(args, "--season", as.character(as.integer(season)))
  }
  run <- run_python_lookup_script(script_path = script_path, script_args = args)
  if (isTRUE(run$ok)) {
    return(list(ok = TRUE, msg = "MiLB lookup refreshed.", output = run$output))
  }
  list(ok = FALSE, msg = paste("MiLB lookup refresh failed:", run$msg), output = run$output)
}

refresh_current_ncaa_lookup <- function(output_dir = dirname(ncaa_players_path), season = suppressWarnings(as.integer(trimws(Sys.getenv("SELFSCOUT_NCAA_SEASON", "")))), divisions = trimws(Sys.getenv("SELFSCOUT_NCAA_DIVISIONS", ""))) {
  script_path <- file.path(app_dir, "scripts", "sync_ncaa_lookup.R")
  if (!file.exists(script_path)) {
    return(list(ok = FALSE, msg = "sync_ncaa_lookup.R not found.", output = character(0)))
  }

  rscript_cmd <- trimws(Sys.getenv("SELFSCOUT_RSCRIPT", "Rscript"))
  rscript_bin <- Sys.which(rscript_cmd)
  if (!nzchar(rscript_bin)) {
    return(list(ok = FALSE, msg = paste("Rscript executable not found:", rscript_cmd), output = character(0)))
  }

  args <- c(
    script_path,
    "--output-dir", normalizePath(output_dir, winslash = "/", mustWork = FALSE)
  )
  if (!is.na(season) && is.finite(season)) {
    args <- c(args, "--season", as.character(as.integer(season)))
  }
  if (nzchar(divisions)) {
    args <- c(args, "--divisions", as.character(divisions))
  }

  cmd_out <- tryCatch(
    system2(rscript_bin, args = args, stdout = TRUE, stderr = TRUE),
    error = function(e) {
      structure(character(0), status = 1L, condition_msg = e$message)
    }
  )
  status <- attr(cmd_out, "status")
  if (is.null(status)) {
    status <- 0L
  }

  ok <- identical(as.integer(status), 0L)
  msg <- if (ok) "NCAA lookup refreshed." else {
    condition_msg <- attr(cmd_out, "condition_msg")
    if (is.null(condition_msg) || !nzchar(trimws(as.character(condition_msg)))) {
      condition_msg <- paste(cmd_out, collapse = " | ")
    }
    paste("NCAA lookup refresh failed:", condition_msg)
  }

  list(ok = ok, msg = msg, output = as.character(cmd_out))
}

maybe_refresh_current_mlb_lookup <- function(refresh_days = 14L, auto_refresh = identical(trimws(Sys.getenv("SELFSCOUT_MLB_AUTO_REFRESH", "0")), "1")) {
  refresh_days <- suppressWarnings(as.integer(refresh_days))
  if (is.na(refresh_days) || refresh_days < 1L) {
    refresh_days <- 14L
  }

  status_before <- get_current_mlb_lookup_status(refresh_days = refresh_days)
  if (!isTRUE(status_before$stale)) {
    return(list(ok = TRUE, refreshed = FALSE, attempted = FALSE, status_before = status_before, status_after = status_before))
  }

  if (!isTRUE(auto_refresh)) {
    return(list(ok = TRUE, refreshed = FALSE, attempted = FALSE, status_before = status_before, status_after = status_before))
  }

  refresh_result <- refresh_current_mlb_lookup()
  status_after <- get_current_mlb_lookup_status(refresh_days = refresh_days)

  list(
    ok = isTRUE(refresh_result$ok),
    refreshed = isTRUE(refresh_result$ok),
    attempted = TRUE,
    status_before = status_before,
    status_after = status_after,
    refresh_result = refresh_result
  )
}

maybe_refresh_current_milb_lookup <- function(refresh_days = 14L, auto_refresh = identical(trimws(Sys.getenv("SELFSCOUT_MILB_AUTO_REFRESH", "0")), "1")) {
  refresh_days <- suppressWarnings(as.integer(refresh_days))
  if (is.na(refresh_days) || refresh_days < 1L) {
    refresh_days <- 14L
  }

  status_before <- get_current_milb_lookup_status(refresh_days = refresh_days)
  if (!isTRUE(status_before$stale)) {
    return(list(ok = TRUE, refreshed = FALSE, attempted = FALSE, status_before = status_before, status_after = status_before))
  }

  if (!isTRUE(auto_refresh)) {
    return(list(ok = TRUE, refreshed = FALSE, attempted = FALSE, status_before = status_before, status_after = status_before))
  }

  refresh_result <- refresh_current_milb_lookup()
  status_after <- get_current_milb_lookup_status(refresh_days = refresh_days)

  list(
    ok = isTRUE(refresh_result$ok),
    refreshed = isTRUE(refresh_result$ok),
    attempted = TRUE,
    status_before = status_before,
    status_after = status_after,
    refresh_result = refresh_result
  )
}

maybe_refresh_current_ncaa_lookup <- function(refresh_days = 14L, auto_refresh = identical(trimws(Sys.getenv("SELFSCOUT_NCAA_AUTO_REFRESH", "0")), "1")) {
  refresh_days <- suppressWarnings(as.integer(refresh_days))
  if (is.na(refresh_days) || refresh_days < 1L) {
    refresh_days <- 14L
  }

  status_before <- get_current_ncaa_lookup_status(refresh_days = refresh_days)
  if (!isTRUE(status_before$stale)) {
    return(list(ok = TRUE, refreshed = FALSE, attempted = FALSE, status_before = status_before, status_after = status_before))
  }

  if (!isTRUE(auto_refresh)) {
    return(list(ok = TRUE, refreshed = FALSE, attempted = FALSE, status_before = status_before, status_after = status_before))
  }

  refresh_result <- refresh_current_ncaa_lookup()
  status_after <- get_current_ncaa_lookup_status(refresh_days = refresh_days)

  list(
    ok = isTRUE(refresh_result$ok),
    refreshed = isTRUE(refresh_result$ok),
    attempted = TRUE,
    status_before = status_before,
    status_after = status_after,
    refresh_result = refresh_result
  )
}

mlb_lookup_refresh_days <- suppressWarnings(as.integer(trimws(Sys.getenv("SELFSCOUT_MLB_REFRESH_DAYS", "14"))))
if (is.na(mlb_lookup_refresh_days) || mlb_lookup_refresh_days < 1L) {
  mlb_lookup_refresh_days <- 14L
}
mlb_lookup_bootstrap <- maybe_refresh_current_mlb_lookup(refresh_days = mlb_lookup_refresh_days)

if (isTRUE(mlb_lookup_bootstrap$attempted) && !isTRUE(mlb_lookup_bootstrap$ok)) {
  message(mlb_lookup_bootstrap$refresh_result$msg)
}
if (isTRUE(mlb_lookup_bootstrap$status_after$stale)) {
  message(
    sprintf(
      "MLB player lookup is stale or missing (age_days=%s, threshold=%d). Run scripts/sync_mlb_players.py to refresh.",
      if (is.finite(mlb_lookup_bootstrap$status_after$age_days)) sprintf("%.1f", mlb_lookup_bootstrap$status_after$age_days) else "Inf",
      as.integer(mlb_lookup_refresh_days)
    )
  )
}

milb_lookup_refresh_days <- suppressWarnings(as.integer(trimws(Sys.getenv("SELFSCOUT_MILB_REFRESH_DAYS", "14"))))
if (is.na(milb_lookup_refresh_days) || milb_lookup_refresh_days < 1L) {
  milb_lookup_refresh_days <- 14L
}
milb_lookup_bootstrap <- maybe_refresh_current_milb_lookup(refresh_days = milb_lookup_refresh_days)

if (isTRUE(milb_lookup_bootstrap$attempted) && !isTRUE(milb_lookup_bootstrap$ok)) {
  message(milb_lookup_bootstrap$refresh_result$msg)
}
if (isTRUE(milb_lookup_bootstrap$status_after$stale)) {
  message(
    sprintf(
      "MiLB player lookup is stale or missing (age_days=%s, threshold=%d). Run scripts/sync_milb_lookup.py to refresh.",
      if (is.finite(milb_lookup_bootstrap$status_after$age_days)) sprintf("%.1f", milb_lookup_bootstrap$status_after$age_days) else "Inf",
      as.integer(milb_lookup_refresh_days)
    )
  )
}

ncaa_lookup_refresh_days <- suppressWarnings(as.integer(trimws(Sys.getenv("SELFSCOUT_NCAA_REFRESH_DAYS", "14"))))
if (is.na(ncaa_lookup_refresh_days) || ncaa_lookup_refresh_days < 1L) {
  ncaa_lookup_refresh_days <- 14L
}
ncaa_lookup_bootstrap <- maybe_refresh_current_ncaa_lookup(refresh_days = ncaa_lookup_refresh_days)

if (isTRUE(ncaa_lookup_bootstrap$attempted) && !isTRUE(ncaa_lookup_bootstrap$ok)) {
  message(ncaa_lookup_bootstrap$refresh_result$msg)
}
if (isTRUE(ncaa_lookup_bootstrap$status_after$stale)) {
  message(
    sprintf(
      "NCAA player lookup is stale or missing (age_days=%s, threshold=%d). Run scripts/sync_ncaa_lookup.R to refresh.",
      if (is.finite(ncaa_lookup_bootstrap$status_after$age_days)) sprintf("%.1f", ncaa_lookup_bootstrap$status_after$age_days) else "Inf",
      as.integer(ncaa_lookup_refresh_days)
    )
  )
}

hash_password <- function(password) {
  digest::digest(
    paste0(password_salt, "::", password),
    algo = "sha256",
    serialize = FALSE
  )
}

normalize_recovery_key <- function(value) {
  txt <- toupper(trimws(as.character(value)))
  txt <- gsub("[^A-Z0-9]", "", txt)
  txt
}

generate_recovery_key <- function() {
  alphabet <- unlist(strsplit("ABCDEFGHJKLMNPQRSTUVWXYZ23456789", split = ""))
  raw <- paste0(sample(alphabet, 20, replace = TRUE), collapse = "")
  parts <- substring(raw, seq(1, 16, by = 4), seq(4, 20, by = 4))
  paste(parts, collapse = "-")
}

hash_recovery_key <- function(recovery_key) {
  normalized <- normalize_recovery_key(recovery_key)
  digest::digest(
    paste0(recovery_key_salt, "::", normalized),
    algo = "sha256",
    serialize = FALSE
  )
}

utc_timestamp_text <- function(ts = Sys.time()) {
  format(as.POSIXct(ts, tz = "UTC"), "%Y-%m-%d %H:%M:%S", tz = "UTC")
}

generate_session_token <- function(n = 64L) {
  n <- as.integer(n)
  if (is.na(n) || n < 32L) {
    n <- 64L
  }
  alphabet <- c(letters, LETTERS, as.character(0:9))
  paste(sample(alphabet, size = n, replace = TRUE), collapse = "")
}

hash_session_token <- function(session_token) {
  token <- trimws(as.character(session_token))
  digest::digest(
    paste0(session_token_salt, "::", token),
    algo = "sha256",
    serialize = FALSE
  )
}

evaluation_letter_grades <- c("A+", "A", "A-", "B+", "B", "B-", "C+", "C", "C-", "D+", "D", "D-", "F")

normalize_evaluation_letter_grade <- function(letter_grade) {
  grade <- toupper(trimws(as.character(letter_grade)))
  if (!nzchar(grade) || !(grade %in% evaluation_letter_grades)) {
    return(NA_character_)
  }

  grade
}

overall_to_prospect_value_grade <- function(overall_grade) {
  value <- suppressWarnings(as.integer(overall_grade))
  if (length(value) == 0 || is.na(value)) {
    return(NA_character_)
  }

  value <- as.integer(round(value / 5) * 5)
  value <- max(20L, min(80L, value))
  mapping <- stats::setNames(evaluation_letter_grades, as.character(seq(80L, 20L, by = -5L)))
  as.character(mapping[[as.character(value)]])
}

parse_postgres_url <- function(url) {
  raw <- trimws(url)
  if (!nzchar(raw)) {
    stop("Postgres URL is empty.")
  }

  if (!grepl("^postgres(ql)?://", raw, ignore.case = TRUE)) {
    stop("Postgres URL must start with postgres:// or postgresql://")
  }

  no_scheme <- sub("^postgres(ql)?://", "", raw, ignore.case = TRUE)
  query_split <- strsplit(no_scheme, "?", fixed = TRUE)[[1]]
  authority_path <- query_split[[1]]
  query <- if (length(query_split) > 1) paste(query_split[-1], collapse = "?") else ""

  slash_pos <- regexpr("/", authority_path, fixed = TRUE)[[1]]
  if (slash_pos < 1) {
    stop("Postgres URL must include a database name path, e.g. /postgres")
  }

  authority <- substr(authority_path, 1, slash_pos - 1)
  dbname <- substr(authority_path, slash_pos + 1, nchar(authority_path))
  dbname <- utils::URLdecode(dbname)
  if (!nzchar(dbname)) {
    stop("Postgres URL database name is missing.")
  }

  if (!grepl("@", authority, fixed = TRUE)) {
    stop("Postgres URL must include user, password, and host.")
  }
  auth_parts <- strsplit(authority, "@", fixed = TRUE)[[1]]
  userinfo <- auth_parts[[1]]
  hostport <- paste(auth_parts[-1], collapse = "@")

  if (!grepl(":", userinfo, fixed = TRUE)) {
    stop("Postgres URL must include password after username.")
  }
  user_parts <- strsplit(userinfo, ":", fixed = TRUE)[[1]]
  user <- utils::URLdecode(user_parts[[1]])
  password <- utils::URLdecode(paste(user_parts[-1], collapse = ":"))

  host <- ""
  port <- 5432L
  if (startsWith(hostport, "[")) {
    close_idx <- regexpr("]", hostport, fixed = TRUE)[[1]]
    if (close_idx < 1) {
      stop("Invalid IPv6 host in Postgres URL.")
    }
    host <- substr(hostport, 2, close_idx - 1)
    rest <- substr(hostport, close_idx + 1, nchar(hostport))
    if (nzchar(rest) && startsWith(rest, ":")) {
      port_val <- suppressWarnings(as.integer(substr(rest, 2, nchar(rest))))
      if (!is.na(port_val) && port_val > 0) {
        port <- port_val
      }
    }
  } else {
    hp <- strsplit(hostport, ":", fixed = TRUE)[[1]]
    host <- hp[[1]]
    if (length(hp) > 1) {
      port_val <- suppressWarnings(as.integer(hp[[2]]))
      if (!is.na(port_val) && port_val > 0) {
        port <- port_val
      }
    }
  }
  host <- utils::URLdecode(trimws(host))
  if (!nzchar(host)) {
    stop("Postgres URL host is missing.")
  }

  sslmode <- "require"
  if (nzchar(query)) {
    query_parts <- strsplit(query, "&", fixed = TRUE)[[1]]
    for (part in query_parts) {
      kv <- strsplit(part, "=", fixed = TRUE)[[1]]
      key <- tolower(trimws(utils::URLdecode(kv[[1]])))
      val <- if (length(kv) > 1) utils::URLdecode(paste(kv[-1], collapse = "=")) else ""
      if (identical(key, "sslmode") && nzchar(val)) {
        sslmode <- val
      }
    }
  }

  list(
    host = host,
    port = as.integer(port),
    dbname = dbname,
    user = user,
    password = password,
    sslmode = sslmode
  )
}

connect_postgres_checked <- function(host, port, dbname, user, password, sslmode = "require", gssencmode = "disable") {
  tryCatch(
    DBI::dbConnect(
      RPostgres::Postgres(),
      host = host,
      port = port,
      dbname = dbname,
      user = user,
      password = password,
      sslmode = sslmode,
      gssencmode = gssencmode
    ),
    error = function(e) {
      msg <- conditionMessage(e)
      ipv6_err <- grepl("Address family not supported by protocol", msg, fixed = TRUE) ||
        grepl("Network is unreachable", msg, fixed = TRUE)
      supabase_direct <- grepl("^db\\..*\\.supabase\\.co$", host)

      if (ipv6_err && supabase_direct) {
        stop(
          paste0(
            msg,
            "\nSupabase direct database hosts are IPv6-first.\n",
            "Use Supabase 'Connect' -> 'Pooler session mode' (IPv4) and set:\n",
            "SELFSCOUT_DB_HOST=aws-0-<REGION>.pooler.supabase.com\n",
            "SELFSCOUT_DB_PORT=5432\n",
            "SELFSCOUT_DB_USER=postgres.<PROJECT_REF>\n",
            "SELFSCOUT_DB_PASSWORD=<YOUR_PASSWORD>"
          ),
          call. = FALSE
        )
      }

      stop(e)
    }
  )
}

postgres_connection_settings <- function() {
  if (nzchar(db_url)) {
    parts <- parse_postgres_url(db_url)
    return(list(
      host = parts$host,
      port = as.integer(parts$port),
      dbname = parts$dbname,
      user = parts$user,
      password = parts$password,
      sslmode = parts$sslmode,
      gssencmode = trimws(Sys.getenv("SELFSCOUT_DB_GSSENCMODE", "disable"))
    ))
  }

  db_host <- trimws(Sys.getenv("SELFSCOUT_DB_HOST", ""))
  db_port <- suppressWarnings(as.integer(trimws(Sys.getenv("SELFSCOUT_DB_PORT", "5432"))))
  db_name <- trimws(Sys.getenv("SELFSCOUT_DB_NAME", "postgres"))
  db_user <- trimws(Sys.getenv("SELFSCOUT_DB_USER", ""))
  db_password <- Sys.getenv("SELFSCOUT_DB_PASSWORD", "")
  db_sslmode <- trimws(Sys.getenv("SELFSCOUT_DB_SSLMODE", "require"))
  db_gssencmode <- trimws(Sys.getenv("SELFSCOUT_DB_GSSENCMODE", "disable"))

  if (!nzchar(db_host) || !nzchar(db_user) || !nzchar(db_password)) {
    stop(
      "Postgres backend selected but connection settings are missing. ",
      "Set SELFSCOUT_DB_URL (or DATABASE_URL), or SELFSCOUT_DB_HOST/PORT/NAME/USER/PASSWORD."
    )
  }

  if (is.na(db_port) || db_port <= 0L) {
    db_port <- 5432L
  }

  list(
    host = db_host,
    port = as.integer(db_port),
    dbname = db_name,
    user = db_user,
    password = db_password,
    sslmode = db_sslmode,
    gssencmode = db_gssencmode
  )
}

connect_selfscout_db <- function() {
  if (is_postgres_backend()) {
    settings <- postgres_connection_settings()
    return(connect_postgres_checked(settings$host, settings$port, settings$dbname, settings$user, settings$password, settings$sslmode, settings$gssencmode))
  }

  dir.create(dirname(db_path), recursive = TRUE, showWarnings = FALSE)
  DBI::dbConnect(RSQLite::SQLite(), db_path)
}

.selfscout_pg_pool <- NULL
.selfscout_pool_onstop_registered <- FALSE
.selfscout_pool_fallback_notified <- FALSE
.selfscout_pg_fallback_conn <- NULL
.selfscout_pg_fallback_onstop_registered <- FALSE

get_selfscout_pg_pool <- function() {
  if (!requireNamespace("pool", quietly = TRUE)) {
    stop("Package 'pool' is not installed.")
  }

  if (!is_postgres_backend()) {
    return(NULL)
  }

  if (inherits(.selfscout_pg_pool, "Pool")) {
    return(.selfscout_pg_pool)
  }

  settings <- postgres_connection_settings()

  # Probe once so startup errors still include the friendly Supabase guidance.
  probe_conn <- connect_postgres_checked(
    settings$host,
    settings$port,
    settings$dbname,
    settings$user,
    settings$password,
    settings$sslmode,
    settings$gssencmode
  )
  DBI::dbDisconnect(probe_conn)

  .selfscout_pg_pool <<- pool::dbPool(
    drv = RPostgres::Postgres(),
    host = settings$host,
    port = settings$port,
    dbname = settings$dbname,
    user = settings$user,
    password = settings$password,
    sslmode = settings$sslmode,
    gssencmode = settings$gssencmode
  )

  if (!isTRUE(.selfscout_pool_onstop_registered)) {
    shiny::onStop(function() {
      if (inherits(.selfscout_pg_pool, "Pool")) {
        try(pool::poolClose(.selfscout_pg_pool), silent = TRUE)
      }
      .selfscout_pg_pool <<- NULL
    })
    .selfscout_pool_onstop_registered <<- TRUE
  }

  .selfscout_pg_pool
}

get_selfscout_pg_fallback_conn <- function() {
  if (!is_postgres_backend()) {
    return(NULL)
  }

  existing <- .selfscout_pg_fallback_conn
  is_valid <- FALSE
  if (!is.null(existing) && inherits(existing, "DBIConnection")) {
    is_valid <- tryCatch(DBI::dbIsValid(existing), error = function(e) FALSE)
  }
  if (isTRUE(is_valid)) {
    return(existing)
  }

  if (!is.null(existing) && inherits(existing, "DBIConnection")) {
    try(DBI::dbDisconnect(existing), silent = TRUE)
  }

  settings <- postgres_connection_settings()
  conn <- connect_postgres_checked(
    settings$host,
    settings$port,
    settings$dbname,
    settings$user,
    settings$password,
    settings$sslmode,
    settings$gssencmode
  )
  .selfscout_pg_fallback_conn <<- conn

  if (!isTRUE(.selfscout_pg_fallback_onstop_registered) && requireNamespace("shiny", quietly = TRUE)) {
    shiny::onStop(function() {
      if (!is.null(.selfscout_pg_fallback_conn) && inherits(.selfscout_pg_fallback_conn, "DBIConnection")) {
        try(DBI::dbDisconnect(.selfscout_pg_fallback_conn), silent = TRUE)
      }
      .selfscout_pg_fallback_conn <<- NULL
    })
    .selfscout_pg_fallback_onstop_registered <<- TRUE
  }

  conn
}

rewrite_pg_placeholders <- function(statement) {
  chars <- strsplit(as.character(statement), "", fixed = TRUE)[[1]]
  if (length(chars) == 0) {
    return(statement)
  }

  out <- character(0)
  in_single <- FALSE
  in_double <- FALSE
  idx <- 1L

  i <- 1L
  while (i <= length(chars)) {
    ch <- chars[[i]]

    if (!in_double && ch == "'") {
      out <- c(out, ch)
      if (in_single && i < length(chars) && chars[[i + 1L]] == "'") {
        out <- c(out, "'")
        i <- i + 2L
        next
      }
      in_single <- !in_single
      i <- i + 1L
      next
    }

    if (!in_single && ch == "\"") {
      in_double <- !in_double
      out <- c(out, ch)
      i <- i + 1L
      next
    }

    if (!in_single && !in_double && ch == "?") {
      out <- c(out, paste0("$", idx))
      idx <- idx + 1L
      i <- i + 1L
      next
    }

    out <- c(out, ch)
    i <- i + 1L
  }

  paste0(out, collapse = "")
}

db_get_query <- function(conn, statement, params = NULL, ...) {
  sql <- statement
  if (!is.null(params) && length(params) > 0 && is_postgres_backend()) {
    sql <- rewrite_pg_placeholders(statement)
  }

  if (is.null(params)) {
    DBI::dbGetQuery(conn, sql, ...)
  } else {
    DBI::dbGetQuery(conn, sql, params = params, ...)
  }
}

db_execute <- function(conn, statement, params = NULL, ...) {
  sql <- statement
  if (!is.null(params) && length(params) > 0 && is_postgres_backend()) {
    sql <- rewrite_pg_placeholders(statement)
  }

  if (is.null(params)) {
    DBI::dbExecute(conn, sql, ...)
  } else {
    DBI::dbExecute(conn, sql, params = params, ...)
  }
}

with_db <- function(fn) {
  if (is_postgres_backend()) {
    if (requireNamespace("pool", quietly = TRUE)) {
      pg_pool <- get_selfscout_pg_pool()
      conn <- pool::poolCheckout(pg_pool)
      on.exit(pool::poolReturn(conn), add = TRUE)
    } else {
      if (!isTRUE(.selfscout_pool_fallback_notified)) {
        message("Package 'pool' not installed; using direct Postgres connections.")
        .selfscout_pool_fallback_notified <<- TRUE
      }
      conn <- get_selfscout_pg_fallback_conn()
    }
  } else {
    conn <- connect_selfscout_db()
    on.exit(DBI::dbDisconnect(conn), add = TRUE)
    db_execute(conn, "PRAGMA foreign_keys = ON")
    db_execute(conn, "PRAGMA journal_mode = WAL")
    db_execute(conn, "PRAGMA synchronous = NORMAL")
    db_execute(conn, "PRAGMA temp_store = MEMORY")
  }
  fn(conn)
}

db_last_insert_id <- function(conn) {
  if (is_postgres_backend()) {
    out <- db_get_query(conn, "SELECT LASTVAL() AS id")
  } else {
    out <- db_get_query(conn, "SELECT last_insert_rowid() AS id")
  }

  as.integer(out$id[[1]])
}

db_capacity_cache <- new.env(parent = emptyenv())

read_db_cap_mb <- function(env_key = "SELFSCOUT_DB_CAP_MB", postgres_default_mb = 500) {
  raw <- trimws(Sys.getenv(env_key, ""))
  cap_mb <- suppressWarnings(as.numeric(raw))
  if (is.finite(cap_mb) && cap_mb > 0) {
    return(cap_mb)
  }
  if (is_postgres_backend()) {
    return(as.numeric(postgres_default_mb))
  }
  NA_real_
}

db_capacity_status <- function(force = FALSE) {
  cap_mb <- read_db_cap_mb("SELFSCOUT_DB_CAP_MB", postgres_default_mb = 500)
  warn_pct <- suppressWarnings(as.numeric(trimws(Sys.getenv("SELFSCOUT_DB_CAP_WARN_PCT", "0.85"))))
  if (!is.finite(warn_pct) || warn_pct <= 0 || warn_pct >= 1) {
    warn_pct <- 0.85
  }
  cache_sec <- suppressWarnings(as.numeric(trimws(Sys.getenv("SELFSCOUT_DB_CAP_CACHE_SEC", "300"))))
  if (!is.finite(cache_sec) || cache_sec < 1) {
    cache_sec <- 300
  }

  cache_key <- paste(db_backend, ifelse(is.finite(cap_mb), sprintf("%.4f", cap_mb), "na"), sprintf("%.4f", warn_pct), sep = "||")
  now_ts <- as.POSIXct(Sys.time(), tz = "UTC")
  if (!isTRUE(force) && exists(cache_key, envir = db_capacity_cache, inherits = FALSE)) {
    cached <- get(cache_key, envir = db_capacity_cache, inherits = FALSE)
    cached_ts <- suppressWarnings(as.POSIXct(cached$ts, tz = "UTC"))
    age_sec <- suppressWarnings(as.numeric(difftime(now_ts, cached_ts, units = "secs")))
    if (is.list(cached) && is.list(cached$status) && is.finite(age_sec) && age_sec < cache_sec) {
      return(cached$status)
    }
  }

  out <- list(
    supported = FALSE,
    backend = db_backend,
    cap_mb = cap_mb,
    warn_pct = warn_pct,
    usage_mb = NA_real_,
    usage_pct = NA_real_,
    severity = "ok",
    is_approaching = FALSE,
    is_at_or_over = FALSE,
    message = ""
  )

  if (!is.finite(cap_mb) || cap_mb <= 0) {
    assign(cache_key, list(ts = now_ts, status = out), envir = db_capacity_cache)
    return(out)
  }

  usage_bytes <- NA_real_
  if (is_postgres_backend()) {
    usage_row <- tryCatch(
      with_db(function(conn) {
        db_get_query(conn, "SELECT pg_database_size(current_database()) AS bytes")
      }),
      error = function(e) NULL
    )
    if (is.data.frame(usage_row) && nrow(usage_row) == 1 && ("bytes" %in% names(usage_row))) {
      usage_bytes <- suppressWarnings(as.numeric(usage_row$bytes[[1]]))
    }
  } else {
    finfo <- suppressWarnings(file.info(db_path))
    if (is.data.frame(finfo) && nrow(finfo) == 1) {
      usage_bytes <- suppressWarnings(as.numeric(finfo$size[[1]]))
    }
  }

  if (!is.finite(usage_bytes) || usage_bytes < 0) {
    assign(cache_key, list(ts = now_ts, status = out), envir = db_capacity_cache)
    return(out)
  }

  usage_mb <- usage_bytes / (1024^2)
  usage_pct <- usage_mb / cap_mb
  is_at_or_over <- is.finite(usage_pct) && usage_pct >= 1
  is_approaching <- is.finite(usage_pct) && !is_at_or_over && usage_pct >= warn_pct
  severity <- if (is_at_or_over) "critical" else if (is_approaching) "warning" else "ok"

  message <- if (is_at_or_over) {
    sprintf("Database cap reached: %.1f MB used of %.1f MB (%.1f%%).", usage_mb, cap_mb, usage_pct * 100)
  } else if (is_approaching) {
    sprintf("Database nearing cap: %.1f MB used of %.1f MB (%.1f%%).", usage_mb, cap_mb, usage_pct * 100)
  } else {
    ""
  }

  out <- list(
    supported = TRUE,
    backend = db_backend,
    cap_mb = cap_mb,
    warn_pct = warn_pct,
    usage_mb = usage_mb,
    usage_pct = usage_pct,
    severity = severity,
    is_approaching = is_approaching,
    is_at_or_over = is_at_or_over,
    message = message
  )

  assign(cache_key, list(ts = now_ts, status = out), envir = db_capacity_cache)
  out
}

ensure_case_insensitive_username_uniqueness <- function(conn) {
  if (!DBI::dbExistsTable(conn, "users")) {
    return(invisible(FALSE))
  }

  dupes <- tryCatch(
    db_get_query(
      conn,
      "
      SELECT LOWER(TRIM(username)) AS username_key, COUNT(*) AS row_count
      FROM users
      GROUP BY LOWER(TRIM(username))
      HAVING COUNT(*) > 1
      ORDER BY row_count DESC, username_key ASC
      LIMIT 25
      "
    ),
    error = function(e) data.frame()
  )

  if (is.data.frame(dupes) && nrow(dupes) > 0) {
    warning(
      sprintf(
        "Skipped case-insensitive username unique index; found duplicate username keys: %s",
        paste(as.character(dupes$username_key), collapse = ", ")
      )
    )
    return(invisible(FALSE))
  }

  ok <- tryCatch(
    {
      db_execute(
        conn,
        "CREATE UNIQUE INDEX IF NOT EXISTS idx_users_username_ci_unique ON users(LOWER(TRIM(username)))"
      )
      TRUE
    },
    error = function(e) {
      warning(sprintf("Could not enforce case-insensitive username uniqueness: %s", conditionMessage(e)))
      FALSE
    }
  )

  invisible(isTRUE(ok))
}

init_selfscout_db <- function() {
  dir.create(dirname(db_path), recursive = TRUE, showWarnings = FALSE)

  with_db(function(conn) {
    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        username TEXT NOT NULL UNIQUE,
        password_hash TEXT NOT NULL,
        is_locked INTEGER NOT NULL DEFAULT 0,
        lock_reason TEXT,
        locked_at TEXT,
        locked_by_user_id INTEGER,
        recovery_key_hash TEXT,
        recovery_key_updated_at TEXT,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS user_settings (
        user_id INTEGER PRIMARY KEY,
        display_name TEXT,
        role_title TEXT,
        primary_org TEXT,
        profile_photo_url TEXT,
        timezone TEXT NOT NULL DEFAULT 'America/New_York',
        date_format TEXT NOT NULL DEFAULT '%Y-%m-%d',
        landing_screen TEXT NOT NULL DEFAULT 'main',
        default_board_id INTEGER,
        default_level TEXT,
        default_organization TEXT,
        report_mode TEXT NOT NULL DEFAULT '20_80',
        default_report_date_today INTEGER NOT NULL DEFAULT 1,
        compact_mode INTEGER NOT NULL DEFAULT 0,
        notify_new_team_report INTEGER NOT NULL DEFAULT 1,
        notify_board_edits INTEGER NOT NULL DEFAULT 1,
        notify_new_evaluation INTEGER NOT NULL DEFAULT 1,
        mute_notification_types TEXT NOT NULL DEFAULT '',
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS user_activity (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL,
        team_id INTEGER,
        activity_type TEXT NOT NULL,
        activity_detail TEXT,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS user_sessions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL,
        token_hash TEXT NOT NULL UNIQUE,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        last_used_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        expires_at TEXT NOT NULL,
        revoked_at TEXT,
        FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS hitter_reports (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL,
        player_name TEXT NOT NULL,
        organization TEXT,
        level TEXT,
        position TEXT,
        bats TEXT,
        throws TEXT,
        height TEXT,
        weight INTEGER,
        age INTEGER,
        hometown TEXT,
        state TEXT,
        country TEXT,
        report_date TEXT NOT NULL,
        overall_future_value INTEGER,
        overall_future_value_comment TEXT,
        hit_grade INTEGER,
        bat_comment TEXT,
        power_grade INTEGER,
        power_comment TEXT,
        run_grade INTEGER,
        run_comment TEXT,
        field_grade INTEGER,
        field_comment TEXT,
        arm_grade INTEGER,
        arm_comment TEXT,
        video_path TEXT,
        video_filename TEXT,
        notes TEXT,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS pitcher_reports (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL,
        player_name TEXT NOT NULL,
        organization TEXT,
        level TEXT,
        pitcher_role TEXT,
        throws TEXT,
        height TEXT,
        weight INTEGER,
        age INTEGER,
        hometown TEXT,
        state TEXT,
        country TEXT,
        report_date TEXT NOT NULL,
        overall_future_value INTEGER,
        overall_future_value_comment TEXT,
        fastball_grade INTEGER,
        fastball_comment TEXT,
        breaking_ball_grade INTEGER,
        breaking_ball_comment TEXT,
        offspeed_grade INTEGER,
        offspeed_comment TEXT,
        command_grade INTEGER,
        command_comment TEXT,
        control_grade INTEGER,
        control_comment TEXT,
        custom_pitch_grades_json TEXT,
        video_path TEXT,
        video_filename TEXT,
        notes TEXT,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS boards (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL,
        board_name TEXT NOT NULL,
        board_order INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS board_tiers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL,
        board_id INTEGER NOT NULL,
        tier_name TEXT NOT NULL,
        tier_order INTEGER NOT NULL,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
        FOREIGN KEY (board_id) REFERENCES boards(id) ON DELETE CASCADE
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS board_rankings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL,
        board_id INTEGER NOT NULL,
        report_type TEXT NOT NULL,
        report_id INTEGER NOT NULL,
        tier_id INTEGER NOT NULL,
        rank_order INTEGER NOT NULL,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
        FOREIGN KEY (board_id) REFERENCES boards(id) ON DELETE CASCADE,
        FOREIGN KEY (tier_id) REFERENCES board_tiers(id) ON DELETE CASCADE
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS roster_boards (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL,
        team_id INTEGER,
        roster_name TEXT NOT NULL,
        roster_order INTEGER NOT NULL DEFAULT 1,
        roster_limit_total INTEGER NOT NULL DEFAULT 26,
        roster_limit_pitchers INTEGER NOT NULL DEFAULT 14,
        layout_json TEXT,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
        FOREIGN KEY (team_id) REFERENCES teams(id) ON DELETE CASCADE
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS roster_placeholder_players (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL,
        team_id INTEGER,
        roster_board_id INTEGER NOT NULL,
        player_name TEXT NOT NULL,
        position TEXT,
        organization TEXT,
        level TEXT,
        pitcher_role TEXT,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
        FOREIGN KEY (team_id) REFERENCES teams(id) ON DELETE SET NULL,
        FOREIGN KEY (roster_board_id) REFERENCES roster_boards(id) ON DELETE CASCADE
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS report_videos (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL,
        report_type TEXT NOT NULL,
        report_id INTEGER NOT NULL,
        video_path TEXT NOT NULL,
        video_title TEXT NOT NULL,
        original_filename TEXT,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS pitcher_game_sessions (
        id BIGSERIAL PRIMARY KEY,
        user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        team_id BIGINT REFERENCES teams(id) ON DELETE SET NULL,
        pitcher_report_id BIGINT NOT NULL REFERENCES pitcher_reports(id) ON DELETE CASCADE,
        game_date TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        opponent TEXT,
        status TEXT NOT NULL DEFAULT 'active',
        batter_side TEXT NOT NULL DEFAULT 'R',
        current_ab INTEGER NOT NULL DEFAULT 1,
        current_balls INTEGER NOT NULL DEFAULT 0,
        current_strikes INTEGER NOT NULL DEFAULT 0,
        current_pitch_number INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS pitcher_game_pitches (
        id BIGSERIAL PRIMARY KEY,
        session_id BIGINT NOT NULL REFERENCES pitcher_game_sessions(id) ON DELETE CASCADE,
        user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        team_id BIGINT REFERENCES teams(id) ON DELETE SET NULL,
        pitcher_report_id BIGINT NOT NULL REFERENCES pitcher_reports(id) ON DELETE CASCADE,
        pitch_number INTEGER NOT NULL,
        ab_number INTEGER NOT NULL,
        pitch_in_ab INTEGER NOT NULL,
        inning INTEGER NOT NULL DEFAULT 1,
        batter_side TEXT NOT NULL,
        zone_x DOUBLE PRECISION NOT NULL,
        zone_y DOUBLE PRECISION NOT NULL,
        pitch_type TEXT NOT NULL,
        pitch_call TEXT NOT NULL,
        batted_ball_result TEXT,
        batted_ball_type TEXT,
        velocity DOUBLE PRECISION,
        spot_grade TEXT NOT NULL,
        shape_grade TEXT,
        balls_before INTEGER NOT NULL,
        strikes_before INTEGER NOT NULL,
        balls_after INTEGER NOT NULL,
        strikes_after INTEGER NOT NULL,
        ab_end_reason TEXT,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS report_evaluations (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        team_id INTEGER NOT NULL,
        report_type TEXT NOT NULL,
        report_id INTEGER NOT NULL,
        evaluator_user_id INTEGER NOT NULL,
        letter_grade TEXT NOT NULL,
        evaluation_summary TEXT NOT NULL,
        recommendation TEXT,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        FOREIGN KEY (team_id) REFERENCES teams(id) ON DELETE CASCADE,
        FOREIGN KEY (evaluator_user_id) REFERENCES users(id) ON DELETE CASCADE
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS location_cache (
        location_query TEXT PRIMARY KEY,
        lat REAL,
        lon REAL,
        display_name TEXT,
        status TEXT NOT NULL DEFAULT 'ok',
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    table_has_column <- function(table_name, column_name) {
      if (!DBI::dbExistsTable(conn, table_name)) {
        return(FALSE)
      }

      column_name %in% DBI::dbListFields(conn, table_name)
    }

    if (!table_has_column("users", "recovery_key_hash")) {
      db_execute(conn, "ALTER TABLE users ADD COLUMN recovery_key_hash TEXT")
    }
    if (!table_has_column("users", "recovery_key_updated_at")) {
      db_execute(conn, "ALTER TABLE users ADD COLUMN recovery_key_updated_at TEXT")
    }
    if (!table_has_column("users", "is_locked")) {
      db_execute(conn, "ALTER TABLE users ADD COLUMN is_locked INTEGER")
    }
    if (!table_has_column("users", "lock_reason")) {
      db_execute(conn, "ALTER TABLE users ADD COLUMN lock_reason TEXT")
    }
    if (!table_has_column("users", "locked_at")) {
      db_execute(conn, "ALTER TABLE users ADD COLUMN locked_at TEXT")
    }
    if (!table_has_column("users", "locked_by_user_id")) {
      db_execute(conn, "ALTER TABLE users ADD COLUMN locked_by_user_id INTEGER")
    }
    if (!table_has_column("user_settings", "report_mode")) {
      db_execute(conn, "ALTER TABLE user_settings ADD COLUMN report_mode TEXT")
    }
    if (table_has_column("user_settings", "report_mode")) {
      db_execute(conn, "UPDATE user_settings SET report_mode = '20_80' WHERE report_mode IS NULL OR TRIM(report_mode) = ''")
    }
    db_execute(conn, "UPDATE users SET is_locked = 0 WHERE is_locked IS NULL")
    ensure_case_insensitive_username_uniqueness(conn)

    if (!table_has_column("boards", "board_order")) {
      db_execute(conn, "ALTER TABLE boards ADD COLUMN board_order INTEGER")
      db_execute(conn, "UPDATE boards SET board_order = id WHERE board_order IS NULL")
    }

    if (!table_has_column("board_tiers", "board_id")) {
      db_execute(conn, "ALTER TABLE board_tiers ADD COLUMN board_id INTEGER")
    }

    if (!table_has_column("board_rankings", "board_id")) {
      db_execute(conn, "ALTER TABLE board_rankings ADD COLUMN board_id INTEGER")
    }

    if (!table_has_column("hitter_reports", "height")) {
      db_execute(conn, "ALTER TABLE hitter_reports ADD COLUMN height TEXT")
    }
    if (!table_has_column("hitter_reports", "weight")) {
      db_execute(conn, "ALTER TABLE hitter_reports ADD COLUMN weight INTEGER")
    }
    if (!table_has_column("hitter_reports", "age")) {
      db_execute(conn, "ALTER TABLE hitter_reports ADD COLUMN age INTEGER")
    }
    if (!table_has_column("hitter_reports", "hometown")) {
      db_execute(conn, "ALTER TABLE hitter_reports ADD COLUMN hometown TEXT")
    }
    if (!table_has_column("hitter_reports", "state")) {
      db_execute(conn, "ALTER TABLE hitter_reports ADD COLUMN state TEXT")
    }
    if (!table_has_column("hitter_reports", "country")) {
      db_execute(conn, "ALTER TABLE hitter_reports ADD COLUMN country TEXT")
    }
    if (!table_has_column("hitter_reports", "video_path")) {
      db_execute(conn, "ALTER TABLE hitter_reports ADD COLUMN video_path TEXT")
    }
    if (!table_has_column("hitter_reports", "video_filename")) {
      db_execute(conn, "ALTER TABLE hitter_reports ADD COLUMN video_filename TEXT")
    }
    if (!table_has_column("hitter_reports", "overall_future_value_comment")) {
      db_execute(conn, "ALTER TABLE hitter_reports ADD COLUMN overall_future_value_comment TEXT")
    }
    if (!table_has_column("hitter_reports", "bat_comment")) {
      db_execute(conn, "ALTER TABLE hitter_reports ADD COLUMN bat_comment TEXT")
    }
    if (!table_has_column("hitter_reports", "power_comment")) {
      db_execute(conn, "ALTER TABLE hitter_reports ADD COLUMN power_comment TEXT")
    }
    if (!table_has_column("hitter_reports", "run_comment")) {
      db_execute(conn, "ALTER TABLE hitter_reports ADD COLUMN run_comment TEXT")
    }
    if (!table_has_column("hitter_reports", "field_comment")) {
      db_execute(conn, "ALTER TABLE hitter_reports ADD COLUMN field_comment TEXT")
    }
    if (!table_has_column("hitter_reports", "arm_comment")) {
      db_execute(conn, "ALTER TABLE hitter_reports ADD COLUMN arm_comment TEXT")
    }

    if (!table_has_column("pitcher_reports", "height")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN height TEXT")
    }
    if (!table_has_column("pitcher_reports", "weight")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN weight INTEGER")
    }
    if (!table_has_column("pitcher_reports", "age")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN age INTEGER")
    }
    if (!table_has_column("pitcher_reports", "hometown")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN hometown TEXT")
    }
    if (!table_has_column("pitcher_reports", "state")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN state TEXT")
    }
    if (!table_has_column("pitcher_reports", "country")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN country TEXT")
    }
    if (!table_has_column("pitcher_reports", "video_path")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN video_path TEXT")
    }
    if (!table_has_column("pitcher_reports", "video_filename")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN video_filename TEXT")
    }
    if (!table_has_column("pitcher_reports", "overall_future_value_comment")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN overall_future_value_comment TEXT")
    }
    if (!table_has_column("pitcher_reports", "fastball_comment")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN fastball_comment TEXT")
    }
    if (!table_has_column("pitcher_reports", "breaking_ball_comment")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN breaking_ball_comment TEXT")
    }
    if (!table_has_column("pitcher_reports", "offspeed_comment")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN offspeed_comment TEXT")
    }
    if (!table_has_column("pitcher_reports", "command_comment")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN command_comment TEXT")
    }
    if (!table_has_column("pitcher_reports", "control_comment")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN control_comment TEXT")
    }
    if (!table_has_column("pitcher_reports", "custom_pitch_grades_json")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN custom_pitch_grades_json TEXT")
    }

    db_execute(
      conn,
      "
      INSERT INTO report_videos (user_id, report_type, report_id, video_path, video_title, original_filename, created_at, updated_at)
      SELECT
        user_id,
        'hitter',
        id,
        video_path,
        CASE
          WHEN video_filename IS NOT NULL AND TRIM(video_filename) <> '' THEN TRIM(video_filename)
          ELSE 'Imported Video'
        END,
        video_filename,
        CURRENT_TIMESTAMP,
        CURRENT_TIMESTAMP
      FROM hitter_reports
      WHERE video_path IS NOT NULL
        AND TRIM(video_path) <> ''
        AND NOT EXISTS (
          SELECT 1
          FROM report_videos rv
          WHERE rv.user_id = hitter_reports.user_id
            AND rv.report_type = 'hitter'
            AND rv.report_id = hitter_reports.id
            AND rv.video_path = hitter_reports.video_path
        )
      "
    )

    db_execute(
      conn,
      "
      INSERT INTO report_videos (user_id, report_type, report_id, video_path, video_title, original_filename, created_at, updated_at)
      SELECT
        user_id,
        'pitcher',
        id,
        video_path,
        CASE
          WHEN video_filename IS NOT NULL AND TRIM(video_filename) <> '' THEN TRIM(video_filename)
          ELSE 'Imported Video'
        END,
        video_filename,
        CURRENT_TIMESTAMP,
        CURRENT_TIMESTAMP
      FROM pitcher_reports
      WHERE video_path IS NOT NULL
        AND TRIM(video_path) <> ''
        AND NOT EXISTS (
          SELECT 1
          FROM report_videos rv
          WHERE rv.user_id = pitcher_reports.user_id
            AND rv.report_type = 'pitcher'
            AND rv.report_id = pitcher_reports.id
            AND rv.video_path = pitcher_reports.video_path
        )
      "
    )

    db_execute(
      conn,
      "
      INSERT INTO boards (user_id, board_name, board_order, updated_at)
      SELECT u.id, 'Board 1', 1, CURRENT_TIMESTAMP
      FROM users u
      LEFT JOIN boards b ON b.user_id = u.id
      WHERE b.id IS NULL
      "
    )

    db_execute(
      conn,
      "
      UPDATE board_tiers
      SET board_id = (
        SELECT b.id
        FROM boards b
        WHERE b.user_id = board_tiers.user_id
        ORDER BY b.board_order ASC, b.id ASC
        LIMIT 1
      )
      WHERE board_id IS NULL
      "
    )

    db_execute(
      conn,
      "
      UPDATE board_rankings
      SET board_id = (
        SELECT b.id
        FROM boards b
        WHERE b.user_id = board_rankings.user_id
        ORDER BY b.board_order ASC, b.id ASC
        LIMIT 1
      )
      WHERE board_id IS NULL
      "
    )

    db_execute(
      conn,
      "CREATE INDEX IF NOT EXISTS idx_boards_user_order ON boards(user_id, board_order, id)"
    )
    db_execute(
      conn,
      "CREATE INDEX IF NOT EXISTS idx_board_tiers_user_board_order ON board_tiers(user_id, board_id, tier_order, id)"
    )
    db_execute(
      conn,
      "CREATE INDEX IF NOT EXISTS idx_board_rankings_user_board_tier_order ON board_rankings(user_id, board_id, tier_id, rank_order, id)"
    )
    db_execute(
      conn,
      "CREATE INDEX IF NOT EXISTS idx_report_videos_user_report ON report_videos(user_id, report_type, report_id, updated_at, id)"
    )
    db_execute(
      conn,
      "CREATE INDEX IF NOT EXISTS idx_user_settings_landing ON user_settings(landing_screen, updated_at)"
    )
    db_execute(
      conn,
      "CREATE INDEX IF NOT EXISTS idx_user_activity_user_created ON user_activity(user_id, created_at, id)"
    )
    db_execute(
      conn,
      "CREATE INDEX IF NOT EXISTS idx_user_sessions_user_expiry ON user_sessions(user_id, revoked_at, expires_at)"
    )
    db_execute(
      conn,
      "CREATE INDEX IF NOT EXISTS idx_user_sessions_token_hash ON user_sessions(token_hash)"
    )
    db_execute(
      conn,
      "CREATE INDEX IF NOT EXISTS idx_location_cache_status_updated ON location_cache(status, updated_at)"
    )
    db_execute(
      conn,
      "CREATE INDEX IF NOT EXISTS idx_hitter_reports_user_dates ON hitter_reports(user_id, report_date, updated_at, id)"
    )
    db_execute(
      conn,
      "CREATE INDEX IF NOT EXISTS idx_pitcher_reports_user_dates ON pitcher_reports(user_id, report_date, updated_at, id)"
    )
    db_execute(
      conn,
      "CREATE INDEX IF NOT EXISTS idx_hitter_reports_user_player ON hitter_reports(user_id, player_name, id)"
    )
    db_execute(
      conn,
      "CREATE INDEX IF NOT EXISTS idx_pitcher_reports_user_player ON pitcher_reports(user_id, player_name, id)"
    )
  })

  invisible(TRUE)
}

create_user <- function(username, password) {
  username <- trimws(username)

  if (nchar(username) < 3) {
    return(list(ok = FALSE, msg = "Username must be at least 3 characters."))
  }

  if (nchar(password) < 6) {
    return(list(ok = FALSE, msg = "Password must be at least 6 characters."))
  }

  recovery_key <- generate_recovery_key()
  recovery_key_hash <- hash_recovery_key(recovery_key)

  tryCatch(
    {
      with_db(function(conn) {
        existing <- db_get_query(
          conn,
          "SELECT id FROM users WHERE LOWER(username) = LOWER(?)",
          params = list(username)
        )

        if (nrow(existing) > 0) {
          return(list(ok = FALSE, msg = "That username already exists."))
        }

        db_execute(
          conn,
          "INSERT INTO users (username, password_hash, recovery_key_hash, recovery_key_updated_at) VALUES (?, ?, ?, CURRENT_TIMESTAMP)",
          params = list(username, hash_password(password), recovery_key_hash)
        )

        user_id <- db_get_query(
          conn,
          "SELECT id FROM users WHERE LOWER(username) = LOWER(?) ORDER BY id DESC LIMIT 1",
          params = list(username)
        )$id[[1]]

        list(ok = TRUE, msg = "Account created.", user_id = user_id, recovery_key = recovery_key)
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not create account:", e$message))
    }
  )
}

authenticate_user <- function(username, password) {
  username <- trimws(username)

  out <- tryCatch(
    {
      with_db(function(conn) {
        row <- db_get_query(
          conn,
          "
          SELECT
            u.id,
            u.username,
            u.password_hash,
            COALESCE(u.is_locked, 0) AS is_locked,
            u.lock_reason,
            COALESCE(us.landing_screen, 'main') AS landing_screen,
            us.default_board_id
          FROM users u
          LEFT JOIN user_settings us ON us.user_id = u.id
          WHERE LOWER(u.username) = LOWER(?)
          ",
          params = list(username)
        )

        if (nrow(row) != 1) {
          return(NULL)
        }

        if (!identical(row$password_hash[[1]], hash_password(password))) {
          return(NULL)
        }

        data.frame(
          id = row$id[[1]],
          username = row$username[[1]],
          is_locked = as.integer(row$is_locked[[1]]),
          lock_reason = as.character(row$lock_reason[[1]]),
          landing_screen = as.character(row$landing_screen[[1]]),
          default_board_id = suppressWarnings(as.integer(row$default_board_id[[1]])),
          stringsAsFactors = FALSE
        )
      })
    },
    error = function(e) {
      NULL
    }
  )

  out
}

cleanup_expired_user_sessions <- function(conn, user_id = NA_integer_) {
  now_txt <- utc_timestamp_text()
  if (!is.na(suppressWarnings(as.integer(user_id)))) {
    db_execute(
      conn,
      "
      DELETE FROM user_sessions
      WHERE user_id = ?
        AND (revoked_at IS NOT NULL OR expires_at <= ?)
      ",
      params = list(as.integer(user_id), now_txt)
    )
  } else {
    db_execute(
      conn,
      "
      DELETE FROM user_sessions
      WHERE revoked_at IS NOT NULL OR expires_at <= ?
      ",
      params = list(now_txt)
    )
  }
}

issue_persistent_session_token <- function(user_id, ttl_days = session_ttl_days) {
  user_id <- suppressWarnings(as.integer(user_id))
  ttl_days <- suppressWarnings(as.integer(ttl_days))
  if (is.na(user_id) || user_id <= 0) {
    return(list(ok = FALSE, msg = "Invalid user id."))
  }
  if (is.na(ttl_days) || ttl_days < 1L) {
    ttl_days <- session_ttl_days
  }

  tryCatch(
    {
      with_db(function(conn) {
        cleanup_expired_user_sessions(conn, user_id = user_id)

        token <- generate_session_token(64L)
        token_hash <- hash_session_token(token)
        expires_at <- utc_timestamp_text(Sys.time() + (as.numeric(ttl_days) * 86400))

        db_execute(
          conn,
          "
          INSERT INTO user_sessions (user_id, token_hash, created_at, last_used_at, expires_at, revoked_at)
          VALUES (?, ?, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP, ?, NULL)
          ",
          params = list(user_id, token_hash, expires_at)
        )

        list(ok = TRUE, token = token, expires_at = expires_at)
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not issue session token:", e$message))
    }
  )
}

authenticate_persistent_session_token <- function(session_token, ttl_days = session_ttl_days) {
  token <- trimws(as.character(session_token))
  if (!nzchar(token) || nchar(token) < 24) {
    return(NULL)
  }

  ttl_days <- suppressWarnings(as.integer(ttl_days))
  if (is.na(ttl_days) || ttl_days < 1L) {
    ttl_days <- session_ttl_days
  }

  tryCatch(
    {
      with_db(function(conn) {
        now_txt <- utc_timestamp_text()
        token_hash <- hash_session_token(token)

        cleanup_expired_user_sessions(conn)

        row <- db_get_query(
          conn,
          "
          SELECT
            us.user_id,
            u.username,
            COALESCE(ust.landing_screen, 'main') AS landing_screen,
            ust.default_board_id
          FROM user_sessions us
          INNER JOIN users u ON u.id = us.user_id
          LEFT JOIN user_settings ust ON ust.user_id = us.user_id
          WHERE us.token_hash = ?
            AND us.revoked_at IS NULL
            AND us.expires_at > ?
            AND COALESCE(u.is_locked, 0) = 0
          LIMIT 1
          ",
          params = list(token_hash, now_txt)
        )

        if (nrow(row) != 1) {
          return(NULL)
        }

        refreshed_expiry <- utc_timestamp_text(Sys.time() + (as.numeric(ttl_days) * 86400))
        db_execute(
          conn,
          "
          UPDATE user_sessions
          SET last_used_at = CURRENT_TIMESTAMP,
              expires_at = ?
          WHERE token_hash = ?
          ",
          params = list(refreshed_expiry, token_hash)
        )

        data.frame(
          id = as.integer(row$user_id[[1]]),
          username = as.character(row$username[[1]]),
          landing_screen = as.character(row$landing_screen[[1]]),
          default_board_id = suppressWarnings(as.integer(row$default_board_id[[1]])),
          stringsAsFactors = FALSE
        )
      })
    },
    error = function(e) {
      NULL
    }
  )
}

revoke_persistent_session_token <- function(session_token) {
  token <- trimws(as.character(session_token))
  if (!nzchar(token)) {
    return(invisible(TRUE))
  }

  tryCatch(
    {
      with_db(function(conn) {
        db_execute(
          conn,
          "
          UPDATE user_sessions
          SET revoked_at = CURRENT_TIMESTAMP
          WHERE token_hash = ?
            AND revoked_at IS NULL
          ",
          params = list(hash_session_token(token))
        )
      })
      invisible(TRUE)
    },
    error = function(e) {
      invisible(FALSE)
    }
  )
}

revoke_user_session_tokens <- function(user_id) {
  uid <- suppressWarnings(as.integer(user_id))
  if (is.na(uid) || uid <= 0) {
    return(invisible(FALSE))
  }

  tryCatch(
    {
      with_db(function(conn) {
        db_execute(
          conn,
          "
          UPDATE user_sessions
          SET revoked_at = CURRENT_TIMESTAMP
          WHERE user_id = ?
            AND revoked_at IS NULL
          ",
          params = list(uid)
        )
      })
      invisible(TRUE)
    },
    error = function(e) {
      invisible(FALSE)
    }
  )
}

user_has_recovery_key <- function(user_id) {
  out <- tryCatch(
    {
      with_db(function(conn) {
        row <- db_get_query(
          conn,
          "SELECT recovery_key_hash FROM users WHERE id = ?",
          params = list(as.integer(user_id))
        )
        if (nrow(row) != 1) {
          return(FALSE)
        }

        key_hash <- as.character(row$recovery_key_hash[[1]])
        nzchar(trimws(key_hash))
      })
    },
    error = function(e) {
      FALSE
    }
  )

  isTRUE(out)
}

rotate_user_recovery_key <- function(user_id) {
  tryCatch(
    {
      with_db(function(conn) {
        recovery_key <- generate_recovery_key()
        recovery_key_hash <- hash_recovery_key(recovery_key)

        changed <- db_execute(
          conn,
          "UPDATE users SET recovery_key_hash = ?, recovery_key_updated_at = CURRENT_TIMESTAMP WHERE id = ?",
          params = list(recovery_key_hash, as.integer(user_id))
        )

        if (changed != 1) {
          return(list(ok = FALSE, msg = "User not found."))
        }

        list(ok = TRUE, msg = "Recovery key updated.", recovery_key = recovery_key)
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not update recovery key:", e$message))
    }
  )
}

recover_user_password <- function(username, recovery_key, new_password) {
  username <- trimws(username)
  normalized_key <- normalize_recovery_key(recovery_key)

  if (nchar(username) < 3 || nchar(normalized_key) < 8) {
    return(list(ok = FALSE, msg = "Username or recovery key is invalid."))
  }

  if (nchar(new_password) < 6) {
    return(list(ok = FALSE, msg = "New password must be at least 6 characters."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        row <- db_get_query(
          conn,
          "SELECT id, recovery_key_hash FROM users WHERE LOWER(username) = LOWER(?) ORDER BY id DESC LIMIT 1",
          params = list(username)
        )

        if (nrow(row) != 1) {
          return(list(ok = FALSE, msg = "Recovery credentials are invalid."))
        }

        stored_recovery_hash <- as.character(row$recovery_key_hash[[1]])
        if (!nzchar(trimws(stored_recovery_hash))) {
          return(list(ok = FALSE, msg = "No recovery key is set for this account."))
        }

        if (!identical(stored_recovery_hash, hash_recovery_key(normalized_key))) {
          return(list(ok = FALSE, msg = "Recovery credentials are invalid."))
        }

        next_recovery_key <- generate_recovery_key()
        next_recovery_hash <- hash_recovery_key(next_recovery_key)

        db_execute(
          conn,
          "
          UPDATE users
          SET password_hash = ?,
              recovery_key_hash = ?,
              recovery_key_updated_at = CURRENT_TIMESTAMP
          WHERE id = ?
          ",
          params = list(hash_password(new_password), next_recovery_hash, as.integer(row$id[[1]]))
        )

        db_execute(
          conn,
          "
          UPDATE user_sessions
          SET revoked_at = CURRENT_TIMESTAMP
          WHERE user_id = ?
            AND revoked_at IS NULL
          ",
          params = list(as.integer(row$id[[1]]))
        )

        list(
          ok = TRUE,
          msg = "Password reset successful.",
          new_recovery_key = next_recovery_key
        )
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not reset password:", e$message))
    }
  )
}

valid_landing_screens <- c("main", "view_boards", "view_hitter", "view_pitcher", "view_map", "pdf_exporter")
valid_report_modes <- c("20_80", "comments", "tier_prospects")

normalize_report_mode <- function(x) {
  txt <- tolower(trimws(as.character(x)))
  if (!nzchar(txt)) {
    return("20_80")
  }

  if (txt %in% c("20_80", "20-80", "standard", "standard_20_80")) {
    return("20_80")
  }
  if (txt %in% c("comments", "comment", "comments_only", "comment_only")) {
    return("comments")
  }
  if (txt %in% c("tier", "tiers", "tier_prospects", "tier_prospect", "tiered")) {
    return("tier_prospects")
  }

  if (txt %in% valid_report_modes) {
    return(txt)
  }

  "20_80"
}

empty_user_activity_df <- function() {
  data.frame(
    id = integer(0),
    user_id = integer(0),
    team_id = integer(0),
    activity_type = character(0),
    activity_detail = character(0),
    created_at = character(0),
    stringsAsFactors = FALSE
  )
}

default_user_settings_row <- function(user_id) {
  data.frame(
    user_id = as.integer(user_id),
    display_name = "",
    role_title = "",
    primary_org = "",
    profile_photo_url = "",
    timezone = "America/New_York",
    date_format = "%Y-%m-%d",
    landing_screen = "main",
    default_board_id = NA_integer_,
    default_level = "",
    default_organization = "",
    report_mode = "20_80",
    default_report_date_today = 1L,
    compact_mode = 0L,
    notify_new_team_report = 1L,
    notify_board_edits = 1L,
    notify_new_evaluation = 1L,
    mute_notification_types = "",
    updated_at = as.character(Sys.time()),
    stringsAsFactors = FALSE
  )
}

ensure_user_settings_report_mode_column <- function(conn) {
  if (!DBI::dbExistsTable(conn, "user_settings")) {
    return(invisible(FALSE))
  }

  fields <- tryCatch(DBI::dbListFields(conn, "user_settings"), error = function(e) character(0))
  has_col <- "report_mode" %in% fields
  if (!has_col) {
    suppressWarnings(
      try(db_execute(conn, "ALTER TABLE user_settings ADD COLUMN report_mode TEXT"), silent = TRUE)
    )
    fields <- tryCatch(DBI::dbListFields(conn, "user_settings"), error = function(e) character(0))
    has_col <- "report_mode" %in% fields
  }

  if (has_col) {
    suppressWarnings(
      try(
        db_execute(
          conn,
          "UPDATE user_settings SET report_mode = '20_80' WHERE report_mode IS NULL OR TRIM(report_mode) = ''"
        ),
        silent = TRUE
      )
    )
  }

  invisible(isTRUE(has_col))
}

ensure_user_settings_row <- function(conn, user_id) {
  has_report_mode <- isTRUE(ensure_user_settings_report_mode_column(conn))
  row <- db_get_query(
    conn,
    "SELECT user_id FROM user_settings WHERE user_id = ? LIMIT 1",
    params = list(as.integer(user_id))
  )
  if (nrow(row) == 1) {
    return(invisible(TRUE))
  }

  db_execute(
    conn,
    if (isTRUE(has_report_mode)) {
      "
      INSERT INTO user_settings (
        user_id, timezone, date_format, landing_screen,
        report_mode,
        default_report_date_today, compact_mode,
        notify_new_team_report, notify_board_edits, notify_new_evaluation,
        mute_notification_types, updated_at
      )
      VALUES (?, 'America/New_York', '%Y-%m-%d', 'main', '20_80', 1, 0, 1, 1, 1, '', CURRENT_TIMESTAMP)
      "
    } else {
      "
      INSERT INTO user_settings (
        user_id, timezone, date_format, landing_screen,
        default_report_date_today, compact_mode,
        notify_new_team_report, notify_board_edits, notify_new_evaluation,
        mute_notification_types, updated_at
      )
      VALUES (?, 'America/New_York', '%Y-%m-%d', 'main', 1, 0, 1, 1, 1, '', CURRENT_TIMESTAMP)
      "
    },
    params = list(as.integer(user_id))
  )

  invisible(TRUE)
}

normalize_landing_screen <- function(x) {
  value <- trimws(as.character(x))
  if (!(value %in% valid_landing_screens)) {
    return("main")
  }

  value
}

get_user_settings <- function(user_id) {
  tryCatch(
    {
      with_db(function(conn) {
        ensure_user_settings_row(conn, user_id)
        has_report_mode <- isTRUE(ensure_user_settings_report_mode_column(conn))
        row <- db_get_query(
          conn,
          paste0(
          "
          SELECT
            us.user_id,
            us.display_name,
            us.role_title,
            us.primary_org,
            us.profile_photo_url,
            us.timezone,
            us.date_format,
            us.landing_screen,
            us.default_board_id,
            us.default_level,
            us.default_organization,
            ", if (isTRUE(has_report_mode)) "COALESCE(us.report_mode, '20_80') AS report_mode" else "'20_80' AS report_mode", ",
            us.default_report_date_today,
            us.compact_mode,
            us.notify_new_team_report,
            us.notify_board_edits,
            us.notify_new_evaluation,
            us.mute_notification_types,
            us.updated_at,
            u.username
          FROM user_settings us
          INNER JOIN users u ON u.id = us.user_id
          WHERE us.user_id = ?
          LIMIT 1
          "
          ),
          params = list(as.integer(user_id))
        )

        if (nrow(row) != 1) {
          out <- default_user_settings_row(user_id)
          out$username <- ""
          return(out)
        }

        row
      })
    },
    error = function(e) {
      out <- default_user_settings_row(user_id)
      out$username <- ""
      out
    }
  )
}

extract_missing_user_settings_column <- function(err_msg) {
  msg <- trimws(as.character(err_msg))
  if (!nzchar(msg)) {
    return("")
  }

  patterns <- c(
    "column\\s+\"?([A-Za-z0-9_]+)\"?\\s+of\\s+relation\\s+\"?user_settings\"?\\s+does\\s+not\\s+exist",
    "no such column:\\s*([A-Za-z0-9_\\.]+)"
  )

  for (pat in patterns) {
    m <- regexec(pat, msg, ignore.case = TRUE)
    hit <- regmatches(msg, m)[[1]]
    if (length(hit) >= 2) {
      col <- trimws(as.character(hit[[2]]))
      col <- sub("^user_settings\\.", "", col, ignore.case = TRUE)
      if (nzchar(col)) {
        return(col)
      }
    }
  }

  ""
}

update_user_settings_fields <- function(user_id, fields) {
  allowed <- c(
    "display_name", "role_title", "primary_org", "profile_photo_url",
    "timezone", "date_format", "landing_screen", "default_board_id",
    "default_level", "default_organization", "report_mode", "default_report_date_today",
    "compact_mode", "notify_new_team_report", "notify_board_edits",
    "notify_new_evaluation", "mute_notification_types"
  )

  names(fields) <- trimws(as.character(names(fields)))
  keep <- names(fields) %in% allowed
  fields <- fields[keep]
  if (length(fields) == 0) {
    return(list(ok = FALSE, msg = "No valid settings provided."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        ensure_user_settings_row(conn, user_id)
        available_fields <- tryCatch(DBI::dbListFields(conn, "user_settings"), error = function(e) character(0))
        if (length(available_fields) > 0) {
          keep_runtime <- names(fields) %in% available_fields
          fields <- fields[keep_runtime]
        }
        if (length(fields) == 0) {
          return(list(ok = FALSE, msg = "No valid settings provided."))
        }

        save_fields <- fields
        repeat {
          if (length(save_fields) == 0) {
            return(list(ok = FALSE, msg = "No valid settings provided."))
          }

          assignments <- character(0)
          params <- list()

          for (field_name in names(save_fields)) {
            assignments <- c(assignments, paste0(field_name, " = ?"))
            params <- c(params, list(save_fields[[field_name]]))
          }

          assignments <- c(assignments, "updated_at = CURRENT_TIMESTAMP")
          params <- c(params, list(as.integer(user_id)))

          sql <- paste0(
            "UPDATE user_settings SET ",
            paste(assignments, collapse = ", "),
            " WHERE user_id = ?"
          )

          err <- tryCatch(
            {
              db_execute(conn, sql, params = params)
              NULL
            },
            error = function(e) e
          )

          if (is.null(err)) {
            return(list(ok = TRUE, msg = "Settings saved."))
          }

          missing_col <- extract_missing_user_settings_column(conditionMessage(err))
          if (nzchar(missing_col) && (missing_col %in% names(save_fields))) {
            save_fields[[missing_col]] <- NULL
            next
          }

          stop(err)
        }
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not save settings:", e$message))
    }
  )
}

update_user_profile_settings <- function(user_id, display_name, role_title, primary_org, profile_photo_url) {
  update_user_settings_fields(
    user_id = user_id,
    fields = list(
      display_name = trimws(as.character(display_name)),
      role_title = trimws(as.character(role_title)),
      primary_org = trimws(as.character(primary_org)),
      profile_photo_url = trimws(as.character(profile_photo_url))
    )
  )
}

update_user_preferences <- function(user_id, timezone, date_format, landing_screen, compact_mode, default_board_id = NA_integer_) {
  tz <- trimws(as.character(timezone))
  if (!nzchar(tz)) {
    tz <- "America/New_York"
  }

  date_fmt <- trimws(as.character(date_format))
  if (!nzchar(date_fmt)) {
    date_fmt <- "%Y-%m-%d"
  }

  update_user_settings_fields(
    user_id = user_id,
    fields = list(
      timezone = tz,
      date_format = date_fmt,
      landing_screen = normalize_landing_screen(landing_screen),
      compact_mode = if (isTRUE(compact_mode)) 1L else 0L,
      default_board_id = if (is.na(suppressWarnings(as.integer(default_board_id)))) NA_integer_ else as.integer(default_board_id)
    )
  )
}

update_user_report_defaults <- function(user_id, default_level, default_organization, default_report_date_today, report_mode = "20_80") {
  update_user_settings_fields(
    user_id = user_id,
    fields = list(
      default_level = trimws(as.character(default_level)),
      default_organization = trimws(as.character(default_organization)),
      report_mode = normalize_report_mode(report_mode),
      default_report_date_today = if (isTRUE(default_report_date_today)) 1L else 0L
    )
  )
}

update_user_notification_settings <- function(user_id, notify_new_team_report, notify_board_edits, notify_new_evaluation, mute_notification_types = "") {
  normalized_mutes <- trimws(as.character(mute_notification_types))
  update_user_settings_fields(
    user_id = user_id,
    fields = list(
      notify_new_team_report = if (isTRUE(notify_new_team_report)) 1L else 0L,
      notify_board_edits = if (isTRUE(notify_board_edits)) 1L else 0L,
      notify_new_evaluation = if (isTRUE(notify_new_evaluation)) 1L else 0L,
      mute_notification_types = normalized_mutes
    )
  )
}

change_user_password <- function(user_id, current_password, new_password) {
  if (nchar(trimws(as.character(new_password))) < 6) {
    return(list(ok = FALSE, msg = "New password must be at least 6 characters."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        row <- db_get_query(
          conn,
          "SELECT password_hash FROM users WHERE id = ?",
          params = list(as.integer(user_id))
        )
        if (nrow(row) != 1) {
          return(list(ok = FALSE, msg = "User not found."))
        }

        current_hash <- as.character(row$password_hash[[1]])
        if (!identical(current_hash, hash_password(current_password))) {
          return(list(ok = FALSE, msg = "Current password is incorrect."))
        }

        db_execute(
          conn,
          "UPDATE users SET password_hash = ? WHERE id = ?",
          params = list(hash_password(new_password), as.integer(user_id))
        )

        db_execute(
          conn,
          "
          UPDATE user_sessions
          SET revoked_at = CURRENT_TIMESTAMP
          WHERE user_id = ?
            AND revoked_at IS NULL
          ",
          params = list(as.integer(user_id))
        )

        list(ok = TRUE, msg = "Password updated.")
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not change password:", e$message))
    }
  )
}

log_user_activity <- function(user_id, activity_type, activity_detail = "", team_id = NA_integer_) {
  tryCatch(
    {
      with_db(function(conn) {
        db_execute(
          conn,
          "
          INSERT INTO user_activity (user_id, team_id, activity_type, activity_detail, created_at)
          VALUES (?, ?, ?, ?, CURRENT_TIMESTAMP)
          ",
          params = list(
            as.integer(user_id),
            if (is.na(normalize_team_scope(team_id))) NA_integer_ else as.integer(normalize_team_scope(team_id)),
            trimws(as.character(activity_type)),
            trimws(as.character(activity_detail))
          )
        )
      })
      TRUE
    },
    error = function(e) {
      FALSE
    }
  )
}

get_user_activity <- function(user_id, limit = 100L) {
  max_rows <- max(1L, as.integer(limit))
  tryCatch(
    {
      with_db(function(conn) {
        rows <- db_get_query(
          conn,
          "
          SELECT id, user_id, team_id, activity_type, activity_detail, created_at
          FROM user_activity
          WHERE user_id = ?
          ORDER BY created_at DESC, id DESC
          LIMIT ?
          ",
          params = list(as.integer(user_id), max_rows)
        )
        if (nrow(rows) == 0) {
          return(empty_user_activity_df())
        }
        rows
      })
    },
    error = function(e) {
      empty_user_activity_df()
    }
  )
}

can_manage_team <- function(conn, user_id, team_id) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(FALSE)
  }

  row <- db_get_query(
    conn,
    "
    SELECT tm.role
    FROM team_members tm
    WHERE tm.user_id = ? AND tm.team_id = ?
      AND COALESCE(tm.is_locked, 0) = 0
    LIMIT 1
    ",
    params = list(as.integer(user_id), as.integer(team_id))
  )
  if (nrow(row) != 1) {
    return(FALSE)
  }

  role <- tolower(trimws(as.character(row$role[[1]])))
  role %in% c("owner", "admin")
}

rename_team_name <- function(user_id, team_id, team_name) {
  team_id <- normalize_team_scope(team_id)
  team_name <- trimws(as.character(team_name))
  if (is.na(team_id)) {
    return(list(ok = FALSE, msg = "Select a team workspace first."))
  }
  if (!nzchar(team_name)) {
    return(list(ok = FALSE, msg = "Team name cannot be empty."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        if (!can_manage_team(conn, user_id, team_id)) {
          return(list(ok = FALSE, msg = "Only team owner/admin can rename team."))
        }
        changed <- db_execute(
          conn,
          "UPDATE teams SET team_name = ?, updated_at = CURRENT_TIMESTAMP WHERE id = ?",
          params = list(team_name, as.integer(team_id))
        )
        if (changed == 0) {
          return(list(ok = FALSE, msg = "Team not found."))
        }
        list(ok = TRUE, msg = "Team renamed.")
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not rename team:", e$message))
    }
  )
}

update_team_report_mode <- function(user_id, team_id, report_mode = "20_80") {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(list(ok = FALSE, msg = "Select a team workspace first."))
  }

  next_mode <- normalize_report_mode(report_mode)
  tryCatch(
    {
      with_db(function(conn) {
        if (!can_manage_team(conn, user_id, team_id)) {
          return(list(ok = FALSE, msg = "Only team owner/admin can update team report mode."))
        }

        changed <- db_execute(
          conn,
          "UPDATE teams SET report_mode = ?, updated_at = CURRENT_TIMESTAMP WHERE id = ?",
          params = list(next_mode, as.integer(team_id))
        )
        if (changed == 0) {
          return(list(ok = FALSE, msg = "Team not found."))
        }

        list(ok = TRUE, msg = "Team report mode updated.", report_mode = next_mode)
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not update team report mode:", e$message))
    }
  )
}

rotate_team_join_code <- function(user_id, team_id) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(list(ok = FALSE, msg = "Select a team workspace first."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        if (!can_manage_team(conn, user_id, team_id)) {
          return(list(ok = FALSE, msg = "Only team owner/admin can rotate join code."))
        }
        join_code <- generate_team_join_code(conn, code_length = 8L)
        if (!nzchar(join_code)) {
          return(list(ok = FALSE, msg = "Could not generate join code."))
        }
        db_execute(
          conn,
          "UPDATE teams SET join_code = ?, updated_at = CURRENT_TIMESTAMP WHERE id = ?",
          params = list(join_code, as.integer(team_id))
        )
        list(ok = TRUE, msg = "Join code rotated.", join_code = join_code)
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not rotate join code:", e$message))
    }
  )
}

update_team_member_role <- function(user_id, team_id, target_user_id, new_role) {
  team_id <- normalize_team_scope(team_id)
  target_user_id <- as.integer(target_user_id)
  role <- tolower(trimws(as.character(new_role)))
  if (is.na(team_id)) {
    return(list(ok = FALSE, msg = "Select a team workspace first."))
  }
  if (!(role %in% c("owner", "admin", "member"))) {
    return(list(ok = FALSE, msg = "Invalid team role."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        if (!can_manage_team(conn, user_id, team_id)) {
          return(list(ok = FALSE, msg = "Only team owner/admin can change roles."))
        }

        team_row <- db_get_query(
          conn,
          "SELECT owner_user_id FROM teams WHERE id = ? LIMIT 1",
          params = list(as.integer(team_id))
        )
        if (nrow(team_row) != 1) {
          return(list(ok = FALSE, msg = "Team not found."))
        }

        owner_id <- as.integer(team_row$owner_user_id[[1]])
        if (target_user_id == owner_id && role != "owner") {
          return(list(ok = FALSE, msg = "Team owner must remain owner."))
        }

        changed <- db_execute(
          conn,
          "UPDATE team_members SET role = ? WHERE team_id = ? AND user_id = ?",
          params = list(role, as.integer(team_id), target_user_id)
        )
        if (changed == 0) {
          return(list(ok = FALSE, msg = "Team member not found."))
        }

        list(ok = TRUE, msg = "Team role updated.")
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not update role:", e$message))
    }
  )
}

remove_team_member <- function(user_id, team_id, target_user_id) {
  team_id <- normalize_team_scope(team_id)
  target_user_id <- as.integer(target_user_id)
  if (is.na(team_id)) {
    return(list(ok = FALSE, msg = "Select a team workspace first."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        if (!can_manage_team(conn, user_id, team_id)) {
          return(list(ok = FALSE, msg = "Only team owner/admin can remove members."))
        }

        team_row <- db_get_query(
          conn,
          "SELECT owner_user_id FROM teams WHERE id = ? LIMIT 1",
          params = list(as.integer(team_id))
        )
        if (nrow(team_row) != 1) {
          return(list(ok = FALSE, msg = "Team not found."))
        }

        owner_id <- as.integer(team_row$owner_user_id[[1]])
        if (target_user_id == owner_id) {
          return(list(ok = FALSE, msg = "Cannot remove team owner."))
        }

        changed <- db_execute(
          conn,
          "DELETE FROM team_members WHERE team_id = ? AND user_id = ?",
          params = list(as.integer(team_id), target_user_id)
        )
        if (changed == 0) {
          return(list(ok = FALSE, msg = "Team member not found."))
        }

        list(ok = TRUE, msg = "Team member removed.")
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not remove member:", e$message))
    }
  )
}

get_user_evaluations_export <- function(user_id) {
  tryCatch(
    {
      with_db(function(conn) {
        db_get_query(
          conn,
          "
          SELECT
            re.id,
            re.team_id,
            COALESCE(t.team_name, '') AS team_name,
            re.report_type,
            re.report_id,
            re.letter_grade,
            re.evaluation_summary,
            re.recommendation,
            re.created_at,
            re.updated_at
          FROM report_evaluations re
          LEFT JOIN teams t ON t.id = re.team_id
          WHERE re.evaluator_user_id = ?
          ORDER BY re.created_at DESC, re.id DESC
          ",
          params = list(as.integer(user_id))
        )
      })
    },
    error = function(e) {
      data.frame()
    }
  )
}

get_user_reports_export <- function(user_id) {
  tryCatch(
    {
      with_db(function(conn) {
        hitter <- db_get_query(
          conn,
          "
          SELECT
            'hitter' AS report_type,
            hr.id AS report_id,
            hr.player_name,
            hr.organization,
            hr.level,
            hr.report_date,
            hr.updated_at,
            hr.team_id,
            COALESCE(t.team_name, 'Personal') AS workspace_name
          FROM hitter_reports hr
          LEFT JOIN teams t ON t.id = hr.team_id
          WHERE hr.user_id = ?
             OR hr.team_id IN (SELECT team_id FROM team_members WHERE user_id = ? AND COALESCE(is_locked, 0) = 0)
          ",
          params = list(as.integer(user_id), as.integer(user_id))
        )

        pitcher <- db_get_query(
          conn,
          "
          SELECT
            'pitcher' AS report_type,
            pr.id AS report_id,
            pr.player_name,
            pr.organization,
            pr.level,
            pr.report_date,
            pr.updated_at,
            pr.team_id,
            COALESCE(t.team_name, 'Personal') AS workspace_name
          FROM pitcher_reports pr
          LEFT JOIN teams t ON t.id = pr.team_id
          WHERE pr.user_id = ?
             OR pr.team_id IN (SELECT team_id FROM team_members WHERE user_id = ? AND COALESCE(is_locked, 0) = 0)
          ",
          params = list(as.integer(user_id), as.integer(user_id))
        )

        out <- dplyr::bind_rows(hitter, pitcher)
        if (nrow(out) == 0) {
          return(data.frame())
        }
        out[order(out$report_date, out$updated_at, decreasing = TRUE), , drop = FALSE]
      })
    },
    error = function(e) {
      data.frame()
    }
  )
}

add_hitter_report <- function(
  user_id,
  player_name,
  organization,
  level,
  position,
  bats,
  throws,
  height,
  weight,
  age,
  hometown,
  state,
  country,
  report_date,
  overall_future_value,
  overall_future_value_comment,
  hit_grade,
  bat_comment,
  power_grade,
  power_comment,
  run_grade,
  run_comment,
  field_grade,
  field_comment,
  arm_grade,
  arm_comment,
  notes
) {
  tryCatch(
    {
      with_db(function(conn) {
        db_execute(
          conn,
          "
          INSERT INTO hitter_reports (
            user_id, player_name, organization, level, position, bats, throws,
            height, weight, age, hometown, state, country,
            report_date, overall_future_value, overall_future_value_comment,
            hit_grade, bat_comment, power_grade, power_comment,
            run_grade, run_comment, field_grade, field_comment, arm_grade, arm_comment,
            notes, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, CURRENT_TIMESTAMP)
          ",
          params = list(
            as.integer(user_id),
            trimws(player_name),
            trimws(organization),
            level,
            position,
            bats,
            throws,
            trimws(height),
            as.integer(weight),
            as.integer(age),
            trimws(hometown),
            trimws(state),
            trimws(country),
            as.character(report_date),
            as.integer(overall_future_value),
            trimws(overall_future_value_comment),
            as.integer(hit_grade),
            trimws(bat_comment),
            as.integer(power_grade),
            trimws(power_comment),
            as.integer(run_grade),
            trimws(run_comment),
            as.integer(field_grade),
            trimws(field_comment),
            as.integer(arm_grade),
            trimws(arm_comment),
            trimws(notes)
          )
        )
      })

      TRUE
    },
    error = function(e) {
      FALSE
    }
  )
}

add_pitcher_report <- function(
  user_id,
  player_name,
  organization,
  level,
  pitcher_role,
  throws,
  height,
  weight,
  age,
  hometown,
  state,
  country,
  report_date,
  overall_future_value,
  overall_future_value_comment,
  fastball_grade,
  fastball_comment,
  breaking_ball_grade,
  breaking_ball_comment,
  offspeed_grade,
  offspeed_comment,
  command_grade,
  command_comment,
  control_grade,
  control_comment,
  notes
) {
  tryCatch(
    {
      with_db(function(conn) {
        db_execute(
          conn,
          "
          INSERT INTO pitcher_reports (
            user_id, player_name, organization, level, pitcher_role, throws,
            height, weight, age, hometown, state, country,
            report_date, overall_future_value, overall_future_value_comment,
            fastball_grade, fastball_comment, breaking_ball_grade, breaking_ball_comment,
            offspeed_grade, offspeed_comment, command_grade, command_comment, control_grade, control_comment,
            notes, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, CURRENT_TIMESTAMP)
          ",
          params = list(
            as.integer(user_id),
            trimws(player_name),
            trimws(organization),
            level,
            pitcher_role,
            throws,
            trimws(height),
            as.integer(weight),
            as.integer(age),
            trimws(hometown),
            trimws(state),
            trimws(country),
            as.character(report_date),
            as.integer(overall_future_value),
            trimws(overall_future_value_comment),
            as.integer(fastball_grade),
            trimws(fastball_comment),
            as.integer(breaking_ball_grade),
            trimws(breaking_ball_comment),
            as.integer(offspeed_grade),
            trimws(offspeed_comment),
            as.integer(command_grade),
            trimws(command_comment),
            as.integer(control_grade),
            trimws(control_comment),
            trimws(notes)
          )
        )
      })

      TRUE
    },
    error = function(e) {
      FALSE
    }
  )
}

get_user_hitter_reports <- function(user_id) {
  tryCatch(
    {
      with_db(function(conn) {
        db_get_query(
          conn,
          "
          SELECT
            id,
            report_date,
            player_name,
            organization,
            level,
            position,
            bats,
            throws,
            height,
            weight,
            age,
            hometown,
            state,
            country,
            overall_future_value,
            overall_future_value_comment,
            hit_grade,
            bat_comment,
            power_grade,
            power_comment,
            run_grade,
            run_comment,
            field_grade,
            field_comment,
            arm_grade,
            arm_comment,
            video_path,
            video_filename,
            notes,
            updated_at
          FROM hitter_reports
          WHERE user_id = ?
          ORDER BY report_date DESC, updated_at DESC
          ",
          params = list(as.integer(user_id))
        )
      })
    },
    error = function(e) {
      data.frame()
    }
  )
}

get_user_pitcher_reports <- function(user_id) {
  tryCatch(
    {
      with_db(function(conn) {
        db_get_query(
          conn,
          "
          SELECT
            id,
            report_date,
            player_name,
            organization,
            level,
            pitcher_role,
            throws,
            height,
            weight,
            age,
            hometown,
            state,
            country,
            overall_future_value,
            overall_future_value_comment,
            fastball_grade,
            fastball_comment,
            breaking_ball_grade,
            breaking_ball_comment,
            offspeed_grade,
            offspeed_comment,
            command_grade,
            command_comment,
            control_grade,
            control_comment,
            video_path,
            video_filename,
            notes,
            updated_at
          FROM pitcher_reports
          WHERE user_id = ?
          ORDER BY report_date DESC, updated_at DESC
          ",
          params = list(as.integer(user_id))
        )
      })
    },
    error = function(e) {
      data.frame()
    }
  )
}

update_hitter_report <- function(
  report_id,
  user_id,
  player_name,
  organization,
  level,
  position,
  bats,
  throws,
  height,
  weight,
  age,
  hometown,
  state,
  country,
  report_date,
  overall_future_value,
  overall_future_value_comment,
  hit_grade,
  bat_comment,
  power_grade,
  power_comment,
  run_grade,
  run_comment,
  field_grade,
  field_comment,
  arm_grade,
  arm_comment,
  notes
) {
  tryCatch(
    {
      changed <- with_db(function(conn) {
        db_execute(
          conn,
          "
          UPDATE hitter_reports
          SET
            player_name = ?,
            organization = ?,
            level = ?,
            position = ?,
            bats = ?,
            throws = ?,
            height = ?,
            weight = ?,
            age = ?,
            hometown = ?,
            state = ?,
            country = ?,
            report_date = ?,
            overall_future_value = ?,
            overall_future_value_comment = ?,
            hit_grade = ?,
            bat_comment = ?,
            power_grade = ?,
            power_comment = ?,
            run_grade = ?,
            run_comment = ?,
            field_grade = ?,
            field_comment = ?,
            arm_grade = ?,
            arm_comment = ?,
            notes = ?,
            updated_at = CURRENT_TIMESTAMP
          WHERE id = ? AND user_id = ?
          ",
          params = list(
            trimws(player_name),
            trimws(organization),
            level,
            position,
            bats,
            throws,
            trimws(height),
            as.integer(weight),
            as.integer(age),
            trimws(hometown),
            trimws(state),
            trimws(country),
            as.character(report_date),
            as.integer(overall_future_value),
            trimws(overall_future_value_comment),
            as.integer(hit_grade),
            trimws(bat_comment),
            as.integer(power_grade),
            trimws(power_comment),
            as.integer(run_grade),
            trimws(run_comment),
            as.integer(field_grade),
            trimws(field_comment),
            as.integer(arm_grade),
            trimws(arm_comment),
            trimws(notes),
            as.integer(report_id),
            as.integer(user_id)
          )
        )
      })

      changed > 0
    },
    error = function(e) {
      FALSE
    }
  )
}

update_pitcher_report <- function(
  report_id,
  user_id,
  player_name,
  organization,
  level,
  pitcher_role,
  throws,
  height,
  weight,
  age,
  hometown,
  state,
  country,
  report_date,
  overall_future_value,
  overall_future_value_comment,
  fastball_grade,
  fastball_comment,
  breaking_ball_grade,
  breaking_ball_comment,
  offspeed_grade,
  offspeed_comment,
  command_grade,
  command_comment,
  control_grade,
  control_comment,
  notes
) {
  tryCatch(
    {
      changed <- with_db(function(conn) {
        db_execute(
          conn,
          "
          UPDATE pitcher_reports
          SET
            player_name = ?,
            organization = ?,
            level = ?,
            pitcher_role = ?,
            throws = ?,
            height = ?,
            weight = ?,
            age = ?,
            hometown = ?,
            state = ?,
            country = ?,
            report_date = ?,
            overall_future_value = ?,
            overall_future_value_comment = ?,
            fastball_grade = ?,
            fastball_comment = ?,
            breaking_ball_grade = ?,
            breaking_ball_comment = ?,
            offspeed_grade = ?,
            offspeed_comment = ?,
            command_grade = ?,
            command_comment = ?,
            control_grade = ?,
            control_comment = ?,
            notes = ?,
            updated_at = CURRENT_TIMESTAMP
          WHERE id = ? AND user_id = ?
          ",
          params = list(
            trimws(player_name),
            trimws(organization),
            level,
            pitcher_role,
            throws,
            trimws(height),
            as.integer(weight),
            as.integer(age),
            trimws(hometown),
            trimws(state),
            trimws(country),
            as.character(report_date),
            as.integer(overall_future_value),
            trimws(overall_future_value_comment),
            as.integer(fastball_grade),
            trimws(fastball_comment),
            as.integer(breaking_ball_grade),
            trimws(breaking_ball_comment),
            as.integer(offspeed_grade),
            trimws(offspeed_comment),
            as.integer(command_grade),
            trimws(command_comment),
            as.integer(control_grade),
            trimws(control_comment),
            trimws(notes),
            as.integer(report_id),
            as.integer(user_id)
          )
        )
      })

      changed > 0
    },
    error = function(e) {
      FALSE
    }
  )
}

sanitize_upload_filename <- function(file_name) {
  cleaned <- gsub("[^A-Za-z0-9._-]+", "_", basename(as.character(file_name)))
  cleaned <- gsub("_+", "_", cleaned)
  cleaned <- gsub("^_+|_+$", "", cleaned)
  if (!nzchar(cleaned)) {
    cleaned <- "video"
  }

  cleaned
}

video_abs_path <- function(video_path) {
  media_abs_path(video_path)
}

build_location_query <- function(hometown, state, country) {
  parts <- c(
    trimws(as.character(hometown)),
    trimws(as.character(state)),
    trimws(as.character(country))
  )
  parts <- parts[!is.na(parts) & nzchar(parts)]
  if (length(parts) == 0) {
    return("")
  }

  paste(parts, collapse = ", ")
}

empty_location_cache_df <- function() {
  data.frame(
    location_query = character(0),
    lat = numeric(0),
    lon = numeric(0),
    display_name = character(0),
    status = character(0),
    updated_at = character(0),
    stringsAsFactors = FALSE
  )
}

get_cached_locations <- function(location_queries) {
  queries <- unique(trimws(as.character(location_queries)))
  queries <- queries[!is.na(queries) & nzchar(queries)]
  if (length(queries) == 0) {
    return(empty_location_cache_df())
  }

  tryCatch(
    {
      with_db(function(conn) {
        placeholders <- paste(rep("?", length(queries)), collapse = ", ")
        db_get_query(
          conn,
          sprintf(
            "
            SELECT location_query, lat, lon, display_name, status, updated_at
            FROM location_cache
            WHERE location_query IN (%s)
            ",
            placeholders
          ),
          params = as.list(queries)
        )
      })
    },
    error = function(e) {
      empty_location_cache_df()
    }
  )
}

upsert_cached_location <- function(location_query, lat, lon, display_name, status = "ok") {
  query <- trimws(as.character(location_query))
  if (!nzchar(query)) {
    return(invisible(FALSE))
  }

  tryCatch(
    {
      with_db(function(conn) {
        db_execute(
          conn,
          "
          INSERT INTO location_cache (location_query, lat, lon, display_name, status, updated_at)
          VALUES (?, ?, ?, ?, ?, CURRENT_TIMESTAMP)
          ON CONFLICT(location_query) DO UPDATE SET
            lat = excluded.lat,
            lon = excluded.lon,
            display_name = excluded.display_name,
            status = excluded.status,
            updated_at = CURRENT_TIMESTAMP
          ",
          params = list(
            query,
            as.numeric(lat),
            as.numeric(lon),
            trimws(as.character(display_name)),
            trimws(as.character(status))
          )
        )
      })
      TRUE
    },
    error = function(e) {
      FALSE
    }
  )
}

geocode_location_query <- function(location_query) {
  query <- trimws(as.character(location_query))
  if (!nzchar(query)) {
    return(list(ok = FALSE, lat = NA_real_, lon = NA_real_, display_name = "", msg = "Empty location query."))
  }

  # Nominatim powers both map geocoding and map search suggestions.
  url <- paste0(
    "https://nominatim.openstreetmap.org/search?format=jsonv2&limit=1&q=",
    utils::URLencode(query, reserved = TRUE)
  )

  tryCatch(
    {
      old_opts <- options(HTTPUserAgent = "SelfScout/1.0 (Shiny scouting map geocoder)")
      on.exit(options(old_opts), add = TRUE)

      res <- jsonlite::fromJSON(url)
      if (is.null(res) || nrow(res) == 0) {
        return(list(ok = FALSE, lat = NA_real_, lon = NA_real_, display_name = "", msg = "No geocode result found."))
      }

      lat <- suppressWarnings(as.numeric(res$lat[[1]]))
      lon <- suppressWarnings(as.numeric(res$lon[[1]]))
      display_name <- if ("display_name" %in% names(res)) as.character(res$display_name[[1]]) else query

      if (is.na(lat) || is.na(lon)) {
        return(list(ok = FALSE, lat = NA_real_, lon = NA_real_, display_name = display_name, msg = "Invalid geocode coordinates."))
      }

      list(ok = TRUE, lat = lat, lon = lon, display_name = display_name, msg = "")
    },
    error = function(e) {
      list(ok = FALSE, lat = NA_real_, lon = NA_real_, display_name = "", msg = paste("Geocode request failed:", e$message))
    }
  )
}

resolve_location_cache <- function(location_queries, max_new = 20L, sleep_seconds = 0.1, force_retry_failed = FALSE) {
  queries <- unique(trimws(as.character(location_queries)))
  queries <- queries[!is.na(queries) & nzchar(queries)]
  if (length(queries) == 0) {
    return(empty_location_cache_df())
  }

  cached <- get_cached_locations(queries)
  known <- if (nrow(cached) == 0) character(0) else as.character(cached$location_query)
  missing <- setdiff(queries, known)

  retry_failed <- character(0)
  if (nrow(cached) > 0 && "status" %in% names(cached)) {
    statuses <- tolower(trimws(as.character(cached$status)))
    failed_rows <- which(statuses != "ok")
    if (length(failed_rows) > 0) {
      retry_failed <- as.character(cached$location_query[failed_rows])

      if (!isTRUE(force_retry_failed) && "updated_at" %in% names(cached)) {
        last_try <- suppressWarnings(as.POSIXct(cached$updated_at[failed_rows], tz = "UTC"))
        age_mins <- suppressWarnings(as.numeric(difftime(Sys.time(), last_try, units = "mins")))
        retry_failed <- retry_failed[is.na(age_mins) | age_mins >= 30]
      }
    }
  }

  missing <- unique(c(missing, retry_failed))

  if (length(missing) > 0) {
    to_geocode <- head(missing, as.integer(max_new))
    for (q in to_geocode) {
      geo <- geocode_location_query(q)
      if (isTRUE(geo$ok)) {
        upsert_cached_location(q, geo$lat, geo$lon, geo$display_name, status = "ok")
      } else {
        upsert_cached_location(q, NA_real_, NA_real_, q, status = "failed")
      }
      if (sleep_seconds > 0) {
        Sys.sleep(sleep_seconds)
      }
    }
  }

  out <- get_cached_locations(queries)
  if (nrow(out) == 0) {
    return(empty_location_cache_df())
  }

  out
}

save_report_video <- function(report_type, report_id, user_id, temp_path, original_name) {
  add_report_video(
    report_type = report_type,
    report_id = report_id,
    user_id = user_id,
    temp_path = temp_path,
    original_name = original_name,
    video_title = ""
  )
}

delete_report_video <- function(report_type, report_id, user_id) {
  delete_report_video_library_for_report(report_type, report_id, user_id)
}

empty_report_videos_df <- function() {
  data.frame(
    id = integer(0),
    user_id = integer(0),
    report_type = character(0),
    report_id = integer(0),
    video_path = character(0),
    video_title = character(0),
    original_filename = character(0),
    created_at = character(0),
    updated_at = character(0),
    stringsAsFactors = FALSE
  )
}

report_table_name <- function(report_type) {
  report_type <- tolower(trimws(as.character(report_type)))
  if (identical(report_type, "hitter")) return("hitter_reports")
  if (identical(report_type, "pitcher")) return("pitcher_reports")
  NA_character_
}

derive_video_title <- function(video_title, original_name = "") {
  title <- trimws(as.character(video_title))
  if (nzchar(title)) {
    return(title)
  }

  clean_name <- sanitize_upload_filename(original_name)
  title <- tools::file_path_sans_ext(clean_name)
  title <- gsub("[._-]+", " ", title)
  title <- trimws(title)
  if (!nzchar(title)) {
    title <- "Untitled Video"
  }

  title
}

get_report_videos <- function(report_type, report_id, user_id) {
  table_name <- report_table_name(report_type)
  if (is.na(table_name)) {
    return(empty_report_videos_df())
  }

  report_id <- as.integer(report_id)
  user_id <- as.integer(user_id)

  tryCatch(
    {
      with_db(function(conn) {
        report_row <- db_get_query(
          conn,
          sprintf("SELECT id FROM %s WHERE id = ? AND user_id = ?", table_name),
          params = list(report_id, user_id)
        )

        if (nrow(report_row) != 1) {
          return(empty_report_videos_df())
        }

        rows <- db_get_query(
          conn,
          "
          SELECT
            id,
            user_id,
            report_type,
            report_id,
            video_path,
            video_title,
            original_filename,
            created_at,
            updated_at
          FROM report_videos
          WHERE user_id = ?
            AND report_type = ?
            AND report_id = ?
          ORDER BY updated_at DESC, id DESC
          ",
          params = list(user_id, tolower(trimws(as.character(report_type))), report_id)
        )

        if (nrow(rows) == 0) {
          return(empty_report_videos_df())
        }

        rows$video_title <- as.character(rows$video_title)
        rows$video_title[is.na(rows$video_title) | !nzchar(trimws(rows$video_title))] <- "Untitled Video"
        rows
      })
    },
    error = function(e) {
      empty_report_videos_df()
    }
  )
}

add_report_video <- function(report_type, report_id, user_id, temp_path, original_name, video_title = "") {
  table_name <- report_table_name(report_type)
  if (is.na(table_name)) {
    return(list(ok = FALSE, msg = "Invalid report type."))
  }

  if (!file.exists(temp_path)) {
    return(list(ok = FALSE, msg = "Uploaded file was not found."))
  }

  report_type <- tolower(trimws(as.character(report_type)))
  report_id <- as.integer(report_id)
  user_id <- as.integer(user_id)

  tryCatch(
    {
      with_db(function(conn) {
        row <- db_get_query(
          conn,
          sprintf("SELECT id FROM %s WHERE id = ? AND user_id = ?", table_name),
          params = list(report_id, user_id)
        )

        if (nrow(row) != 1) {
          return(list(ok = FALSE, msg = "Report not found."))
        }

        upload_dir <- file.path(media_storage_root, "videos", report_type, as.character(user_id), as.character(report_id))
        dir.create(upload_dir, recursive = TRUE, showWarnings = FALSE)

        clean_name <- sanitize_upload_filename(original_name)
        ext <- tolower(tools::file_ext(clean_name))
        base <- if (nzchar(ext)) sub(paste0("\\.", ext, "$"), "", clean_name) else clean_name
        stamp <- format(Sys.time(), "%Y%m%d%H%M%S")
        nonce <- substr(digest::digest(paste0(original_name, "_", Sys.time(), "_", runif(1)), algo = "sha1", serialize = FALSE), 1, 8)
        dest_name <- paste0(base, "_", stamp, "_", nonce, if (nzchar(ext)) paste0(".", ext) else "")
        dest_abs <- file.path(upload_dir, dest_name)

        copied <- file.copy(temp_path, dest_abs, overwrite = TRUE, copy.mode = TRUE, copy.date = TRUE)
        if (!isTRUE(copied)) {
          return(list(ok = FALSE, msg = "Could not save uploaded video file."))
        }

        rel_path <- media_rel_path("videos", report_type, as.character(user_id), as.character(report_id), dest_name)
        final_title <- derive_video_title(video_title, original_name)

        db_execute(
          conn,
          "
          INSERT INTO report_videos (
            user_id, report_type, report_id, video_path, video_title, original_filename, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
          ",
          params = list(user_id, report_type, report_id, rel_path, final_title, clean_name)
        )

        db_execute(
          conn,
          sprintf("UPDATE %s SET updated_at = CURRENT_TIMESTAMP WHERE id = ? AND user_id = ?", table_name),
          params = list(report_id, user_id)
        )

        video_id <- db_last_insert_id(conn)

        list(
          ok = TRUE,
          msg = "Video uploaded to library.",
          video_id = as.integer(video_id),
          video_path = rel_path,
          video_title = final_title
        )
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not upload video:", e$message))
    }
  )
}

rename_report_video_title <- function(video_id, user_id, video_title) {
  video_id <- as.integer(video_id)
  user_id <- as.integer(user_id)
  final_title <- trimws(as.character(video_title))
  if (!nzchar(final_title)) {
    return(list(ok = FALSE, msg = "Video title is required."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        row <- db_get_query(
          conn,
          "
          SELECT id, report_type, report_id
          FROM report_videos
          WHERE id = ? AND user_id = ?
          ",
          params = list(video_id, user_id)
        )

        if (nrow(row) != 1) {
          return(list(ok = FALSE, msg = "Video not found."))
        }

        db_execute(
          conn,
          "
          UPDATE report_videos
          SET video_title = ?, updated_at = CURRENT_TIMESTAMP
          WHERE id = ? AND user_id = ?
          ",
          params = list(final_title, video_id, user_id)
        )

        table_name <- report_table_name(row$report_type[[1]])
        if (!is.na(table_name)) {
          db_execute(
            conn,
            sprintf("UPDATE %s SET updated_at = CURRENT_TIMESTAMP WHERE id = ? AND user_id = ?", table_name),
            params = list(as.integer(row$report_id[[1]]), user_id)
          )
        }

        list(ok = TRUE, msg = "Video title updated.")
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not rename video:", e$message))
    }
  )
}

delete_report_video_item <- function(video_id, user_id) {
  video_id <- as.integer(video_id)
  user_id <- as.integer(user_id)

  tryCatch(
    {
      out <- with_db(function(conn) {
        row <- db_get_query(
          conn,
          "
          SELECT id, report_type, report_id, video_path
          FROM report_videos
          WHERE id = ? AND user_id = ?
          ",
          params = list(video_id, user_id)
        )

        if (nrow(row) != 1) {
          return(list(ok = FALSE, msg = "Video not found.", path = ""))
        }

        db_execute(
          conn,
          "DELETE FROM report_videos WHERE id = ? AND user_id = ?",
          params = list(video_id, user_id)
        )

        table_name <- report_table_name(row$report_type[[1]])
        if (!is.na(table_name)) {
          db_execute(
            conn,
            sprintf("UPDATE %s SET updated_at = CURRENT_TIMESTAMP WHERE id = ? AND user_id = ?", table_name),
            params = list(as.integer(row$report_id[[1]]), user_id)
          )
        }

        list(ok = TRUE, msg = "Video deleted.", path = as.character(row$video_path[[1]]))
      })

      if (!isTRUE(out$ok)) {
        return(out)
      }

      old_abs <- video_abs_path(out$path)
      if (nzchar(old_abs) && file.exists(old_abs)) {
        unlink(old_abs, force = TRUE)
      }

      list(ok = TRUE, msg = "Video deleted.")
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not delete video:", e$message))
    }
  )
}

delete_report_video_library_for_report <- function(report_type, report_id, user_id) {
  table_name <- report_table_name(report_type)
  if (is.na(table_name)) {
    return(list(ok = FALSE, msg = "Invalid report type."))
  }

  report_type <- tolower(trimws(as.character(report_type)))
  report_id <- as.integer(report_id)
  user_id <- as.integer(user_id)

  tryCatch(
    {
      out <- with_db(function(conn) {
        report_row <- db_get_query(
          conn,
          sprintf("SELECT id, video_path FROM %s WHERE id = ? AND user_id = ?", table_name),
          params = list(report_id, user_id)
        )

        rows <- db_get_query(
          conn,
          "
          SELECT video_path
          FROM report_videos
          WHERE user_id = ? AND report_type = ? AND report_id = ?
          ",
          params = list(user_id, report_type, report_id)
        )

        db_execute(
          conn,
          "DELETE FROM report_videos WHERE user_id = ? AND report_type = ? AND report_id = ?",
          params = list(user_id, report_type, report_id)
        )

        if (nrow(report_row) == 1) {
          db_execute(
            conn,
            sprintf(
              "UPDATE %s SET video_path = NULL, video_filename = NULL, updated_at = CURRENT_TIMESTAMP WHERE id = ? AND user_id = ?",
              table_name
            ),
            params = list(report_id, user_id)
          )
        }

        legacy_path <- if (nrow(report_row) == 1) as.character(report_row$video_path[[1]]) else ""
        lib_paths <- if (nrow(rows) > 0) as.character(rows$video_path) else character(0)
        all_paths <- unique(c(legacy_path, lib_paths))
        all_paths <- all_paths[!is.na(all_paths) & nzchar(trimws(all_paths))]

        list(ok = TRUE, msg = "Video library cleared.", paths = all_paths)
      })

      if (!isTRUE(out$ok)) {
        return(out)
      }

      if (length(out$paths) > 0) {
        for (p in out$paths) {
          old_abs <- video_abs_path(p)
          if (nzchar(old_abs) && file.exists(old_abs)) {
            unlink(old_abs, force = TRUE)
          }
        }
      }

      list(ok = TRUE, msg = "Video library cleared.")
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not clear video library:", e$message))
    }
  )
}

delete_hitter_report <- function(report_id, user_id) {
  tryCatch(
    {
      delete_report_video_library_for_report("hitter", report_id, user_id)
      changed <- with_db(function(conn) {
        db_execute(
          conn,
          "DELETE FROM hitter_reports WHERE id = ? AND user_id = ?",
          params = list(as.integer(report_id), as.integer(user_id))
        )
      })

      changed > 0
    },
    error = function(e) {
      FALSE
    }
  )
}

delete_pitcher_report <- function(report_id, user_id) {
  tryCatch(
    {
      delete_report_video_library_for_report("pitcher", report_id, user_id)
      changed <- with_db(function(conn) {
        db_execute(
          conn,
          "DELETE FROM pitcher_reports WHERE id = ? AND user_id = ?",
          params = list(as.integer(report_id), as.integer(user_id))
        )
      })

      changed > 0
    },
    error = function(e) {
      FALSE
    }
  )
}

get_user_boards <- function(user_id) {
  tryCatch(
    {
      with_db(function(conn) {
        db_get_query(
          conn,
          "
          SELECT id, board_name, board_order, updated_at
          FROM boards
          WHERE user_id = ?
          ORDER BY board_order ASC, id ASC
          ",
          params = list(as.integer(user_id))
        )
      })
    },
    error = function(e) {
      data.frame()
    }
  )
}

create_scouting_board <- function(user_id, board_name = NULL) {
  if (is.null(board_name)) {
    board_name <- ""
  }
  board_name <- trimws(as.character(board_name))

  tryCatch(
    {
      with_db(function(conn) {
        boards <- db_get_query(
          conn,
          "
          SELECT id, board_name, board_order
          FROM boards
          WHERE user_id = ?
          ORDER BY board_order ASC, id ASC
          ",
          params = list(as.integer(user_id))
        )

        if (nchar(board_name) == 0) {
          board_name <- paste("Board", as.integer(nrow(boards) + 1L))
        }

        existing_names <- tolower(trimws(as.character(boards$board_name)))
        if (tolower(board_name) %in% existing_names) {
          return(list(ok = FALSE, msg = "A board with that name already exists."))
        }

        insert_order <- if (nrow(boards) == 0) 1L else as.integer(max(boards$board_order) + 1L)
        db_execute(
          conn,
          "
          INSERT INTO boards (user_id, board_name, board_order, updated_at)
          VALUES (?, ?, ?, CURRENT_TIMESTAMP)
          ",
          params = list(as.integer(user_id), board_name, as.integer(insert_order))
        )

        board_id <- db_last_insert_id(conn)

        db_execute(
          conn,
          "
          INSERT INTO board_tiers (user_id, board_id, tier_name, tier_order)
          VALUES (?, ?, 'TIER 1', 1)
          ",
          params = list(as.integer(user_id), as.integer(board_id))
        )

        list(ok = TRUE, msg = "Board created.", board_id = as.integer(board_id))
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not create board:", e$message))
    }
  )
}

rename_scouting_board <- function(user_id, board_id, board_name) {
  board_name <- trimws(as.character(board_name))

  if (nchar(board_name) == 0) {
    return(list(ok = FALSE, msg = "Board name cannot be empty."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        peers <- db_get_query(
          conn,
          "
          SELECT id, board_name
          FROM boards
          WHERE user_id = ? AND id != ?
          ",
          params = list(as.integer(user_id), as.integer(board_id))
        )

        if (tolower(board_name) %in% tolower(trimws(as.character(peers$board_name)))) {
          return(list(ok = FALSE, msg = "A board with that name already exists."))
        }

        changed <- db_execute(
          conn,
          "
          UPDATE boards
          SET board_name = ?, updated_at = CURRENT_TIMESTAMP
          WHERE id = ? AND user_id = ?
          ",
          params = list(board_name, as.integer(board_id), as.integer(user_id))
        )

        if (changed == 0) {
          return(list(ok = FALSE, msg = "Board not found."))
        }

        list(ok = TRUE, msg = "Board renamed.")
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not rename board:", e$message))
    }
  )
}

ensure_default_board <- function(user_id) {
  boards <- get_user_boards(user_id)
  if (nrow(boards) == 0) {
    created <- create_scouting_board(user_id, "Board 1")
    if (!isTRUE(created$ok)) {
      return(NA_integer_)
    }

    boards <- get_user_boards(user_id)
  }

  board_id <- suppressWarnings(as.integer(boards$id[[1]]))
  if (is.na(board_id)) {
    return(NA_integer_)
  }

  ensure_default_board_tiers(user_id, board_id)
  board_id
}

get_board_tiers <- function(user_id, board_id) {
  tryCatch(
    {
      with_db(function(conn) {
        db_get_query(
          conn,
          "
          SELECT id, tier_name, tier_order
          FROM board_tiers
          WHERE user_id = ? AND board_id = ?
          ORDER BY tier_order ASC, id ASC
          ",
          params = list(as.integer(user_id), as.integer(board_id))
        )
      })
    },
    error = function(e) {
      data.frame()
    }
  )
}

ensure_default_board_tiers <- function(user_id, board_id) {
  tiers <- get_board_tiers(user_id, board_id)

  if (nrow(tiers) > 0) {
    return(invisible(TRUE))
  }

  with_db(function(conn) {
    db_execute(
      conn,
      "
      INSERT INTO board_tiers (user_id, board_id, tier_name, tier_order)
      VALUES (?, ?, 'TIER 1', 1)
      ",
      params = list(as.integer(user_id), as.integer(board_id))
    )
  })

  invisible(TRUE)
}

add_board_tier <- function(user_id, board_id, tier_name, insert_after_tier_id = NULL) {
  tier_name <- trimws(tier_name)

  if (nchar(tier_name) == 0) {
    return(list(ok = FALSE, msg = "Tier name cannot be empty."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        after_id <- suppressWarnings(as.integer(insert_after_tier_id))

        tiers <- db_get_query(
          conn,
          "
          SELECT id, tier_order
          FROM board_tiers
          WHERE user_id = ? AND board_id = ?
          ORDER BY tier_order ASC, id ASC
          ",
          params = list(as.integer(user_id), as.integer(board_id))
        )

        if (nrow(tiers) == 0) {
          insert_order <- 1L
        } else if (!is.na(after_id) && identical(after_id, 0L)) {
          insert_order <- 1L
        } else if (is.null(insert_after_tier_id) || is.na(after_id) || !isTRUE(after_id %in% tiers$id)) {
          insert_order <- as.integer(max(tiers$tier_order) + 1L)
        } else {
          insert_after_order <- tiers$tier_order[tiers$id == after_id][[1]]
          insert_order <- as.integer(insert_after_order + 1L)
        }

        db_execute(
          conn,
          "
          UPDATE board_tiers
          SET tier_order = tier_order + 1
          WHERE user_id = ? AND board_id = ? AND tier_order >= ?
          ",
          params = list(as.integer(user_id), as.integer(board_id), as.integer(insert_order))
        )

        db_execute(
          conn,
          "
          INSERT INTO board_tiers (user_id, board_id, tier_name, tier_order)
          VALUES (?, ?, ?, ?)
          ",
          params = list(as.integer(user_id), as.integer(board_id), tier_name, as.integer(insert_order))
        )
      })

      list(ok = TRUE, msg = "Tier added.")
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not add tier:", e$message))
    }
  )
}

rename_board_tier <- function(user_id, board_id, tier_id, tier_name) {
  tier_name <- trimws(tier_name)

  if (nchar(tier_name) == 0) {
    return(list(ok = FALSE, msg = "Tier name cannot be empty."))
  }

  tryCatch(
    {
      changed <- with_db(function(conn) {
        db_execute(
          conn,
          "
          UPDATE board_tiers
          SET tier_name = ?
          WHERE id = ? AND user_id = ? AND board_id = ?
          ",
          params = list(tier_name, as.integer(tier_id), as.integer(user_id), as.integer(board_id))
        )
      })

      if (changed == 0) {
        return(list(ok = FALSE, msg = "Tier not found."))
      }

      list(ok = TRUE, msg = "Tier renamed.")
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not rename tier:", e$message))
    }
  )
}

delete_board_tier <- function(user_id, board_id, tier_id) {
  tryCatch(
    {
      changed <- with_db(function(conn) {
        db_execute(
          conn,
          "
          DELETE FROM board_tiers
          WHERE id = ? AND user_id = ? AND board_id = ?
          ",
          params = list(as.integer(tier_id), as.integer(user_id), as.integer(board_id))
        )
      })

      if (changed == 0) {
        return(list(ok = FALSE, msg = "Tier not found."))
      }

      tiers <- get_board_tiers(user_id, board_id)
      if (nrow(tiers) > 0) {
        with_db(function(conn) {
          for (i in seq_len(nrow(tiers))) {
            db_execute(
              conn,
              "
              UPDATE board_tiers
              SET tier_order = ?
              WHERE id = ? AND user_id = ? AND board_id = ?
              ",
              params = list(as.integer(i), as.integer(tiers$id[[i]]), as.integer(user_id), as.integer(board_id))
            )
          }
        })
      } else {
        ensure_default_board_tiers(user_id, board_id)
      }

      list(ok = TRUE, msg = "Tier deleted.")
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not delete tier:", e$message))
    }
  )
}

update_board_tier_order <- function(user_id, board_id, ordered_tier_ids) {
  tryCatch(
    {
      ordered_ids <- suppressWarnings(as.integer(ordered_tier_ids))
      ordered_ids <- ordered_ids[!is.na(ordered_ids)]

      tiers <- get_board_tiers(user_id, board_id)
      existing_ids <- as.integer(tiers$id)

      if (length(ordered_ids) == 0 || length(existing_ids) == 0) {
        return(list(ok = FALSE, msg = "No tiers available to reorder."))
      }

      if (!setequal(ordered_ids, existing_ids)) {
        return(list(ok = FALSE, msg = "Tier order payload is invalid."))
      }

      with_db(function(conn) {
        for (i in seq_along(ordered_ids)) {
          db_execute(
            conn,
            "
            UPDATE board_tiers
            SET tier_order = ?
            WHERE user_id = ? AND board_id = ? AND id = ?
            ",
            params = list(as.integer(i), as.integer(user_id), as.integer(board_id), as.integer(ordered_ids[[i]]))
          )
        }
      })

      list(ok = TRUE, msg = "Tier order updated.")
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not update tier order:", e$message))
    }
  )
}

get_board_rankings <- function(user_id, board_id) {
  tryCatch(
    {
      with_db(function(conn) {
        db_get_query(
          conn,
          "
          SELECT report_type, report_id, tier_id, rank_order
          FROM board_rankings
          WHERE user_id = ? AND board_id = ?
          ORDER BY tier_id ASC, rank_order ASC
          ",
          params = list(as.integer(user_id), as.integer(board_id))
        )
      })
    },
    error = function(e) {
      data.frame()
    }
  )
}

prepare_board_rankings_payload <- function(user_id, board_id, placements) {
  if (!is.data.frame(placements) || nrow(placements) == 0) {
    return(data.frame(
      user_id = integer(0),
      board_id = integer(0),
      report_type = character(0),
      report_id = integer(0),
      tier_id = integer(0),
      rank_order = integer(0),
      stringsAsFactors = FALSE
    ))
  }

  rows <- placements[, c("report_type", "report_id", "tier_id", "rank_order"), drop = FALSE]
  data.frame(
    user_id = rep.int(as.integer(user_id), nrow(rows)),
    board_id = rep.int(as.integer(board_id), nrow(rows)),
    report_type = as.character(rows$report_type),
    report_id = as.integer(rows$report_id),
    tier_id = as.integer(rows$tier_id),
    rank_order = as.integer(rows$rank_order),
    stringsAsFactors = FALSE
  )
}

save_board_rankings <- function(user_id, board_id, placements) {
  tryCatch(
    {
      with_db(function(conn) {
        payload <- prepare_board_rankings_payload(user_id, board_id, placements)

        DBI::dbWithTransaction(conn, {
          db_execute(
            conn,
            "DELETE FROM board_rankings WHERE user_id = ? AND board_id = ?",
            params = list(as.integer(user_id), as.integer(board_id))
          )

          if (nrow(payload) > 0) {
            DBI::dbAppendTable(conn, "board_rankings", payload)
          }

          db_execute(
            conn,
            "
            UPDATE boards
            SET updated_at = CURRENT_TIMESTAMP
            WHERE id = ? AND user_id = ?
            ",
            params = list(as.integer(board_id), as.integer(user_id))
          )
        })
      })

      list(ok = TRUE, msg = "Board saved.")
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not save board:", e$message))
    }
  )
}

clean_board_rankings <- function(user_id, board_id, valid_players) {
  rankings <- get_board_rankings(user_id, board_id)

  if (nrow(rankings) == 0) {
    return(invisible(TRUE))
  }

  if (nrow(valid_players) == 0) {
    save_board_rankings(user_id, board_id, rankings[0, , drop = FALSE])
    return(invisible(TRUE))
  }

  valid_keys <- paste(valid_players$report_type, valid_players$report_id, sep = "::")
  ranking_keys <- paste(rankings$report_type, rankings$report_id, sep = "::")

  keep <- ranking_keys %in% valid_keys
  if (all(keep)) {
    return(invisible(TRUE))
  }

  placements <- rankings[keep, , drop = FALSE]
  save_board_rankings(user_id, board_id, placements)
  invisible(TRUE)
}

# Team/shared workspace overrides
legacy_init_selfscout_db <- init_selfscout_db
legacy_update_hitter_report <- update_hitter_report
legacy_update_pitcher_report <- update_pitcher_report
legacy_delete_hitter_report <- delete_hitter_report
legacy_delete_pitcher_report <- delete_pitcher_report
legacy_get_user_boards <- get_user_boards
legacy_create_scouting_board <- create_scouting_board
legacy_rename_scouting_board <- rename_scouting_board
legacy_ensure_default_board <- ensure_default_board
legacy_get_board_tiers <- get_board_tiers
legacy_ensure_default_board_tiers <- ensure_default_board_tiers
legacy_add_board_tier <- add_board_tier
legacy_rename_board_tier <- rename_board_tier
legacy_delete_board_tier <- delete_board_tier
legacy_update_board_tier_order <- update_board_tier_order
legacy_get_board_rankings <- get_board_rankings
legacy_save_board_rankings <- save_board_rankings
legacy_clean_board_rankings <- clean_board_rankings
legacy_get_report_videos <- get_report_videos
legacy_add_report_video <- add_report_video
legacy_rename_report_video_title <- rename_report_video_title
legacy_delete_report_video_item <- delete_report_video_item
legacy_delete_report_video_library_for_report <- delete_report_video_library_for_report

normalize_team_scope <- function(team_id) {
  out <- suppressWarnings(as.integer(team_id))
  if (length(out) == 0 || is.na(out) || out <= 0) {
    return(NA_integer_)
  }

  out
}

empty_reports_df <- function() {
  data.frame(stringsAsFactors = FALSE)
}

empty_teams_df <- function() {
  data.frame(
    id = integer(0),
    team_name = character(0),
    join_code = character(0),
    owner_user_id = integer(0),
    report_mode = character(0),
    role = character(0),
    joined_at = character(0),
    created_at = character(0),
    updated_at = character(0),
    member_count = integer(0),
    stringsAsFactors = FALSE
  )
}

empty_team_members_df <- function() {
  data.frame(
    user_id = integer(0),
    username = character(0),
    role = character(0),
    joined_at = character(0),
    stringsAsFactors = FALSE
  )
}

user_in_team <- function(conn, user_id, team_id) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(FALSE)
  }

  row <- db_get_query(
    conn,
    "
    SELECT 1 AS ok
    FROM team_members
    WHERE user_id = ? AND team_id = ?
      AND COALESCE(is_locked, 0) = 0
    LIMIT 1
    ",
    params = list(as.integer(user_id), as.integer(team_id))
  )

  nrow(row) == 1
}

generate_team_join_code <- function(conn, code_length = 8L) {
  alphabet <- c(LETTERS, as.character(2:9))
  code_length <- max(6L, as.integer(code_length))

  for (i in seq_len(200L)) {
    code <- paste(sample(alphabet, size = code_length, replace = TRUE), collapse = "")
    exists <- db_get_query(
      conn,
      "SELECT 1 AS ok FROM teams WHERE join_code = ? LIMIT 1",
      params = list(code)
    )
    if (nrow(exists) == 0) {
      return(code)
    }
  }

  NA_character_
}

resolve_report_scope <- function(conn, table_name, report_id, user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  report_id <- as.integer(report_id)
  user_id <- as.integer(user_id)

  if (is.na(team_id)) {
    row <- db_get_query(
      conn,
      sprintf(
        "
        SELECT id, user_id, team_id
        FROM %s
        WHERE id = ? AND user_id = ? AND team_id IS NULL
        ",
        table_name
      ),
      params = list(report_id, user_id)
    )
    if (nrow(row) != 1) {
      return(NULL)
    }
    return(row)
  }

  if (!user_in_team(conn, user_id, team_id)) {
    return(NULL)
  }

  row <- db_get_query(
    conn,
    sprintf(
      "
      SELECT id, user_id, team_id
      FROM %s
      WHERE id = ? AND team_id = ?
      ",
      table_name
    ),
    params = list(report_id, team_id)
  )

  if (nrow(row) != 1) {
    return(NULL)
  }

  row
}

resolve_board_scope <- function(conn, board_id, user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  board_id <- as.integer(board_id)
  user_id <- as.integer(user_id)

  if (is.na(team_id)) {
    row <- db_get_query(
      conn,
      "
      SELECT id, user_id, team_id
      FROM boards
      WHERE id = ? AND user_id = ? AND team_id IS NULL
      ",
      params = list(board_id, user_id)
    )
    if (nrow(row) != 1) {
      return(NULL)
    }
    return(row)
  }

  if (!user_in_team(conn, user_id, team_id)) {
    return(NULL)
  }

  row <- db_get_query(
    conn,
    "
    SELECT id, user_id, team_id
    FROM boards
    WHERE id = ? AND team_id = ?
    ",
    params = list(board_id, team_id)
  )
  if (nrow(row) != 1) {
    return(NULL)
  }

  row
}

init_selfscout_db_postgres <- function() {
  with_db(function(conn) {
    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS selfscout_meta (
        meta_key TEXT PRIMARY KEY,
        meta_value TEXT NOT NULL,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    skip_schema_bootstrap <- FALSE
    force_bootstrap <- identical(trimws(Sys.getenv("SELFSCOUT_FORCE_SCHEMA_BOOTSTRAP", "0")), "1")

    ensure_pg_game_entry_schema <- function() {
      db_execute(
        conn,
        "
        CREATE TABLE IF NOT EXISTS pitcher_game_sessions (
          id BIGSERIAL PRIMARY KEY,
          user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
          team_id BIGINT REFERENCES teams(id) ON DELETE SET NULL,
          pitcher_report_id BIGINT NOT NULL REFERENCES pitcher_reports(id) ON DELETE CASCADE,
          game_date TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
          opponent TEXT,
          status TEXT NOT NULL DEFAULT 'active',
          batter_side TEXT NOT NULL DEFAULT 'R',
          current_ab INTEGER NOT NULL DEFAULT 1,
          current_balls INTEGER NOT NULL DEFAULT 0,
          current_strikes INTEGER NOT NULL DEFAULT 0,
          current_pitch_number INTEGER NOT NULL DEFAULT 0,
          created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
          updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
        )
        "
      )

      db_execute(
        conn,
        "
        CREATE TABLE IF NOT EXISTS pitcher_game_pitches (
          id BIGSERIAL PRIMARY KEY,
          session_id BIGINT NOT NULL REFERENCES pitcher_game_sessions(id) ON DELETE CASCADE,
          user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
          team_id BIGINT REFERENCES teams(id) ON DELETE SET NULL,
          pitcher_report_id BIGINT NOT NULL REFERENCES pitcher_reports(id) ON DELETE CASCADE,
          pitch_number INTEGER NOT NULL,
          ab_number INTEGER NOT NULL,
          pitch_in_ab INTEGER NOT NULL,
          inning INTEGER NOT NULL DEFAULT 1,
          batter_side TEXT NOT NULL,
          zone_x DOUBLE PRECISION NOT NULL,
          zone_y DOUBLE PRECISION NOT NULL,
          pitch_type TEXT NOT NULL,
          pitch_call TEXT NOT NULL,
          batted_ball_result TEXT,
          batted_ball_type TEXT,
          velocity DOUBLE PRECISION,
          spot_grade TEXT NOT NULL,
          shape_grade TEXT,
          balls_before INTEGER NOT NULL,
          strikes_before INTEGER NOT NULL,
          balls_after INTEGER NOT NULL,
          strikes_after INTEGER NOT NULL,
          ab_end_reason TEXT,
          created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
          updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
        )
        "
      )

      db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_pitcher_game_sessions_user_report ON pitcher_game_sessions(user_id, pitcher_report_id, status, updated_at, id)")
      db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_pitcher_game_sessions_team_report ON pitcher_game_sessions(team_id, pitcher_report_id, status, updated_at, id)")
      db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_pitcher_game_pitches_session_pitch ON pitcher_game_pitches(session_id, pitch_number, id)")
      db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_pitcher_game_pitches_team_report ON pitcher_game_pitches(team_id, pitcher_report_id, pitch_number, id)")
      db_execute(conn, "ALTER TABLE pitcher_game_sessions ADD COLUMN IF NOT EXISTS team_id BIGINT")
      db_execute(conn, "ALTER TABLE pitcher_game_pitches ADD COLUMN IF NOT EXISTS team_id BIGINT")
      db_execute(conn, "ALTER TABLE pitcher_game_pitches ADD COLUMN IF NOT EXISTS inning INTEGER")
      db_execute(conn, "ALTER TABLE pitcher_game_pitches ADD COLUMN IF NOT EXISTS batted_ball_type TEXT")
      db_execute(conn, "UPDATE pitcher_game_pitches SET inning = 1 WHERE inning IS NULL")
    }

    if (!isTRUE(force_bootstrap)) {
      current_schema_row <- tryCatch(
        db_get_query(
          conn,
          "SELECT meta_value FROM selfscout_meta WHERE meta_key = 'schema_bootstrap_version' LIMIT 1"
        ),
        error = function(e) data.frame()
      )
      if (is.data.frame(current_schema_row) && nrow(current_schema_row) == 1 && "meta_value" %in% names(current_schema_row)) {
        current_schema_version <- trimws(as.character(current_schema_row$meta_value[[1]]))
        if (identical(current_schema_version, selfscout_pg_schema_bootstrap_version)) {
          skip_schema_bootstrap <- TRUE
        }
      }
    }
    if (isTRUE(skip_schema_bootstrap)) {
      ensure_pg_game_entry_schema()
      return(invisible(TRUE))
    }

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS users (
        id BIGSERIAL PRIMARY KEY,
        username TEXT NOT NULL UNIQUE,
        password_hash TEXT NOT NULL,
        is_locked INTEGER NOT NULL DEFAULT 0,
        lock_reason TEXT,
        locked_at TEXT,
        locked_by_user_id BIGINT,
        recovery_key_hash TEXT,
        recovery_key_updated_at TEXT,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    ensure_pg_game_entry_schema()

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS user_settings (
        user_id BIGINT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
        display_name TEXT,
        role_title TEXT,
        primary_org TEXT,
        profile_photo_url TEXT,
        timezone TEXT NOT NULL DEFAULT 'America/New_York',
        date_format TEXT NOT NULL DEFAULT '%Y-%m-%d',
        landing_screen TEXT NOT NULL DEFAULT 'main',
        default_board_id BIGINT,
        default_level TEXT,
        default_organization TEXT,
        report_mode TEXT NOT NULL DEFAULT '20_80',
        default_report_date_today INTEGER NOT NULL DEFAULT 1,
        compact_mode INTEGER NOT NULL DEFAULT 0,
        notify_new_team_report INTEGER NOT NULL DEFAULT 1,
        notify_board_edits INTEGER NOT NULL DEFAULT 1,
        notify_new_evaluation INTEGER NOT NULL DEFAULT 1,
        mute_notification_types TEXT NOT NULL DEFAULT '',
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS user_activity (
        id BIGSERIAL PRIMARY KEY,
        user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        team_id BIGINT,
        activity_type TEXT NOT NULL,
        activity_detail TEXT,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS user_sessions (
        id BIGSERIAL PRIMARY KEY,
        user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        token_hash TEXT NOT NULL UNIQUE,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        last_used_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        expires_at TEXT NOT NULL,
        revoked_at TEXT
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS teams (
        id BIGSERIAL PRIMARY KEY,
        team_name TEXT NOT NULL,
        join_code TEXT NOT NULL UNIQUE,
        report_mode TEXT NOT NULL DEFAULT '20_80',
        owner_user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS team_members (
        id BIGSERIAL PRIMARY KEY,
        team_id BIGINT NOT NULL REFERENCES teams(id) ON DELETE CASCADE,
        user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        role TEXT NOT NULL DEFAULT 'member',
        is_locked INTEGER NOT NULL DEFAULT 0,
        lock_reason TEXT,
        locked_at TEXT,
        locked_by_user_id BIGINT,
        joined_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        UNIQUE(team_id, user_id)
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS report_evaluations (
        id BIGSERIAL PRIMARY KEY,
        team_id BIGINT NOT NULL REFERENCES teams(id) ON DELETE CASCADE,
        report_type TEXT NOT NULL,
        report_id BIGINT NOT NULL,
        evaluator_user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        letter_grade TEXT NOT NULL,
        evaluation_summary TEXT NOT NULL,
        recommendation TEXT,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS hitter_reports (
        id BIGSERIAL PRIMARY KEY,
        user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        team_id BIGINT REFERENCES teams(id) ON DELETE SET NULL,
        player_name TEXT NOT NULL,
        organization TEXT,
        level TEXT,
        position TEXT,
        bats TEXT,
        throws TEXT,
        height TEXT,
        weight INTEGER,
        age INTEGER,
        hometown TEXT,
        state TEXT,
        country TEXT,
        report_date TEXT NOT NULL,
        overall_future_value INTEGER,
        overall_future_value_comment TEXT,
        hit_grade INTEGER,
        bat_comment TEXT,
        power_grade INTEGER,
        power_comment TEXT,
        run_grade INTEGER,
        run_comment TEXT,
        field_grade INTEGER,
        field_comment TEXT,
        arm_grade INTEGER,
        arm_comment TEXT,
        video_path TEXT,
        video_filename TEXT,
        notes TEXT,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS pitcher_reports (
        id BIGSERIAL PRIMARY KEY,
        user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        team_id BIGINT REFERENCES teams(id) ON DELETE SET NULL,
        player_name TEXT NOT NULL,
        organization TEXT,
        level TEXT,
        pitcher_role TEXT,
        throws TEXT,
        height TEXT,
        weight INTEGER,
        age INTEGER,
        hometown TEXT,
        state TEXT,
        country TEXT,
        report_date TEXT NOT NULL,
        overall_future_value INTEGER,
        overall_future_value_comment TEXT,
        fastball_grade INTEGER,
        fastball_comment TEXT,
        breaking_ball_grade INTEGER,
        breaking_ball_comment TEXT,
        offspeed_grade INTEGER,
        offspeed_comment TEXT,
        command_grade INTEGER,
        command_comment TEXT,
        control_grade INTEGER,
        control_comment TEXT,
        custom_pitch_grades_json TEXT,
        video_path TEXT,
        video_filename TEXT,
        notes TEXT,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS boards (
        id BIGSERIAL PRIMARY KEY,
        user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        team_id BIGINT REFERENCES teams(id) ON DELETE SET NULL,
        board_name TEXT NOT NULL,
        board_order INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS board_tiers (
        id BIGSERIAL PRIMARY KEY,
        user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        board_id BIGINT NOT NULL REFERENCES boards(id) ON DELETE CASCADE,
        tier_name TEXT NOT NULL,
        tier_order INTEGER NOT NULL,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS board_rankings (
        id BIGSERIAL PRIMARY KEY,
        user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        board_id BIGINT NOT NULL REFERENCES boards(id) ON DELETE CASCADE,
        report_type TEXT NOT NULL,
        report_id BIGINT NOT NULL,
        tier_id BIGINT NOT NULL REFERENCES board_tiers(id) ON DELETE CASCADE,
        rank_order INTEGER NOT NULL,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS report_videos (
        id BIGSERIAL PRIMARY KEY,
        user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        team_id BIGINT REFERENCES teams(id) ON DELETE SET NULL,
        report_type TEXT NOT NULL,
        report_id BIGINT NOT NULL,
        video_path TEXT NOT NULL,
        video_title TEXT NOT NULL,
        original_filename TEXT,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS location_cache (
        location_query TEXT PRIMARY KEY,
        lat DOUBLE PRECISION,
        lon DOUBLE PRECISION,
        display_name TEXT,
        status TEXT NOT NULL DEFAULT 'ok',
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS roster_boards (
        id BIGSERIAL PRIMARY KEY,
        user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        team_id BIGINT REFERENCES teams(id) ON DELETE CASCADE,
        roster_name TEXT NOT NULL,
        roster_order INTEGER NOT NULL DEFAULT 1,
        roster_limit_total INTEGER NOT NULL DEFAULT 26,
        roster_limit_pitchers INTEGER NOT NULL DEFAULT 14,
        layout_json TEXT,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS roster_placeholder_players (
        id BIGSERIAL PRIMARY KEY,
        user_id BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
        team_id BIGINT REFERENCES teams(id) ON DELETE SET NULL,
        roster_board_id BIGINT NOT NULL REFERENCES roster_boards(id) ON DELETE CASCADE,
        player_name TEXT NOT NULL,
        position TEXT,
        organization TEXT,
        level TEXT,
        pitcher_role TEXT,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    table_has_column <- function(table_name, column_name) {
      if (!DBI::dbExistsTable(conn, table_name)) {
        return(FALSE)
      }
      column_name %in% DBI::dbListFields(conn, table_name)
    }

    if (!table_has_column("users", "recovery_key_hash")) {
      db_execute(conn, "ALTER TABLE users ADD COLUMN recovery_key_hash TEXT")
    }
    if (!table_has_column("users", "recovery_key_updated_at")) {
      db_execute(conn, "ALTER TABLE users ADD COLUMN recovery_key_updated_at TEXT")
    }
    if (!table_has_column("users", "is_locked")) {
      db_execute(conn, "ALTER TABLE users ADD COLUMN is_locked INTEGER")
    }
    if (!table_has_column("users", "lock_reason")) {
      db_execute(conn, "ALTER TABLE users ADD COLUMN lock_reason TEXT")
    }
    if (!table_has_column("users", "locked_at")) {
      db_execute(conn, "ALTER TABLE users ADD COLUMN locked_at TEXT")
    }
    if (!table_has_column("users", "locked_by_user_id")) {
      db_execute(conn, "ALTER TABLE users ADD COLUMN locked_by_user_id BIGINT")
    }
    if (!table_has_column("user_settings", "report_mode")) {
      db_execute(conn, "ALTER TABLE user_settings ADD COLUMN report_mode TEXT")
    }
    if (table_has_column("user_settings", "report_mode")) {
      db_execute(conn, "UPDATE user_settings SET report_mode = '20_80' WHERE report_mode IS NULL OR TRIM(report_mode) = ''")
    }
    if (!table_has_column("teams", "report_mode")) {
      db_execute(conn, "ALTER TABLE teams ADD COLUMN report_mode TEXT")
    }
    if (table_has_column("teams", "report_mode")) {
      db_execute(conn, "UPDATE teams SET report_mode = '20_80' WHERE report_mode IS NULL OR TRIM(report_mode) = ''")
    }
    db_execute(conn, "UPDATE users SET is_locked = 0 WHERE is_locked IS NULL")
    ensure_case_insensitive_username_uniqueness(conn)

    if (!table_has_column("boards", "board_order")) {
      db_execute(conn, "ALTER TABLE boards ADD COLUMN board_order INTEGER")
      db_execute(conn, "UPDATE boards SET board_order = id WHERE board_order IS NULL")
    }
    if (!table_has_column("boards", "team_id")) {
      db_execute(conn, "ALTER TABLE boards ADD COLUMN team_id BIGINT")
    }

    if (!table_has_column("board_tiers", "board_id")) {
      db_execute(conn, "ALTER TABLE board_tiers ADD COLUMN board_id BIGINT")
    }
    if (!table_has_column("board_rankings", "board_id")) {
      db_execute(conn, "ALTER TABLE board_rankings ADD COLUMN board_id BIGINT")
    }
    if (!table_has_column("roster_boards", "team_id")) {
      db_execute(conn, "ALTER TABLE roster_boards ADD COLUMN team_id BIGINT")
    }
    if (!table_has_column("roster_boards", "roster_order")) {
      db_execute(conn, "ALTER TABLE roster_boards ADD COLUMN roster_order INTEGER")
    }
    if (!table_has_column("roster_boards", "roster_limit_total")) {
      db_execute(conn, "ALTER TABLE roster_boards ADD COLUMN roster_limit_total INTEGER")
    }
    if (!table_has_column("roster_boards", "roster_limit_pitchers")) {
      db_execute(conn, "ALTER TABLE roster_boards ADD COLUMN roster_limit_pitchers INTEGER")
    }
    if (!table_has_column("roster_boards", "layout_json")) {
      db_execute(conn, "ALTER TABLE roster_boards ADD COLUMN layout_json TEXT")
    }
    if (!table_has_column("roster_placeholder_players", "team_id")) {
      db_execute(conn, "ALTER TABLE roster_placeholder_players ADD COLUMN team_id BIGINT")
    }

    if (!table_has_column("hitter_reports", "team_id")) {
      db_execute(conn, "ALTER TABLE hitter_reports ADD COLUMN team_id BIGINT")
    }
    if (!table_has_column("team_members", "is_locked")) {
      db_execute(conn, "ALTER TABLE team_members ADD COLUMN is_locked INTEGER")
    }
    if (!table_has_column("team_members", "lock_reason")) {
      db_execute(conn, "ALTER TABLE team_members ADD COLUMN lock_reason TEXT")
    }
    if (!table_has_column("team_members", "locked_at")) {
      db_execute(conn, "ALTER TABLE team_members ADD COLUMN locked_at TEXT")
    }
    if (!table_has_column("team_members", "locked_by_user_id")) {
      db_execute(conn, "ALTER TABLE team_members ADD COLUMN locked_by_user_id BIGINT")
    }
    db_execute(conn, "UPDATE team_members SET is_locked = 0 WHERE is_locked IS NULL")
    if (!table_has_column("pitcher_reports", "team_id")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN team_id BIGINT")
    }
    if (!table_has_column("report_videos", "team_id")) {
      db_execute(conn, "ALTER TABLE report_videos ADD COLUMN team_id BIGINT")
    }
    if (!table_has_column("pitcher_game_sessions", "team_id")) {
      db_execute(conn, "ALTER TABLE pitcher_game_sessions ADD COLUMN team_id BIGINT")
    }
    if (!table_has_column("pitcher_game_pitches", "team_id")) {
      db_execute(conn, "ALTER TABLE pitcher_game_pitches ADD COLUMN team_id BIGINT")
    }
    if (!table_has_column("pitcher_game_pitches", "inning")) {
      db_execute(conn, "ALTER TABLE pitcher_game_pitches ADD COLUMN inning INTEGER")
    }
    if (!table_has_column("pitcher_game_pitches", "batted_ball_type")) {
      db_execute(conn, "ALTER TABLE pitcher_game_pitches ADD COLUMN batted_ball_type TEXT")
    }
    db_execute(conn, "UPDATE pitcher_game_pitches SET inning = 1 WHERE inning IS NULL")
    if (!table_has_column("hitter_reports", "created_at")) {
      db_execute(conn, "ALTER TABLE hitter_reports ADD COLUMN created_at TEXT")
    }
    if (!table_has_column("pitcher_reports", "created_at")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN created_at TEXT")
    }
    if (!table_has_column("pitcher_reports", "custom_pitch_grades_json")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN custom_pitch_grades_json TEXT")
    }

    db_execute(
      conn,
      "UPDATE hitter_reports SET created_at = COALESCE(NULLIF(created_at, ''), CAST(updated_at AS TEXT), CAST(CURRENT_TIMESTAMP AS TEXT))"
    )
    db_execute(
      conn,
      "UPDATE pitcher_reports SET created_at = COALESCE(NULLIF(created_at, ''), CAST(updated_at AS TEXT), CAST(CURRENT_TIMESTAMP AS TEXT))"
    )

    db_execute(
      conn,
      "
      INSERT INTO report_videos (user_id, team_id, report_type, report_id, video_path, video_title, original_filename, created_at, updated_at)
      SELECT
        hr.user_id,
        hr.team_id,
        'hitter',
        hr.id,
        hr.video_path,
        CASE
          WHEN hr.video_filename IS NOT NULL AND TRIM(hr.video_filename) <> '' THEN TRIM(hr.video_filename)
          ELSE 'Imported Video'
        END,
        hr.video_filename,
        CURRENT_TIMESTAMP,
        CURRENT_TIMESTAMP
      FROM hitter_reports hr
      WHERE hr.video_path IS NOT NULL
        AND TRIM(hr.video_path) <> ''
        AND NOT EXISTS (
          SELECT 1
          FROM report_videos rv
          WHERE rv.report_type = 'hitter'
            AND rv.report_id = hr.id
            AND rv.video_path = hr.video_path
            AND (
              (rv.team_id IS NULL AND hr.team_id IS NULL AND rv.user_id = hr.user_id)
              OR (rv.team_id = hr.team_id)
            )
        )
      "
    )

    db_execute(
      conn,
      "
      INSERT INTO report_videos (user_id, team_id, report_type, report_id, video_path, video_title, original_filename, created_at, updated_at)
      SELECT
        pr.user_id,
        pr.team_id,
        'pitcher',
        pr.id,
        pr.video_path,
        CASE
          WHEN pr.video_filename IS NOT NULL AND TRIM(pr.video_filename) <> '' THEN TRIM(pr.video_filename)
          ELSE 'Imported Video'
        END,
        pr.video_filename,
        CURRENT_TIMESTAMP,
        CURRENT_TIMESTAMP
      FROM pitcher_reports pr
      WHERE pr.video_path IS NOT NULL
        AND TRIM(pr.video_path) <> ''
        AND NOT EXISTS (
          SELECT 1
          FROM report_videos rv
          WHERE rv.report_type = 'pitcher'
            AND rv.report_id = pr.id
            AND rv.video_path = pr.video_path
            AND (
              (rv.team_id IS NULL AND pr.team_id IS NULL AND rv.user_id = pr.user_id)
              OR (rv.team_id = pr.team_id)
            )
        )
      "
    )

    db_execute(
      conn,
      "
      INSERT INTO boards (user_id, team_id, board_name, board_order, updated_at)
      SELECT u.id, NULL, 'Board 1', 1, CURRENT_TIMESTAMP
      FROM users u
      LEFT JOIN boards b ON b.user_id = u.id AND b.team_id IS NULL
      WHERE b.id IS NULL
      "
    )

    db_execute(
      conn,
      "
      INSERT INTO roster_boards (user_id, team_id, roster_name, roster_order, roster_limit_total, roster_limit_pitchers, layout_json, updated_at)
      SELECT u.id, NULL, 'Roster 1', 1, 26, 14, NULL, CURRENT_TIMESTAMP
      FROM users u
      LEFT JOIN roster_boards rb ON rb.user_id = u.id AND rb.team_id IS NULL
      WHERE rb.id IS NULL
      "
    )

    db_execute(conn, "UPDATE roster_boards SET roster_order = id WHERE roster_order IS NULL")
    db_execute(conn, "UPDATE roster_boards SET roster_limit_total = 26 WHERE roster_limit_total IS NULL OR roster_limit_total < 1")
    db_execute(conn, "UPDATE roster_boards SET roster_limit_pitchers = 14 WHERE roster_limit_pitchers IS NULL OR roster_limit_pitchers < 0")
    db_execute(conn, "UPDATE roster_boards SET roster_limit_pitchers = roster_limit_total WHERE roster_limit_pitchers > roster_limit_total")

    db_execute(
      conn,
      "
      UPDATE board_tiers
      SET board_id = (
        SELECT b.id
        FROM boards b
        WHERE b.user_id = board_tiers.user_id
          AND b.team_id IS NULL
        ORDER BY b.board_order ASC, b.id ASC
        LIMIT 1
      )
      WHERE board_id IS NULL
      "
    )

    db_execute(
      conn,
      "
      UPDATE board_rankings
      SET board_id = (
        SELECT b.id
        FROM boards b
        WHERE b.user_id = board_rankings.user_id
          AND b.team_id IS NULL
        ORDER BY b.board_order ASC, b.id ASC
        LIMIT 1
      )
      WHERE board_id IS NULL
      "
    )

    db_execute(conn, "CREATE UNIQUE INDEX IF NOT EXISTS idx_teams_join_code ON teams(join_code)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_team_members_user_team ON team_members(user_id, team_id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_team_members_team_user ON team_members(team_id, user_id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_team_members_user_locked ON team_members(user_id, is_locked, team_id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_user_settings_landing ON user_settings(landing_screen, updated_at)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_user_activity_user_created ON user_activity(user_id, created_at, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_user_sessions_user_expiry ON user_sessions(user_id, revoked_at, expires_at)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_user_sessions_token_hash ON user_sessions(token_hash)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_boards_user_order ON boards(user_id, board_order, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_boards_team_order ON boards(team_id, board_order, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_roster_boards_user_order ON roster_boards(user_id, roster_order, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_roster_boards_team_order ON roster_boards(team_id, roster_order, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_roster_placeholder_players_board_name ON roster_placeholder_players(roster_board_id, player_name, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_board_tiers_user_board_order ON board_tiers(user_id, board_id, tier_order, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_board_rankings_user_board_tier_order ON board_rankings(user_id, board_id, tier_id, rank_order, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_report_videos_user_report ON report_videos(user_id, report_type, report_id, updated_at, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_report_videos_team_report ON report_videos(team_id, report_type, report_id, updated_at, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_pitcher_game_sessions_user_report ON pitcher_game_sessions(user_id, pitcher_report_id, status, updated_at, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_pitcher_game_sessions_team_report ON pitcher_game_sessions(team_id, pitcher_report_id, status, updated_at, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_pitcher_game_pitches_session_pitch ON pitcher_game_pitches(session_id, pitch_number, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_pitcher_game_pitches_team_report ON pitcher_game_pitches(team_id, pitcher_report_id, pitch_number, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_report_evaluations_team_report_created ON report_evaluations(team_id, report_type, report_id, created_at, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_report_evaluations_user_team_created ON report_evaluations(evaluator_user_id, team_id, created_at)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_location_cache_status_updated ON location_cache(status, updated_at)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_hitter_reports_user_dates ON hitter_reports(user_id, report_date, updated_at, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_pitcher_reports_user_dates ON pitcher_reports(user_id, report_date, updated_at, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_hitter_reports_user_player ON hitter_reports(user_id, player_name, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_pitcher_reports_user_player ON pitcher_reports(user_id, player_name, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_hitter_reports_team_dates ON hitter_reports(team_id, report_date, updated_at, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_pitcher_reports_team_dates ON pitcher_reports(team_id, report_date, updated_at, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_hitter_reports_team_filters ON hitter_reports(team_id, organization, level, position, report_date, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_pitcher_reports_team_filters ON pitcher_reports(team_id, organization, level, pitcher_role, report_date, id)")
    db_execute(
      conn,
      "
      INSERT INTO selfscout_meta (meta_key, meta_value, updated_at)
      VALUES ('schema_bootstrap_version', ?, CURRENT_TIMESTAMP)
      ON CONFLICT (meta_key) DO UPDATE
      SET meta_value = EXCLUDED.meta_value,
          updated_at = EXCLUDED.updated_at
      ",
      params = list(selfscout_pg_schema_bootstrap_version)
    )
  })

  invisible(TRUE)
}

init_selfscout_db <- function() {
  if (is_postgres_backend()) {
    init_selfscout_db_postgres()
    return(invisible(TRUE))
  }

  legacy_init_selfscout_db()

  with_db(function(conn) {
    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS teams (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        team_name TEXT NOT NULL,
        join_code TEXT NOT NULL UNIQUE,
        report_mode TEXT NOT NULL DEFAULT '20_80',
        owner_user_id INTEGER NOT NULL,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        FOREIGN KEY (owner_user_id) REFERENCES users(id) ON DELETE CASCADE
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS team_members (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        team_id INTEGER NOT NULL,
        user_id INTEGER NOT NULL,
        role TEXT NOT NULL DEFAULT 'member',
        is_locked INTEGER NOT NULL DEFAULT 0,
        lock_reason TEXT,
        locked_at TEXT,
        locked_by_user_id INTEGER,
        joined_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        UNIQUE(team_id, user_id),
        FOREIGN KEY (team_id) REFERENCES teams(id) ON DELETE CASCADE,
        FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS pitcher_game_sessions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL,
        team_id INTEGER,
        pitcher_report_id INTEGER NOT NULL,
        game_date TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        opponent TEXT,
        status TEXT NOT NULL DEFAULT 'active',
        batter_side TEXT NOT NULL DEFAULT 'R',
        current_ab INTEGER NOT NULL DEFAULT 1,
        current_balls INTEGER NOT NULL DEFAULT 0,
        current_strikes INTEGER NOT NULL DEFAULT 0,
        current_pitch_number INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    db_execute(
      conn,
      "
      CREATE TABLE IF NOT EXISTS pitcher_game_pitches (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        session_id INTEGER NOT NULL,
        user_id INTEGER NOT NULL,
        team_id INTEGER,
        pitcher_report_id INTEGER NOT NULL,
        pitch_number INTEGER NOT NULL,
        ab_number INTEGER NOT NULL,
        pitch_in_ab INTEGER NOT NULL,
        inning INTEGER NOT NULL DEFAULT 1,
        batter_side TEXT NOT NULL,
        zone_x REAL NOT NULL,
        zone_y REAL NOT NULL,
        pitch_type TEXT NOT NULL,
        pitch_call TEXT NOT NULL,
        batted_ball_result TEXT,
        batted_ball_type TEXT,
        velocity REAL,
        spot_grade TEXT NOT NULL,
        shape_grade TEXT,
        balls_before INTEGER NOT NULL,
        strikes_before INTEGER NOT NULL,
        balls_after INTEGER NOT NULL,
        strikes_after INTEGER NOT NULL,
        ab_end_reason TEXT,
        created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
      )
      "
    )

    table_has_column <- function(table_name, column_name) {
      if (!DBI::dbExistsTable(conn, table_name)) {
        return(FALSE)
      }
      column_name %in% DBI::dbListFields(conn, table_name)
    }

    if (!table_has_column("hitter_reports", "team_id")) {
      db_execute(conn, "ALTER TABLE hitter_reports ADD COLUMN team_id INTEGER")
    }
    if (!table_has_column("user_settings", "report_mode")) {
      db_execute(conn, "ALTER TABLE user_settings ADD COLUMN report_mode TEXT")
    }
    if (table_has_column("user_settings", "report_mode")) {
      db_execute(conn, "UPDATE user_settings SET report_mode = '20_80' WHERE report_mode IS NULL OR TRIM(report_mode) = ''")
    }
    if (!table_has_column("teams", "report_mode")) {
      db_execute(conn, "ALTER TABLE teams ADD COLUMN report_mode TEXT")
    }
    if (table_has_column("teams", "report_mode")) {
      db_execute(conn, "UPDATE teams SET report_mode = '20_80' WHERE report_mode IS NULL OR TRIM(report_mode) = ''")
    }
    if (!table_has_column("team_members", "is_locked")) {
      db_execute(conn, "ALTER TABLE team_members ADD COLUMN is_locked INTEGER")
    }
    if (!table_has_column("team_members", "lock_reason")) {
      db_execute(conn, "ALTER TABLE team_members ADD COLUMN lock_reason TEXT")
    }
    if (!table_has_column("team_members", "locked_at")) {
      db_execute(conn, "ALTER TABLE team_members ADD COLUMN locked_at TEXT")
    }
    if (!table_has_column("team_members", "locked_by_user_id")) {
      db_execute(conn, "ALTER TABLE team_members ADD COLUMN locked_by_user_id INTEGER")
    }
    db_execute(conn, "UPDATE team_members SET is_locked = 0 WHERE is_locked IS NULL")
    if (!table_has_column("pitcher_reports", "team_id")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN team_id INTEGER")
    }
    if (!table_has_column("boards", "team_id")) {
      db_execute(conn, "ALTER TABLE boards ADD COLUMN team_id INTEGER")
    }
    if (!table_has_column("roster_boards", "team_id")) {
      db_execute(conn, "ALTER TABLE roster_boards ADD COLUMN team_id INTEGER")
    }
    if (!table_has_column("roster_boards", "roster_order")) {
      db_execute(conn, "ALTER TABLE roster_boards ADD COLUMN roster_order INTEGER")
    }
    if (!table_has_column("roster_boards", "roster_limit_total")) {
      db_execute(conn, "ALTER TABLE roster_boards ADD COLUMN roster_limit_total INTEGER")
    }
    if (!table_has_column("roster_boards", "roster_limit_pitchers")) {
      db_execute(conn, "ALTER TABLE roster_boards ADD COLUMN roster_limit_pitchers INTEGER")
    }
    if (!table_has_column("roster_boards", "layout_json")) {
      db_execute(conn, "ALTER TABLE roster_boards ADD COLUMN layout_json TEXT")
    }
    if (!table_has_column("roster_placeholder_players", "team_id")) {
      db_execute(conn, "ALTER TABLE roster_placeholder_players ADD COLUMN team_id INTEGER")
    }
    if (!table_has_column("report_videos", "team_id")) {
      db_execute(conn, "ALTER TABLE report_videos ADD COLUMN team_id INTEGER")
    }
    if (!table_has_column("pitcher_game_sessions", "team_id")) {
      db_execute(conn, "ALTER TABLE pitcher_game_sessions ADD COLUMN team_id INTEGER")
    }
    if (!table_has_column("pitcher_game_pitches", "team_id")) {
      db_execute(conn, "ALTER TABLE pitcher_game_pitches ADD COLUMN team_id INTEGER")
    }
    if (!table_has_column("pitcher_game_pitches", "inning")) {
      db_execute(conn, "ALTER TABLE pitcher_game_pitches ADD COLUMN inning INTEGER")
    }
    if (!table_has_column("pitcher_game_pitches", "batted_ball_type")) {
      db_execute(conn, "ALTER TABLE pitcher_game_pitches ADD COLUMN batted_ball_type TEXT")
    }
    db_execute(conn, "UPDATE pitcher_game_pitches SET inning = 1 WHERE inning IS NULL")
    if (!table_has_column("hitter_reports", "created_at")) {
      db_execute(conn, "ALTER TABLE hitter_reports ADD COLUMN created_at TEXT")
    }
    if (!table_has_column("pitcher_reports", "created_at")) {
      db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN created_at TEXT")
    }

    db_execute(
      conn,
      "UPDATE hitter_reports SET created_at = COALESCE(NULLIF(created_at, ''), CAST(updated_at AS TEXT), CAST(CURRENT_TIMESTAMP AS TEXT))"
    )
    db_execute(
      conn,
      "UPDATE pitcher_reports SET created_at = COALESCE(NULLIF(created_at, ''), CAST(updated_at AS TEXT), CAST(CURRENT_TIMESTAMP AS TEXT))"
    )

    db_execute(
      conn,
      "
      INSERT INTO report_videos (user_id, team_id, report_type, report_id, video_path, video_title, original_filename, created_at, updated_at)
      SELECT
        hr.user_id,
        hr.team_id,
        'hitter',
        hr.id,
        hr.video_path,
        CASE
          WHEN hr.video_filename IS NOT NULL AND TRIM(hr.video_filename) <> '' THEN TRIM(hr.video_filename)
          ELSE 'Imported Video'
        END,
        hr.video_filename,
        CURRENT_TIMESTAMP,
        CURRENT_TIMESTAMP
      FROM hitter_reports hr
      WHERE hr.video_path IS NOT NULL
        AND TRIM(hr.video_path) <> ''
        AND NOT EXISTS (
          SELECT 1
          FROM report_videos rv
          WHERE rv.report_type = 'hitter'
            AND rv.report_id = hr.id
            AND rv.video_path = hr.video_path
            AND (
              (rv.team_id IS NULL AND hr.team_id IS NULL AND rv.user_id = hr.user_id)
              OR (rv.team_id = hr.team_id)
            )
        )
      "
    )

    db_execute(
      conn,
      "
      INSERT INTO report_videos (user_id, team_id, report_type, report_id, video_path, video_title, original_filename, created_at, updated_at)
      SELECT
        pr.user_id,
        pr.team_id,
        'pitcher',
        pr.id,
        pr.video_path,
        CASE
          WHEN pr.video_filename IS NOT NULL AND TRIM(pr.video_filename) <> '' THEN TRIM(pr.video_filename)
          ELSE 'Imported Video'
        END,
        pr.video_filename,
        CURRENT_TIMESTAMP,
        CURRENT_TIMESTAMP
      FROM pitcher_reports pr
      WHERE pr.video_path IS NOT NULL
        AND TRIM(pr.video_path) <> ''
        AND NOT EXISTS (
          SELECT 1
          FROM report_videos rv
          WHERE rv.report_type = 'pitcher'
            AND rv.report_id = pr.id
            AND rv.video_path = pr.video_path
            AND (
              (rv.team_id IS NULL AND pr.team_id IS NULL AND rv.user_id = pr.user_id)
              OR (rv.team_id = pr.team_id)
            )
        )
      "
    )

    db_execute(
      conn,
      "
      INSERT INTO roster_boards (user_id, team_id, roster_name, roster_order, roster_limit_total, roster_limit_pitchers, layout_json, updated_at)
      SELECT u.id, NULL, 'Roster 1', 1, 26, 14, NULL, CURRENT_TIMESTAMP
      FROM users u
      LEFT JOIN roster_boards rb ON rb.user_id = u.id AND rb.team_id IS NULL
      WHERE rb.id IS NULL
      "
    )

    db_execute(conn, "UPDATE roster_boards SET roster_order = id WHERE roster_order IS NULL")
    db_execute(conn, "UPDATE roster_boards SET roster_limit_total = 26 WHERE roster_limit_total IS NULL OR roster_limit_total < 1")
    db_execute(conn, "UPDATE roster_boards SET roster_limit_pitchers = 14 WHERE roster_limit_pitchers IS NULL OR roster_limit_pitchers < 0")
    db_execute(conn, "UPDATE roster_boards SET roster_limit_pitchers = roster_limit_total WHERE roster_limit_pitchers > roster_limit_total")

    db_execute(conn, "CREATE UNIQUE INDEX IF NOT EXISTS idx_teams_join_code ON teams(join_code)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_team_members_user_team ON team_members(user_id, team_id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_team_members_team_user ON team_members(team_id, user_id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_team_members_user_locked ON team_members(user_id, is_locked, team_id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_user_settings_landing ON user_settings(landing_screen, updated_at)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_user_activity_user_created ON user_activity(user_id, created_at, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_hitter_reports_team_dates ON hitter_reports(team_id, report_date, updated_at, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_pitcher_reports_team_dates ON pitcher_reports(team_id, report_date, updated_at, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_hitter_reports_team_filters ON hitter_reports(team_id, organization, level, position, report_date, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_pitcher_reports_team_filters ON pitcher_reports(team_id, organization, level, pitcher_role, report_date, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_boards_team_order ON boards(team_id, board_order, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_roster_boards_user_order ON roster_boards(user_id, roster_order, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_roster_boards_team_order ON roster_boards(team_id, roster_order, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_roster_placeholder_players_board_name ON roster_placeholder_players(roster_board_id, player_name, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_report_videos_team_report ON report_videos(team_id, report_type, report_id, updated_at, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_pitcher_game_sessions_user_report ON pitcher_game_sessions(user_id, pitcher_report_id, status, updated_at, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_pitcher_game_sessions_team_report ON pitcher_game_sessions(team_id, pitcher_report_id, status, updated_at, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_pitcher_game_pitches_session_pitch ON pitcher_game_pitches(session_id, pitch_number, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_pitcher_game_pitches_team_report ON pitcher_game_pitches(team_id, pitcher_report_id, pitch_number, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_report_evaluations_team_report_created ON report_evaluations(team_id, report_type, report_id, created_at, id)")
    db_execute(conn, "CREATE INDEX IF NOT EXISTS idx_report_evaluations_user_team_created ON report_evaluations(evaluator_user_id, team_id, created_at)")
  })

  invisible(TRUE)
}

create_team <- function(user_id, team_name) {
  team_name <- trimws(as.character(team_name))
  if (!nzchar(team_name)) {
    return(list(ok = FALSE, msg = "Team name is required."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        join_code <- generate_team_join_code(conn, code_length = 8L)
        if (!nzchar(join_code)) {
          return(list(ok = FALSE, msg = "Could not generate a join code. Try again."))
        }

        db_execute(
          conn,
          "
          INSERT INTO teams (team_name, join_code, owner_user_id, created_at, updated_at)
          VALUES (?, ?, ?, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
          ",
          params = list(team_name, join_code, as.integer(user_id))
        )

        team_id <- db_last_insert_id(conn)

        db_execute(
          conn,
          if (is_postgres_backend()) {
            "
            INSERT INTO team_members (team_id, user_id, role, joined_at)
            VALUES (?, ?, 'owner', CURRENT_TIMESTAMP)
            ON CONFLICT (team_id, user_id) DO NOTHING
            "
          } else {
            "
            INSERT OR IGNORE INTO team_members (team_id, user_id, role, joined_at)
            VALUES (?, ?, 'owner', CURRENT_TIMESTAMP)
            "
          },
          params = list(as.integer(team_id), as.integer(user_id))
        )

        list(ok = TRUE, msg = "Team created.", team_id = as.integer(team_id), join_code = join_code)
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not create team:", e$message))
    }
  )
}

join_team_by_code <- function(user_id, join_code) {
  join_code <- toupper(trimws(as.character(join_code)))
  if (!nzchar(join_code)) {
    return(list(ok = FALSE, msg = "Join code is required."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        team <- db_get_query(
          conn,
          "
          SELECT id, team_name
          FROM teams
          WHERE join_code = ?
          LIMIT 1
          ",
          params = list(join_code)
        )

        if (nrow(team) != 1) {
          return(list(ok = FALSE, msg = "Join code not found."))
        }

        team_id <- as.integer(team$id[[1]])
        existing <- db_get_query(
          conn,
          "
          SELECT id, COALESCE(is_locked, 0) AS is_locked
          FROM team_members
          WHERE team_id = ? AND user_id = ?
          LIMIT 1
          ",
          params = list(team_id, as.integer(user_id))
        )

        if (nrow(existing) == 1) {
          if (isTRUE(as.integer(existing$is_locked[[1]]) == 1L)) {
            return(list(ok = FALSE, msg = "Your access to this team is locked."))
          }
          return(list(ok = TRUE, msg = "You are already on this team.", team_id = team_id))
        }

        db_execute(
          conn,
          "
          INSERT INTO team_members (team_id, user_id, role, joined_at)
          VALUES (?, ?, 'member', CURRENT_TIMESTAMP)
          ",
          params = list(team_id, as.integer(user_id))
        )

        list(ok = TRUE, msg = paste("Joined team:", as.character(team$team_name[[1]])), team_id = team_id)
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not join team:", e$message))
    }
  )
}

get_user_teams <- function(user_id) {
  tryCatch(
    {
      with_db(function(conn) {
        teams <- db_get_query(
          conn,
          "
          SELECT
            t.id,
            t.team_name,
            t.join_code,
            t.owner_user_id,
            COALESCE(t.report_mode, '20_80') AS report_mode,
            tm.role,
            COALESCE(tm.is_locked, 0) AS member_is_locked,
            tm.joined_at,
            t.created_at,
            t.updated_at
          FROM team_members tm
          INNER JOIN teams t ON t.id = tm.team_id
          WHERE tm.user_id = ?
            AND COALESCE(tm.is_locked, 0) = 0
          ORDER BY t.team_name ASC, t.id ASC
          ",
          params = list(as.integer(user_id))
        )

        if (nrow(teams) == 0) {
          return(empty_teams_df())
        }

        team_ids <- suppressWarnings(as.integer(teams$id))
        team_ids <- team_ids[!is.na(team_ids)]
        if (length(team_ids) == 0) {
          teams$member_count <- 0L
          return(teams)
        }

        count_placeholders <- paste(rep("?", length(team_ids)), collapse = ", ")
        counts <- db_get_query(
          conn,
          paste0(
            "SELECT team_id, COUNT(*) AS member_count ",
            "FROM team_members ",
            "WHERE team_id IN (", count_placeholders, ") ",
            "GROUP BY team_id"
          ),
          params = as.list(team_ids)
        )

        idx <- match(teams$id, counts$team_id)
        teams$member_count <- as.integer(counts$member_count[idx])
        teams$member_count[is.na(teams$member_count)] <- 0L
        teams
      })
    },
    error = function(e) {
      empty_teams_df()
    }
  )
}

get_team_members <- function(team_id, user_id) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(empty_team_members_df())
  }

  tryCatch(
    {
      with_db(function(conn) {
        if (!user_in_team(conn, user_id, team_id)) {
          return(empty_team_members_df())
        }

        db_get_query(
          conn,
          "
          SELECT tm.user_id, u.username, tm.role, tm.joined_at
          FROM team_members tm
          INNER JOIN users u ON u.id = tm.user_id
          WHERE tm.team_id = ?
          ORDER BY tm.role DESC, u.username ASC
          ",
          params = list(as.integer(team_id))
        )
      })
    },
    error = function(e) {
      empty_team_members_df()
    }
  )
}

is_dev_username <- function(username) {
  identical(tolower(trimws(as.character(username))), "lucas")
}

is_dev_user_id <- function(conn, user_id) {
  uid <- suppressWarnings(as.integer(user_id))
  if (is.na(uid) || uid <= 0) {
    return(FALSE)
  }

  row <- db_get_query(
    conn,
    "SELECT username FROM users WHERE id = ? LIMIT 1",
    params = list(uid)
  )
  if (nrow(row) != 1) {
    return(FALSE)
  }
  is_dev_username(row$username[[1]])
}

get_user_lock_status <- function(user_id) {
  uid <- suppressWarnings(as.integer(user_id))
  if (is.na(uid) || uid <= 0) {
    return(list(
      ok = FALSE,
      user_id = NA_integer_,
      username = "",
      is_locked = FALSE,
      lock_reason = "",
      locked_at = ""
    ))
  }

  tryCatch(
    {
      with_db(function(conn) {
        row <- db_get_query(
          conn,
          "
          SELECT id, username, COALESCE(is_locked, 0) AS is_locked, lock_reason, locked_at
          FROM users
          WHERE id = ?
          LIMIT 1
          ",
          params = list(uid)
        )
        if (nrow(row) != 1) {
          return(list(
            ok = FALSE,
            user_id = uid,
            username = "",
            is_locked = FALSE,
            lock_reason = "",
            locked_at = ""
          ))
        }
        list(
          ok = TRUE,
          user_id = as.integer(row$id[[1]]),
          username = as.character(row$username[[1]]),
          is_locked = isTRUE(as.integer(row$is_locked[[1]]) == 1L),
          lock_reason = trimws(as.character(row$lock_reason[[1]])),
          locked_at = trimws(as.character(row$locked_at[[1]]))
        )
      })
    },
    error = function(e) {
      list(
        ok = FALSE,
        user_id = uid,
        username = "",
        is_locked = FALSE,
        lock_reason = "",
        locked_at = ""
      )
    }
  )
}

devtools_list_users <- function(actor_user_id) {
  tryCatch(
    {
      with_db(function(conn) {
        if (!is_dev_user_id(conn, actor_user_id)) {
          return(data.frame())
        }

        db_get_query(
          conn,
          "
          SELECT
            id,
            username,
            COALESCE(is_locked, 0) AS is_locked,
            lock_reason,
            locked_at
          FROM users
          ORDER BY username ASC, id ASC
          "
        )
      })
    },
    error = function(e) {
      data.frame()
    }
  )
}

devtools_set_user_lock <- function(actor_user_id, target_user_id, is_locked = TRUE, reason = "") {
  target_user_id <- suppressWarnings(as.integer(target_user_id))
  if (is.na(target_user_id) || target_user_id <= 0) {
    return(list(ok = FALSE, msg = "Select a valid user."))
  }

  lock_flag <- if (isTRUE(is_locked)) 1L else 0L
  reason_txt <- trimws(as.character(reason))

  tryCatch(
    {
      with_db(function(conn) {
        if (!is_dev_user_id(conn, actor_user_id)) {
          return(list(ok = FALSE, msg = "DevTools access denied."))
        }

        target_row <- db_get_query(
          conn,
          "SELECT id, username FROM users WHERE id = ? LIMIT 1",
          params = list(target_user_id)
        )
        if (nrow(target_row) != 1) {
          return(list(ok = FALSE, msg = "User not found."))
        }
        target_username <- as.character(target_row$username[[1]])
        if (is_dev_username(target_username)) {
          return(list(ok = FALSE, msg = "Cannot lock the Lucas dev account."))
        }

        if (lock_flag == 1L && !nzchar(reason_txt)) {
          reason_txt <- "Locked by developer."
        }

        db_execute(
          conn,
          "
          UPDATE users
          SET
            is_locked = ?,
            lock_reason = ?,
            locked_at = CASE WHEN ? = 1 THEN CURRENT_TIMESTAMP ELSE NULL END,
            locked_by_user_id = CASE WHEN ? = 1 THEN CAST(? AS BIGINT) ELSE NULL END
          WHERE id = ?
          ",
          params = list(
            as.integer(lock_flag),
            if (lock_flag == 1L) reason_txt else "",
            as.integer(lock_flag),
            as.integer(lock_flag),
            as.integer(actor_user_id),
            as.integer(target_user_id)
          )
        )

        if (lock_flag == 1L) {
          db_execute(
            conn,
            "
            UPDATE user_sessions
            SET revoked_at = CURRENT_TIMESTAMP
            WHERE user_id = ?
              AND revoked_at IS NULL
            ",
            params = list(as.integer(target_user_id))
          )
        }

        list(
          ok = TRUE,
          msg = if (lock_flag == 1L) {
            paste("User locked:", target_username)
          } else {
            paste("User unlocked:", target_username)
          }
        )
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not update user lock:", e$message))
    }
  )
}

devtools_get_user_team_access <- function(actor_user_id, target_user_id) {
  target_user_id <- suppressWarnings(as.integer(target_user_id))
  if (is.na(target_user_id) || target_user_id <= 0) {
    return(data.frame())
  }

  tryCatch(
    {
      with_db(function(conn) {
        if (!is_dev_user_id(conn, actor_user_id)) {
          return(data.frame())
        }

        db_get_query(
          conn,
          "
          SELECT
            tm.team_id,
            t.team_name,
            tm.role,
            COALESCE(tm.is_locked, 0) AS is_locked,
            tm.lock_reason,
            tm.locked_at
          FROM team_members tm
          INNER JOIN teams t ON t.id = tm.team_id
          WHERE tm.user_id = ?
          ORDER BY t.team_name ASC, tm.team_id ASC
          ",
          params = list(as.integer(target_user_id))
        )
      })
    },
    error = function(e) {
      data.frame()
    }
  )
}

devtools_set_team_access_lock <- function(actor_user_id, target_user_id, team_id, is_locked = TRUE, reason = "") {
  target_user_id <- suppressWarnings(as.integer(target_user_id))
  team_id <- normalize_team_scope(team_id)
  if (is.na(target_user_id) || target_user_id <= 0 || is.na(team_id)) {
    return(list(ok = FALSE, msg = "Select a valid user/team."))
  }

  lock_flag <- if (isTRUE(is_locked)) 1L else 0L
  reason_txt <- trimws(as.character(reason))

  tryCatch(
    {
      with_db(function(conn) {
        if (!is_dev_user_id(conn, actor_user_id)) {
          return(list(ok = FALSE, msg = "DevTools access denied."))
        }

        target_user <- db_get_query(
          conn,
          "SELECT id, username FROM users WHERE id = ? LIMIT 1",
          params = list(as.integer(target_user_id))
        )
        if (nrow(target_user) != 1) {
          return(list(ok = FALSE, msg = "User not found."))
        }
        if (is_dev_username(target_user$username[[1]])) {
          return(list(ok = FALSE, msg = "Cannot lock Lucas team access."))
        }

        membership <- db_get_query(
          conn,
          "
          SELECT tm.team_id, t.team_name
          FROM team_members tm
          INNER JOIN teams t ON t.id = tm.team_id
          WHERE tm.team_id = ? AND tm.user_id = ?
          LIMIT 1
          ",
          params = list(as.integer(team_id), as.integer(target_user_id))
        )
        if (nrow(membership) != 1) {
          return(list(ok = FALSE, msg = "Team membership not found for this user."))
        }

        if (lock_flag == 1L && !nzchar(reason_txt)) {
          reason_txt <- "Team access locked by developer."
        }

        db_execute(
          conn,
          "
          UPDATE team_members
          SET
            is_locked = ?,
            lock_reason = ?,
            locked_at = CASE WHEN ? = 1 THEN CURRENT_TIMESTAMP ELSE NULL END,
            locked_by_user_id = CASE WHEN ? = 1 THEN CAST(? AS BIGINT) ELSE NULL END
          WHERE team_id = ? AND user_id = ?
          ",
          params = list(
            as.integer(lock_flag),
            if (lock_flag == 1L) reason_txt else "",
            as.integer(lock_flag),
            as.integer(lock_flag),
            as.integer(actor_user_id),
            as.integer(team_id),
            as.integer(target_user_id)
          )
        )

        team_name <- as.character(membership$team_name[[1]])
        list(
          ok = TRUE,
          msg = if (lock_flag == 1L) {
            paste("Team access locked:", team_name)
          } else {
            paste("Team access unlocked:", team_name)
          }
        )
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not update team access lock:", e$message))
    }
  )
}

add_hitter_report <- function(
  user_id,
  player_name,
  organization,
  level,
  position,
  bats,
  throws,
  height,
  weight,
  age,
  hometown,
  state,
  country,
  report_date,
  overall_future_value,
  overall_future_value_comment,
  hit_grade,
  bat_comment,
  power_grade,
  power_comment,
  run_grade,
  run_comment,
  field_grade,
  field_comment,
  arm_grade,
  arm_comment,
  notes,
  team_id = NA_integer_
) {
  team_id <- normalize_team_scope(team_id)

  tryCatch(
    {
      with_db(function(conn) {
        if (!is.na(team_id) && !user_in_team(conn, user_id, team_id)) {
          return(FALSE)
        }

        db_execute(
          conn,
          "
          INSERT INTO hitter_reports (
            user_id, team_id, player_name, organization, level, position, bats, throws,
            height, weight, age, hometown, state, country,
            report_date, overall_future_value, overall_future_value_comment,
            hit_grade, bat_comment, power_grade, power_comment,
            run_grade, run_comment, field_grade, field_comment, arm_grade, arm_comment,
            notes, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
          ",
          params = list(
            as.integer(user_id),
            if (is.na(team_id)) NA_integer_ else as.integer(team_id),
            trimws(player_name),
            trimws(organization),
            level,
            position,
            bats,
            throws,
            trimws(height),
            as.integer(weight),
            as.integer(age),
            trimws(hometown),
            trimws(state),
            trimws(country),
            as.character(report_date),
            as.integer(overall_future_value),
            trimws(overall_future_value_comment),
            as.integer(hit_grade),
            trimws(bat_comment),
            as.integer(power_grade),
            trimws(power_comment),
            as.integer(run_grade),
            trimws(run_comment),
            as.integer(field_grade),
            trimws(field_comment),
            as.integer(arm_grade),
            trimws(arm_comment),
            trimws(notes)
          )
        )
      })
      TRUE
    },
    error = function(e) {
      FALSE
    }
  )
}

add_pitcher_report <- function(
  user_id,
  player_name,
  organization,
  level,
  pitcher_role,
  throws,
  height,
  weight,
  age,
  hometown,
  state,
  country,
  report_date,
  overall_future_value,
  overall_future_value_comment,
  fastball_grade,
  fastball_comment,
  breaking_ball_grade,
  breaking_ball_comment,
  offspeed_grade,
  offspeed_comment,
  command_grade,
  command_comment,
  control_grade,
  control_comment,
  custom_pitch_grades_json,
  notes,
  team_id = NA_integer_
) {
  team_id <- normalize_team_scope(team_id)

  tryCatch(
    {
      with_db(function(conn) {
        if (!is.na(team_id) && !user_in_team(conn, user_id, team_id)) {
          return(FALSE)
        }

        has_custom_pitch_json <- FALSE
        if (DBI::dbExistsTable(conn, "pitcher_reports")) {
          fields <- tryCatch(DBI::dbListFields(conn, "pitcher_reports"), error = function(e) character(0))
          has_custom_pitch_json <- "custom_pitch_grades_json" %in% fields
        }
        if (!has_custom_pitch_json) {
          suppressWarnings(try(db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN custom_pitch_grades_json TEXT"), silent = TRUE))
          fields <- tryCatch(DBI::dbListFields(conn, "pitcher_reports"), error = function(e) character(0))
          has_custom_pitch_json <- "custom_pitch_grades_json" %in% fields
        }

        insert_sql <- if (isTRUE(has_custom_pitch_json)) {
          "
          INSERT INTO pitcher_reports (
            user_id, team_id, player_name, organization, level, pitcher_role, throws,
            height, weight, age, hometown, state, country,
            report_date, overall_future_value, overall_future_value_comment,
            fastball_grade, fastball_comment, breaking_ball_grade, breaking_ball_comment,
            offspeed_grade, offspeed_comment, command_grade, command_comment, control_grade, control_comment,
            custom_pitch_grades_json, notes, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
          "
        } else {
          "
          INSERT INTO pitcher_reports (
            user_id, team_id, player_name, organization, level, pitcher_role, throws,
            height, weight, age, hometown, state, country,
            report_date, overall_future_value, overall_future_value_comment,
            fastball_grade, fastball_comment, breaking_ball_grade, breaking_ball_comment,
            offspeed_grade, offspeed_comment, command_grade, command_comment, control_grade, control_comment,
            notes, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
          "
        }

        insert_params <- c(
          list(
            as.integer(user_id),
            if (is.na(team_id)) NA_integer_ else as.integer(team_id),
            trimws(player_name),
            trimws(organization),
            level,
            pitcher_role,
            throws,
            trimws(height),
            as.integer(weight),
            as.integer(age),
            trimws(hometown),
            trimws(state),
            trimws(country),
            as.character(report_date),
            as.integer(overall_future_value),
            trimws(overall_future_value_comment),
            as.integer(fastball_grade),
            trimws(fastball_comment),
            as.integer(breaking_ball_grade),
            trimws(breaking_ball_comment),
            as.integer(offspeed_grade),
            trimws(offspeed_comment),
            as.integer(command_grade),
            trimws(command_comment),
            as.integer(control_grade),
            trimws(control_comment)
          ),
          if (isTRUE(has_custom_pitch_json)) list(trimws(custom_pitch_grades_json)) else list(),
          list(trimws(notes))
        )

        db_execute(
          conn,
          insert_sql,
          params = insert_params
        )
      })
      TRUE
    },
    error = function(e) {
      FALSE
    }
  )
}

get_user_hitter_reports <- function(user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)

  tryCatch(
    {
      with_db(function(conn) {
        if (is.na(team_id)) {
          return(db_get_query(
            conn,
            "
            SELECT
              hr.id,
              hr.report_date,
              hr.player_name,
              hr.organization,
              hr.level,
              hr.position,
              hr.bats,
              hr.throws,
              hr.height,
              hr.weight,
              hr.age,
              hr.hometown,
              hr.state,
              hr.country,
              hr.overall_future_value,
              hr.overall_future_value_comment,
              hr.hit_grade,
              hr.bat_comment,
              hr.power_grade,
              hr.power_comment,
              hr.run_grade,
              hr.run_comment,
              hr.field_grade,
              hr.field_comment,
              hr.arm_grade,
              hr.arm_comment,
              hr.video_path,
              hr.video_filename,
              hr.notes,
              hr.created_at,
              hr.updated_at,
              u.username AS created_by_username
            FROM hitter_reports hr
            INNER JOIN users u ON u.id = hr.user_id
            WHERE hr.user_id = ? AND hr.team_id IS NULL
            ORDER BY hr.report_date DESC, hr.updated_at DESC
            ",
            params = list(as.integer(user_id))
          ))
        }

        if (!user_in_team(conn, user_id, team_id)) {
          return(empty_reports_df())
        }

        db_get_query(
          conn,
          "
          SELECT
            hr.id,
            hr.report_date,
            hr.player_name,
            hr.organization,
            hr.level,
            hr.position,
            hr.bats,
            hr.throws,
            hr.height,
            hr.weight,
            hr.age,
            hr.hometown,
            hr.state,
            hr.country,
            hr.overall_future_value,
            hr.overall_future_value_comment,
            hr.hit_grade,
            hr.bat_comment,
            hr.power_grade,
            hr.power_comment,
            hr.run_grade,
            hr.run_comment,
            hr.field_grade,
            hr.field_comment,
            hr.arm_grade,
            hr.arm_comment,
            hr.video_path,
            hr.video_filename,
            hr.notes,
            hr.created_at,
            hr.updated_at,
            u.username AS created_by_username
          FROM hitter_reports hr
          INNER JOIN users u ON u.id = hr.user_id
          WHERE hr.team_id = ?
          ORDER BY hr.report_date DESC, hr.updated_at DESC
          ",
          params = list(as.integer(team_id))
        )
      })
    },
    error = function(e) {
      empty_reports_df()
    }
  )
}

get_user_pitcher_reports <- function(user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)

  tryCatch(
    {
      with_db(function(conn) {
        has_custom_pitch_json <- FALSE
        if (DBI::dbExistsTable(conn, "pitcher_reports")) {
          fields <- tryCatch(DBI::dbListFields(conn, "pitcher_reports"), error = function(e) character(0))
          has_custom_pitch_json <- "custom_pitch_grades_json" %in% fields
        }
        if (!has_custom_pitch_json) {
          suppressWarnings(try(db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN custom_pitch_grades_json TEXT"), silent = TRUE))
          fields <- tryCatch(DBI::dbListFields(conn, "pitcher_reports"), error = function(e) character(0))
          has_custom_pitch_json <- "custom_pitch_grades_json" %in% fields
        }
        custom_pitch_select <- if (isTRUE(has_custom_pitch_json)) {
          "pr.custom_pitch_grades_json"
        } else {
          "'' AS custom_pitch_grades_json"
        }

        if (is.na(team_id)) {
          return(db_get_query(
            conn,
            paste0(
            "
            SELECT
              pr.id,
              pr.report_date,
              pr.player_name,
              pr.organization,
              pr.level,
              pr.pitcher_role,
              pr.throws,
              pr.height,
              pr.weight,
              pr.age,
              pr.hometown,
              pr.state,
              pr.country,
              pr.overall_future_value,
              pr.overall_future_value_comment,
              pr.fastball_grade,
              pr.fastball_comment,
              pr.breaking_ball_grade,
              pr.breaking_ball_comment,
              pr.offspeed_grade,
              pr.offspeed_comment,
              pr.command_grade,
              pr.command_comment,
              pr.control_grade,
              pr.control_comment,
              ", custom_pitch_select, ",
              pr.video_path,
              pr.video_filename,
              pr.notes,
              pr.created_at,
              pr.updated_at,
              u.username AS created_by_username
            FROM pitcher_reports pr
            INNER JOIN users u ON u.id = pr.user_id
            WHERE pr.user_id = ? AND pr.team_id IS NULL
            ORDER BY pr.report_date DESC, pr.updated_at DESC
            "),
            params = list(as.integer(user_id))
          ))
        }

        if (!user_in_team(conn, user_id, team_id)) {
          return(empty_reports_df())
        }

        db_get_query(
          conn,
          paste0(
          "
          SELECT
            pr.id,
            pr.report_date,
            pr.player_name,
            pr.organization,
            pr.level,
            pr.pitcher_role,
            pr.throws,
            pr.height,
            pr.weight,
            pr.age,
            pr.hometown,
            pr.state,
            pr.country,
            pr.overall_future_value,
            pr.overall_future_value_comment,
            pr.fastball_grade,
            pr.fastball_comment,
            pr.breaking_ball_grade,
            pr.breaking_ball_comment,
            pr.offspeed_grade,
            pr.offspeed_comment,
            pr.command_grade,
            pr.command_comment,
            pr.control_grade,
            pr.control_comment,
            ", custom_pitch_select, ",
            pr.video_path,
            pr.video_filename,
            pr.notes,
            pr.created_at,
            pr.updated_at,
            u.username AS created_by_username
          FROM pitcher_reports pr
          INNER JOIN users u ON u.id = pr.user_id
          WHERE pr.team_id = ?
          ORDER BY pr.report_date DESC, pr.updated_at DESC
          "),
          params = list(as.integer(team_id))
        )
      })
    },
    error = function(e) {
      empty_reports_df()
    }
  )
}

update_hitter_report <- function(
  report_id,
  user_id,
  player_name,
  organization,
  level,
  position,
  bats,
  throws,
  height,
  weight,
  age,
  hometown,
  state,
  country,
  report_date,
  overall_future_value,
  overall_future_value_comment,
  hit_grade,
  bat_comment,
  power_grade,
  power_comment,
  run_grade,
  run_comment,
  field_grade,
  field_comment,
  arm_grade,
  arm_comment,
  notes,
  team_id = NA_integer_
) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(legacy_update_hitter_report(
      report_id, user_id, player_name, organization, level, position, bats, throws,
      height, weight, age, hometown, state, country, report_date,
      overall_future_value, overall_future_value_comment, hit_grade, bat_comment,
      power_grade, power_comment, run_grade, run_comment, field_grade, field_comment,
      arm_grade, arm_comment, notes
    ))
  }

  tryCatch(
    {
      changed <- with_db(function(conn) {
        if (!user_in_team(conn, user_id, team_id)) {
          return(0)
        }

        db_execute(
          conn,
          "
          UPDATE hitter_reports
          SET
            player_name = ?,
            organization = ?,
            level = ?,
            position = ?,
            bats = ?,
            throws = ?,
            height = ?,
            weight = ?,
            age = ?,
            hometown = ?,
            state = ?,
            country = ?,
            report_date = ?,
            overall_future_value = ?,
            overall_future_value_comment = ?,
            hit_grade = ?,
            bat_comment = ?,
            power_grade = ?,
            power_comment = ?,
            run_grade = ?,
            run_comment = ?,
            field_grade = ?,
            field_comment = ?,
            arm_grade = ?,
            arm_comment = ?,
            notes = ?,
            updated_at = CURRENT_TIMESTAMP
          WHERE id = ? AND team_id = ?
          ",
          params = list(
            trimws(player_name),
            trimws(organization),
            level,
            position,
            bats,
            throws,
            trimws(height),
            as.integer(weight),
            as.integer(age),
            trimws(hometown),
            trimws(state),
            trimws(country),
            as.character(report_date),
            as.integer(overall_future_value),
            trimws(overall_future_value_comment),
            as.integer(hit_grade),
            trimws(bat_comment),
            as.integer(power_grade),
            trimws(power_comment),
            as.integer(run_grade),
            trimws(run_comment),
            as.integer(field_grade),
            trimws(field_comment),
            as.integer(arm_grade),
            trimws(arm_comment),
            trimws(notes),
            as.integer(report_id),
            as.integer(team_id)
          )
        )
      })
      changed > 0
    },
    error = function(e) {
      FALSE
    }
  )
}

update_pitcher_report <- function(
  report_id,
  user_id,
  player_name,
  organization,
  level,
  pitcher_role,
  throws,
  height,
  weight,
  age,
  hometown,
  state,
  country,
  report_date,
  overall_future_value,
  overall_future_value_comment,
  fastball_grade,
  fastball_comment,
  breaking_ball_grade,
  breaking_ball_comment,
  offspeed_grade,
  offspeed_comment,
  command_grade,
  command_comment,
  control_grade,
  control_comment,
  custom_pitch_grades_json,
  notes,
  team_id = NA_integer_
) {
  team_id <- normalize_team_scope(team_id)

  tryCatch(
    {
      changed <- with_db(function(conn) {
        if (!is.na(team_id) && !user_in_team(conn, user_id, team_id)) {
          return(0)
        }

        has_custom_pitch_json <- FALSE
        if (DBI::dbExistsTable(conn, "pitcher_reports")) {
          fields <- tryCatch(DBI::dbListFields(conn, "pitcher_reports"), error = function(e) character(0))
          has_custom_pitch_json <- "custom_pitch_grades_json" %in% fields
        }
        if (!has_custom_pitch_json) {
          suppressWarnings(try(db_execute(conn, "ALTER TABLE pitcher_reports ADD COLUMN custom_pitch_grades_json TEXT"), silent = TRUE))
          fields <- tryCatch(DBI::dbListFields(conn, "pitcher_reports"), error = function(e) character(0))
          has_custom_pitch_json <- "custom_pitch_grades_json" %in% fields
        }

        where_clause <- if (is.na(team_id)) {
          "id = ? AND user_id = ? AND team_id IS NULL"
        } else {
          "id = ? AND team_id = ?"
        }
        custom_set_clause <- if (isTRUE(has_custom_pitch_json)) "custom_pitch_grades_json = ?," else ""

        db_execute(
          conn,
          paste0(
          "
          UPDATE pitcher_reports
          SET
            player_name = ?,
            organization = ?,
            level = ?,
            pitcher_role = ?,
            throws = ?,
            height = ?,
            weight = ?,
            age = ?,
            hometown = ?,
            state = ?,
            country = ?,
            report_date = ?,
            overall_future_value = ?,
            overall_future_value_comment = ?,
            fastball_grade = ?,
            fastball_comment = ?,
            breaking_ball_grade = ?,
            breaking_ball_comment = ?,
            offspeed_grade = ?,
            offspeed_comment = ?,
            command_grade = ?,
            command_comment = ?,
            control_grade = ?,
            control_comment = ?,
            ", custom_set_clause, "
            notes = ?,
            updated_at = CURRENT_TIMESTAMP
          WHERE ", where_clause, "
          "),
          params = c(
            list(
            trimws(player_name),
            trimws(organization),
            level,
            pitcher_role,
            throws,
            trimws(height),
            as.integer(weight),
            as.integer(age),
            trimws(hometown),
            trimws(state),
            trimws(country),
            as.character(report_date),
            as.integer(overall_future_value),
            trimws(overall_future_value_comment),
            as.integer(fastball_grade),
            trimws(fastball_comment),
            as.integer(breaking_ball_grade),
            trimws(breaking_ball_comment),
            as.integer(offspeed_grade),
            trimws(offspeed_comment),
            as.integer(command_grade),
            trimws(command_comment),
            as.integer(control_grade),
            trimws(control_comment)
            ),
            if (isTRUE(has_custom_pitch_json)) list(trimws(custom_pitch_grades_json)) else list(),
            list(trimws(notes)),
            if (is.na(team_id)) {
              list(as.integer(report_id), as.integer(user_id))
            } else {
              list(as.integer(report_id), as.integer(team_id))
            }
          )
        )
      })
      changed > 0
    },
    error = function(e) {
      FALSE
    }
  )
}

empty_report_videos_df <- function() {
  data.frame(
    id = integer(0),
    user_id = integer(0),
    team_id = integer(0),
    report_type = character(0),
    report_id = integer(0),
    video_path = character(0),
    video_title = character(0),
    original_filename = character(0),
    created_at = character(0),
    updated_at = character(0),
    stringsAsFactors = FALSE
  )
}

empty_report_evaluations_df <- function() {
  data.frame(
    id = integer(0),
    team_id = integer(0),
    report_type = character(0),
    report_id = integer(0),
    evaluator_user_id = integer(0),
    evaluator_username = character(0),
    letter_grade = character(0),
    evaluation_summary = character(0),
    recommendation = character(0),
    created_at = character(0),
    updated_at = character(0),
    stringsAsFactors = FALSE
  )
}

get_report_evaluations <- function(report_type, report_id, user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(empty_report_evaluations_df())
  }

  table_name <- report_table_name(report_type)
  if (is.na(table_name)) {
    return(empty_report_evaluations_df())
  }

  report_type <- tolower(trimws(as.character(report_type)))
  report_id <- as.integer(report_id)
  user_id <- as.integer(user_id)

  tryCatch(
    {
      with_db(function(conn) {
        report_row <- resolve_report_scope(conn, table_name, report_id, user_id, team_id = team_id)
        if (is.null(report_row)) {
          return(empty_report_evaluations_df())
        }

        rows <- db_get_query(
          conn,
          "
          SELECT
            re.id,
            re.team_id,
            re.report_type,
            re.report_id,
            re.evaluator_user_id,
            COALESCE(u.username, 'Unknown Scout') AS evaluator_username,
            re.letter_grade,
            re.evaluation_summary,
            re.recommendation,
            re.created_at,
            re.updated_at
          FROM report_evaluations re
          LEFT JOIN users u
            ON u.id = re.evaluator_user_id
          WHERE re.team_id = ?
            AND re.report_type = ?
            AND re.report_id = ?
          ORDER BY re.created_at DESC, re.id DESC
          ",
          params = list(as.integer(team_id), report_type, report_id)
        )

        if (nrow(rows) == 0) {
          return(empty_report_evaluations_df())
        }

        rows
      })
    },
    error = function(e) {
      empty_report_evaluations_df()
    }
  )
}

get_latest_pipeline_grade_map <- function(report_type, report_ids, user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(stats::setNames(character(0), character(0)))
  }

  table_name <- report_table_name(report_type)
  if (is.na(table_name)) {
    return(stats::setNames(character(0), character(0)))
  }

  report_type <- tolower(trimws(as.character(report_type)))
  user_id <- as.integer(user_id)
  ids <- suppressWarnings(as.integer(report_ids))
  ids <- unique(ids[!is.na(ids)])
  if (length(ids) == 0) {
    return(stats::setNames(character(0), character(0)))
  }

  tryCatch(
    {
      with_db(function(conn) {
        if (!isTRUE(user_in_team(conn, user_id, team_id))) {
          return(stats::setNames(character(0), character(0)))
        }

        placeholders <- paste(rep("?", length(ids)), collapse = ", ")
        rows <- db_get_query(
          conn,
          sprintf(
            "
            SELECT report_id, letter_grade, created_at, id
            FROM report_evaluations
            WHERE team_id = ?
              AND report_type = ?
              AND report_id IN (%s)
            ORDER BY report_id ASC, created_at DESC, id DESC
            ",
            placeholders
          ),
          params = c(list(as.integer(team_id), report_type), as.list(ids))
        )

        if (nrow(rows) == 0) {
          return(stats::setNames(character(0), character(0)))
        }

        rows <- rows[!duplicated(rows$report_id), , drop = FALSE]
        grades <- vapply(rows$letter_grade, normalize_evaluation_letter_grade, character(1))
        grades[is.na(grades)] <- ""
        stats::setNames(as.character(grades), as.character(rows$report_id))
      })
    },
    error = function(e) {
      stats::setNames(character(0), character(0))
    }
  )
}

add_report_evaluation <- function(
  report_type,
  report_id,
  user_id,
  team_id = NA_integer_,
  letter_grade,
  evaluation_summary,
  recommendation = ""
) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(list(ok = FALSE, msg = "Evaluations are available only in Team Workspaces."))
  }

  table_name <- report_table_name(report_type)
  if (is.na(table_name)) {
    return(list(ok = FALSE, msg = "Invalid report type."))
  }

  report_type <- tolower(trimws(as.character(report_type)))
  report_id <- as.integer(report_id)
  user_id <- as.integer(user_id)
  normalized_grade <- normalize_evaluation_letter_grade(letter_grade)
  summary_text <- trimws(as.character(evaluation_summary))
  recommendation_text <- trimws(as.character(recommendation))

  if (is.na(normalized_grade)) {
    return(list(ok = FALSE, msg = "Choose a valid letter grade."))
  }
  if (!nzchar(summary_text)) {
    return(list(ok = FALSE, msg = "Evaluation notes are required."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        report_row <- resolve_report_scope(conn, table_name, report_id, user_id, team_id = team_id)
        if (is.null(report_row)) {
          return(list(ok = FALSE, msg = "Report not found."))
        }

        db_execute(
          conn,
          "
          INSERT INTO report_evaluations (
            team_id, report_type, report_id, evaluator_user_id, letter_grade,
            evaluation_summary, recommendation, created_at, updated_at
          )
          VALUES (?, ?, ?, ?, ?, ?, ?, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
          ",
          params = list(
            as.integer(team_id),
            report_type,
            as.integer(report_id),
            as.integer(user_id),
            normalized_grade,
            summary_text,
            recommendation_text
          )
        )

        db_execute(
          conn,
          sprintf("UPDATE %s SET updated_at = CURRENT_TIMESTAMP WHERE id = ? AND team_id = ?", table_name),
          params = list(as.integer(report_id), as.integer(team_id))
        )

        list(ok = TRUE, msg = "Evaluation added.")
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not add evaluation:", e$message))
    }
  )
}

save_report_video <- function(report_type, report_id, user_id, temp_path, original_name, team_id = NA_integer_) {
  add_report_video(
    report_type = report_type,
    report_id = report_id,
    user_id = user_id,
    temp_path = temp_path,
    original_name = original_name,
    video_title = "",
    team_id = team_id
  )
}

delete_report_video <- function(report_type, report_id, user_id, team_id = NA_integer_) {
  delete_report_video_library_for_report(report_type, report_id, user_id, team_id = team_id)
}

get_report_videos <- function(report_type, report_id, user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(legacy_get_report_videos(report_type, report_id, user_id))
  }

  table_name <- report_table_name(report_type)
  if (is.na(table_name)) {
    return(empty_report_videos_df())
  }

  report_id <- as.integer(report_id)
  user_id <- as.integer(user_id)

  tryCatch(
    {
      with_db(function(conn) {
        report_row <- resolve_report_scope(conn, table_name, report_id, user_id, team_id = team_id)
        if (is.null(report_row)) {
          return(empty_report_videos_df())
        }

        rows <- db_get_query(
          conn,
          "
          SELECT
            id,
            user_id,
            team_id,
            report_type,
            report_id,
            video_path,
            video_title,
            original_filename,
            created_at,
            updated_at
          FROM report_videos
          WHERE team_id = ?
            AND report_type = ?
            AND report_id = ?
          ORDER BY updated_at DESC, id DESC
          ",
          params = list(as.integer(team_id), tolower(trimws(as.character(report_type))), report_id)
        )

        if (nrow(rows) == 0) {
          return(empty_report_videos_df())
        }

        rows$video_title <- as.character(rows$video_title)
        rows$video_title[is.na(rows$video_title) | !nzchar(trimws(rows$video_title))] <- "Untitled Video"
        rows
      })
    },
    error = function(e) {
      empty_report_videos_df()
    }
  )
}

add_report_video <- function(report_type, report_id, user_id, temp_path, original_name, video_title = "", team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(legacy_add_report_video(
      report_type = report_type,
      report_id = report_id,
      user_id = user_id,
      temp_path = temp_path,
      original_name = original_name,
      video_title = video_title
    ))
  }

  table_name <- report_table_name(report_type)
  if (is.na(table_name)) {
    return(list(ok = FALSE, msg = "Invalid report type."))
  }
  if (!file.exists(temp_path)) {
    return(list(ok = FALSE, msg = "Uploaded file was not found."))
  }

  report_type <- tolower(trimws(as.character(report_type)))
  report_id <- as.integer(report_id)
  user_id <- as.integer(user_id)

  tryCatch(
    {
      with_db(function(conn) {
        report_row <- resolve_report_scope(conn, table_name, report_id, user_id, team_id = team_id)
        if (is.null(report_row)) {
          return(list(ok = FALSE, msg = "Report not found."))
        }

        upload_dir <- file.path(media_storage_root, "videos", report_type, paste0("team_", team_id), as.character(report_id))
        dir.create(upload_dir, recursive = TRUE, showWarnings = FALSE)

        clean_name <- sanitize_upload_filename(original_name)
        ext <- tolower(tools::file_ext(clean_name))
        base <- if (nzchar(ext)) sub(paste0("\\.", ext, "$"), "", clean_name) else clean_name
        stamp <- format(Sys.time(), "%Y%m%d%H%M%S")
        nonce <- substr(digest::digest(paste0(original_name, "_", Sys.time(), "_", runif(1)), algo = "sha1", serialize = FALSE), 1, 8)
        dest_name <- paste0(base, "_", stamp, "_", nonce, if (nzchar(ext)) paste0(".", ext) else "")
        dest_abs <- file.path(upload_dir, dest_name)

        copied <- file.copy(temp_path, dest_abs, overwrite = TRUE, copy.mode = TRUE, copy.date = TRUE)
        if (!isTRUE(copied)) {
          return(list(ok = FALSE, msg = "Could not save uploaded video file."))
        }

        rel_path <- media_rel_path("videos", report_type, paste0("team_", team_id), as.character(report_id), dest_name)
        final_title <- derive_video_title(video_title, original_name)

        db_execute(
          conn,
          "
          INSERT INTO report_videos (
            user_id, team_id, report_type, report_id, video_path, video_title, original_filename, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
          ",
          params = list(user_id, as.integer(team_id), report_type, report_id, rel_path, final_title, clean_name)
        )

        db_execute(
          conn,
          sprintf("UPDATE %s SET updated_at = CURRENT_TIMESTAMP WHERE id = ? AND team_id = ?", table_name),
          params = list(report_id, as.integer(team_id))
        )

        video_id <- db_last_insert_id(conn)

        list(
          ok = TRUE,
          msg = "Video uploaded to library.",
          video_id = as.integer(video_id),
          video_path = rel_path,
          video_title = final_title
        )
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not upload video:", e$message))
    }
  )
}

rename_report_video_title <- function(video_id, user_id, video_title, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(legacy_rename_report_video_title(video_id = video_id, user_id = user_id, video_title = video_title))
  }

  video_id <- as.integer(video_id)
  user_id <- as.integer(user_id)
  final_title <- trimws(as.character(video_title))
  if (!nzchar(final_title)) {
    return(list(ok = FALSE, msg = "Video title is required."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        if (!user_in_team(conn, user_id, team_id)) {
          return(list(ok = FALSE, msg = "Team access denied."))
        }

        row <- db_get_query(
          conn,
          "
          SELECT id, report_type, report_id
          FROM report_videos
          WHERE id = ? AND team_id = ?
          ",
          params = list(video_id, as.integer(team_id))
        )
        if (nrow(row) != 1) {
          return(list(ok = FALSE, msg = "Video not found."))
        }

        db_execute(
          conn,
          "
          UPDATE report_videos
          SET video_title = ?, updated_at = CURRENT_TIMESTAMP
          WHERE id = ? AND team_id = ?
          ",
          params = list(final_title, video_id, as.integer(team_id))
        )

        table_name <- report_table_name(row$report_type[[1]])
        if (!is.na(table_name)) {
          db_execute(
            conn,
            sprintf("UPDATE %s SET updated_at = CURRENT_TIMESTAMP WHERE id = ? AND team_id = ?", table_name),
            params = list(as.integer(row$report_id[[1]]), as.integer(team_id))
          )
        }

        list(ok = TRUE, msg = "Video title updated.")
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not rename video:", e$message))
    }
  )
}

delete_report_video_item <- function(video_id, user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(legacy_delete_report_video_item(video_id = video_id, user_id = user_id))
  }

  video_id <- as.integer(video_id)
  user_id <- as.integer(user_id)

  tryCatch(
    {
      out <- with_db(function(conn) {
        if (!user_in_team(conn, user_id, team_id)) {
          return(list(ok = FALSE, msg = "Team access denied.", path = ""))
        }

        row <- db_get_query(
          conn,
          "
          SELECT id, report_type, report_id, video_path
          FROM report_videos
          WHERE id = ? AND team_id = ?
          ",
          params = list(video_id, as.integer(team_id))
        )
        if (nrow(row) != 1) {
          return(list(ok = FALSE, msg = "Video not found.", path = ""))
        }

        db_execute(
          conn,
          "DELETE FROM report_videos WHERE id = ? AND team_id = ?",
          params = list(video_id, as.integer(team_id))
        )

        table_name <- report_table_name(row$report_type[[1]])
        if (!is.na(table_name)) {
          db_execute(
            conn,
            sprintf("UPDATE %s SET updated_at = CURRENT_TIMESTAMP WHERE id = ? AND team_id = ?", table_name),
            params = list(as.integer(row$report_id[[1]]), as.integer(team_id))
          )
        }

        list(ok = TRUE, msg = "Video deleted.", path = as.character(row$video_path[[1]]))
      })

      if (!isTRUE(out$ok)) {
        return(out)
      }

      old_abs <- video_abs_path(out$path)
      if (nzchar(old_abs) && file.exists(old_abs)) {
        unlink(old_abs, force = TRUE)
      }

      list(ok = TRUE, msg = "Video deleted.")
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not delete video:", e$message))
    }
  )
}

delete_report_video_library_for_report <- function(report_type, report_id, user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(legacy_delete_report_video_library_for_report(report_type, report_id, user_id))
  }

  table_name <- report_table_name(report_type)
  if (is.na(table_name)) {
    return(list(ok = FALSE, msg = "Invalid report type."))
  }

  report_type <- tolower(trimws(as.character(report_type)))
  report_id <- as.integer(report_id)
  user_id <- as.integer(user_id)

  tryCatch(
    {
      out <- with_db(function(conn) {
        report_row <- resolve_report_scope(conn, table_name, report_id, user_id, team_id = team_id)
        if (is.null(report_row)) {
          return(list(ok = FALSE, msg = "Report not found.", paths = character(0)))
        }

        legacy <- db_get_query(
          conn,
          sprintf("SELECT video_path FROM %s WHERE id = ? AND team_id = ?", table_name),
          params = list(report_id, as.integer(team_id))
        )

        rows <- db_get_query(
          conn,
          "
          SELECT video_path
          FROM report_videos
          WHERE team_id = ? AND report_type = ? AND report_id = ?
          ",
          params = list(as.integer(team_id), report_type, report_id)
        )

        db_execute(
          conn,
          "DELETE FROM report_videos WHERE team_id = ? AND report_type = ? AND report_id = ?",
          params = list(as.integer(team_id), report_type, report_id)
        )

        db_execute(
          conn,
          sprintf(
            "UPDATE %s SET video_path = NULL, video_filename = NULL, updated_at = CURRENT_TIMESTAMP WHERE id = ? AND team_id = ?",
            table_name
          ),
          params = list(report_id, as.integer(team_id))
        )

        legacy_path <- if (nrow(legacy) > 0) as.character(legacy$video_path[[1]]) else ""
        lib_paths <- if (nrow(rows) > 0) as.character(rows$video_path) else character(0)
        all_paths <- unique(c(legacy_path, lib_paths))
        all_paths <- all_paths[!is.na(all_paths) & nzchar(trimws(all_paths))]

        list(ok = TRUE, msg = "Video library cleared.", paths = all_paths)
      })

      if (!isTRUE(out$ok)) {
        return(out)
      }

      if (length(out$paths) > 0) {
        for (p in out$paths) {
          old_abs <- video_abs_path(p)
          if (nzchar(old_abs) && file.exists(old_abs)) {
            unlink(old_abs, force = TRUE)
          }
        }
      }

      list(ok = TRUE, msg = "Video library cleared.")
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not clear video library:", e$message))
    }
  )
}

empty_pitcher_game_sessions_df <- function() {
  data.frame(
    id = integer(0),
    user_id = integer(0),
    team_id = integer(0),
    pitcher_report_id = integer(0),
    game_date = character(0),
    opponent = character(0),
    status = character(0),
    batter_side = character(0),
    current_ab = integer(0),
    current_balls = integer(0),
    current_strikes = integer(0),
    current_pitch_number = integer(0),
    created_at = character(0),
    updated_at = character(0),
    stringsAsFactors = FALSE
  )
}

empty_pitcher_game_pitches_df <- function() {
  data.frame(
    id = integer(0),
    session_id = integer(0),
    user_id = integer(0),
    team_id = integer(0),
    pitcher_report_id = integer(0),
    pitch_number = integer(0),
    ab_number = integer(0),
    pitch_in_ab = integer(0),
    inning = integer(0),
    batter_side = character(0),
    zone_x = numeric(0),
    zone_y = numeric(0),
    pitch_type = character(0),
    pitch_call = character(0),
    batted_ball_result = character(0),
    batted_ball_type = character(0),
    velocity = numeric(0),
    spot_grade = character(0),
    shape_grade = character(0),
    balls_before = integer(0),
    strikes_before = integer(0),
    balls_after = integer(0),
    strikes_after = integer(0),
    ab_end_reason = character(0),
    created_at = character(0),
    updated_at = character(0),
    stringsAsFactors = FALSE
  )
}

sanitize_game_entry_batter_side <- function(x, default = "R") {
  side <- toupper(trimws(as.character(x)))
  if (!nzchar(side) || !(side %in% c("L", "R"))) {
    side <- toupper(trimws(as.character(default)))
  }
  if (!nzchar(side) || !(side %in% c("L", "R"))) {
    side <- "R"
  }
  side
}

sanitize_game_entry_pitch_call <- function(x) {
  key <- tolower(trimws(as.character(x)))
  allowed <- c("ball", "swinging_strike", "called_strike", "foul", "batted_ball", "hit_by_pitch")
  if (!nzchar(key) || !(key %in% allowed)) {
    return(NA_character_)
  }
  key
}

sanitize_game_entry_spot_grade <- function(x) {
  key <- tolower(trimws(as.character(x)))
  allowed <- c("good", "bad", "not_sure")
  if (!nzchar(key) || !(key %in% allowed)) {
    return("not_sure")
  }
  key
}

sanitize_game_entry_pitch_type <- function(x) {
  key <- trimws(as.character(x))
  if (!nzchar(key)) {
    return("Other")
  }
  key
}

sanitize_game_entry_batted_ball_result <- function(x) {
  key <- trimws(as.character(x))
  allowed <- c("GroundOut", "LineOut", "Flyout", "Single", "Double", "Triple", "HomeRun", "Error")
  if (!nzchar(key) || !(key %in% allowed)) {
    return("")
  }
  key
}

sanitize_game_entry_batted_ball_type <- function(x) {
  key <- trimws(as.character(x))
  allowed <- c("Ground Ball", "Line Drive", "Fly Ball", "Popup", "Unknown")
  if (!nzchar(key) || !(key %in% allowed)) {
    return("")
  }
  key
}

is_four_seam_pitch_type <- function(pitch_type) {
  key <- tolower(trimws(as.character(pitch_type)))
  key %in% c("4-seam fastball", "4 seam fastball", "four-seam fastball", "four seam fastball", "ff", "fa")
}

sanitize_game_entry_shape_grade <- function(shape_grade, pitch_type) {
  raw <- trimws(as.character(shape_grade))
  if (is_four_seam_pitch_type(pitch_type)) {
    key <- tolower(raw)
    if (key %in% c("flat", "lively")) {
      return(tools::toTitleCase(key))
    }
    return("Not sure")
  }
  allowed <- c("A", "A-", "B", "B-", "C", "C-", "D", "D-")
  up <- toupper(raw)
  if (!nzchar(up) || !(up %in% allowed)) {
    return("")
  }
  up
}

resolve_pitcher_game_session_scope <- function(conn, session_id, user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  session_id <- as.integer(session_id)
  user_id <- as.integer(user_id)
  if (is.na(session_id) || is.na(user_id)) {
    return(NULL)
  }

  query_personal <- function() {
    db_get_query(
      conn,
      "
      SELECT *
      FROM pitcher_game_sessions
      WHERE id = ? AND user_id = ? AND team_id IS NULL
      LIMIT 1
      ",
      params = list(session_id, user_id)
    )
  }
  query_team <- function(scope_team_id) {
    scope_team_id <- normalize_team_scope(scope_team_id)
    if (is.na(scope_team_id) || !isTRUE(user_in_team(conn, user_id, scope_team_id))) {
      return(data.frame())
    }
    db_get_query(
      conn,
      "
      SELECT *
      FROM pitcher_game_sessions
      WHERE id = ? AND team_id = ?
      LIMIT 1
      ",
      params = list(session_id, as.integer(scope_team_id))
    )
  }

  if (!is.na(team_id)) {
    row <- query_team(team_id)
    if (nrow(row) == 1) {
      return(row)
    }
  }

  row <- query_personal()
  if (nrow(row) == 1) {
    return(row)
  }

  row <- db_get_query(
    conn,
    "
    SELECT s.*
    FROM pitcher_game_sessions s
    INNER JOIN team_members tm
      ON tm.team_id = s.team_id
     AND tm.user_id = ?
     AND COALESCE(tm.is_locked, 0) = 0
    WHERE s.id = ?
    LIMIT 1
    ",
    params = list(user_id, session_id)
  )
  if (nrow(row) == 1) {
    return(row)
  }
  NULL
}

resolve_pitcher_report_scope_for_game <- function(conn, pitcher_report_id, user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  pitcher_report_id <- suppressWarnings(as.integer(pitcher_report_id))
  user_id <- suppressWarnings(as.integer(user_id))
  if (!is.finite(pitcher_report_id) || is.na(pitcher_report_id) || !is.finite(user_id) || is.na(user_id)) {
    return(NULL)
  }

  if (!is.na(team_id)) {
    row <- resolve_report_scope(
      conn = conn,
      table_name = "pitcher_reports",
      report_id = pitcher_report_id,
      user_id = user_id,
      team_id = team_id
    )
    if (is.data.frame(row) && nrow(row) == 1) {
      return(row)
    }
  }

  row <- resolve_report_scope(
    conn = conn,
    table_name = "pitcher_reports",
    report_id = pitcher_report_id,
    user_id = user_id,
    team_id = NA_integer_
  )
  if (is.data.frame(row) && nrow(row) == 1) {
    return(row)
  }

  row <- db_get_query(
    conn,
    "
    SELECT pr.id, pr.user_id, pr.team_id
    FROM pitcher_reports pr
    INNER JOIN team_members tm
      ON tm.team_id = pr.team_id
     AND tm.user_id = ?
     AND COALESCE(tm.is_locked, 0) = 0
    WHERE pr.id = ?
    LIMIT 1
    ",
    params = list(user_id, pitcher_report_id)
  )
  if (nrow(row) == 1) {
    return(row)
  }
  NULL
}

get_pitcher_game_session <- function(pitcher_report_id, user_id, team_id = NA_integer_, create_if_missing = FALSE) {
  team_id <- normalize_team_scope(team_id)
  pitcher_report_id <- suppressWarnings(as.integer(pitcher_report_id))
  user_id <- suppressWarnings(as.integer(user_id))
  if (!is.finite(pitcher_report_id) || is.na(pitcher_report_id) || !is.finite(user_id) || is.na(user_id)) {
    return(empty_pitcher_game_sessions_df())
  }

  tryCatch(
    {
      with_db(function(conn) {
        report_scope <- resolve_pitcher_report_scope_for_game(
          conn = conn,
          pitcher_report_id = pitcher_report_id,
          user_id = user_id,
          team_id = team_id
        )
        if (is.null(report_scope)) {
          return(empty_pitcher_game_sessions_df())
        }
        report_team_id <- normalize_team_scope(report_scope$team_id[[1]])

        row <- if (is.na(report_team_id)) {
          db_get_query(
            conn,
            "
            SELECT *
            FROM pitcher_game_sessions
            WHERE user_id = ? AND pitcher_report_id = ? AND team_id IS NULL AND status = 'active'
            ORDER BY updated_at DESC, id DESC
            LIMIT 1
            ",
            params = list(user_id, pitcher_report_id)
          )
        } else {
          db_get_query(
            conn,
            "
            SELECT *
            FROM pitcher_game_sessions
            WHERE team_id = ? AND pitcher_report_id = ? AND status = 'active'
            ORDER BY updated_at DESC, id DESC
            LIMIT 1
            ",
            params = list(as.integer(report_team_id), pitcher_report_id)
          )
        }

        if (nrow(row) == 1) {
          return(row)
        }
        if (!isTRUE(create_if_missing)) {
          return(empty_pitcher_game_sessions_df())
        }

        db_execute(
          conn,
          "
          INSERT INTO pitcher_game_sessions (
            user_id, team_id, pitcher_report_id, game_date, opponent, status, batter_side,
            current_ab, current_balls, current_strikes, current_pitch_number, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, 'active', 'R', 1, 0, 0, 0, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
          ",
          params = list(
            user_id,
            if (is.na(report_team_id)) NA_integer_ else as.integer(report_team_id),
            pitcher_report_id,
            format(Sys.Date(), "%Y-%m-%d"),
            ""
          )
        )
        session_id <- suppressWarnings(as.integer(db_last_insert_id(conn)))
        if (!is.finite(session_id) || is.na(session_id)) {
          return(empty_pitcher_game_sessions_df())
        }
        db_get_query(
          conn,
          "SELECT * FROM pitcher_game_sessions WHERE id = ? LIMIT 1",
          params = list(session_id)
        )
      })
    },
    error = function(e) {
      warning(sprintf("get_pitcher_game_session failed (report_id=%s, user_id=%s, team_id=%s): %s",
                      as.character(pitcher_report_id), as.character(user_id), as.character(team_id), conditionMessage(e)))
      empty_pitcher_game_sessions_df()
    }
  )
}

get_pitcher_game_session_by_id <- function(session_id, user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  session_id <- suppressWarnings(as.integer(session_id))
  user_id <- suppressWarnings(as.integer(user_id))
  if (!is.finite(session_id) || is.na(session_id) || !is.finite(user_id) || is.na(user_id)) {
    return(empty_pitcher_game_sessions_df())
  }

  tryCatch(
    {
      with_db(function(conn) {
        row <- resolve_pitcher_game_session_scope(conn, session_id = session_id, user_id = user_id, team_id = team_id)
        if (is.null(row) || nrow(row) != 1) {
          return(empty_pitcher_game_sessions_df())
        }
        row
      })
    },
    error = function(e) {
      empty_pitcher_game_sessions_df()
    }
  )
}

list_pitcher_game_sessions <- function(pitcher_report_id, user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  pitcher_report_id <- suppressWarnings(as.integer(pitcher_report_id))
  user_id <- suppressWarnings(as.integer(user_id))
  if (!is.finite(pitcher_report_id) || is.na(pitcher_report_id) || !is.finite(user_id) || is.na(user_id)) {
    return(empty_pitcher_game_sessions_df())
  }

  tryCatch(
    {
      with_db(function(conn) {
        report_scope <- resolve_pitcher_report_scope_for_game(
          conn = conn,
          pitcher_report_id = pitcher_report_id,
          user_id = user_id,
          team_id = team_id
        )
        if (is.null(report_scope)) {
          return(empty_pitcher_game_sessions_df())
        }
        report_team_id <- normalize_team_scope(report_scope$team_id[[1]])
        has_inning_col <- tryCatch(
          "inning" %in% DBI::dbListFields(conn, "pitcher_game_pitches"),
          error = function(e) FALSE
        )
        last_inning_expr <- if (isTRUE(has_inning_col)) "MAX(COALESCE(inning, 1))" else "1"

        if (is.na(report_team_id)) {
          rows <- db_get_query(
            conn,
            sprintf(
              "
              SELECT s.*,
                     COALESCE(a.pitch_count, 0) AS pitch_count,
                     COALESCE(a.last_inning, 1) AS last_inning
              FROM pitcher_game_sessions s
              LEFT JOIN (
                SELECT session_id, COUNT(*) AS pitch_count, %s AS last_inning
                FROM pitcher_game_pitches
                GROUP BY session_id
              ) a ON a.session_id = s.id
              WHERE s.user_id = ? AND s.pitcher_report_id = ? AND s.team_id IS NULL
              ORDER BY CASE WHEN s.status = 'active' THEN 0 ELSE 1 END, s.updated_at DESC, s.id DESC
              ",
              last_inning_expr
            ),
            params = list(user_id, pitcher_report_id)
          )
        } else {
          rows <- db_get_query(
            conn,
            sprintf(
              "
              SELECT s.*,
                     COALESCE(a.pitch_count, 0) AS pitch_count,
                     COALESCE(a.last_inning, 1) AS last_inning
              FROM pitcher_game_sessions s
              LEFT JOIN (
                SELECT session_id, COUNT(*) AS pitch_count, %s AS last_inning
                FROM pitcher_game_pitches
                GROUP BY session_id
              ) a ON a.session_id = s.id
              WHERE s.team_id = ? AND s.pitcher_report_id = ?
              ORDER BY CASE WHEN s.status = 'active' THEN 0 ELSE 1 END, s.updated_at DESC, s.id DESC
              ",
              last_inning_expr
            ),
            params = list(as.integer(report_team_id), pitcher_report_id)
          )
        }
        if (!is.data.frame(rows) || nrow(rows) == 0) {
          return(empty_pitcher_game_sessions_df())
        }
        rows
      })
    },
    error = function(e) {
      empty_pitcher_game_sessions_df()
    }
  )
}

create_pitcher_game_session <- function(
  pitcher_report_id,
  user_id,
  team_id = NA_integer_,
  game_date = NA,
  opponent = "",
  batter_side = "R",
  close_existing_active = TRUE
) {
  team_id <- normalize_team_scope(team_id)
  pitcher_report_id <- suppressWarnings(as.integer(pitcher_report_id))
  user_id <- suppressWarnings(as.integer(user_id))
  side <- sanitize_game_entry_batter_side(batter_side, default = "R")
  game_date_txt <- trimws(as.character(game_date))
  if (!nzchar(game_date_txt) || is.na(suppressWarnings(as.Date(game_date_txt)))) {
    game_date_txt <- format(Sys.Date(), "%Y-%m-%d")
  }
  opponent_txt <- trimws(as.character(opponent))

  if (!is.finite(pitcher_report_id) || is.na(pitcher_report_id) || !is.finite(user_id) || is.na(user_id)) {
    return(list(ok = FALSE, msg = "Invalid pitcher report.", session = empty_pitcher_game_sessions_df()))
  }

  tryCatch(
    {
      with_db(function(conn) {
        report_scope <- resolve_pitcher_report_scope_for_game(
          conn = conn,
          pitcher_report_id = pitcher_report_id,
          user_id = user_id,
          team_id = team_id
        )
        if (is.null(report_scope)) {
          return(list(ok = FALSE, msg = "Pitcher report not found.", session = empty_pitcher_game_sessions_df()))
        }
        report_team_id <- normalize_team_scope(report_scope$team_id[[1]])

        if (isTRUE(close_existing_active)) {
          if (is.na(report_team_id)) {
            db_execute(
              conn,
              "
              UPDATE pitcher_game_sessions
              SET status = 'completed', updated_at = CURRENT_TIMESTAMP
              WHERE user_id = ? AND pitcher_report_id = ? AND team_id IS NULL AND status = 'active'
              ",
              params = list(user_id, pitcher_report_id)
            )
          } else {
            db_execute(
              conn,
              "
              UPDATE pitcher_game_sessions
              SET status = 'completed', updated_at = CURRENT_TIMESTAMP
              WHERE team_id = ? AND pitcher_report_id = ? AND status = 'active'
              ",
              params = list(as.integer(report_team_id), pitcher_report_id)
            )
          }
        }

        db_execute(
          conn,
          "
          INSERT INTO pitcher_game_sessions (
            user_id, team_id, pitcher_report_id, game_date, opponent, status, batter_side,
            current_ab, current_balls, current_strikes, current_pitch_number, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, 'active', ?, 1, 0, 0, 0, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
          ",
          params = list(
            user_id,
            if (is.na(report_team_id)) NA_integer_ else as.integer(report_team_id),
            pitcher_report_id,
            game_date_txt,
            opponent_txt,
            side
          )
        )
        session_id <- suppressWarnings(as.integer(db_last_insert_id(conn)))
        if (!is.finite(session_id) || is.na(session_id)) {
          return(list(ok = FALSE, msg = "Could not create game session.", session = empty_pitcher_game_sessions_df()))
        }

        row <- db_get_query(
          conn,
          "SELECT * FROM pitcher_game_sessions WHERE id = ? LIMIT 1",
          params = list(session_id)
        )
        if (!is.data.frame(row) || nrow(row) != 1) {
          row <- empty_pitcher_game_sessions_df()
        }
        list(ok = TRUE, msg = "New game session created.", session = row)
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not create game session:", e$message), session = empty_pitcher_game_sessions_df())
    }
  )
}

update_pitcher_game_session_meta <- function(session_id, user_id, team_id = NA_integer_, game_date = NA, opponent = "", batter_side = "R") {
  team_id <- normalize_team_scope(team_id)
  session_id <- suppressWarnings(as.integer(session_id))
  user_id <- suppressWarnings(as.integer(user_id))
  side <- sanitize_game_entry_batter_side(batter_side, default = "R")
  game_date_txt <- trimws(as.character(game_date))
  if (!nzchar(game_date_txt) || is.na(suppressWarnings(as.Date(game_date_txt)))) {
    game_date_txt <- format(Sys.Date(), "%Y-%m-%d")
  }
  opponent_txt <- trimws(as.character(opponent))

  if (!is.finite(session_id) || is.na(session_id) || !is.finite(user_id) || is.na(user_id)) {
    return(list(ok = FALSE, msg = "Invalid game session."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        session_row <- resolve_pitcher_game_session_scope(conn, session_id = session_id, user_id = user_id, team_id = team_id)
        if (is.null(session_row)) {
          return(list(ok = FALSE, msg = "Game session not found."))
        }
        changed <- if (is.na(team_id)) {
          db_execute(
            conn,
            "
            UPDATE pitcher_game_sessions
            SET game_date = ?, opponent = ?, batter_side = ?, updated_at = CURRENT_TIMESTAMP
            WHERE id = ? AND user_id = ? AND team_id IS NULL
            ",
            params = list(game_date_txt, opponent_txt, side, session_id, user_id)
          )
        } else {
          db_execute(
            conn,
            "
            UPDATE pitcher_game_sessions
            SET game_date = ?, opponent = ?, batter_side = ?, updated_at = CURRENT_TIMESTAMP
            WHERE id = ? AND team_id = ?
            ",
            params = list(game_date_txt, opponent_txt, side, session_id, as.integer(team_id))
          )
        }
        if (changed < 1) {
          return(list(ok = FALSE, msg = "Could not update game session."))
        }
        list(ok = TRUE, msg = "Game session updated.")
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not update game session:", e$message))
    }
  )
}

end_pitcher_game_session <- function(session_id, user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  session_id <- suppressWarnings(as.integer(session_id))
  user_id <- suppressWarnings(as.integer(user_id))
  if (!is.finite(session_id) || is.na(session_id) || !is.finite(user_id) || is.na(user_id)) {
    return(list(ok = FALSE, msg = "Invalid game session."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        session_row <- resolve_pitcher_game_session_scope(conn, session_id = session_id, user_id = user_id, team_id = team_id)
        if (is.null(session_row)) {
          return(list(ok = FALSE, msg = "Game session not found."))
        }
        changed <- if (is.na(team_id)) {
          db_execute(
            conn,
            "
            UPDATE pitcher_game_sessions
            SET status = 'completed', updated_at = CURRENT_TIMESTAMP
            WHERE id = ? AND user_id = ? AND team_id IS NULL
            ",
            params = list(session_id, user_id)
          )
        } else {
          db_execute(
            conn,
            "
            UPDATE pitcher_game_sessions
            SET status = 'completed', updated_at = CURRENT_TIMESTAMP
            WHERE id = ? AND team_id = ?
            ",
            params = list(session_id, as.integer(team_id))
          )
        }
        if (changed < 1) {
          return(list(ok = FALSE, msg = "Could not end game entry."))
        }
        list(ok = TRUE, msg = "Game entry ended and saved.")
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not end game entry:", e$message))
    }
  )
}

get_pitcher_game_pitches <- function(session_id, user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  session_id <- suppressWarnings(as.integer(session_id))
  user_id <- suppressWarnings(as.integer(user_id))
  if (!is.finite(session_id) || is.na(session_id) || !is.finite(user_id) || is.na(user_id)) {
    return(empty_pitcher_game_pitches_df())
  }

  tryCatch(
    {
      with_db(function(conn) {
        session_row <- resolve_pitcher_game_session_scope(conn, session_id = session_id, user_id = user_id, team_id = team_id)
        if (is.null(session_row)) {
          return(empty_pitcher_game_pitches_df())
        }
        rows <- db_get_query(
          conn,
          "
          SELECT *
          FROM pitcher_game_pitches
          WHERE session_id = ?
          ORDER BY pitch_number ASC, id ASC
          ",
          params = list(session_id)
        )
        if (nrow(rows) == 0) {
          return(empty_pitcher_game_pitches_df())
        }
        rows
      })
    },
    error = function(e) {
      empty_pitcher_game_pitches_df()
    }
  )
}

add_pitcher_game_pitch <- function(
  session_id,
  user_id,
  team_id = NA_integer_,
  zone_x,
  zone_y,
  pitch_type,
  pitch_call,
  batted_ball_result = "",
  batted_ball_type = "",
  velocity = NA_real_,
  spot_grade = "not_sure",
  shape_grade = "",
  batter_side = "R",
  inning = 1L
) {
  team_id <- normalize_team_scope(team_id)
  session_id <- suppressWarnings(as.integer(session_id))
  user_id <- suppressWarnings(as.integer(user_id))
  zx <- suppressWarnings(as.numeric(zone_x))
  zy <- suppressWarnings(as.numeric(zone_y))
  pt <- sanitize_game_entry_pitch_type(pitch_type)
  call_key <- sanitize_game_entry_pitch_call(pitch_call)
  bb_result <- sanitize_game_entry_batted_ball_result(batted_ball_result)
  bb_type <- sanitize_game_entry_batted_ball_type(batted_ball_type)
  velo <- suppressWarnings(as.numeric(velocity))
  if (!is.finite(velo)) {
    velo <- NA_real_
  }
  inning_val <- suppressWarnings(as.integer(inning))
  if (!is.finite(inning_val) || is.na(inning_val) || inning_val < 1L) {
    inning_val <- 1L
  }
  spot_key <- sanitize_game_entry_spot_grade(spot_grade)
  side <- sanitize_game_entry_batter_side(batter_side, default = "R")
  shape_txt <- sanitize_game_entry_shape_grade(shape_grade = shape_grade, pitch_type = pt)

  if (!is.finite(session_id) || is.na(session_id) || !is.finite(user_id) || is.na(user_id)) {
    return(list(ok = FALSE, msg = "Invalid game session."))
  }
  if (!is.finite(zx) || !is.finite(zy)) {
    return(list(ok = FALSE, msg = "Pitch location is required."))
  }
  if (!nzchar(call_key)) {
    return(list(ok = FALSE, msg = "Pitch call is required."))
  }
  if (identical(call_key, "batted_ball") && !nzchar(bb_result)) {
    return(list(ok = FALSE, msg = "Batted-ball result is required for balls in play."))
  }
  if (identical(call_key, "batted_ball") && !nzchar(bb_type)) {
    bb_type <- "Unknown"
  }

  tryCatch(
    {
      with_db(function(conn) {
        session_row <- resolve_pitcher_game_session_scope(conn, session_id = session_id, user_id = user_id, team_id = team_id)
        if (is.null(session_row) || nrow(session_row) != 1) {
          return(list(ok = FALSE, msg = "Game session not found."))
        }
        session_status <- tolower(trimws(as.character(session_row$status[[1]])))
        if (!identical(session_status, "active")) {
          return(list(ok = FALSE, msg = "This game has been ended. Start New Game to continue logging."))
        }

        balls_before <- suppressWarnings(as.integer(session_row$current_balls[[1]]))
        strikes_before <- suppressWarnings(as.integer(session_row$current_strikes[[1]]))
        ab_number <- suppressWarnings(as.integer(session_row$current_ab[[1]]))
        pitch_number <- suppressWarnings(as.integer(session_row$current_pitch_number[[1]])) + 1L
        if (!is.finite(balls_before) || is.na(balls_before)) balls_before <- 0L
        if (!is.finite(strikes_before) || is.na(strikes_before)) strikes_before <- 0L
        if (!is.finite(ab_number) || is.na(ab_number) || ab_number < 1L) ab_number <- 1L
        if (!is.finite(pitch_number) || is.na(pitch_number) || pitch_number < 1L) pitch_number <- 1L

        pitch_in_ab_row <- db_get_query(
          conn,
          "
          SELECT COALESCE(MAX(pitch_in_ab), 0) AS max_pitch_in_ab
          FROM pitcher_game_pitches
          WHERE session_id = ? AND ab_number = ?
          ",
          params = list(session_id, ab_number)
        )
        pitch_in_ab <- suppressWarnings(as.integer(pitch_in_ab_row$max_pitch_in_ab[[1]])) + 1L
        if (!is.finite(pitch_in_ab) || is.na(pitch_in_ab) || pitch_in_ab < 1L) pitch_in_ab <- 1L

        balls_after <- balls_before
        strikes_after <- strikes_before
        ab_end_reason <- ""
        if (identical(call_key, "ball")) {
          balls_after <- balls_before + 1L
          if (balls_after >= 4L) {
            ab_end_reason <- "walk"
          }
        } else if (call_key %in% c("called_strike", "swinging_strike")) {
          strikes_after <- strikes_before + 1L
          if (strikes_after >= 3L) {
            ab_end_reason <- "strikeout"
          }
        } else if (identical(call_key, "foul")) {
          if (strikes_before < 2L) {
            strikes_after <- strikes_before + 1L
          }
        } else if (identical(call_key, "hit_by_pitch")) {
          ab_end_reason <- "hit_by_pitch"
        } else if (identical(call_key, "batted_ball")) {
          ab_end_reason <- "batted_ball"
        }

        next_ab <- ab_number
        if (nzchar(ab_end_reason)) {
          balls_after <- 0L
          strikes_after <- 0L
          next_ab <- ab_number + 1L
        }

        db_execute(
          conn,
          "
          INSERT INTO pitcher_game_pitches (
            session_id, user_id, team_id, pitcher_report_id, pitch_number, ab_number, pitch_in_ab,
            inning, batter_side, zone_x, zone_y, pitch_type, pitch_call, batted_ball_result, batted_ball_type, velocity,
            spot_grade, shape_grade, balls_before, strikes_before, balls_after, strikes_after,
            ab_end_reason, created_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
          ",
          params = list(
            session_id,
            user_id,
            if (is.na(team_id)) NA_integer_ else as.integer(team_id),
            suppressWarnings(as.integer(session_row$pitcher_report_id[[1]])),
            pitch_number,
            ab_number,
            pitch_in_ab,
            inning_val,
            side,
            zx,
            zy,
            pt,
            call_key,
            if (nzchar(bb_result)) bb_result else NA_character_,
            if (nzchar(bb_type)) bb_type else NA_character_,
            velo,
            spot_key,
            if (nzchar(shape_txt)) shape_txt else NA_character_,
            balls_before,
            strikes_before,
            balls_after,
            strikes_after,
            if (nzchar(ab_end_reason)) ab_end_reason else NA_character_
          )
        )

        if (is.na(team_id)) {
          db_execute(
            conn,
            "
            UPDATE pitcher_game_sessions
            SET batter_side = ?, current_ab = ?, current_balls = ?, current_strikes = ?,
                current_pitch_number = ?, updated_at = CURRENT_TIMESTAMP
            WHERE id = ? AND user_id = ? AND team_id IS NULL
            ",
            params = list(side, as.integer(next_ab), as.integer(balls_after), as.integer(strikes_after), as.integer(pitch_number), session_id, user_id)
          )
        } else {
          db_execute(
            conn,
            "
            UPDATE pitcher_game_sessions
            SET batter_side = ?, current_ab = ?, current_balls = ?, current_strikes = ?,
                current_pitch_number = ?, updated_at = CURRENT_TIMESTAMP
            WHERE id = ? AND team_id = ?
            ",
            params = list(side, as.integer(next_ab), as.integer(balls_after), as.integer(strikes_after), as.integer(pitch_number), session_id, as.integer(team_id))
          )
        }

        list(
          ok = TRUE,
          msg = "Pitch logged.",
          ab_end = nzchar(ab_end_reason),
          ab_end_reason = if (nzchar(ab_end_reason)) ab_end_reason else "",
          next_ab = as.integer(next_ab),
          balls = as.integer(balls_after),
          strikes = as.integer(strikes_after)
        )
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not log pitch:", e$message))
    }
  )
}

undo_pitcher_game_last_pitch <- function(session_id, user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  session_id <- suppressWarnings(as.integer(session_id))
  user_id <- suppressWarnings(as.integer(user_id))
  if (!is.finite(session_id) || is.na(session_id) || !is.finite(user_id) || is.na(user_id)) {
    return(list(ok = FALSE, msg = "Invalid game session."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        session_row <- resolve_pitcher_game_session_scope(conn, session_id = session_id, user_id = user_id, team_id = team_id)
        if (is.null(session_row) || nrow(session_row) != 1) {
          return(list(ok = FALSE, msg = "Game session not found."))
        }

        latest <- db_get_query(
          conn,
          "
          SELECT *
          FROM pitcher_game_pitches
          WHERE session_id = ?
          ORDER BY pitch_number DESC, id DESC
          LIMIT 1
          ",
          params = list(session_id)
        )
        if (nrow(latest) == 0) {
          return(list(ok = FALSE, msg = "No pitches to undo."))
        }

        db_execute(
          conn,
          "DELETE FROM pitcher_game_pitches WHERE id = ?",
          params = list(as.integer(latest$id[[1]]))
        )

        remain_latest <- db_get_query(
          conn,
          "
          SELECT *
          FROM pitcher_game_pitches
          WHERE session_id = ?
          ORDER BY pitch_number DESC, id DESC
          LIMIT 1
          ",
          params = list(session_id)
        )

        new_ab <- 1L
        new_balls <- 0L
        new_strikes <- 0L
        new_pitch_num <- 0L
        new_side <- sanitize_game_entry_batter_side(session_row$batter_side[[1]], default = "R")

        if (nrow(remain_latest) == 1) {
          new_pitch_num <- suppressWarnings(as.integer(remain_latest$pitch_number[[1]]))
          last_ab <- suppressWarnings(as.integer(remain_latest$ab_number[[1]]))
          ab_end_reason <- trimws(as.character(remain_latest$ab_end_reason[[1]]))
          if (!is.finite(last_ab) || is.na(last_ab) || last_ab < 1L) {
            last_ab <- 1L
          }
          new_ab <- if (nzchar(ab_end_reason)) as.integer(last_ab + 1L) else as.integer(last_ab)
          new_balls <- suppressWarnings(as.integer(remain_latest$balls_after[[1]]))
          new_strikes <- suppressWarnings(as.integer(remain_latest$strikes_after[[1]]))
          if (!is.finite(new_balls) || is.na(new_balls)) new_balls <- 0L
          if (!is.finite(new_strikes) || is.na(new_strikes)) new_strikes <- 0L
          new_side <- sanitize_game_entry_batter_side(remain_latest$batter_side[[1]], default = new_side)
        }

        if (is.na(team_id)) {
          db_execute(
            conn,
            "
            UPDATE pitcher_game_sessions
            SET batter_side = ?, current_ab = ?, current_balls = ?, current_strikes = ?,
                current_pitch_number = ?, updated_at = CURRENT_TIMESTAMP
            WHERE id = ? AND user_id = ? AND team_id IS NULL
            ",
            params = list(new_side, as.integer(new_ab), as.integer(new_balls), as.integer(new_strikes), as.integer(new_pitch_num), session_id, user_id)
          )
        } else {
          db_execute(
            conn,
            "
            UPDATE pitcher_game_sessions
            SET batter_side = ?, current_ab = ?, current_balls = ?, current_strikes = ?,
                current_pitch_number = ?, updated_at = CURRENT_TIMESTAMP
            WHERE id = ? AND team_id = ?
            ",
            params = list(new_side, as.integer(new_ab), as.integer(new_balls), as.integer(new_strikes), as.integer(new_pitch_num), session_id, as.integer(team_id))
          )
        }

        list(ok = TRUE, msg = "Last pitch removed.")
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not undo pitch:", e$message))
    }
  )
}

reset_pitcher_game_session <- function(session_id, user_id, team_id = NA_integer_, clear_meta = TRUE) {
  team_id <- normalize_team_scope(team_id)
  session_id <- suppressWarnings(as.integer(session_id))
  user_id <- suppressWarnings(as.integer(user_id))
  clear_meta <- isTRUE(clear_meta)
  if (!is.finite(session_id) || is.na(session_id) || !is.finite(user_id) || is.na(user_id)) {
    return(list(ok = FALSE, msg = "Invalid game session."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        session_row <- resolve_pitcher_game_session_scope(conn, session_id = session_id, user_id = user_id, team_id = team_id)
        if (is.null(session_row) || nrow(session_row) != 1) {
          return(list(ok = FALSE, msg = "Game session not found."))
        }

        deleted_n <- db_execute(
          conn,
          "DELETE FROM pitcher_game_pitches WHERE session_id = ?",
          params = list(session_id)
        )

        if (is.na(team_id)) {
          if (clear_meta) {
            db_execute(
              conn,
              "
              UPDATE pitcher_game_sessions
              SET game_date = ?, opponent = '', batter_side = 'R',
                  current_ab = 1, current_balls = 0, current_strikes = 0, current_pitch_number = 0,
                  updated_at = CURRENT_TIMESTAMP
              WHERE id = ? AND user_id = ? AND team_id IS NULL
              ",
              params = list(format(Sys.Date(), "%Y-%m-%d"), session_id, user_id)
            )
          } else {
            db_execute(
              conn,
              "
              UPDATE pitcher_game_sessions
              SET batter_side = 'R',
                  current_ab = 1, current_balls = 0, current_strikes = 0, current_pitch_number = 0,
                  updated_at = CURRENT_TIMESTAMP
              WHERE id = ? AND user_id = ? AND team_id IS NULL
              ",
              params = list(session_id, user_id)
            )
          }
        } else {
          if (clear_meta) {
            db_execute(
              conn,
              "
              UPDATE pitcher_game_sessions
              SET game_date = ?, opponent = '', batter_side = 'R',
                  current_ab = 1, current_balls = 0, current_strikes = 0, current_pitch_number = 0,
                  updated_at = CURRENT_TIMESTAMP
              WHERE id = ? AND team_id = ?
              ",
              params = list(format(Sys.Date(), "%Y-%m-%d"), session_id, as.integer(team_id))
            )
          } else {
            db_execute(
              conn,
              "
              UPDATE pitcher_game_sessions
              SET batter_side = 'R',
                  current_ab = 1, current_balls = 0, current_strikes = 0, current_pitch_number = 0,
                  updated_at = CURRENT_TIMESTAMP
              WHERE id = ? AND team_id = ?
              ",
              params = list(session_id, as.integer(team_id))
            )
          }
        }

        list(ok = TRUE, msg = paste0("Game entry reset. Removed ", as.integer(deleted_n), " logged pitch(es)."), deleted_n = as.integer(deleted_n))
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not delete game entry:", e$message))
    }
  )
}

delete_hitter_report <- function(report_id, user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(legacy_delete_hitter_report(report_id, user_id))
  }

  tryCatch(
    {
      delete_report_video_library_for_report("hitter", report_id, user_id, team_id = team_id)
      changed <- with_db(function(conn) {
        if (!user_in_team(conn, user_id, team_id)) {
          return(0)
        }
        db_execute(
          conn,
          "DELETE FROM report_evaluations WHERE team_id = ? AND report_type = 'hitter' AND report_id = ?",
          params = list(as.integer(team_id), as.integer(report_id))
        )
        db_execute(
          conn,
          "DELETE FROM hitter_reports WHERE id = ? AND team_id = ?",
          params = list(as.integer(report_id), as.integer(team_id))
        )
      })
      changed > 0
    },
    error = function(e) {
      FALSE
    }
  )
}

delete_pitcher_report <- function(report_id, user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(legacy_delete_pitcher_report(report_id, user_id))
  }

  tryCatch(
    {
      delete_report_video_library_for_report("pitcher", report_id, user_id, team_id = team_id)
      changed <- with_db(function(conn) {
        if (!user_in_team(conn, user_id, team_id)) {
          return(0)
        }
        db_execute(
          conn,
          "DELETE FROM report_evaluations WHERE team_id = ? AND report_type = 'pitcher' AND report_id = ?",
          params = list(as.integer(team_id), as.integer(report_id))
        )
        db_execute(
          conn,
          "DELETE FROM pitcher_reports WHERE id = ? AND team_id = ?",
          params = list(as.integer(report_id), as.integer(team_id))
        )
      })
      changed > 0
    },
    error = function(e) {
      FALSE
    }
  )
}

get_user_boards <- function(user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(
      tryCatch(
        {
          with_db(function(conn) {
            db_get_query(
              conn,
              "
              SELECT id, board_name, board_order, updated_at
              FROM boards
              WHERE user_id = ? AND team_id IS NULL
              ORDER BY board_order ASC, id ASC
              ",
              params = list(as.integer(user_id))
            )
          })
        },
        error = function(e) {
          data.frame()
        }
      )
    )
  }

  tryCatch(
    {
      with_db(function(conn) {
        if (!user_in_team(conn, user_id, team_id)) {
          return(data.frame())
        }
        db_get_query(
          conn,
          "
          SELECT id, board_name, board_order, updated_at
          FROM boards
          WHERE team_id = ?
          ORDER BY board_order ASC, id ASC
          ",
          params = list(as.integer(team_id))
        )
      })
    },
    error = function(e) {
      data.frame()
    }
  )
}

create_scouting_board <- function(user_id, board_name = NULL, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    if (is.null(board_name)) {
      board_name <- ""
    }
    board_name <- trimws(as.character(board_name))

    return(
      tryCatch(
        {
          with_db(function(conn) {
            boards <- db_get_query(
              conn,
              "
              SELECT id, board_name, board_order
              FROM boards
              WHERE user_id = ? AND team_id IS NULL
              ORDER BY board_order ASC, id ASC
              ",
              params = list(as.integer(user_id))
            )

            if (nchar(board_name) == 0) {
              board_name <- paste("Board", as.integer(nrow(boards) + 1L))
            }

            existing_names <- tolower(trimws(as.character(boards$board_name)))
            if (tolower(board_name) %in% existing_names) {
              return(list(ok = FALSE, msg = "A board with that name already exists."))
            }

            insert_order <- if (nrow(boards) == 0) 1L else as.integer(max(boards$board_order) + 1L)
            db_execute(
              conn,
              "
              INSERT INTO boards (user_id, team_id, board_name, board_order, updated_at)
              VALUES (?, NULL, ?, ?, CURRENT_TIMESTAMP)
              ",
              params = list(as.integer(user_id), board_name, as.integer(insert_order))
            )

            board_id <- db_last_insert_id(conn)

            db_execute(
              conn,
              "
              INSERT INTO board_tiers (user_id, board_id, tier_name, tier_order)
              VALUES (?, ?, 'TIER 1', 1)
              ",
              params = list(as.integer(user_id), as.integer(board_id))
            )

            list(ok = TRUE, msg = "Board created.", board_id = as.integer(board_id))
          })
        },
        error = function(e) {
          list(ok = FALSE, msg = paste("Could not create board:", e$message))
        }
      )
    )
  }

  if (is.null(board_name)) {
    board_name <- ""
  }
  board_name <- trimws(as.character(board_name))

  tryCatch(
    {
      with_db(function(conn) {
        if (!user_in_team(conn, user_id, team_id)) {
          return(list(ok = FALSE, msg = "Team access denied."))
        }

        boards <- db_get_query(
          conn,
          "
          SELECT id, board_name, board_order
          FROM boards
          WHERE team_id = ?
          ORDER BY board_order ASC, id ASC
          ",
          params = list(as.integer(team_id))
        )

        if (nchar(board_name) == 0) {
          board_name <- paste("Board", as.integer(nrow(boards) + 1L))
        }

        existing_names <- tolower(trimws(as.character(boards$board_name)))
        if (tolower(board_name) %in% existing_names) {
          return(list(ok = FALSE, msg = "A board with that name already exists."))
        }

        insert_order <- if (nrow(boards) == 0) 1L else as.integer(max(boards$board_order) + 1L)
        db_execute(
          conn,
          "
          INSERT INTO boards (user_id, team_id, board_name, board_order, updated_at)
          VALUES (?, ?, ?, ?, CURRENT_TIMESTAMP)
          ",
          params = list(as.integer(user_id), as.integer(team_id), board_name, as.integer(insert_order))
        )

        board_id <- db_last_insert_id(conn)

        db_execute(
          conn,
          "
          INSERT INTO board_tiers (user_id, board_id, tier_name, tier_order)
          VALUES (?, ?, 'TIER 1', 1)
          ",
          params = list(as.integer(user_id), as.integer(board_id))
        )

        list(ok = TRUE, msg = "Board created.", board_id = as.integer(board_id))
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not create board:", e$message))
    }
  )
}

rename_scouting_board <- function(user_id, board_id, board_name, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    board_name <- trimws(as.character(board_name))
    if (nchar(board_name) == 0) {
      return(list(ok = FALSE, msg = "Board name cannot be empty."))
    }

    return(
      tryCatch(
        {
          with_db(function(conn) {
            peers <- db_get_query(
              conn,
              "
              SELECT id, board_name
              FROM boards
              WHERE user_id = ? AND team_id IS NULL AND id != ?
              ",
              params = list(as.integer(user_id), as.integer(board_id))
            )

            if (tolower(board_name) %in% tolower(trimws(as.character(peers$board_name)))) {
              return(list(ok = FALSE, msg = "A board with that name already exists."))
            }

            changed <- db_execute(
              conn,
              "
              UPDATE boards
              SET board_name = ?, updated_at = CURRENT_TIMESTAMP
              WHERE id = ? AND user_id = ? AND team_id IS NULL
              ",
              params = list(board_name, as.integer(board_id), as.integer(user_id))
            )

            if (changed == 0) {
              return(list(ok = FALSE, msg = "Board not found."))
            }

            list(ok = TRUE, msg = "Board renamed.")
          })
        },
        error = function(e) {
          list(ok = FALSE, msg = paste("Could not rename board:", e$message))
        }
      )
    )
  }

  board_name <- trimws(as.character(board_name))
  if (nchar(board_name) == 0) {
    return(list(ok = FALSE, msg = "Board name cannot be empty."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        if (!user_in_team(conn, user_id, team_id)) {
          return(list(ok = FALSE, msg = "Team access denied."))
        }

        peers <- db_get_query(
          conn,
          "
          SELECT id, board_name
          FROM boards
          WHERE team_id = ? AND id != ?
          ",
          params = list(as.integer(team_id), as.integer(board_id))
        )

        if (tolower(board_name) %in% tolower(trimws(as.character(peers$board_name)))) {
          return(list(ok = FALSE, msg = "A board with that name already exists."))
        }

        changed <- db_execute(
          conn,
          "
          UPDATE boards
          SET board_name = ?, updated_at = CURRENT_TIMESTAMP
          WHERE id = ? AND team_id = ?
          ",
          params = list(board_name, as.integer(board_id), as.integer(team_id))
        )

        if (changed == 0) {
          return(list(ok = FALSE, msg = "Board not found."))
        }

        list(ok = TRUE, msg = "Board renamed.")
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not rename board:", e$message))
    }
  )
}

ensure_default_board <- function(user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    boards <- get_user_boards(user_id, team_id = NA_integer_)
    if (nrow(boards) == 0) {
      created <- create_scouting_board(user_id, "Board 1", team_id = NA_integer_)
      if (!isTRUE(created$ok)) {
        return(NA_integer_)
      }
      boards <- get_user_boards(user_id, team_id = NA_integer_)
    }

    board_id <- suppressWarnings(as.integer(boards$id[[1]]))
    if (is.na(board_id)) {
      return(NA_integer_)
    }

    ensure_default_board_tiers(user_id, board_id, team_id = NA_integer_)
    return(board_id)
  }

  boards <- get_user_boards(user_id, team_id = team_id)
  if (nrow(boards) == 0) {
    created <- create_scouting_board(user_id, "Board 1", team_id = team_id)
    if (!isTRUE(created$ok)) {
      return(NA_integer_)
    }
    boards <- get_user_boards(user_id, team_id = team_id)
  }

  board_id <- suppressWarnings(as.integer(boards$id[[1]]))
  if (is.na(board_id)) {
    return(NA_integer_)
  }

  ensure_default_board_tiers(user_id, board_id, team_id = team_id)
  board_id
}

get_board_tiers <- function(user_id, board_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(legacy_get_board_tiers(user_id, board_id))
  }

  tryCatch(
    {
      with_db(function(conn) {
        board_row <- resolve_board_scope(conn, board_id, user_id, team_id = team_id)
        if (is.null(board_row)) {
          return(data.frame())
        }

        db_get_query(
          conn,
          "
          SELECT id, tier_name, tier_order
          FROM board_tiers
          WHERE board_id = ?
          ORDER BY tier_order ASC, id ASC
          ",
          params = list(as.integer(board_id))
        )
      })
    },
    error = function(e) {
      data.frame()
    }
  )
}

ensure_default_board_tiers <- function(user_id, board_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(legacy_ensure_default_board_tiers(user_id, board_id))
  }

  tiers <- get_board_tiers(user_id, board_id, team_id = team_id)
  if (nrow(tiers) > 0) {
    return(invisible(TRUE))
  }

  with_db(function(conn) {
    board_row <- resolve_board_scope(conn, board_id, user_id, team_id = team_id)
    if (is.null(board_row)) {
      return(invisible(FALSE))
    }

    db_execute(
      conn,
      "
      INSERT INTO board_tiers (user_id, board_id, tier_name, tier_order)
      VALUES (?, ?, 'TIER 1', 1)
      ",
      params = list(as.integer(user_id), as.integer(board_id))
    )
    invisible(TRUE)
  })

  invisible(TRUE)
}

add_board_tier <- function(user_id, board_id, tier_name, insert_after_tier_id = NULL, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(legacy_add_board_tier(user_id, board_id, tier_name, insert_after_tier_id = insert_after_tier_id))
  }

  tier_name <- trimws(tier_name)
  if (nchar(tier_name) == 0) {
    return(list(ok = FALSE, msg = "Tier name cannot be empty."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        board_row <- resolve_board_scope(conn, board_id, user_id, team_id = team_id)
        if (is.null(board_row)) {
          return(list(ok = FALSE, msg = "Board not found."))
        }

        after_id <- suppressWarnings(as.integer(insert_after_tier_id))
        tiers <- db_get_query(
          conn,
          "
          SELECT id, tier_order
          FROM board_tiers
          WHERE board_id = ?
          ORDER BY tier_order ASC, id ASC
          ",
          params = list(as.integer(board_id))
        )

        if (nrow(tiers) == 0) {
          insert_order <- 1L
        } else if (!is.na(after_id) && identical(after_id, 0L)) {
          insert_order <- 1L
        } else if (is.null(insert_after_tier_id) || is.na(after_id) || !isTRUE(after_id %in% tiers$id)) {
          insert_order <- as.integer(max(tiers$tier_order) + 1L)
        } else {
          insert_after_order <- tiers$tier_order[tiers$id == after_id][[1]]
          insert_order <- as.integer(insert_after_order + 1L)
        }

        db_execute(
          conn,
          "
          UPDATE board_tiers
          SET tier_order = tier_order + 1
          WHERE board_id = ? AND tier_order >= ?
          ",
          params = list(as.integer(board_id), as.integer(insert_order))
        )

        db_execute(
          conn,
          "
          INSERT INTO board_tiers (user_id, board_id, tier_name, tier_order)
          VALUES (?, ?, ?, ?)
          ",
          params = list(as.integer(user_id), as.integer(board_id), tier_name, as.integer(insert_order))
        )

        list(ok = TRUE, msg = "Tier added.")
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not add tier:", e$message))
    }
  )
}

rename_board_tier <- function(user_id, board_id, tier_id, tier_name, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(legacy_rename_board_tier(user_id, board_id, tier_id, tier_name))
  }

  tier_name <- trimws(tier_name)
  if (nchar(tier_name) == 0) {
    return(list(ok = FALSE, msg = "Tier name cannot be empty."))
  }

  tryCatch(
    {
      changed <- with_db(function(conn) {
        board_row <- resolve_board_scope(conn, board_id, user_id, team_id = team_id)
        if (is.null(board_row)) {
          return(0)
        }

        db_execute(
          conn,
          "
          UPDATE board_tiers
          SET tier_name = ?
          WHERE id = ? AND board_id = ?
          ",
          params = list(tier_name, as.integer(tier_id), as.integer(board_id))
        )
      })

      if (changed == 0) {
        return(list(ok = FALSE, msg = "Tier not found."))
      }
      list(ok = TRUE, msg = "Tier renamed.")
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not rename tier:", e$message))
    }
  )
}

delete_board_tier <- function(user_id, board_id, tier_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(legacy_delete_board_tier(user_id, board_id, tier_id))
  }

  tryCatch(
    {
      changed <- with_db(function(conn) {
        board_row <- resolve_board_scope(conn, board_id, user_id, team_id = team_id)
        if (is.null(board_row)) {
          return(0)
        }

        db_execute(
          conn,
          "
          DELETE FROM board_tiers
          WHERE id = ? AND board_id = ?
          ",
          params = list(as.integer(tier_id), as.integer(board_id))
        )
      })

      if (changed == 0) {
        return(list(ok = FALSE, msg = "Tier not found."))
      }

      tiers <- get_board_tiers(user_id, board_id, team_id = team_id)
      if (nrow(tiers) > 0) {
        with_db(function(conn) {
          for (i in seq_len(nrow(tiers))) {
            db_execute(
              conn,
              "
              UPDATE board_tiers
              SET tier_order = ?
              WHERE id = ? AND board_id = ?
              ",
              params = list(as.integer(i), as.integer(tiers$id[[i]]), as.integer(board_id))
            )
          }
        })
      } else {
        ensure_default_board_tiers(user_id, board_id, team_id = team_id)
      }

      list(ok = TRUE, msg = "Tier deleted.")
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not delete tier:", e$message))
    }
  )
}

update_board_tier_order <- function(user_id, board_id, ordered_tier_ids, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(legacy_update_board_tier_order(user_id, board_id, ordered_tier_ids))
  }

  tryCatch(
    {
      ordered_ids <- suppressWarnings(as.integer(ordered_tier_ids))
      ordered_ids <- ordered_ids[!is.na(ordered_ids)]

      tiers <- get_board_tiers(user_id, board_id, team_id = team_id)
      existing_ids <- as.integer(tiers$id)

      if (length(ordered_ids) == 0 || length(existing_ids) == 0) {
        return(list(ok = FALSE, msg = "No tiers available to reorder."))
      }
      if (!setequal(ordered_ids, existing_ids)) {
        return(list(ok = FALSE, msg = "Tier order payload is invalid."))
      }

      with_db(function(conn) {
        board_row <- resolve_board_scope(conn, board_id, user_id, team_id = team_id)
        if (is.null(board_row)) {
          return(invisible(FALSE))
        }

        for (i in seq_along(ordered_ids)) {
          db_execute(
            conn,
            "
            UPDATE board_tiers
            SET tier_order = ?
            WHERE board_id = ? AND id = ?
            ",
            params = list(as.integer(i), as.integer(board_id), as.integer(ordered_ids[[i]]))
          )
        }
        invisible(TRUE)
      })

      list(ok = TRUE, msg = "Tier order updated.")
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not update tier order:", e$message))
    }
  )
}

get_board_rankings <- function(user_id, board_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(legacy_get_board_rankings(user_id, board_id))
  }

  tryCatch(
    {
      with_db(function(conn) {
        board_row <- resolve_board_scope(conn, board_id, user_id, team_id = team_id)
        if (is.null(board_row)) {
          return(data.frame())
        }

        db_get_query(
          conn,
          "
          SELECT report_type, report_id, tier_id, rank_order
          FROM board_rankings
          WHERE board_id = ?
          ORDER BY tier_id ASC, rank_order ASC
          ",
          params = list(as.integer(board_id))
        )
      })
    },
    error = function(e) {
      data.frame()
    }
  )
}

save_board_rankings <- function(user_id, board_id, placements, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(legacy_save_board_rankings(user_id, board_id, placements))
  }

  tryCatch(
    {
      with_db(function(conn) {
        board_row <- resolve_board_scope(conn, board_id, user_id, team_id = team_id)
        if (is.null(board_row)) {
          return(list(ok = FALSE, msg = "Board not found."))
        }

        payload <- prepare_board_rankings_payload(user_id, board_id, placements)

        DBI::dbWithTransaction(conn, {
          db_execute(
            conn,
            "DELETE FROM board_rankings WHERE board_id = ?",
            params = list(as.integer(board_id))
          )

          if (nrow(payload) > 0) {
            DBI::dbAppendTable(conn, "board_rankings", payload)
          }

          db_execute(
            conn,
            "UPDATE boards SET updated_at = CURRENT_TIMESTAMP WHERE id = ? AND team_id = ?",
            params = list(as.integer(board_id), as.integer(team_id))
          )
        })
        list(ok = TRUE, msg = "Board saved.")
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not save board:", e$message))
    }
  )
}

clean_board_rankings <- function(user_id, board_id, valid_players, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.na(team_id)) {
    return(legacy_clean_board_rankings(user_id, board_id, valid_players))
  }

  rankings <- get_board_rankings(user_id, board_id, team_id = team_id)
  if (nrow(rankings) == 0) {
    return(invisible(TRUE))
  }

  if (nrow(valid_players) == 0) {
    save_board_rankings(user_id, board_id, rankings[0, , drop = FALSE], team_id = team_id)
    return(invisible(TRUE))
  }

  valid_keys <- paste(valid_players$report_type, valid_players$report_id, sep = "::")
  ranking_keys <- paste(rankings$report_type, rankings$report_id, sep = "::")
  keep <- ranking_keys %in% valid_keys
  if (all(keep)) {
    return(invisible(TRUE))
  }

  placements <- rankings[keep, , drop = FALSE]
  save_board_rankings(user_id, board_id, placements, team_id = team_id)
  invisible(TRUE)
}

empty_roster_placeholder_players_df <- function() {
  data.frame(
    id = integer(0),
    player_name = character(0),
    position = character(0),
    organization = character(0),
    level = character(0),
    pitcher_role = character(0),
    created_at = character(0),
    updated_at = character(0),
    stringsAsFactors = FALSE
  )
}

normalize_roster_limits <- function(total_limit, pitcher_limit) {
  total <- suppressWarnings(as.integer(total_limit))
  pitchers <- suppressWarnings(as.integer(pitcher_limit))
  total <- if (length(total) == 0) NA_integer_ else total[[1]]
  pitchers <- if (length(pitchers) == 0) NA_integer_ else pitchers[[1]]
  if (is.na(total) || total < 1L) total <- 26L
  if (is.na(pitchers) || pitchers < 0L) pitchers <- 14L
  if (pitchers > total) pitchers <- total
  list(total = as.integer(total), pitchers = as.integer(pitchers))
}

normalize_roster_layout_payload <- function(layout) {
  out <- list(slots = list(), unassigned = character(0))
  if (!is.list(layout)) {
    return(out)
  }

  slots <- layout$slots
  if (is.list(slots)) {
    slot_names <- names(slots)
    if (length(slot_names) > 0) {
      clean_slots <- vector("list", length(slot_names))
      names(clean_slots) <- slot_names
      for (i in seq_along(slot_names)) {
        values <- as.character(slots[[i]])
        values <- values[!is.na(values) & nzchar(trimws(values))]
        clean_slots[[i]] <- values
      }
      out$slots <- clean_slots
    }
  }

  values <- as.character(layout$unassigned)
  values <- values[!is.na(values) & nzchar(trimws(values))]
  out$unassigned <- values
  out
}

resolve_roster_board_scope <- function(conn, roster_board_id, user_id, team_id = NA_integer_) {
  roster_board_id <- suppressWarnings(as.integer(roster_board_id))
  user_id <- suppressWarnings(as.integer(user_id))
  team_id <- normalize_team_scope(team_id)

  if (is.na(roster_board_id) || is.na(user_id)) {
    return(NULL)
  }

  if (is.na(team_id)) {
    row <- db_get_query(
      conn,
      "
      SELECT id, user_id, team_id
      FROM roster_boards
      WHERE id = ? AND user_id = ? AND team_id IS NULL
      ",
      params = list(roster_board_id, user_id)
    )
    if (nrow(row) != 1) {
      return(NULL)
    }
    return(row)
  }

  if (!user_in_team(conn, user_id, team_id)) {
    return(NULL)
  }

  row <- db_get_query(
    conn,
    "
    SELECT id, user_id, team_id
    FROM roster_boards
    WHERE id = ? AND team_id = ?
    ",
    params = list(roster_board_id, as.integer(team_id))
  )
  if (nrow(row) != 1) {
    return(NULL)
  }

  row
}

get_user_roster_boards <- function(user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  tryCatch(
    {
      with_db(function(conn) {
        if (is.na(team_id)) {
          return(
            db_get_query(
              conn,
              "
              SELECT id, roster_name, roster_order, roster_limit_total, roster_limit_pitchers, updated_at
              FROM roster_boards
              WHERE user_id = ? AND team_id IS NULL
              ORDER BY roster_order ASC, id ASC
              ",
              params = list(as.integer(user_id))
            )
          )
        }

        if (!user_in_team(conn, user_id, team_id)) {
          return(data.frame())
        }

        db_get_query(
          conn,
          "
          SELECT id, roster_name, roster_order, roster_limit_total, roster_limit_pitchers, updated_at
          FROM roster_boards
          WHERE team_id = ?
          ORDER BY roster_order ASC, id ASC
          ",
          params = list(as.integer(team_id))
        )
      })
    },
    error = function(e) {
      data.frame()
    }
  )
}

create_roster_board <- function(user_id, roster_name = NULL, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  if (is.null(roster_name)) {
    roster_name <- ""
  }
  roster_name <- trimws(as.character(roster_name))

  tryCatch(
    {
      with_db(function(conn) {
        if (!is.na(team_id) && !user_in_team(conn, user_id, team_id)) {
          return(list(ok = FALSE, msg = "Team access denied."))
        }

        if (is.na(team_id)) {
          rows <- db_get_query(
            conn,
            "
            SELECT id, roster_name, roster_order
            FROM roster_boards
            WHERE user_id = ? AND team_id IS NULL
            ORDER BY roster_order ASC, id ASC
            ",
            params = list(as.integer(user_id))
          )
        } else {
          rows <- db_get_query(
            conn,
            "
            SELECT id, roster_name, roster_order
            FROM roster_boards
            WHERE team_id = ?
            ORDER BY roster_order ASC, id ASC
            ",
            params = list(as.integer(team_id))
          )
        }

        if (!nzchar(roster_name)) {
          roster_name <- paste("Roster", as.integer(nrow(rows) + 1L))
        }

        existing_names <- tolower(trimws(as.character(rows$roster_name)))
        if (tolower(roster_name) %in% existing_names) {
          return(list(ok = FALSE, msg = "A roster with that name already exists."))
        }

        insert_order <- if (nrow(rows) == 0) 1L else as.integer(max(rows$roster_order, na.rm = TRUE) + 1L)
        if (is.na(team_id)) {
          db_execute(
            conn,
            "
            INSERT INTO roster_boards (user_id, team_id, roster_name, roster_order, roster_limit_total, roster_limit_pitchers, layout_json, updated_at)
            VALUES (?, NULL, ?, ?, 26, 14, NULL, CURRENT_TIMESTAMP)
            ",
            params = list(as.integer(user_id), roster_name, as.integer(insert_order))
          )
        } else {
          db_execute(
            conn,
            "
            INSERT INTO roster_boards (user_id, team_id, roster_name, roster_order, roster_limit_total, roster_limit_pitchers, layout_json, updated_at)
            VALUES (?, ?, ?, ?, 26, 14, NULL, CURRENT_TIMESTAMP)
            ",
            params = list(as.integer(user_id), as.integer(team_id), roster_name, as.integer(insert_order))
          )
        }

        list(ok = TRUE, msg = "Roster created.", roster_board_id = as.integer(db_last_insert_id(conn)))
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not create roster:", e$message))
    }
  )
}

rename_roster_board <- function(user_id, roster_board_id, roster_name, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  roster_name <- trimws(as.character(roster_name))
  if (!nzchar(roster_name)) {
    return(list(ok = FALSE, msg = "Roster name cannot be empty."))
  }

  tryCatch(
    {
      with_db(function(conn) {
        board_row <- resolve_roster_board_scope(conn, roster_board_id, user_id, team_id = team_id)
        if (is.null(board_row)) {
          return(list(ok = FALSE, msg = "Roster not found."))
        }

        if (is.na(team_id)) {
          peers <- db_get_query(
            conn,
            "
            SELECT roster_name
            FROM roster_boards
            WHERE user_id = ? AND team_id IS NULL AND id != ?
            ",
            params = list(as.integer(user_id), as.integer(roster_board_id))
          )
        } else {
          peers <- db_get_query(
            conn,
            "
            SELECT roster_name
            FROM roster_boards
            WHERE team_id = ? AND id != ?
            ",
            params = list(as.integer(team_id), as.integer(roster_board_id))
          )
        }

        if (tolower(roster_name) %in% tolower(trimws(as.character(peers$roster_name)))) {
          return(list(ok = FALSE, msg = "A roster with that name already exists."))
        }

        if (is.na(team_id)) {
          changed <- db_execute(
            conn,
            "
            UPDATE roster_boards
            SET roster_name = ?, updated_at = CURRENT_TIMESTAMP
            WHERE id = ? AND user_id = ? AND team_id IS NULL
            ",
            params = list(roster_name, as.integer(roster_board_id), as.integer(user_id))
          )
        } else {
          changed <- db_execute(
            conn,
            "
            UPDATE roster_boards
            SET roster_name = ?, updated_at = CURRENT_TIMESTAMP
            WHERE id = ? AND team_id = ?
            ",
            params = list(roster_name, as.integer(roster_board_id), as.integer(team_id))
          )
        }

        if (isTRUE(changed == 0)) {
          return(list(ok = FALSE, msg = "Roster not found."))
        }
        list(ok = TRUE, msg = "Roster renamed.")
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not rename roster:", e$message))
    }
  )
}

ensure_default_roster_board <- function(user_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  boards <- get_user_roster_boards(user_id, team_id = team_id)
  if (!is.data.frame(boards) || nrow(boards) == 0) {
    created <- create_roster_board(user_id, "Roster 1", team_id = team_id)
    if (!isTRUE(created$ok)) {
      return(NA_integer_)
    }
    boards <- get_user_roster_boards(user_id, team_id = team_id)
  }

  out <- suppressWarnings(as.integer(boards$id[[1]]))
  if (length(out) == 0 || is.na(out)) {
    return(NA_integer_)
  }
  out
}

get_roster_board_state <- function(user_id, roster_board_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  tryCatch(
    {
      with_db(function(conn) {
        board_row <- resolve_roster_board_scope(conn, roster_board_id, user_id, team_id = team_id)
        if (is.null(board_row)) {
          return(list(
            ok = FALSE,
            msg = "Roster not found.",
            roster_name = "",
            roster_limit_total = 26L,
            roster_limit_pitchers = 14L,
            layout = list(slots = list(), unassigned = character(0))
          ))
        }

        if (is.na(team_id)) {
          row <- db_get_query(
            conn,
            "
            SELECT roster_name, roster_limit_total, roster_limit_pitchers, layout_json
            FROM roster_boards
            WHERE id = ? AND user_id = ? AND team_id IS NULL
            ",
            params = list(as.integer(roster_board_id), as.integer(user_id))
          )
        } else {
          row <- db_get_query(
            conn,
            "
            SELECT roster_name, roster_limit_total, roster_limit_pitchers, layout_json
            FROM roster_boards
            WHERE id = ? AND team_id = ?
            ",
            params = list(as.integer(roster_board_id), as.integer(team_id))
          )
        }

        if (nrow(row) != 1) {
          return(list(
            ok = FALSE,
            msg = "Roster not found.",
            roster_name = "",
            roster_limit_total = 26L,
            roster_limit_pitchers = 14L,
            layout = list(slots = list(), unassigned = character(0))
          ))
        }

        limits <- normalize_roster_limits(row$roster_limit_total[[1]], row$roster_limit_pitchers[[1]])
        layout_raw <- trimws(as.character(row$layout_json[[1]]))
        layout <- list(slots = list(), unassigned = character(0))
        if (nzchar(layout_raw)) {
          parsed <- tryCatch(
            jsonlite::fromJSON(layout_raw, simplifyVector = FALSE),
            error = function(e) NULL
          )
          layout <- normalize_roster_layout_payload(parsed)
        }

        list(
          ok = TRUE,
          msg = "Roster loaded.",
          roster_name = as.character(row$roster_name[[1]]),
          roster_limit_total = limits$total,
          roster_limit_pitchers = limits$pitchers,
          layout = layout
        )
      })
    },
    error = function(e) {
      list(
        ok = FALSE,
        msg = paste("Could not load roster:", e$message),
        roster_name = "",
        roster_limit_total = 26L,
        roster_limit_pitchers = 14L,
        layout = list(slots = list(), unassigned = character(0))
      )
    }
  )
}

save_roster_board_state <- function(
  user_id,
  roster_board_id,
  layout,
  roster_limit_total = 26L,
  roster_limit_pitchers = 14L,
  team_id = NA_integer_
) {
  team_id <- normalize_team_scope(team_id)
  limits <- normalize_roster_limits(roster_limit_total, roster_limit_pitchers)
  clean_layout <- normalize_roster_layout_payload(layout)
  layout_json <- as.character(
    jsonlite::toJSON(clean_layout, auto_unbox = TRUE, null = "null")
  )

  tryCatch(
    {
      with_db(function(conn) {
        board_row <- resolve_roster_board_scope(conn, roster_board_id, user_id, team_id = team_id)
        if (is.null(board_row)) {
          return(list(ok = FALSE, msg = "Roster not found."))
        }

        if (is.na(team_id)) {
          changed <- db_execute(
            conn,
            "
            UPDATE roster_boards
            SET roster_limit_total = ?, roster_limit_pitchers = ?, layout_json = ?, updated_at = CURRENT_TIMESTAMP
            WHERE id = ? AND user_id = ? AND team_id IS NULL
            ",
            params = list(
              as.integer(limits$total),
              as.integer(limits$pitchers),
              layout_json,
              as.integer(roster_board_id),
              as.integer(user_id)
            )
          )
        } else {
          changed <- db_execute(
            conn,
            "
            UPDATE roster_boards
            SET roster_limit_total = ?, roster_limit_pitchers = ?, layout_json = ?, updated_at = CURRENT_TIMESTAMP
            WHERE id = ? AND team_id = ?
            ",
            params = list(
              as.integer(limits$total),
              as.integer(limits$pitchers),
              layout_json,
              as.integer(roster_board_id),
              as.integer(team_id)
            )
          )
        }

        if (isTRUE(changed == 0)) {
          return(list(ok = FALSE, msg = "Roster not found."))
        }

        list(ok = TRUE, msg = "Roster saved.")
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not save roster:", e$message))
    }
  )
}

get_roster_placeholder_players <- function(user_id, roster_board_id, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)
  tryCatch(
    {
      with_db(function(conn) {
        board_row <- resolve_roster_board_scope(conn, roster_board_id, user_id, team_id = team_id)
        if (is.null(board_row)) {
          return(empty_roster_placeholder_players_df())
        }

        if (is.na(team_id)) {
          rows <- db_get_query(
            conn,
            "
            SELECT id, player_name, position, organization, level, pitcher_role, created_at, updated_at
            FROM roster_placeholder_players
            WHERE roster_board_id = ? AND user_id = ? AND team_id IS NULL
            ORDER BY LOWER(player_name) ASC, id ASC
            ",
            params = list(as.integer(roster_board_id), as.integer(user_id))
          )
        } else {
          rows <- db_get_query(
            conn,
            "
            SELECT id, player_name, position, organization, level, pitcher_role, created_at, updated_at
            FROM roster_placeholder_players
            WHERE roster_board_id = ? AND team_id = ?
            ORDER BY LOWER(player_name) ASC, id ASC
            ",
            params = list(as.integer(roster_board_id), as.integer(team_id))
          )
        }

        if (!is.data.frame(rows) || nrow(rows) == 0) {
          return(empty_roster_placeholder_players_df())
        }

        rows
      })
    },
    error = function(e) {
      empty_roster_placeholder_players_df()
    }
  )
}

add_roster_placeholder_players_bulk <- function(user_id, roster_board_id, players, team_id = NA_integer_) {
  team_id <- normalize_team_scope(team_id)

  if (!is.data.frame(players) || nrow(players) == 0) {
    return(list(ok = FALSE, msg = "No players to add.", added = 0L, skipped = 0L))
  }

  required_cols <- c("player_name", "position", "organization", "level", "pitcher_role")
  for (col in required_cols) {
    if (!(col %in% names(players))) {
      players[[col]] <- ""
    }
  }

  players$player_name <- trimws(as.character(players$player_name))
  players$position <- trimws(as.character(players$position))
  players$organization <- trimws(as.character(players$organization))
  players$level <- trimws(as.character(players$level))
  players$pitcher_role <- tolower(trimws(as.character(players$pitcher_role)))
  players <- players[nzchar(players$player_name), required_cols, drop = FALSE]

  if (nrow(players) == 0) {
    return(list(ok = FALSE, msg = "No valid player names found.", added = 0L, skipped = 0L))
  }

  signature_for <- function(df) {
    paste(
      tolower(trimws(as.character(df$player_name))),
      tolower(trimws(as.character(df$position))),
      tolower(trimws(as.character(df$organization))),
      tolower(trimws(as.character(df$level))),
      tolower(trimws(as.character(df$pitcher_role))),
      sep = "||"
    )
  }

  tryCatch(
    {
      with_db(function(conn) {
        board_row <- resolve_roster_board_scope(conn, roster_board_id, user_id, team_id = team_id)
        if (is.null(board_row)) {
          return(list(ok = FALSE, msg = "Roster not found.", added = 0L, skipped = 0L))
        }

        if (is.na(team_id)) {
          existing <- db_get_query(
            conn,
            "
            SELECT player_name, position, organization, level, pitcher_role
            FROM roster_placeholder_players
            WHERE roster_board_id = ? AND user_id = ? AND team_id IS NULL
            ",
            params = list(as.integer(roster_board_id), as.integer(user_id))
          )
        } else {
          existing <- db_get_query(
            conn,
            "
            SELECT player_name, position, organization, level, pitcher_role
            FROM roster_placeholder_players
            WHERE roster_board_id = ? AND team_id = ?
            ",
            params = list(as.integer(roster_board_id), as.integer(team_id))
          )
        }
        if (!is.data.frame(existing) || nrow(existing) == 0) {
          existing <- data.frame(
            player_name = character(0),
            position = character(0),
            organization = character(0),
            level = character(0),
            pitcher_role = character(0),
            stringsAsFactors = FALSE
          )
        }
        existing_sig <- if (nrow(existing) == 0) character(0) else signature_for(existing)
        incoming_sig <- signature_for(players)
        keep <- !(incoming_sig %in% existing_sig)
        to_add <- players[keep, , drop = FALSE]

        added <- 0L
        if (nrow(to_add) > 0) {
          for (i in seq_len(nrow(to_add))) {
            row <- to_add[i, , drop = FALSE]
            if (is.na(team_id)) {
              db_execute(
                conn,
                "
                INSERT INTO roster_placeholder_players (user_id, team_id, roster_board_id, player_name, position, organization, level, pitcher_role, created_at, updated_at)
                VALUES (?, NULL, ?, ?, ?, ?, ?, ?, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
                ",
                params = list(
                  as.integer(user_id),
                  as.integer(roster_board_id),
                  as.character(row$player_name[[1]]),
                  as.character(row$position[[1]]),
                  as.character(row$organization[[1]]),
                  as.character(row$level[[1]]),
                  as.character(row$pitcher_role[[1]])
                )
              )
            } else {
              db_execute(
                conn,
                "
                INSERT INTO roster_placeholder_players (user_id, team_id, roster_board_id, player_name, position, organization, level, pitcher_role, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)
                ",
                params = list(
                  as.integer(user_id),
                  as.integer(team_id),
                  as.integer(roster_board_id),
                  as.character(row$player_name[[1]]),
                  as.character(row$position[[1]]),
                  as.character(row$organization[[1]]),
                  as.character(row$level[[1]]),
                  as.character(row$pitcher_role[[1]])
                )
              )
            }
          }
          added <- as.integer(nrow(to_add))
        }

        db_execute(
          conn,
          "
          UPDATE roster_boards
          SET updated_at = CURRENT_TIMESTAMP
          WHERE id = ?
          ",
          params = list(as.integer(roster_board_id))
        )

        skipped <- as.integer(nrow(players) - added)
        list(ok = TRUE, msg = sprintf("Added %d placeholder player(s).", added), added = added, skipped = skipped)
      })
    },
    error = function(e) {
      list(ok = FALSE, msg = paste("Could not add placeholder players:", e$message), added = 0L, skipped = 0L)
    }
  )
}

init_selfscout_db()
