# Git-backed distributed task registry (scheduler-independent).
# Optimistic concurrency via fast-forward push. Never force-push.
#
# Task states: pending | running | done | failed
# Status updates require a matching claim_id (stale owners cannot overwrite).

`%||%` <- function(a, b) if (!is.null(a) && length(a) > 0L && !(length(a) == 1L && is.na(a))) a else b

TASK_STATUS_LEVELS <- c("pending", "running", "done", "failed")
TASK_COLUMNS <- c(
  "cell_type", "status", "site", "job_id", "claim_id",
  "attempt", "updated_at", "message"
)

.git_bin <- function() {
  # Prefer PATH / conda git — Phoenix compute nodes may lack /usr/bin/git.
  cand <- c(
    Sys.getenv("POSTERIOR_HCA_GIT", unset = ""),
    Sys.which("git"),
    file.path(Sys.getenv("CONDA_PREFIX", unset = ""), "bin", "git"),
    "/usr/bin/git"
  )
  hit <- unique(cand[nzchar(cand) & file.exists(cand)])
  if (!length(hit)) stop("git executable not found (install conda-forge git in the R46 env)", call. = FALSE)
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
      sprintf("git %s failed (status %s): %s",
              paste(args, collapse = " "), last$status, paste(last$out, collapse = "\n")),
      call. = FALSE
    )
  }
  invisible(last)
}

.git_commit <- function(dir, message, check = TRUE) {
  # Use -F to avoid argv splitting of multi-word -m messages on some hosts.
  msgfile <- tempfile("gitmsg_")
  writeLines(message, msgfile)
  on.exit(unlink(msgfile), add = TRUE)
  .git(c("commit", "-F", msgfile), dir = dir, check = check)
}

.new_claim_id <- function() {
  # Prefer uuid; fall back to random hex
  u <- tryCatch(
    system2("uuidgen", stdout = TRUE, stderr = FALSE),
    error = function(e) NA_character_
  )
  if (is.character(u) && length(u) == 1L && nzchar(u)) {
    return(trimws(u))
  }
  paste0(
    format(Sys.time(), "%Y%m%d%H%M%S"),
    "-",
    paste(sample(c(0:9, letters), 12L, replace = TRUE), collapse = "")
  )
}

.iso_now <- function() format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")

empty_tasks <- function() {
  data.frame(
    cell_type = character(),
    status = character(),
    site = character(),
    job_id = character(),
    claim_id = character(),
    attempt = integer(),
    updated_at = character(),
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
  df$job_id <- ifelse(is.na(df$job_id), "", as.character(df$job_id))
  df$claim_id <- ifelse(is.na(df$claim_id), "", as.character(df$claim_id))
  df$attempt <- as.integer(ifelse(is.na(df$attempt) | df$attempt == "", 0L, df$attempt))
  df$updated_at <- ifelse(is.na(df$updated_at), "", as.character(df$updated_at))
  df$message <- ifelse(is.na(df$message), "", as.character(df$message))
  bad <- setdiff(unique(df$status[nzchar(df$status)]), TASK_STATUS_LEVELS)
  if (length(bad)) {
    stop("Unknown task status values: ", paste(bad, collapse = ", "), call. = FALSE)
  }
  df
}

campaign_dir <- function(registry_dir, campaign) {
  file.path(registry_dir, "campaigns", campaign)
}

tasks_path <- function(registry_dir, campaign) {
  file.path(campaign_dir(registry_dir, campaign), "tasks.csv")
}

campaign_yml_path <- function(registry_dir, campaign) {
  file.path(campaign_dir(registry_dir, campaign), "campaign.yml")
}

read_tasks <- function(registry_dir, campaign) {
  path <- tasks_path(registry_dir, campaign)
  if (!file.exists(path)) {
    stop("tasks.csv not found for campaign '", campaign, "': ", path, call. = FALSE)
  }
  df <- utils::read.csv(path, stringsAsFactors = FALSE, na.strings = c("", "NA"))
  normalise_tasks(df)
}

write_tasks <- function(registry_dir, campaign, tasks) {
  tasks <- normalise_tasks(tasks)
  path <- tasks_path(registry_dir, campaign)
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  utils::write.csv(tasks, path, row.names = FALSE, quote = TRUE, na = "")
  invisible(path)
}

read_campaign_yml <- function(registry_dir, campaign) {
  path <- campaign_yml_path(registry_dir, campaign)
  if (!file.exists(path)) {
    stop("campaign.yml not found for campaign '", campaign, "': ", path, call. = FALSE)
  }
  if (!requireNamespace("yaml", quietly = TRUE)) {
    stop("Package 'yaml' is required to read campaign.yml", call. = FALSE)
  }
  yaml::read_yaml(path)
}

#' Clone or open a local registry working copy.
#' @param url Remote URL (HTTPS or SSH) or local bare/path remote.
#' @param path Local working tree path.
#' @param branch Default branch name (main).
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
  # Ensure identity for automated commits (local to this repo)
  .git(c("config", "user.email", "posteriorHCA-coordinator@local"), dir = path, check = FALSE)
  .git(c("config", "user.name", "posteriorHCA coordinator"), dir = path, check = FALSE)
  structure(
    list(url = url, path = path, branch = branch),
    class = "posterior_registry"
  )
}

