#!/usr/bin/env Rscript

suppressPackageStartupMessages({
  library(shiny)
})

get_script_path <- function() {
  cmd <- commandArgs(trailingOnly = FALSE)
  file_arg <- "--file="
  file_match <- cmd[grepl(file_arg, cmd)]
  if (length(file_match) == 0) {
    return(normalizePath(getwd(), mustWork = TRUE))
  }
  normalizePath(sub(file_arg, "", file_match[[1]]), mustWork = TRUE)
}

quit_with <- function(msg, status = 1L) {
  cat(msg, "\n")
  quit(save = "no", status = as.integer(status))
}

script_path <- get_script_path()
project_dir <- normalizePath(file.path(dirname(script_path), ".."), mustWork = TRUE)
setwd(project_dir)

source("GlobalSelfScout.R", local = TRUE)
source("ServerSelfScout.R", local = TRUE)

account_summary <- with_db(function(conn) {
  dupes <- db_get_query(
    conn,
    "
    SELECT LOWER(TRIM(username)) AS username_key, COUNT(*) AS row_count
    FROM users
    GROUP BY LOWER(TRIM(username))
    HAVING COUNT(*) > 1
    ORDER BY row_count DESC, username_key ASC
    "
  )

  bad_password_rows <- db_get_query(
    conn,
    "
    SELECT COUNT(*) AS row_count
    FROM users
    WHERE password_hash IS NULL OR TRIM(password_hash) = ''
    "
  )

  unlocked_users <- db_get_query(
    conn,
    "
    SELECT
      u.id AS user_id,
      u.username
    FROM users u
    WHERE COALESCE(u.is_locked, 0) = 0
      AND TRIM(COALESCE(u.username, '')) != ''
    ORDER BY LOWER(TRIM(u.username)) ASC, u.id ASC
    "
  )

  list(
    dupes = dupes,
    bad_password_count = suppressWarnings(as.integer(bad_password_rows$row_count[[1]])),
    unlocked_users = unlocked_users
  )
})

if (!is.data.frame(account_summary$dupes) || nrow(account_summary$dupes) > 0) {
  keys <- if (is.data.frame(account_summary$dupes) && nrow(account_summary$dupes) > 0) {
    paste(as.character(account_summary$dupes$username_key), collapse = ", ")
  } else {
    "unknown"
  }
  quit_with(paste0("FAILED: Duplicate case-insensitive usernames detected: ", keys), status = 1L)
}

if (is.na(account_summary$bad_password_count) || account_summary$bad_password_count > 0) {
  quit_with(
    paste0("FAILED: Found ", as.integer(account_summary$bad_password_count), " account(s) with missing/blank password hash."),
    status = 1L
  )
}

if (!is.data.frame(account_summary$unlocked_users) || nrow(account_summary$unlocked_users) == 0) {
  quit_with("FAILED: Could not find any unlocked account for auth smoke test.", status = 1L)
}

auth_smoke_limit <- suppressWarnings(as.integer(trimws(Sys.getenv("SELFSCOUT_AUTH_SMOKE_LIMIT", "30"))))
if (is.na(auth_smoke_limit) || auth_smoke_limit < 1L) {
  auth_smoke_limit <- 30L
}

users_to_test <- unique(data.frame(
  user_id = suppressWarnings(as.integer(account_summary$unlocked_users$user_id)),
  username = trimws(as.character(account_summary$unlocked_users$username)),
  stringsAsFactors = FALSE
))
users_to_test <- users_to_test[!is.na(users_to_test$user_id) & users_to_test$user_id > 0 & nzchar(users_to_test$username), , drop = FALSE]

if (nrow(users_to_test) == 0) {
  quit_with("FAILED: Unlocked account rows are invalid.", status = 1L)
}

priority_usernames <- c("jmstaph")
priority_idx <- which(tolower(users_to_test$username) %in% priority_usernames)
ordered_idx <- unique(c(priority_idx, seq_len(nrow(users_to_test))))
if (length(ordered_idx) == 0) {
  quit_with("FAILED: Could not construct auth smoke order.", status = 1L)
}

max_rows <- min(length(ordered_idx), as.integer(auth_smoke_limit))
users_to_test <- users_to_test[ordered_idx[seq_len(max_rows)], , drop = FALSE]
rownames(users_to_test) <- NULL

token_rows <- data.frame(
  user_id = integer(0),
  username = character(0),
  token = character(0),
  stringsAsFactors = FALSE
)
token_issue_failures <- character(0)
for (i in seq_len(nrow(users_to_test))) {
  user_id <- as.integer(users_to_test$user_id[[i]])
  username <- as.character(users_to_test$username[[i]])
  issued <- issue_persistent_session_token(user_id)
  if (!isTRUE(issued$ok) || is.null(issued$token) || !nzchar(trimws(as.character(issued$token)))) {
    token_issue_failures <- c(token_issue_failures, sprintf("%s (#%s)", username, user_id))
    next
  }
  token_rows <- rbind(
    token_rows,
    data.frame(
      user_id = user_id,
      username = username,
      token = trimws(as.character(issued$token)),
      stringsAsFactors = FALSE
    )
  )
}

