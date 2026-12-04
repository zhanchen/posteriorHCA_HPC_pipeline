#!/usr/bin/env Rscript
# Control-plane coordinator: claim cell types from GitHub, submit offline
# scientific compute (batch_run via Slurm), sync registry status.
#
#   Rscript distributed_run.R --config config/phoenix.yml
#
# Site YAML + config/registry.yml supply paths, campaign and compute script.
# Optional: POSTERIOR_HCA_SITE for a unique coordinator label when several
# processes share one host (defaults to site: from YAML).

resolve_pipeline_root <- function() {
  args <- commandArgs(trailingOnly = FALSE)
  file_arg <- grep("^--file=", args, value = TRUE)
  if (length(file_arg) == 1L) {
    return(dirname(normalizePath(sub("^--file=", "", file_arg), mustWork = TRUE)))
  }
  normalizePath(".", winslash = "/", mustWork = TRUE)
}

pipeline_root <- resolve_pipeline_root()
Sys.setenv(POSTERIOR_HCA_PIPELINE_ROOT = pipeline_root)
source(file.path(pipeline_root, "functions", "task_registry.R"))
source(file.path(pipeline_root, "functions", "load_registry_config.R"))
source(file.path(pipeline_root, "functions", "load_pipeline_config.R"))
source(file.path(pipeline_root, "functions", "deployment_verification.R"))

`%||%` <- function(a, b) if (!is.null(a) && length(a)) a else b

parse_args <- function(argv) {
  out <- list(
    config = file.path(pipeline_root, "config", "phoenix.yml"),
    site = Sys.getenv("POSTERIOR_HCA_SITE", unset = ""),
    poll_seconds = 30,
    authorise_recovery = FALSE,
    recover_cell_type = NULL,
    recover_claim_id = NULL,
    help = FALSE
  )
  i <- 1L
  while (i <= length(argv)) {
    a <- argv[[i]]
    if (a %in% c("-h", "--help")) {
      out$help <- TRUE
    } else if (a %in% c("--config", "--site-config")) {
      i <- i + 1L; out$config <- argv[[i]]
    } else if (a == "--site") {
      i <- i + 1L; out$site <- argv[[i]]
    } else if (a == "--poll-seconds") {
      i <- i + 1L; out$poll_seconds <- as.numeric(argv[[i]])
    } else if (a == "--authorise-recovery") {
      out$authorise_recovery <- TRUE
    } else if (a == "--recover-cell-type") {
      i <- i + 1L; out$recover_cell_type <- argv[[i]]
    } else if (a == "--recover-claim-id") {
      i <- i + 1L; out$recover_claim_id <- argv[[i]]
    } else {
      stop("Unknown argument: ", a, call. = FALSE)
    }
    i <- i + 1L
  }
  out
}

print_help <- function() {
  cat("distributed_run.R — registry coordinator (offline scientific compute)\n\n")
  cat("  --config PATH   Site YAML (default config/phoenix.yml)\n")
  cat("  --site NAME     Coordinator label (default: YAML site: / POSTERIOR_HCA_SITE)\n")
  cat("  --authorise-recovery --recover-cell-type X --recover-claim-id ID\n")
}

args <- parse_args(commandArgs(trailingOnly = TRUE))
if (isTRUE(args$help)) {
  print_help()
  quit(save = "no", status = 0)
}

site_config <- args$config
if (!grepl("^/", site_config) && !file.exists(site_config)) {
  alt <- file.path(pipeline_root, site_config)
  if (file.exists(alt)) site_config <- alt
}
site_config <- normalizePath(site_config, winslash = "/", mustWork = TRUE)

site_pipe_cfg <- load_pipeline_config(site_config, validate = FALSE)
cfg <- load_registry_config(
  pipeline_root = pipeline_root,
  site_config_path = site_config,
  overrides = list(site = args$site)
)
if (!nzchar(cfg$site) || identical(cfg$site, "unknown") || identical(cfg$site, "NA")) {
  cfg$site <- as.character(site_pipe_cfg$site %||% "site")
}