registry_fetch <- function(reg) {
  stopifnot(inherits(reg, "posterior_registry"))
  .git(c("fetch", "origin"), dir = reg$path, retries = 6L, retry_sleep = 4)
  # Prefer remote branch tip; fall back to local branch name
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

remote_tasks_snapshot <- function(reg, campaign) {
  registry_fetch(reg)
  read_tasks(reg$path, campaign)
}

#' Attempt to claim one pending task. Returns claim list or NULL if none / lost race.
claim_pending_task <- function(reg, campaign, site, job_id = "",
                               max_retries = 40L, prefer_cell_type = NULL) {
  stopifnot(inherits(reg, "posterior_registry"))
  site <- as.character(site)
  job_id <- as.character(job_id %||% "")
  for (i in seq_len(max_retries)) {
    registry_fetch(reg)
    tasks <- read_tasks(reg$path, campaign)
    pending_idx <- which(tasks$status == "pending")
    if (!length(pending_idx)) return(NULL)
    if (!is.null(prefer_cell_type) && nzchar(prefer_cell_type)) {
      pref <- which(tasks$cell_type == prefer_cell_type & tasks$status == "pending")
      if (length(pref)) pending_idx <- pref
    }
    idx <- pending_idx[[1L]]
    claim_id <- .new_claim_id()
    tasks$status[idx] <- "running"
    tasks$site[idx] <- site
    tasks$job_id[idx] <- job_id
    tasks$claim_id[idx] <- claim_id
    tasks$attempt[idx] <- as.integer(tasks$attempt[idx] %||% 0L) + 1L
    tasks$updated_at[idx] <- .iso_now()
    tasks$message[idx] <- sprintf("claimed by %s", site)
    write_tasks(reg$path, campaign, tasks)
    cell <- tasks$cell_type[idx]
    msg <- sprintf("claim %s (%s) by %s attempt %s", cell, claim_id, site, tasks$attempt[idx])
    .git(c("add", file.path("campaigns", campaign, "tasks.csv")), dir = reg$path)
    commit <- .git_commit(reg$path, msg, check = FALSE)
    if (!identical(commit$status, 0L)) {
      # Nothing to commit or race — retry
      next
    }
    push <- push_ff(reg)
    if (identical(push$ok, TRUE)) {
      # Confirm ownership on remote tip
      if (isTRUE(verify_remote_claim(reg, campaign, cell, claim_id))) {
        return(list(
          cell_type = cell,
          claim_id = claim_id,
          site = site,
          job_id = job_id,
          attempt = tasks$attempt[idx]
        ))
      }
      # Uncertain / lost after push appearance — re-evaluate
      next
    }
    if (identical(push$conflict, TRUE)) {
      # Non-FF: discard local commit by resetting to remote and retry
      next
    }
    # Network / uncertain: verify before treating as success or retry
    if (isTRUE(verify_remote_claim(reg, campaign, cell, claim_id))) {
      return(list(
        cell_type = cell,
        claim_id = claim_id,
        site = site,
        job_id = job_id,
        attempt = tasks$attempt[idx]
      ))
    }
  }
  stop("Failed to claim a pending task after ", max_retries, " retries", call. = FALSE)
}

#' Fast-forward push. Returns list(ok=, conflict=, uncertain=, detail=).
push_ff <- function(reg) {
  stopifnot(inherits(reg, "posterior_registry"))
  # Never --force. Prefer explicit upstream. Retry transient SSH drops.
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

verify_remote_claim <- function(reg, campaign, cell_type, claim_id) {
  tasks <- remote_tasks_snapshot(reg, campaign)
  row <- tasks[tasks$cell_type == cell_type, , drop = FALSE]
  if (!nrow(row)) return(FALSE)
  identical(as.character(row$claim_id[[1L]]), as.character(claim_id)) &&
    identical(as.character(row$status[[1L]]), "running")
}

#' Update task status only if claim_id still owns the row.
update_task_status <- function(reg, campaign, cell_type, claim_id, status,
                               message = "", max_retries = 40L) {
  stopifnot(status %in% TASK_STATUS_LEVELS)
  for (i in seq_len(max_retries)) {
    registry_fetch(reg)
    tasks <- read_tasks(reg$path, campaign)
    idx <- which(tasks$cell_type == cell_type)
    if (!length(idx)) {
      stop("Unknown cell_type in registry: ", cell_type, call. = FALSE)
    }
    idx <- idx[[1L]]
    if (!identical(as.character(tasks$claim_id[idx]), as.character(claim_id))) {
      return(list(
        ok = FALSE,
        reason = "stale_claim",
        remote_claim = tasks$claim_id[idx],
        remote_status = tasks$status[idx]
      ))
    }
    tasks$status[idx] <- status
    tasks$updated_at[idx] <- .iso_now()
    tasks$message[idx] <- as.character(message %||% "")
    if (identical(status, "pending")) {
      # Authorised recovery release
      tasks$site[idx] <- ""
      tasks$job_id[idx] <- ""
      tasks$claim_id[idx] <- ""
    }
    write_tasks(reg$path, campaign, tasks)
    msg <- sprintf(
      "status %s -> %s claim=%s (%s)",
      cell_type, status, claim_id, message
    )
    .git(c("add", file.path("campaigns", campaign, "tasks.csv")), dir = reg$path)
    commit <- .git_commit(reg$path, msg, check = FALSE)
    if (!identical(commit$status, 0L)) next
    push <- push_ff(reg)
    if (identical(push$ok, TRUE) || identical(push$uncertain, TRUE)) {
      # Confirm
      registry_fetch(reg)
      tasks2 <- read_tasks(reg$path, campaign)
      row <- tasks2[tasks2$cell_type == cell_type, , drop = FALSE]
      if (nrow(row) && identical(as.character(row$status[[1L]]), status)) {
        if (identical(status, "pending") ||
            identical(as.character(row$claim_id[[1L]]), as.character(claim_id))) {
          return(list(ok = TRUE, status = status))
        }
      }
      if (identical(push$conflict, TRUE) || identical(push$ok, FALSE)) next
    }
    if (identical(push$conflict, TRUE)) next
  }
  list(ok = FALSE, reason = "push_retries_exhausted")
}

#' Attach compute scheduler job_id to a running claim (same claim_id; still running).
update_running_job_id <- function(reg, campaign, cell_type, claim_id, job_id,
                                  message = NULL, max_retries = 40L) {
  for (i in seq_len(max_retries)) {
    registry_fetch(reg)
    tasks <- read_tasks(reg$path, campaign)
    idx <- which(tasks$cell_type == cell_type)
    if (!length(idx)) stop("Unknown cell_type: ", cell_type, call. = FALSE)
    idx <- idx[[1L]]
    if (!identical(as.character(tasks$claim_id[idx]), as.character(claim_id)) ||
        !identical(as.character(tasks$status[idx]), "running")) {
      return(list(ok = FALSE, reason = "stale_or_not_running"))
    }
    tasks$job_id[idx] <- as.character(job_id)
    tasks$updated_at[idx] <- .iso_now()
    if (!is.null(message)) tasks$message[idx] <- as.character(message)
    write_tasks(reg$path, campaign, tasks)
    msg <- sprintf("job_id %s -> %s claim=%s", cell_type, job_id, claim_id)
    .git(c("add", file.path("campaigns", campaign, "tasks.csv")), dir = reg$path)
    commit <- .git_commit(reg$path, msg, check = FALSE)
    if (!identical(commit$status, 0L)) next
    push <- push_ff(reg)
    if (identical(push$ok, TRUE) || identical(push$uncertain, TRUE)) {
      registry_fetch(reg)
      row <- read_tasks(reg$path, campaign)
      row <- row[row$cell_type == cell_type, , drop = FALSE]
      if (nrow(row) &&
          identical(as.character(row$claim_id[[1L]]), as.character(claim_id)) &&
          identical(as.character(row$job_id[[1L]]), as.character(job_id))) {
        return(list(ok = TRUE, job_id = as.character(job_id)))
      }
    }
    if (identical(push$conflict, TRUE)) next
  }
  list(ok = FALSE, reason = "push_retries_exhausted")
}

#' Authorised recovery: release a running task only when caller asserts termination.
#' Does not use elapsed-time heuristics.
authorised_release_running <- function(reg, campaign, cell_type, claim_id,
                                       termination_verified = FALSE,
                                       message = "authorised recovery release") {
  if (!isTRUE(termination_verified)) {
    stop(
      "Refusing to release running task without termination_verified=TRUE",
      call. = FALSE
    )
  }
  update_task_status(
    reg, campaign, cell_type, claim_id,
    status = "pending",
    message = message
  )
}

# --- Dummy execution + completion validation (Phase 3B) --------------------

dummy_task_dir <- function(output_root, cell_type) {
  file.path(output_root, "dummy_tasks", cell_type)
}

#' Independently verifiable dummy outputs (no brms / no H5AD).
run_dummy_task <- function(cell_type, output_root, claim_id, site,
                           duration_sec = 45, fail = FALSE,
                           campaign = Sys.getenv("POSTERIOR_HCA_CAMPAIGN", unset = "")) {
  outdir <- dummy_task_dir(output_root, cell_type)
  dir.create(outdir, recursive = TRUE, showWarnings = FALSE)
  marker <- file.path(outdir, "execution_started.json")
  writeLines(sprintf(
    '{"cell_type":"%s","claim_id":"%s","site":"%s","campaign":"%s","started_at":"%s","pid":%s}\n',
    cell_type, claim_id, site, campaign, .iso_now(), Sys.getpid()
  ), marker)
  if (nzchar(campaign)) writeLines(campaign, file.path(outdir, "campaign_id.txt"))
  if (isTRUE(fail)) {
    writeLines("INTENTIONAL_DUMMY_FAILURE", file.path(outdir, "FAILED.txt"))
    stop("Dummy task intentional failure: ", cell_type, call. = FALSE)
  }
  Sys.sleep(as.numeric(duration_sec))
  # Expected gene coverage (dummy)
  genes <- data.frame(
    gene_id = sprintf("DUMMY_GENE_%02d", 1:5),
    fitted = TRUE,
    stringsAsFactors = FALSE
  )
  utils::write.csv(genes, file.path(outdir, "dummy_genes.csv"), row.names = FALSE)
  # Downstream results stub
  down <- data.frame(
    contrast = c("age", "tissue", "sex"),
    n_rows = c(5L, 5L, 5L),
    ok = TRUE,
    stringsAsFactors = FALSE
  )
  utils::write.csv(down, file.path(outdir, "dummy_downstream.csv"), row.names = FALSE)
  # Adjustment dimensions + sample IDs
  sample_ids <- paste0("S", 1:8)
  adj <- matrix(
    seq_len(5 * 8),
    nrow = 5, ncol = 8,
    dimnames = list(genes$gene_id, sample_ids)
  )
  saveRDS(adj, file.path(outdir, "dummy_adjust.rds"))
  # Reference SE availability marker
  writeLines("REF_SE_OK", file.path(outdir, "dummy_ref_se.txt"))
  complete <- list(
    cell_type = cell_type,
    claim_id = claim_id,
    site = site,
    campaign = campaign,
    completed_at = .iso_now(),
    n_genes = 5L,
    n_samples = 8L,
    pid = Sys.getpid()
  )
  # Write completion record (base R)
  con <- file(file.path(outdir, "dummy_complete.json"), open = "w")
  on.exit(close(con), add = TRUE)
  cat(sprintf(
    paste0(
      '{"cell_type":"%s","claim_id":"%s","site":"%s","campaign":"%s","completed_at":"%s",',
      '"n_genes":%d,"n_samples":%d,"pid":%d}\n'
    ),
    complete$cell_type, complete$claim_id, complete$site, complete$campaign,
    complete$completed_at, complete$n_genes, complete$n_samples, complete$pid
  ), file = con)
  invisible(outdir)
}

#' Completion validation boundary (dummy Phase 3B; scientific hooks for 3D).
#' Claim-specific: when claim_id / campaign / site are supplied, the completion
#' record must match — stale outputs from prior attempts are rejected.
validate_task_completion <- function(cell_type, output_root,
                                     mode = c("dummy", "scientific"),
                                     policy = list(),
                                     claim_id = NULL,
                                     campaign = NULL,
                                     site = NULL) {
  mode <- match.arg(mode)
  policy <- modifyList(
    list(
      expected_n_genes = 5L,
      expected_n_samples = 8L,
      require_ref_se = TRUE,
      allow_partial_genes = FALSE,
      require_claim_match = TRUE
    ),
    policy %||% list()
  )
  problems <- character()
  if (identical(mode, "dummy")) {
    outdir <- dummy_task_dir(output_root, cell_type)
    need <- c(
      "dummy_complete.json", "dummy_genes.csv", "dummy_downstream.csv",
      "dummy_adjust.rds", "dummy_ref_se.txt"
    )
    for (f in need) {
      if (!file.exists(file.path(outdir, f))) {
        problems <- c(problems, paste("missing", f))
      }
    }
    if (!length(problems)) {
      # Claim / campaign / site identity (prevents accepting stale completions)
      if (isTRUE(policy$require_claim_match) &&
          (!is.null(claim_id) || !is.null(campaign) || !is.null(site))) {
        raw <- paste(readLines(file.path(outdir, "dummy_complete.json"), warn = FALSE), collapse = "")
        get_json_field <- function(txt, key) {
          pat <- paste0('"', key, '"\\s*:\\s*"([^"]*)"')
          m <- regexec(pat, txt, perl = TRUE)
          r <- regmatches(txt, m)
          if (!length(r) || length(r[[1]]) < 2L) return(NA_character_)
          r[[1]][[2]]
        }
        got_claim <- get_json_field(raw, "claim_id")
        got_site <- get_json_field(raw, "site")
        # campaign is optional in older dummy_complete.json — also check start marker
        if (!is.null(claim_id) && nzchar(as.character(claim_id)) &&
            !identical(as.character(got_claim), as.character(claim_id))) {
          problems <- c(
            problems,
            sprintf(
              "claim_id mismatch (complete=%s expected=%s) — stale output rejected",
              got_claim, claim_id
            )
          )
        }
        if (!is.null(site) && nzchar(as.character(site)) &&
            !identical(as.character(got_site), as.character(site))) {
          problems <- c(
            problems,
            sprintf("site mismatch (complete=%s expected=%s)", got_site, site)
          )
        }
        if (!is.null(campaign) && nzchar(as.character(campaign))) {
          camp_file <- file.path(outdir, "campaign_id.txt")
          got_camp <- if (file.exists(camp_file)) {
            trimws(readLines(camp_file, warn = FALSE)[[1L]])
          } else {
            get_json_field(raw, "campaign")
          }
          if (!is.na(got_camp) && nzchar(got_camp) &&
              !identical(as.character(got_camp), as.character(campaign))) {
            problems <- c(
              problems,
              sprintf("campaign mismatch (complete=%s expected=%s)", got_camp, campaign)
            )
          }
        }
      }
      genes <- utils::read.csv(file.path(outdir, "dummy_genes.csv"), stringsAsFactors = FALSE)
      if (!isTRUE(policy$allow_partial_genes) &&
          nrow(genes) < as.integer(policy$expected_n_genes)) {
        problems <- c(problems, "gene coverage below expected_n_genes")
      }
      if (!all(genes$fitted)) {
        problems <- c(problems, "not all dummy genes marked fitted")
      }
      down <- utils::read.csv(file.path(outdir, "dummy_downstream.csv"), stringsAsFactors = FALSE)
      if (!all(down$ok)) problems <- c(problems, "downstream results not ok")
      adj <- readRDS(file.path(outdir, "dummy_adjust.rds"))
      if (!is.matrix(adj) ||
          nrow(adj) != as.integer(policy$expected_n_genes) ||
          ncol(adj) != as.integer(policy$expected_n_samples)) {
        problems <- c(problems, "adjust dimensions mismatch")
      }
      if (is.null(colnames(adj)) || any(!nzchar(colnames(adj)))) {
        problems <- c(problems, "adjust sample IDs missing")
      }
      if (isTRUE(policy$require_ref_se)) {
        ref <- readLines(file.path(outdir, "dummy_ref_se.txt"), warn = FALSE)
        if (!identical(ref[[1L]], "REF_SE_OK")) {
          problems <- c(problems, "reference SE marker invalid")
        }
      }
    }
  } else {
    problems <- c(
      problems,
      "scientific completion validation deferred to Phase 3D"
    )
  }
  list(ok = !length(problems), problems = problems, mode = mode)
}

#' Initialise a local registry working tree (for tests / bootstrap).
init_registry_scaffold <- function(path, campaign = "test",
                                   cell_types = sprintf("dummy_%02d", 1:10),
                                   pipeline_commit = "PLACEHOLDER",
                                   dataset_version = "dummy-none",
                                   scientific_config = "dummy") {
  path <- normalizePath(path, winslash = "/", mustWork = FALSE)
  dir.create(file.path(path, "campaigns", campaign), recursive = TRUE, showWarnings = FALSE)
  writeLines(c(
    "# posteriorHCA_registry",
    "",
    "Private Git-backed task registry for distributed HCA posterior coordination.",
    "",
    "Contains **coordination metadata only** (campaign config + task table).",
    "No scientific data or model objects."
  ), file.path(path, "README.md"))
  yml <- sprintf(paste(
    "campaign_id: %s",
    "description: Isolated Phase 3B concurrency test campaign (dummy tasks only)",
    "pipeline_commit: \"%s\"",
    "dataset_version: \"%s\"",
    "scientific_config: \"%s\"",
    "status: inactive",
    "created_at: \"%s\"",
    "notes: Do not use for production.",
    sep = "\n"
  ), campaign, pipeline_commit, dataset_version, scientific_config, as.character(Sys.Date()))
  writeLines(yml, file.path(path, "campaigns", campaign, "campaign.yml"))
  tasks <- empty_tasks()
  tasks <- rbind(
    tasks,
    data.frame(
      cell_type = cell_types,
      status = "pending",
      site = "",
      job_id = "",
      claim_id = "",
      attempt = 0L,
      updated_at = "",
      message = "",
      stringsAsFactors = FALSE
    )
  )
  write_tasks(path, campaign, tasks)
  invisible(path)
}

# --- Control-plane local claim state (Phase 3B.1) --------------------------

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
  # Human-readable mirror for operators (no secrets)
  meta <- file.path(dirname(path), "claim.txt")
  writeLines(
    sprintf(
      "%s=%s",
      names(claim),
      vapply(claim, function(v) paste(v, collapse = ","), character(1))
    ),
    meta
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

#' Scheduler status for a Slurm job id: running | completed | failed | unknown | missing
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
    # Non-zero unexpected exit from squeue → uncertain
    return("unknown")
  }
  if (length(sq) && nzchar(sq[[1L]])) {
    st <- toupper(sq[[1L]])
    if (st %in% c("RUNNING", "PENDING", "CONFIGURING", "COMPLETING")) return("running")
    return("running")
  }
  sa <- tryCatch(
    system2(
      "sacct",
      c("-n", "-P", "-j", job_id, "--format=JobID,State,ExitCode"),
      stdout = TRUE, stderr = FALSE
    ),
    error = function(e) character()
  )
  sa_status <- attr(sa, "status")
  if (!is.null(sa_status) && !identical(as.integer(sa_status), 0L)) {
    return("unknown")
  }
  if (!length(sa)) return("unknown")
  # Prefer batch step line if present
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

#' Look up a Slurm job by name.
#' Returns list(outcome = found|absent|uncertain, job_id = ...).
#' Uncertain must NOT trigger automatic resubmission.
find_slurm_job_by_name <- function(job_name) {
  sq <- tryCatch(
    system2("squeue", c("-h", "-u", Sys.getenv("USER"), "-n", job_name, "-o", "%i"),
            stdout = TRUE, stderr = FALSE),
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
  if (!length(sa)) {
    return(list(outcome = "absent", job_id = NA_character_))
  }
  for (line in sa) {
    parts <- strsplit(line, "|", fixed = TRUE)[[1L]]
    if (length(parts) >= 1L && !grepl("\\.", parts[[1L]])) {
      return(list(outcome = "found", job_id = parts[[1L]]))
    }
  }
  list(outcome = "absent", job_id = NA_character_)
}

#' Exclusive recovery lock per campaign + coordinator site (prevents dual recover/submit).
with_recovery_lock <- function(state_root, site, campaign, expr, timeout_sec = 120) {
  base <- file.path(state_root, site)
  dir.create(base, recursive = TRUE, showWarnings = FALSE)
  lock_path <- file.path(base, paste0(".recovery_lock_", campaign))
  deadline <- Sys.time() + timeout_sec
  acquired <- FALSE
  while (Sys.time() < deadline) {
    # O_EXCL-style: succeed only if file does not already exist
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
    stop("Could not acquire recovery lock for ", site, "/", campaign, call. = FALSE)
  }
  on.exit(unlink(lock_path), add = TRUE)
  force(expr)
}

#' Reset a registry campaign. Requires explicit authorisation env flag and
#' verified absence of running coordinators/jobs for that campaign.
reset_registry_campaign <- function(reg, campaign,
                                    cell_types = sprintf("dummy_%02d", 1:10),
                                    pipeline_commit = "PLACEHOLDER",
                                    authorise = FALSE,
                                    confirm_no_running_jobs = FALSE) {
  if (!isTRUE(authorise) &&
      !identical(Sys.getenv("POSTERIOR_HCA_AUTHORISE_CAMPAIGN_RESET"), "1")) {
    stop(
      "Campaign reset refused: set POSTERIOR_HCA_AUTHORISE_CAMPAIGN_RESET=1 ",
      "and pass authorise=TRUE after verifying coordinators/jobs are terminated.",
      call. = FALSE
    )
  }
  if (!isTRUE(confirm_no_running_jobs)) {
    stop(
      "Campaign reset refused: pass confirm_no_running_jobs=TRUE after verifying ",
      "no coordinators or compute jobs remain for this campaign.",
      call. = FALSE
    )
  }
  init_registry_scaffold(
    reg$path,
    campaign = campaign,
    cell_types = cell_types,
    pipeline_commit = pipeline_commit
  )
  .git(c("add", file.path("campaigns", campaign)), dir = reg$path)
  .git_commit(
    reg$path,
    sprintf("authorised reset campaign %s", campaign),
    check = FALSE
  )
  push_ff(reg)
}

compute_job_name <- function(claim_id) {
  # Slurm job names are limited; keep prefix + short claim token
  short <- gsub("[^A-Za-z0-9]", "", as.character(claim_id))
  short <- substr(short, 1L, 20L)
  paste0("p3bdt_", short)
}
