# Git-backed distributed task registry (scheduler-independent).
# Queues: production/ | testing/  (each with tasks.csv + log.csv).
# Optimistic concurrency via fast-forward push. Never force-push.
# Job IDs are local to the coordinator — not stored in the registry.

`%||%` <- function(a, b) {
  if (!is.null(a) && length(a) > 0L && !(length(a) == 1L && is.na(a))) a else b
}

TASK_STATUS_LEVELS <- c("pending", "running", "done", "failed")
TASK_COLUMNS <- c("cell_type", "status", "site", "attempt", "claim_id")
LOG_COLUMNS <- c(
  "cell_type", "claim_id", "site", "attempt",
  "start_time", "end_time", "status", "message"
)
MAX_ATTEMPTS <- 3L

.git_bin <- function() {
  cand <- c(
    Sys.getenv("POSTERIOR_HCA_GIT", unset = ""),
    Sys.which("git"),
    file.path(Sys.getenv("CONDA_PREFIX", unset = ""), "bin", "git"),
    "/usr/bin/git"
  )
  hit <- unique(cand[nzchar(cand) & file.exists(cand)])
  if (!length(hit)) {
    stop("git executable not found (install conda-forge git in the R46 env)", call. = FALSE)
  }
  hit[[1L]]
}

.git <- function(args, dir = NULL, check = TRUE, stdout = TRUE, stderr = TRUE,
                 retries = 1L, retry_sleep = 3) {
  git <- .git_bin()
  full <- if (is.null(dir)) args else c("-C", dir, args)
  last <- NULL
  for (attempt in seq_len(max(1L, as.integer(retries)))) {
    out <- system2(git, full, stdout = stdout, stderr = stderr)
    status <- as.integer(attr(out, "status") %||% 0L)
    last <- list(status = status, out = out)
    if (identical(status, 0L)) return(invisible(last))
    txt <- paste(out, collapse = "\n")
    transient <- grepl(
      "Connection reset|Connection timed out|Could not read from remote|Unavailable|EOF|kex_exchange",
      txt,
      ignore.case = TRUE
    )
    if (!transient || attempt >= retries) break
    Sys.sleep(as.numeric(retry_sleep) * attempt)
  }
  if (isTRUE(check) && !identical(last$status, 0L)) {
    stop(
      sprintf(
        "git %s failed (status %s): %s",
        paste(args, collapse = " "), last$status, paste(last$out, collapse = "\n")
      ),
      call. = FALSE
    )
  }
  invisible(last)
}

.git_commit <- function(dir, message, check = TRUE) {
  msgfile <- tempfile("gitmsg_")
  writeLines(message, msgfile)
  on.exit(unlink(msgfile), add = TRUE)
  .git(c("commit", "-F", msgfile), dir = dir, check = check)
}

.new_claim_id <- function() {
  u <- tryCatch(
    system2("uuidgen", stdout = TRUE, stderr = FALSE),
    error = function(e) NA_character_
  )
  if (is.character(u) && length(u) == 1L && nzchar(u)) return(trimws(u))
  paste0(
    format(Sys.time(), "%Y%m%d%H%M%S"),
    "-",
    paste(sample(c(0:9, letters), 12L, replace = TRUE), collapse = "")
  )
}

.utc_now <- function() {
  format(as.POSIXlt(Sys.time(), tz = "UTC"), "%Y-%m-%dT%H:%M:%SZ")
}

normalise_queue <- function(queue) {
  q <- tolower(as.character(queue %||% "production")[[1L]])
  if (!q %in% c("production", "testing")) {
    stop("queue must be 'production' or 'testing', got: ", queue, call. = FALSE)
  }
  q
}

queue_dir <- function(registry_dir, queue) {
  file.path(registry_dir, normalise_queue(queue))
}

tasks_path <- function(registry_dir, queue) {
  file.path(queue_dir(registry_dir, queue), "tasks.csv")
}

log_path <- function(registry_dir, queue) {
  file.path(queue_dir(registry_dir, queue), "log.csv")
}

empty_tasks <- function() {
  data.frame(
    cell_type = character(),
    status = character(),
    site = character(),
    attempt = integer(),
    claim_id = character(),
    stringsAsFactors = FALSE
  )
}