gate <- require_deployment_verification(
  site_pipe_cfg,
  pipeline_root,
  registry = list(url = cfg$url, branch = cfg$branch, campaign = cfg$campaign)
)
cat("deployment_verification: PASS fingerprint=", gate$fingerprint, "\n", sep = "")

cat("distributed_run start\n")
cat("  host:", Sys.info()[["nodename"]], "\n")
cat("  config:", site_config, "\n")
cat("  site:", cfg$site, "\n")
cat("  campaign:", cfg$campaign, "\n")
cat("  compute_slurm:", cfg$compute_slurm, "\n")

Sys.setenv(POSTERIOR_HCA_REGISTRY_URL = "")

reg <- open_registry(cfg$url, cfg$clone_dir, branch = cfg$branch)
registry_fetch(reg)

if (isTRUE(args$authorise_recovery)) {
  if (is.null(args$recover_cell_type) || is.null(args$recover_claim_id)) {
    stop("Recovery requires --recover-cell-type and --recover-claim-id", call. = FALSE)
  }
  res <- authorised_release_running(
    reg, cfg$campaign, args$recover_cell_type, args$recover_claim_id,
    termination_verified = TRUE,
    message = sprintf("authorised recovery by %s", cfg$site)
  )
  print(res)
  quit(save = "no", status = if (isTRUE(res$ok)) 0 else 2)
}

dir.create(cfg$output_root, recursive = TRUE, showWarnings = FALSE)
dir.create(cfg$state_root, recursive = TRUE, showWarnings = FALSE)
log_dir <- file.path(cfg$output_root, "coordinator_logs")
dir.create(log_dir, recursive = TRUE, showWarnings = FALSE)
exec_log <- file.path(
  log_dir,
  sprintf("control_%s_%s.log", cfg$site, format(Sys.time(), "%Y%m%d%H%M%S"))
)
log_line <- function(...) {
  msg <- paste0(format(Sys.time(), "%Y-%m-%dT%H:%M:%S"), " ", paste0(..., collapse = ""))
  cat(msg, "\n")
  cat(msg, "\n", file = exec_log, append = TRUE)
}

submit_scientific_compute <- function(claim) {
  slurm_script <- cfg$compute_slurm
  if (!grepl("^/", slurm_script)) {
    slurm_script <- file.path(pipeline_root, slurm_script)
  }
  if (!file.exists(slurm_script)) {
    stop("Compute Slurm script missing: ", slurm_script, call. = FALSE)
  }
  # Cell-type labels must not contain commas (sbatch --export delimiter).
  if (grepl(",", claim$cell_type, fixed = TRUE)) {
    stop("cell_type contains comma; cannot pass via sbatch --export: ", claim$cell_type,
         call. = FALSE)
  }
  jname <- compute_job_name(claim$claim_id)
  export_spec <- paste0(
    "ALL,",
    "POSTERIOR_HCA_CELL_TYPE=", claim$cell_type, ",",
    "POSTERIOR_HCA_CLAIM_ID=", claim$claim_id, ",",
    "POSTERIOR_HCA_SITE=", cfg$site, ",",
    "POSTERIOR_HCA_CAMPAIGN=", cfg$campaign, ",",
    "POSTERIOR_HCA_SITE_CONFIG=", site_config, ",",
    "POSTERIOR_HCA_PIPELINE_ROOT=", pipeline_root
  )
  out <- system2(
    "sbatch",
    c("--parsable", paste0("--job-name=", jname), paste0("--export=", export_spec), slurm_script),
    stdout = TRUE,
    stderr = TRUE
  )
  status <- attr(out, "status") %||% 0L
  if (!identical(as.integer(status), 0L)) {
    stop("sbatch failed: ", paste(out, collapse = "\n"), call. = FALSE)
  }
  list(job_id = sub(";.*$", "", trimws(out[[1L]])), job_name = jname)
}

sync_claim_to_github <- function(claim, final_status, message) {
  upd <- update_task_status(
    reg, cfg$campaign, claim$cell_type, claim$claim_id,
    status = final_status,
    message = message
  )
  claim$phase <- if (isTRUE(upd$ok)) "synced" else "sync_pending"
  claim$final_status <- final_status
  claim$sync_message <- message
  claim$synced_at <- if (isTRUE(upd$ok)) format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z") else ""
  save_claim_state(cfg$state_root, claim)
  upd
}

