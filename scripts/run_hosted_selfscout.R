#!/usr/bin/env Rscript

port <- suppressWarnings(as.integer(Sys.getenv("PORT", "3838")))
if (is.na(port) || port < 1L || port > 65535L) {
  port <- 3838L
}

host <- trimws(Sys.getenv("HOST", "0.0.0.0"))
if (!nzchar(host)) {
  host <- "0.0.0.0"
}

if (!nzchar(Sys.getenv("SELFSCOUT_DISABLE_LOCAL_SECRETS", ""))) {
  Sys.setenv(SELFSCOUT_DISABLE_LOCAL_SECRETS = "1")
}

if (!nzchar(Sys.getenv("SELFSCOUT_ALLOW_EPHEMERAL", ""))) {
  Sys.setenv(SELFSCOUT_ALLOW_EPHEMERAL = "0")
}

weak_secret_override <- tolower(trimws(Sys.getenv("SELFSCOUT_ALLOW_WEAK_SECRETS", "0"))) %in% c("1", "true", "yes", "y")
password_salt <- trimws(Sys.getenv("SELFSCOUT_PASSWORD_SALT", ""))
if (!weak_secret_override && (!nzchar(password_salt) || identical(password_salt, "change_me_for_production"))) {
  stop("Missing strong SELFSCOUT_PASSWORD_SALT. Set a long random secret before hosted launch.")
}

db_backend <- tolower(trimws(Sys.getenv("SELFSCOUT_DB_BACKEND", "sqlite")))
db_url <- trimws(Sys.getenv("SELFSCOUT_DB_URL", Sys.getenv("DATABASE_URL", "")))
if (db_backend %in% c("postgres", "postgresql", "supabase") && !nzchar(db_url)) {
  host_set <- nzchar(trimws(Sys.getenv("SELFSCOUT_DB_HOST", "")))
  user_set <- nzchar(trimws(Sys.getenv("SELFSCOUT_DB_USER", "")))
  pass_set <- nzchar(trimws(Sys.getenv("SELFSCOUT_DB_PASSWORD", "")))
  name_set <- nzchar(trimws(Sys.getenv("SELFSCOUT_DB_NAME", "")))
  if (!(host_set && user_set && pass_set && name_set)) {
    stop("Postgres backend selected but no SELFSCOUT_DB_URL/DATABASE_URL and incomplete SELFSCOUT_DB_* components.")
  }
}

message(sprintf("Starting SelfScout hosted web app on %s:%d", host, port))
shiny::runApp(".", host = host, port = port, launch.browser = FALSE)