empty_log <- function() {
  data.frame(
    cell_type = character(),
    claim_id = character(),
    site = character(),
    attempt = integer(),
    start_time = character(),
    end_time = character(),
    status = character(),
    message = character(),
    stringsAsFactors = FALSE
  )
}

normalise_tasks <- function(df) {
  if (is.null(df) || !nrow(df)) return(empty_tasks())
  for (col in TASK_COLUMNS) {
    if (!col %in% names(df)) {
      df[[col]] <- if (identical(col, "attempt")) 0L else ""
    }
  }
  df <- df[, TASK_COLUMNS, drop = FALSE]
  df$cell_type <- as.character(df$cell_type)
  df$status <- as.character(df$status)
  df$site <- ifelse(is.na(df$site), "", as.character(df$site))
  df$claim_id <- ifelse(is.na(df$claim_id), "", as.character(df$claim_id))
  df$attempt <- as.integer(ifelse(is.na(df$attempt) | df$attempt == "", 0L, df$attempt))
  bad <- setdiff(unique(df$status[nzchar(df$status)]), TASK_STATUS_LEVELS)
  if (length(bad)) {
    stop("Unknown task status values: ", paste(bad, collapse = ", "), call. = FALSE)
  }
  df
}

normalise_log <- function(df) {
  if (is.null(df) || !nrow(df)) return(empty_log())
  for (col in LOG_COLUMNS) {
    if (!col %in% names(df)) {
      df[[col]] <- if (identical(col, "attempt")) 0L else ""
    }
  }
  df <- df[, LOG_COLUMNS, drop = FALSE]
  df$cell_type <- as.character(df$cell_type)
  df$claim_id <- as.character(df$claim_id)
  df$site <- ifelse(is.na(df$site), "", as.character(df$site))
  df$attempt <- as.integer(ifelse(is.na(df$attempt) | df$attempt == "", 0L, df$attempt))
  df$start_time <- ifelse(is.na(df$start_time), "", as.character(df$start_time))
  df$end_time <- ifelse(is.na(df$end_time), "", as.character(df$end_time))
  df$status <- ifelse(is.na(df$status), "", as.character(df$status))
  df$message <- ifelse(is.na(df$message), "", as.character(df$message))
  df
}

read_tasks <- function(registry_dir, queue) {
  path <- tasks_path(registry_dir, queue)
  if (!file.exists(path)) {
    stop("tasks.csv not found for queue '", queue, "': ", path, call. = FALSE)
  }
  normalise_tasks(utils::read.csv(path, stringsAsFactors = FALSE, na.strings = c("", "NA")))
}

write_tasks <- function(registry_dir, queue, tasks) {
  path <- tasks_path(registry_dir, queue)
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  utils::write.csv(normalise_tasks(tasks), path, row.names = FALSE, quote = TRUE, na = "")
  invisible(path)
}

read_log <- function(registry_dir, queue) {
  path <- log_path(registry_dir, queue)
  if (!file.exists(path)) {
    stop("log.csv not found for queue '", queue, "': ", path, call. = FALSE)
  }
  normalise_log(utils::read.csv(path, stringsAsFactors = FALSE, na.strings = c("", "NA")))
}

write_log <- function(registry_dir, queue, log_df) {
  path <- log_path(registry_dir, queue)
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  utils::write.csv(normalise_log(log_df), path, row.names = FALSE, quote = TRUE, na = "")
  invisible(path)
}

.stage_queue_csvs <- function(reg, queue) {
  q <- normalise_queue(queue)
  .git(c("add", file.path(q, "tasks.csv"), file.path(q, "log.csv")), dir = reg$path)
}

open_registry <- function(url, path, branch = "main") {
  path <- normalizePath(path, winslash = "/", mustWork = FALSE)
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  if (!dir.exists(file.path(path, ".git"))) {
    if (dir.exists(path) && length(list.files(path, all.files = TRUE, no.. = TRUE))) {
      stop("Registry path exists but is not a git clone: ", path, call. = FALSE)
    }
    dir.create(path, recursive = TRUE, showWarnings = FALSE)
    .git(c("clone", "--branch", branch, url, path))
  } else {
    rem <- .git(c("remote", "get-url", "origin"), dir = path, check = FALSE)
    if (!identical(rem$status, 0L)) {
      .git(c("remote", "add", "origin", url), dir = path)
    }
  }
  .git(c("config", "user.email", "posteriorHCA-coordinator@local"), dir = path, check = FALSE)
  .git(c("config", "user.name", "posteriorHCA coordinator"), dir = path, check = FALSE)
  structure(list(url = url, path = path, branch = branch), class = "posterior_registry")
}