wait_for_compute <- function(claim) {
  repeat {
    st <- slurm_job_status(claim$slurm_job_id)
    if (st %in% c("completed", "failed")) {
      return(list(scheduler = st, ok = identical(st, "completed")))
    }
    log_line(
      "waiting cell=", claim$cell_type, " job=", claim$slurm_job_id,
      " scheduler=", st
    )
    Sys.sleep(as.numeric(args$poll_seconds))
  }
}

recover_orphan_remote_claims <- function() {
  tasks <- tryCatch(
    remote_tasks_snapshot(reg, cfg$campaign),
    error = function(e) {
      log_line("orphan scan fetch failed: ", conditionMessage(e))
      NULL
    }
  )
  if (is.null(tasks)) return(invisible(NULL))
  ours <- tasks[tasks$status == "running" & tasks$site == cfg$site & nzchar(tasks$claim_id), , drop = FALSE]
  for (i in seq_len(nrow(ours))) {
    row <- ours[i, , drop = FALSE]
    if (!is.null(load_claim_state(cfg$state_root, cfg$site, row$claim_id[[1L]]))) next
    log_line("recreate local state for orphan remote claim ", row$cell_type[[1L]])
    save_claim_state(cfg$state_root, list(
      cell_type = row$cell_type[[1L]],
      claim_id = row$claim_id[[1L]],
      site = cfg$site,
      campaign = cfg$campaign,
      attempt = as.integer(row$attempt[[1L]] %||% 1L),
      phase = "claimed",
      slurm_job_id = as.character(row$job_id[[1L]] %||% ""),
      job_name = compute_job_name(row$claim_id[[1L]]),
      output_root = cfg$output_root,
      claimed_at = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")
    ))
  }
  invisible(NULL)
}

recover_local_claims <- function() {
  with_recovery_lock(cfg$state_root, cfg$site, cfg$campaign, {
    recover_orphan_remote_claims()
    synced <- 0L
    for (claim in list_claim_states(cfg$state_root, cfg$site)) {
      phase <- claim$phase %||% ""
      if (phase %in% c("synced", "completed")) next
      if (!is.null(claim$campaign) && nzchar(as.character(claim$campaign)) &&
          !identical(as.character(claim$campaign), as.character(cfg$campaign))) {
        next
      }
      log_line("recover local claim ", claim$cell_type, " phase=", phase,
               " claim_id=", claim$claim_id)

      if (!nzchar(as.character(claim$slurm_job_id %||% ""))) {
        looked <- find_slurm_job_by_name(claim$job_name %||% compute_job_name(claim$claim_id))
        if (identical(looked$outcome, "uncertain")) {
          claim$phase <- "recovery_uncertain"
          save_claim_state(cfg$state_root, claim)
          next
        }
        if (identical(looked$outcome, "found") && nzchar(looked$job_id %||% "")) {
          claim$slurm_job_id <- looked$job_id
          claim$phase <- "submitted"
          save_claim_state(cfg$state_root, claim)
          update_running_job_id(
            reg, cfg$campaign, claim$cell_type, claim$claim_id, looked$job_id,
            message = "recovered job_id"
          )
        } else if (identical(looked$outcome, "absent")) {
          if (!isTRUE(verify_remote_claim(reg, cfg$campaign, claim$cell_type, claim$claim_id))) {
            claim$phase <- "abandoned"
            save_claim_state(cfg$state_root, claim)
            next
          }
          sub <- submit_scientific_compute(claim)
          claim$slurm_job_id <- sub$job_id
          claim$job_name <- sub$job_name
          claim$phase <- "submitted"
          claim$submitted_at <- format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")
          save_claim_state(cfg$state_root, claim)
          update_running_job_id(
            reg, cfg$campaign, claim$cell_type, claim$claim_id, sub$job_id,
            message = sprintf("submitted %s", sub$job_id)
          )
        }
      } else if (identical(slurm_job_status(claim$slurm_job_id), "unknown")) {
        claim$phase <- "recovery_uncertain"
        save_claim_state(cfg$state_root, claim)
        next
      }

      wait <- wait_for_compute(claim)
      final_status <- if (isTRUE(wait$ok)) "done" else "failed"
      claim$phase <- "completed"
      claim$completed_at <- format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")
      save_claim_state(cfg$state_root, claim)
      upd <- sync_claim_to_github(claim, final_status, paste0("scheduler=", wait$scheduler))
      if (isTRUE(upd$ok)) synced <- synced + 1L
    }
    synced
  })
}

