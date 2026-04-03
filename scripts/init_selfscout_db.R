#!/usr/bin/env Rscript

args <- commandArgs(trailingOnly = TRUE)
if (length(args) < 2) {
  cat("Usage: Rscript scripts/init_selfscout_db.R <username> <password>\n")
  quit(save = "no", status = 1)
}

get_script_path <- function() {
  cmd <- commandArgs(trailingOnly = FALSE)
  file_arg <- "--file="
  file_match <- cmd[grepl(file_arg, cmd)]

  if (length(file_match) == 0) {
    return(normalizePath(getwd(), mustWork = TRUE))
  }

  normalizePath(sub(file_arg, "", file_match[[1]]), mustWork = TRUE)
}

script_path <- get_script_path()
project_dir <- normalizePath(file.path(dirname(script_path), ".."), mustWork = TRUE)
setwd(project_dir)

source("GlobalSelfScout.R", local = TRUE)

username <- args[[1]]
password <- args[[2]]

created <- create_user(username, password)

if (!isTRUE(created$ok)) {
  cat(created$msg, "\n")
  quit(save = "no", status = 1)
}

cat("User created:", username, "\n")
if (!is.null(created$recovery_key) && nzchar(trimws(as.character(created$recovery_key)))) {
  cat("Recovery key:", as.character(created$recovery_key), "\n")
}