registry_fetch <- function(reg) {
  stopifnot(inherits(reg, "posterior_registry"))
  .git(c("fetch", "origin"), dir = reg$path, retries = 6L, retry_sleep = 4)
  remote_ref <- paste0("origin/", reg$branch)
  has_remote <- .git(c("rev-parse", "--verify", remote_ref), dir = reg$path, check = FALSE)
  if (identical(has_remote$status, 0L)) {
    .git(c("checkout", "-B", reg$branch, remote_ref), dir = reg$path)
  } else {
    .git(c("checkout", reg$branch), dir = reg$path, check = FALSE)
  }
  invisible(reg)
}

registry_head <- function(reg) {
  .git(c("rev-parse", "HEAD"), dir = reg$path)$out[[1L]]
}

push_ff <- function(reg) {
  stopifnot(inherits(reg, "posterior_registry"))
  res <- .git(
    c("push", "--porcelain", "origin", paste0("HEAD:", reg$branch)),
    dir = reg$path,
    check = FALSE,
    retries = 5L,
    retry_sleep = 4
  )
  text <- paste(res$out, collapse = "\n")
  if (identical(res$status, 0L)) {
    return(list(ok = TRUE, conflict = FALSE, uncertain = FALSE, detail = text))
  }
  conflict <- grepl(
    "non-fast-forward|fetch first|rejected|\\[rejected\\]",
    text,
    ignore.case = TRUE
  )
  list(
    ok = FALSE,
    conflict = conflict,
    uncertain = !conflict,
    detail = text,
    status = res$status
  )
}

remote_tasks_snapshot <- function(reg, queue) {
  registry_fetch(reg)
  read_tasks(reg$path, queue)
}

verify_remote_claim <- function(reg, queue, cell_type, claim_id) {
  tasks <- remote_tasks_snapshot(reg, queue)
  row <- tasks[tasks$cell_type == cell_type, , drop = FALSE]
  if (!nrow(row)) return(FALSE)
  identical(as.character(row$claim_id[[1L]]), as.character(claim_id)) &&
    identical(as.character(row$status[[1L]]), "running")
}

#' Claim one pending task (lowest attempt first). Updates tasks.csv + log.csv
#' in a single commit. Returns claim list or NULL if none remain.
claim_pending_task <- function(reg, queue, site, max_retries = 40L) {
  stopifnot(inherits(reg, "posterior_registry"))
  queue <- normalise_queue(queue)
  site <- as.character(site)
  for (i in seq_len(max_retries)) {
    registry_fetch(reg)
    tasks <- read_tasks(reg$path, queue)
    log_df <- read_log(reg$path, queue)
    pending_idx <- which(tasks$status == "pending")
    if (!length(pending_idx)) return(NULL)
    # Lowest attempt first; stable by original row order among ties.
    ord <- order(tasks$attempt[pending_idx], pending_idx)
    idx <- pending_idx[[ord[[1L]]]]
    claim_id <- .new_claim_id()
    attempt <- as.integer(tasks$attempt[idx] %||% 0L) + 1L
    start_time <- .utc_now()
    tasks$status[idx] <- "running"
    tasks$site[idx] <- site
    tasks$claim_id[idx] <- claim_id
    tasks$attempt[idx] <- attempt
    log_df <- rbind(
      log_df,
      data.frame(
        cell_type = tasks$cell_type[idx],
        claim_id = claim_id,
        site = site,
        attempt = attempt,
        start_time = start_time,
        end_time = "",
        status = "running",
        message = "",
        stringsAsFactors = FALSE
      )
    )
    write_tasks(reg$path, queue, tasks)
    write_log(reg$path, queue, log_df)
    cell <- tasks$cell_type[idx]
    msg <- sprintf("claim %s (%s) queue=%s attempt=%s by %s", cell, claim_id, queue, attempt, site)
    .stage_queue_csvs(reg, queue)
    commit <- .git_commit(reg$path, msg, check = FALSE)
    if (!identical(commit$status, 0L)) next
    push <- push_ff(reg)
    if (identical(push$ok, TRUE) || identical(push$uncertain, TRUE)) {
      if (isTRUE(verify_remote_claim(reg, queue, cell, claim_id))) {
        return(list(
          cell_type = cell,
          claim_id = claim_id,
          site = site,
          attempt = attempt,
          queue = queue,
          start_time = start_time
        ))
      }
      next
    }
    if (identical(push$conflict, TRUE)) next
  }
  stop("Failed to claim a pending task after ", max_retries, " retries", call. = FALSE)
}

