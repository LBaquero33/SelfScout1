source("GlobalSelfScout.R", local = TRUE)
source("UI_SelfScout.R", local = TRUE)
source("ServerSelfScout.R", local = TRUE)

options(shiny.maxRequestSize = 500 * 1024^2)
cache_backend <- tolower(trimws(Sys.getenv("SELFSCOUT_SHINY_CACHE_BACKEND", "disk")))
cache_max_mb <- suppressWarnings(as.numeric(trimws(Sys.getenv("SELFSCOUT_SHINY_CACHE_MAX_MB", "96"))))
if (!is.finite(cache_max_mb) || cache_max_mb < 16) {
  cache_max_mb <- 96
}
if (requireNamespace("cachem", quietly = TRUE)) {
  if (identical(cache_backend, "mem")) {
    shiny::shinyOptions(cache = cachem::cache_mem(max_size = cache_max_mb * 1024^2))
  } else {
    cache_dir <- file.path(tempdir(), "selfscout_shiny_cache")
    dir.create(cache_dir, recursive = TRUE, showWarnings = FALSE)
    shiny::shinyOptions(cache = cachem::cache_disk(dir = cache_dir, max_size = cache_max_mb * 1024^2))
  }
}
options(
  shiny.error = function() {
    msg <- trimws(geterrmessage())
    if (!nzchar(msg)) {
      msg <- "Unknown shiny runtime error."
    }
    log_path <- file.path("logs", "shiny_runtime_errors.log")
    ts <- format(Sys.time(), "%Y-%m-%d %H:%M:%S %Z")
    line <- paste(ts, msg, sep = " | ")
    try(
      {
        dir.create(dirname(log_path), recursive = TRUE, showWarnings = FALSE)
        cat(paste0(line, "\n"), file = log_path, append = TRUE)
      },
      silent = TRUE
    )
  }
)

shiny::shinyApp(
  ui = selfscout_ui(),
  server = selfscout_server
)