if (length(token_issue_failures) > 0) {
  quit_with(
    paste0(
      "FAILED: Could not issue persistent tokens for: ",
      paste(token_issue_failures, collapse = ", ")
    ),
    status = 1L
  )
}

if (nrow(token_rows) == 0) {
  quit_with("FAILED: No valid session tokens were issued for auth smoke testing.", status = 1L)
}

allowed_warning_patterns <- c("plotly_click")
unexpected_warnings <- character(0)

run_ok <- tryCatch(
  {
    withCallingHandlers(
      {
        testServer(selfscout_server, {
          # Validate malformed auth payloads do not crash complete_login().
          malformed_rows <- list(
            data.frame(id = integer(0), stringsAsFactors = FALSE),
            data.frame(id = 123L, stringsAsFactors = FALSE),
            data.frame(id = 123L, username = "", stringsAsFactors = FALSE),
            data.frame(id = NA_integer_, username = "bad", stringsAsFactors = FALSE),
            data.frame(id = 123L, username = "bad", is_locked = 1L, stringsAsFactors = FALSE)
          )
          for (row in malformed_rows) {
            res <- tryCatch(
              complete_login(user_row = row, show_notice = FALSE),
              error = function(e) e
            )
            if (inherits(res, "error")) {
              stop(paste0("complete_login crashed on malformed row: ", conditionMessage(res)))
            }
          }
          auth$is_logged_in <- FALSE
          auth$user_id <- NA_integer_
          auth$username <- NULL

          for (i in seq_len(nrow(token_rows))) {
            token <- as.character(token_rows$token[[i]])
            expected_user_id <- as.integer(token_rows$user_id[[i]])
            expected_username <- as.character(token_rows$username[[i]])

            session$setInputs(resume_session_token = list(token = token, nonce = as.integer(Sys.time()) + i))
            session$flushReact()
            session$setInputs(resume_session_token = c(token, "extra"))
            session$flushReact()

            if (!isTRUE(auth$is_logged_in)) {
              stop(sprintf("Session restore failed for %s (#%s): login flag false.", expected_username, expected_user_id))
            }
            if (!identical(as.integer(auth$user_id), expected_user_id)) {
              stop(sprintf("Session restore user mismatch for %s (#%s).", expected_username, expected_user_id))
            }

            # Guard against workspace select races and malformed values.
            session$setInputs(workspace_scope = character(0))
            session$flushReact()
            session$setInputs(workspace_scope = c("personal", "team_999999"))
            session$flushReact()
            session$setInputs(workspace_scope = "team_999999")
            session$flushReact()
            session$setInputs(workspace_scope = "personal")
            session$flushReact()

            # Exercise key post-login account navigation paths.
            session$setInputs(go_view_roster_builder_btn = i)
            session$flushReact()
            session$setInputs(go_view_boards_btn = i)
            session$flushReact()
            session$setInputs(go_account_settings_btn = i)
            session$flushReact()
            session$setInputs(go_main_btn = i)
            session$flushReact()
            session$setInputs(logout_btn = i)
            session$flushReact()

            if (isTRUE(auth$is_logged_in)) {
              stop(sprintf("Logout failed to clear auth state for %s (#%s).", expected_username, expected_user_id))
            }
          }
        })
      },
      warning = function(w) {
        msg <- conditionMessage(w)
        is_allowed <- any(vapply(allowed_warning_patterns, function(pattern) grepl(pattern, msg, fixed = TRUE), logical(1)))
        if (!is_allowed) {
          unexpected_warnings <<- c(unexpected_warnings, msg)
        }
        invokeRestart("muffleWarning")
      }
    )

    TRUE
  },
  error = function(e) {
    cat("FAILED: Auth smoke test crashed:", conditionMessage(e), "\n")
    FALSE
  }
)

if (!isTRUE(run_ok)) {
  for (uid in suppressWarnings(as.integer(token_rows$user_id))) {
    if (!is.na(uid) && uid > 0) {
      revoke_user_session_tokens(uid)
    }
  }
  quit(save = "no", status = 1L)
}

if (length(unexpected_warnings) > 0) {
  for (uid in suppressWarnings(as.integer(token_rows$user_id))) {
    if (!is.na(uid) && uid > 0) {
      revoke_user_session_tokens(uid)
    }
  }
  quit_with(
    paste0(
      "FAILED: Unexpected warnings during auth smoke test: ",
      paste(unique(unexpected_warnings), collapse = " | ")
    ),
    status = 1L
  )
}

for (uid in suppressWarnings(as.integer(token_rows$user_id))) {
  if (!is.na(uid) && uid > 0) {
    revoke_user_session_tokens(uid)
  }
}

cat(
  paste0(
    "OK: account integrity + auth smoke test passed for ",
    nrow(token_rows),
    " account(s)."
  ),
  "\n"
)
quit(save = "no", status = 0L)