.final_task_status <- function(outcome, attempt) {
  outcome <- as.character(outcome)
  stopifnot(outcome %in% c("done", "failed"))
  if (identical(outcome, "done")) return("done")
  if (as.integer(attempt) >= MAX_ATTEMPTS) "failed" else "pending"
}

#' Record outcome for an owned claim: update tasks + matching log row, one commit.
complete_claim <- function(reg, queue, cell_type, claim_id, outcome,
                           message = "", max_retries = 40L) {
  stopifnot(inherits(reg, "posterior_registry"))
  queue <- normalise_queue(queue)
  outcome <- as.character(outcome)
  stopifnot(outcome %in% c("done", "failed"))
  for (i in seq_len(max_retries)) {
    registry_fetch(reg)
    tasks <- read_tasks(reg$path, queue)
    log_df <- read_log(reg$path, queue)
    idx <- which(tasks$cell_type == cell_type)
    if (!length(idx)) stop("Unknown cell_type in registry: ", cell_type, call. = FALSE)
    idx <- idx[[1L]]
    if (!identical(as.character(tasks$claim_id[idx]), as.character(claim_id))) {
      return(list(
        ok = FALSE,
        reason = "stale_claim",
        remote_claim = tasks$claim_id[idx],
        remote_status = tasks$status[idx]
      ))
    }
    attempt <- as.integer(tasks$attempt[idx] %||% 0L)
    final_status <- .final_task_status(outcome, attempt)
    end_time <- .utc_now()
    if (identical(final_status, "pending")) {
      tasks$status[idx] <- "pending"
      tasks$site[idx] <- ""
      tasks$claim_id[idx] <- ""
    } else {
      tasks$status[idx] <- final_status
      # Keep site/claim_id for done/failed audit trail.
    }
    log_idx <- which(log_df$claim_id == claim_id)
    if (!length(log_idx)) {
      return(list(ok = FALSE, reason = "missing_log_row"))
    }
    log_idx <- log_idx[[1L]]
    log_df$end_time[log_idx] <- end_time
    log_df$status[log_idx] <- outcome
    log_df$message[log_idx] <- as.character(message %||% "")
    write_tasks(reg$path, queue, tasks)
    write_log(reg$path, queue, log_df)
    msg <- sprintf(
      "complete %s claim=%s outcome=%s task=%s",
      cell_type, claim_id, outcome, final_status
    )
    .stage_queue_csvs(reg, queue)
    commit <- .git_commit(reg$path, msg, check = FALSE)
    if (!identical(commit$status, 0L)) next
    push <- push_ff(reg)
    if (identical(push$ok, TRUE) || identical(push$uncertain, TRUE)) {
      registry_fetch(reg)
      tasks2 <- read_tasks(reg$path, queue)
      row <- tasks2[tasks2$cell_type == cell_type, , drop = FALSE]
      log2 <- read_log(reg$path, queue)
      log_row <- log2[log2$claim_id == claim_id, , drop = FALSE]
      if (nrow(row) && identical(as.character(row$status[[1L]]), final_status) &&
          nrow(log_row) && identical(as.character(log_row$status[[1L]]), outcome) &&
          nzchar(as.character(log_row$end_time[[1L]]))) {
        return(list(ok = TRUE, outcome = outcome, task_status = final_status))
      }
    }
    if (identical(push$conflict, TRUE)) next
  }
  list(ok = FALSE, reason = "push_retries_exhausted")
}