n_done <- recover_local_claims()

repeat {
  claim <- tryCatch(
    claim_pending_task(reg, cfg$campaign, site = cfg$site, job_id = ""),
    error = function(e) {
      log_line("claim error: ", conditionMessage(e))
      if (grepl("Connection reset|timed out|Could not read from remote|kex_exchange",
                conditionMessage(e), ignore.case = TRUE)) {
        Sys.sleep(10)
        return(structure(list(retry = TRUE), class = "claim_retry"))
      }
      structure(list(), class = "claim_error", message = conditionMessage(e))
    }
  )
  if (inherits(claim, "claim_retry")) next
  if (inherits(claim, "claim_error")) quit(save = "no", status = 3)
  if (is.null(claim)) {
    log_line("no pending tasks; clean exit")
    break
  }
  log_line("claimed ", claim$cell_type, " claim_id=", claim$claim_id)

  owned <- tryCatch(
    verify_remote_claim(reg, cfg$campaign, claim$cell_type, claim$claim_id),
    error = function(e) {
      Sys.sleep(8)
      tryCatch(
        verify_remote_claim(reg, cfg$campaign, claim$cell_type, claim$claim_id),
        error = function(e2) NA
      )
    }
  )
  if (is.na(owned)) {
    save_claim_state(cfg$state_root, list(
      cell_type = claim$cell_type, claim_id = claim$claim_id, site = cfg$site,
      campaign = cfg$campaign, attempt = claim$attempt, phase = "claimed",
      slurm_job_id = "", job_name = compute_job_name(claim$claim_id),
      output_root = cfg$output_root,
      claimed_at = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")
    ))
    next
  }
  if (!isTRUE(owned)) {
    log_line("ownership lost before submit; skip ", claim$cell_type)
    next
  }

  local <- list(
    cell_type = claim$cell_type,
    claim_id = claim$claim_id,
    site = cfg$site,
    campaign = cfg$campaign,
    attempt = claim$attempt,
    phase = "claimed",
    slurm_job_id = "",
    job_name = compute_job_name(claim$claim_id),
    output_root = cfg$output_root,
    site_config = site_config,
    claimed_at = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")
  )
  save_claim_state(cfg$state_root, local)

  sub <- tryCatch(
    submit_scientific_compute(local),
    error = function(e) {
      log_line("sbatch error: ", conditionMessage(e))
      NULL
    }
  )
  if (is.null(sub)) {
    log_line("submit failed; local state kept for restart")
    next
  }

  local$slurm_job_id <- sub$job_id
  local$job_name <- sub$job_name
  local$phase <- "submitted"
  local$submitted_at <- format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")
  save_claim_state(cfg$state_root, local)
  update_running_job_id(
    reg, cfg$campaign, local$cell_type, local$claim_id, sub$job_id,
    message = sprintf("submitted %s", sub$job_id)
  )
  log_line("submitted scientific job ", sub$job_id, " cell=", local$cell_type)

  wait <- wait_for_compute(local)
  final_status <- if (isTRUE(wait$ok)) "done" else "failed"
  local$phase <- "completed"
  local$completed_at <- format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")
  save_claim_state(cfg$state_root, local)
  upd <- sync_claim_to_github(local, final_status, paste0("scheduler=", wait$scheduler))
  if (isTRUE(upd$ok)) {
    log_line("remote status -> ", final_status, " for ", local$cell_type)
    n_done <- n_done + 1L
  } else {
    log_line("GitHub status update pending for ", local$cell_type)
  }
}

log_line("distributed_run finished; tasks_synced=", n_done)
quit(save = "no", status = 0)
