# Watchdog for targets + crew.cluster hangs.
#
# Detects the cdc-style stall:
#   progress has dispatched > 0, SLURM crew workers are gone, store meta idle.
# Then kills the hung tar_make, clears ghost progress, and retries.
#
# Usage (from batch_run.R, after setwd(store root) + source(tar_script)):
#   tar_make_with_crew_watchdog(callr_function = NULL)

`%||%` <- function(a, b) if (!is.null(a)) a else b

count_slurm_crew_jobs <- function(user = Sys.getenv("USER")) {
  cmd <- sprintf(
    "squeue -u %s -h -o '%%j' 2>/dev/null | grep -c 'crew-worker' || true",
    shQuote(user)
  )
  n <- suppressWarnings(system(cmd, intern = TRUE))
  n <- suppressWarnings(as.integer(n[[1]]))
  if (is.na(n)) 0L else n
}

store_mtime <- function(store) {
  paths <- c(
    file.path(store, "meta", "meta"),
    file.path(store, "meta", "progress")
  )
  times <- file.info(paths)$mtime
  times <- times[!is.na(times)]
  if (!length(times)) return(as.POSIXct(NA))
  max(times)
}

count_dispatched <- function(store) {
  prog <- tryCatch(targets::tar_progress(store = store), error = function(e) NULL)
  if (is.null(prog) || !nrow(prog)) return(0L)
  sum(prog$progress == "dispatched", na.rm = TRUE)
}

clear_ghost_progress <- function(store) {
  pf <- file.path(store, "meta", "progress")
  if (!file.exists(pf)) return(invisible(FALSE))
  bak <- paste0(
    pf, ".bak_watchdog_",
    format(Sys.time(), "%Y%m%d_%H%M%S")
  )
  file.copy(pf, bak, overwrite = FALSE)
  unlink(pf)
  cli::cli_alert_warning("Cleared ghost progress (backup: {basename(bak)})")
  invisible(TRUE)
}

is_crew_stuck <- function(
    store,
    idle_minutes = 120,
    require_dispatched = TRUE
) {
  n_disp <- count_dispatched(store)
  n_jobs <- count_slurm_crew_jobs()
  mt <- store_mtime(store)
  idle_ok <- !is.na(mt) &&
    (difftime(Sys.time(), mt, units = "mins") >= idle_minutes)

  stuck <- isTRUE(idle_ok) && n_jobs == 0L &&
    (!require_dispatched || n_disp > 0L)

  list(
    stuck = stuck,
    n_dispatched = n_disp,
    n_crew_jobs = n_jobs,
    idle_minutes = if (is.na(mt)) NA_real_ else
      as.numeric(difftime(Sys.time(), mt, units = "mins")),
    store_mtime = mt
  )
}

#' Run tar_make under a crew hang watchdog.
#'
#' @param idle_minutes meta/progress must be idle this long with 0 crew jobs
#' @param poll_seconds how often to poll while tar_make runs
#' @param max_restarts max auto-restarts after a detected hang (not counting first try)
#' @param ... passed to targets::tar_make()
tar_make_with_crew_watchdog <- function(
    store = "_targets",
    idle_minutes = 120,
    poll_seconds = 600,
    max_restarts = 3,
    ...
) {
  if (!requireNamespace("callr", quietly = TRUE)) {
    stop("Package 'callr' is required for tar_make_with_crew_watchdog()")
  }

  store <- normalizePath(store, mustWork = FALSE)
  dots <- list(...)
  # Ensure tar_make uses the same store the watchdog monitors
  if (is.null(dots$store)) {
    dots$store <- store
  }
  attempt <- 0L
  max_attempts <- as.integer(max_restarts) + 1L

  repeat {
    attempt <- attempt + 1L
    cli::cli_alert_info(
      "tar_make attempt {attempt}/{max_attempts} (watchdog idle={idle_minutes}m)"
    )

    # Run tar_make in a child process so we can kill a hung controller.
    # Inherit the current working directory (cell-type store root).
    bg <- callr::r_bg(
      function(dots) {
        do.call(targets::tar_make, dots)
        invisible(TRUE)
      },
      args = list(dots = dots),
      supervise = TRUE,
      stdout = "|",
      stderr = "|",
      # Inherit conda / R_LIBS_USER / modules from parent activation (R46_brmDE)
      env = Sys.getenv()
    )

    stuck_hit <- FALSE
    while (bg$is_alive()) {
      # Stream child output
      out <- bg$read_output_lines()
      err <- bg$read_error_lines()
      if (length(out)) writeLines(out)
      if (length(err)) writeLines(err)

      Sys.sleep(poll_seconds)

      st <- is_crew_stuck(
        store = store,
        idle_minutes = idle_minutes,
        require_dispatched = TRUE
      )
      if (isTRUE(st$stuck)) {
        cli::cli_alert_danger(
          paste0(
            "Crew hang detected: dispatched={st$n_dispatched}, ",
            "crew_jobs={st$n_crew_jobs}, idle={round(st$idle_minutes, 1)}m. ",
            "Killing tar_make controller..."
          )
        )
        stuck_hit <- TRUE
        bg$kill()
        break
      }
    }

    # Drain remaining output
    out <- bg$read_output_lines()
    err <- bg$read_error_lines()
    if (length(out)) writeLines(out)
    if (length(err)) writeLines(err)

    exit_status <- tryCatch(bg$get_exit_status(), error = function(e) NA_integer_)

    if (!stuck_hit) {
      if (!is.na(exit_status) && identical(exit_status, 0L)) {
        cli::cli_alert_success("tar_make finished cleanly (attempt {attempt})")
        return(invisible(TRUE))
      }
      stop(
        glue::glue(
          "tar_make exited with status {exit_status} (attempt {attempt})"
        ),
        call. = FALSE
      )
    }

    # Hung path: clear ghosts and retry
    clear_ghost_progress(store)
    if (attempt >= max_attempts) {
      stop(
        glue::glue(
          "Crew hang persisted after {max_attempts} attempts; giving up."
        ),
        call. = FALSE
      )
    }
    cli::cli_alert_warning("Restarting tar_make after hang (next attempt {attempt + 1})...")
    Sys.sleep(5)
  }
}