#' Authorised recovery: release a running claim back to pending.
authorised_release_running <- function(reg, queue, cell_type, claim_id,
                                       termination_verified = FALSE,
                                       message = "authorised recovery release") {
  if (!isTRUE(termination_verified)) {
    stop("Refusing to release running task without termination_verified=TRUE", call. = FALSE)
  }
  queue <- normalise_queue(queue)
  for (i in seq_len(40L)) {
    registry_fetch(reg)
    tasks <- read_tasks(reg$path, queue)
    log_df <- read_log(reg$path, queue)
    idx <- which(tasks$cell_type == cell_type)
    if (!length(idx)) stop("Unknown cell_type: ", cell_type, call. = FALSE)
    idx <- idx[[1L]]
    if (!identical(as.character(tasks$claim_id[idx]), as.character(claim_id)) ||
        !identical(as.character(tasks$status[idx]), "running")) {
      return(list(ok = FALSE, reason = "stale_or_not_running"))
    }
    tasks$status[idx] <- "pending"
    tasks$site[idx] <- ""
    tasks$claim_id[idx] <- ""
    log_idx <- which(log_df$claim_id == claim_id)
    if (length(log_idx)) {
      log_idx <- log_idx[[1L]]
      log_df$end_time[log_idx] <- .utc_now()
      log_df$status[log_idx] <- "released"
      log_df$message[log_idx] <- as.character(message %||% "")
    }
    write_tasks(reg$path, queue, tasks)
    write_log(reg$path, queue, log_df)
    .stage_queue_csvs(reg, queue)
    commit <- .git_commit(
      reg$path,
      sprintf("release %s claim=%s", cell_type, claim_id),
      check = FALSE
    )
    if (!identical(commit$status, 0L)) next
    push <- push_ff(reg)
    if (identical(push$ok, TRUE) || identical(push$uncertain, TRUE)) {
      return(list(ok = TRUE, task_status = "pending"))
    }
    if (identical(push$conflict, TRUE)) next
  }
  list(ok = FALSE, reason = "push_retries_exhausted")
}

# --- Local claim state (job IDs stay here, not in GitHub) -------------------

claim_state_dir <- function(state_root, site, claim_id) {
  file.path(state_root, site, claim_id)
}

claim_state_path <- function(state_root, site, claim_id) {
  file.path(claim_state_dir(state_root, site, claim_id), "claim.rds")
}

save_claim_state <- function(state_root, claim) {
  stopifnot(!is.null(claim$claim_id), !is.null(claim$site))
  path <- claim_state_path(state_root, claim$site, claim$claim_id)
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  saveRDS(claim, path)
  writeLines(
    sprintf(
      "%s=%s",
      names(claim),
      vapply(claim, function(v) paste(v, collapse = ","), character(1))
    ),
    file.path(dirname(path), "claim.txt")
  )
  invisible(path)
}

load_claim_state <- function(state_root, site, claim_id) {
  path <- claim_state_path(state_root, site, claim_id)
  if (!file.exists(path)) return(NULL)
  readRDS(path)
}

list_claim_states <- function(state_root, site) {
  root <- file.path(state_root, site)
  if (!dir.exists(root)) return(list())
  dirs <- list.dirs(root, full.names = TRUE, recursive = FALSE)
  out <- lapply(dirs, function(d) {
    p <- file.path(d, "claim.rds")
    if (!file.exists(p)) return(NULL)
    readRDS(p)
  })
  Filter(Negate(is.null), out)
}

slurm_job_status <- function(job_id) {
  job_id <- as.character(job_id %||% "")
  if (!nzchar(job_id)) return("missing")
  sq <- tryCatch(
    system2("squeue", c("-h", "-j", job_id, "-o", "%T"), stdout = TRUE, stderr = FALSE),
    error = function(e) character()
  )
  sq_status <- attr(sq, "status")
  if (!is.null(sq_status) && !identical(as.integer(sq_status), 0L) &&
      !identical(as.integer(sq_status), 1L)) {
    return("unknown")
  }
  if (length(sq) && nzchar(sq[[1L]])) return("running")
  sa <- tryCatch(
    system2(
      "sacct",
      c("-n", "-P", "-j", job_id, "--format=JobID,State,ExitCode"),
      stdout = TRUE, stderr = FALSE
    ),
    error = function(e) character()
  )
  sa_status <- attr(sa, "status")
  if (!is.null(sa_status) && !identical(as.integer(sa_status), 0L)) return("unknown")
  if (!length(sa)) return("unknown")
  line <- sa[grepl(paste0("^", job_id, "(\\.batch)?\\|"), sa)][1]
  if (is.na(line)) line <- sa[[1L]]
  parts <- strsplit(line, "|", fixed = TRUE)[[1L]]
  st <- toupper(parts[min(2L, length(parts))])
  if (st %in% c("COMPLETED")) return("completed")
  if (st %in% c("FAILED", "CANCELLED", "TIMEOUT", "NODE_FAIL", "OUT_OF_MEMORY")) {
    return("failed")
  }
  if (st %in% c("RUNNING", "PENDING")) return("running")
  "unknown"
}

find_slurm_job_by_name <- function(job_name) {
  sq <- tryCatch(
    system2(
      "squeue",
      c("-h", "-u", Sys.getenv("USER"), "-n", job_name, "-o", "%i"),
      stdout = TRUE, stderr = FALSE
    ),
    error = function(e) structure(character(), status = 99L)
  )
  if (!is.null(attr(sq, "status")) && !identical(as.integer(attr(sq, "status")), 0L) &&
      !identical(as.integer(attr(sq, "status")), 1L)) {
    return(list(outcome = "uncertain", job_id = NA_character_, detail = "squeue error"))
  }
  if (length(sq) && nzchar(sq[[1L]])) {
    return(list(outcome = "found", job_id = trimws(sq[[1L]])))
  }
  sa <- tryCatch(
    system2(
      "sacct",
      c("-n", "-P", "-u", Sys.getenv("USER"), "--name", job_name,
        "--format=JobID,State", "-S", "now-2days"),
      stdout = TRUE, stderr = FALSE
    ),
    error = function(e) structure(character(), status = 99L)
  )
  if (!is.null(attr(sa, "status")) && !identical(as.integer(attr(sa, "status")), 0L)) {
    return(list(outcome = "uncertain", job_id = NA_character_, detail = "sacct error"))
  }
  if (!length(sa)) return(list(outcome = "absent", job_id = NA_character_))
  for (line in sa) {
    parts <- strsplit(line, "|", fixed = TRUE)[[1L]]
    if (length(parts) >= 1L && !grepl("\\.", parts[[1L]])) {
      return(list(outcome = "found", job_id = parts[[1L]]))
    }
  }
  list(outcome = "absent", job_id = NA_character_)
}

with_recovery_lock <- function(state_root, site, queue, expr, timeout_sec = 120) {
  base <- file.path(state_root, site)
  dir.create(base, recursive = TRUE, showWarnings = FALSE)
  lock_path <- file.path(base, paste0(".recovery_lock_", normalise_queue(queue)))
  deadline <- Sys.time() + timeout_sec
  acquired <- FALSE
  while (Sys.time() < deadline) {
    if (!file.exists(lock_path)) {
      ok <- tryCatch({
        con <- file(lock_path, open = "wt")
        writeLines(
          c(as.character(Sys.getpid()), format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")),
          con
        )
        close(con)
        TRUE
      }, error = function(e) FALSE)
      if (isTRUE(ok) && file.exists(lock_path)) {
        acquired <- TRUE
        break
      }
    } else {
      age <- difftime(Sys.time(), file.info(lock_path)$mtime, units = "mins")
      if (is.finite(as.numeric(age)) && as.numeric(age) > 30) {
        unlink(lock_path)
        next
      }
    }
    Sys.sleep(2)
  }
  if (!acquired) {
    stop("Could not acquire recovery lock for ", site, "/", queue, call. = FALSE)
  }
  on.exit(unlink(lock_path), add = TRUE)
  force(expr)
}

compute_job_name <- function(claim_id) {
  short <- gsub("[^A-Za-z0-9]", "", as.character(claim_id))
  short <- substr(short, 1L, 20L)
  paste0("phca_", short)
}

#' Write a shell-sourceable env file (safe quoting for cell types with spaces).
write_claim_env_file <- function(path, env = list()) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  lines <- vapply(names(env), function(nm) {
    sprintf("%s=%s", nm, shQuote(as.character(env[[nm]][[1L]]), type = "sh"))
  }, character(1))
  writeLines(lines, path)
  invisible(path)
}
