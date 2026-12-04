#!/usr/bin/env Rscript
# Control-plane coordinator (Phase 3B / 3D.1).
#
# Runs on a network-enabled login/workflow node:
#   1. Recover local claims (sync GitHub for finished compute; never duplicate sbatch)
#   2. Claim a pending cell type from GitHub (FF push)
#   3. Dispatch offline compute (dummy Slurm) or scientific batch_run command
#   4. Monitor / simulate outcome; update GitHub registry
#   5. Claim the next task
#
# Shared registry settings: config/registry.yml
# Site paths: config/<site>.yml → registry:
#
# Examples:
#   Rscript distributed_run.R --site-config config/phoenix.yml --site phoenix_c1
#   Rscript distributed_run.R --site-config config/phoenix.yml --site phoenix_c1 --mode scientific
#   Rscript distributed_run.R --site-config config/phoenix.yml --site phoenix_t \
#     --mode scientific --simulate-outcome done --once --campaign phase3d1_demo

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

parse_args <- function(argv) {
  out <- list(
    site_config = file.path(pipeline_root, "config", "phoenix.yml"),
    registry_url = "",
    registry_dir = "",
    campaign = "",
    site = Sys.getenv("POSTERIOR_HCA_SITE", unset = ""),
    mode = "dummy",
    output_root = "",
    state_root = "",
    max_tasks = Inf,
    duration_sec = 30,
    poll_seconds = 10,
    fail_cell_types = character(),
    simulate_outcome = NULL,
    authorise_recovery = FALSE,
    recover_cell_type = NULL,
    recover_claim_id = NULL,
    once = FALSE,
    skip_recover = FALSE,
    skip_verification = identical(Sys.getenv("POSTERIOR_HCA_SKIP_VERIFICATION"), "1"),
    ready_file = Sys.getenv("POSTERIOR_HCA_READY_FILE", unset = ""),
    help = FALSE
  )
  i <- 1L
  while (i <= length(argv)) {
    a <- argv[[i]]
    if (a %in% c("-h", "--help")) {
      out$help <- TRUE
    } else if (a == "--site-config") {
      i <- i + 1L; out$site_config <- argv[[i]]
    } else if (a == "--registry-url") {
      i <- i + 1L; out$registry_url <- argv[[i]]
    } else if (a == "--registry-dir") {
      i <- i + 1L; out$registry_dir <- argv[[i]]
    } else if (a == "--campaign") {
      i <- i + 1L; out$campaign <- argv[[i]]
    } else if (a == "--site") {
      i <- i + 1L; out$site <- argv[[i]]
    } else if (a == "--mode") {
      i <- i + 1L; out$mode <- argv[[i]]
    } else if (a == "--output-root") {
      i <- i + 1L; out$output_root <- argv[[i]]
    } else if (a == "--state-root") {
      i <- i + 1L; out$state_root <- argv[[i]]
    } else if (a == "--max-tasks") {
      i <- i + 1L; out$max_tasks <- as.numeric(argv[[i]])
    } else if (a == "--duration-sec") {
      i <- i + 1L; out$duration_sec <- as.numeric(argv[[i]])
    } else if (a == "--poll-seconds") {
      i <- i + 1L; out$poll_seconds <- as.numeric(argv[[i]])
    } else if (a == "--fail-cell-type") {
      i <- i + 1L; out$fail_cell_types <- c(out$fail_cell_types, argv[[i]])
    } else if (a == "--simulate-outcome") {
      i <- i + 1L; out$simulate_outcome <- argv[[i]]
    } else if (a == "--authorise-recovery") {
      out$authorise_recovery <- TRUE
    } else if (a == "--recover-cell-type") {
      i <- i + 1L; out$recover_cell_type <- argv[[i]]
    } else if (a == "--recover-claim-id") {
      i <- i + 1L; out$recover_claim_id <- argv[[i]]
    } else if (a == "--once") {
      out$once <- TRUE
    } else if (a == "--skip-recover") {
      out$skip_recover <- TRUE
    } else if (a == "--skip-verification") {
      out$skip_verification <- TRUE
    } else if (a == "--ready-file") {
      i <- i + 1L; out$ready_file <- argv[[i]]
    } else {
      stop("Unknown argument: ", a, call. = FALSE)
    }
    i <- i + 1L
  }
  out
}

#' Construct the scientific batch_run command for a claimed cell type (not executed here).
build_scientific_exec_command <- function(site_config, cell_type, pipeline_root) {
  batch <- file.path(pipeline_root, "batch_run.R")
  cfg <- normalizePath(site_config, winslash = "/", mustWork = FALSE)
  if (!grepl("^/", site_config) && !file.exists(cfg)) {
    alt <- file.path(pipeline_root, site_config)
    if (file.exists(alt)) cfg <- normalizePath(alt, winslash = "/", mustWork = FALSE)
  }
  # Cell-type labels may contain spaces; quote for shell.
  paste(
    "Rscript", "--vanilla", shQuote(batch),
    "--config", shQuote(cfg),
    "--cell-type", shQuote(as.character(cell_type)[[1L]])
  )
}

print_help <- function() {
  cat("distributed_run.R — control-plane GitHub coordinator (offline compute)\n\n")
  cat("  --site-config PATH   Site YAML with registry: local paths\n")
  cat("  --site NAME          Coordinator site label (unique per process)\n")
  cat("  --mode dummy|scientific  Dummy Slurm (default) or scientific batch_run wiring\n")
  cat("  --registry-url URL   Override config/registry.yml\n")
  cat("  --registry-dir PATH  Override unique clone path\n")
  cat("  --campaign NAME      Override campaign\n")
  cat("  --output-root PATH   Dummy/scientific outputs\n")
  cat("  --state-root PATH    Local claim/job recovery state\n")
  cat("  --duration-sec N     Dummy compute wall sleep\n")
  cat("  --poll-seconds N     Scheduler poll interval\n")
  cat("  --once               At most one new claim after recovery\n")
  cat("  --simulate-outcome done|failed  Registry orchestration test (no compute)\n")
  cat("  --authorise-recovery --recover-cell-type X --recover-claim-id ID\n")
  cat("  --skip-verification  Bypass deployment gate (tests only)\n")
}

args <- parse_args(commandArgs(trailingOnly = TRUE))
if (isTRUE(args$help)) {
  print_help()
  quit(save = "no", status = 0)
}

cfg <- load_registry_config(
  pipeline_root = pipeline_root,
  site_config_path = args$site_config,
  overrides = list(
    url = args$registry_url,
    campaign = args$campaign,
    site = args$site,
    clone_dir = args$registry_dir,
    state_root = args$state_root,
    output_root = args$output_root
  )
)

if (!nzchar(cfg$site) || identical(cfg$site, "unknown") || identical(cfg$site, "NA")) {
  stop("--site is required (unique label per coordinator)", call. = FALSE)
}
if (!args$mode %in% c("dummy", "scientific")) {
  stop("--mode must be 'dummy' or 'scientific'", call. = FALSE)
}
if (!is.null(args$simulate_outcome)) {
  args$simulate_outcome <- tolower(as.character(args$simulate_outcome)[[1L]])
  if (!args$simulate_outcome %in% c("done", "failed")) {
    stop("--simulate-outcome must be 'done' or 'failed'", call. = FALSE)
  }
}
if (identical(args$mode, "scientific") && is.null(args$simulate_outcome) &&
    identical(Sys.getenv("POSTERIOR_HCA_ALLOW_SCIENTIFIC_EXEC"), "1")) {
  stop(
    "Live scientific submission is not enabled in Phase 3D.1 ",
    "(command construction + registry orchestration only). ",
    "Unset POSTERIOR_HCA_ALLOW_SCIENTIFIC_EXEC and use --simulate-outcome ",
    "for registry tests, or wait for the authorised scientific submit phase.",
    call. = FALSE
  )
}

# Deployment gate: require a PASS verification artefact matching current config.
# Bypass only for isolated tests with explicit env authorisation.
site_pipe_cfg <- load_pipeline_config(args$site_config, validate = FALSE)
gate <- require_deployment_verification(
  site_pipe_cfg,
  pipeline_root,
  skip = isTRUE(args$skip_verification),
  registry = list(
    url = cfg$url,
    branch = cfg$branch,
    campaign = cfg$campaign
  ),
  allow_dummy_skip = !is.null(args$simulate_outcome) &&
    identical(Sys.getenv("POSTERIOR_HCA_ALLOW_SKIP_VERIFICATION"), "1")
)
if (!isTRUE(gate$skipped)) {
  cat("  deployment_verification: PASS fingerprint=", gate$fingerprint, "\n", sep = "")
}

host <- Sys.info()[["nodename"]]
cat("distributed_run control-plane start\n")
cat("  host:", host, "\n")
cat("  site:", cfg$site, "\n")
cat("  registry_url:", cfg$url, "\n")
cat("  campaign:", cfg$campaign, "\n")
cat("  clone_dir:", cfg$clone_dir, "\n")
cat("  state_root:", cfg$state_root, "\n")
cat("  output_root:", cfg$output_root, "\n")
cat("  mode:", args$mode, "\n")
cat("  compute_slurm:", cfg$compute_slurm, "\n")
if (!is.null(args$simulate_outcome)) {
  cat("  simulate_outcome:", args$simulate_outcome, "(no compute / no batch_run)\n")
}

# Registry credentials stay on the control process only
Sys.setenv(POSTERIOR_HCA_REGISTRY_URL = "")

reg <- open_registry(cfg$url, cfg$clone_dir, branch = cfg$branch)
registry_fetch(reg)

if (isTRUE(args$authorise_recovery)) {
  if (is.null(args$recover_cell_type) || is.null(args$recover_claim_id)) {
    stop("Recovery requires --recover-cell-type and --recover-claim-id", call. = FALSE)
  }
  cat("AUTHORISED RECOVERY for", args$recover_cell_type, args$recover_claim_id, "\n")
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

submit_offline_compute <- function(claim) {
  slurm_script <- cfg$compute_slurm
  if (!grepl("^/", slurm_script)) {
    slurm_script <- file.path(pipeline_root, slurm_script)
  }
  if (!file.exists(slurm_script)) {
    stop("Compute Slurm script missing: ", slurm_script, call. = FALSE)
  }
  jname <- compute_job_name(claim$claim_id)
  fail_flag <- if (claim$cell_type %in% args$fail_cell_types) "1" else "0"
  # Values must be safe for sbatch --export (no commas/spaces in cell_type/claim_id).
  export_spec <- paste0(
    "ALL,",
    "POSTERIOR_HCA_CELL_TYPE=", claim$cell_type, ",",
    "POSTERIOR_HCA_CLAIM_ID=", claim$claim_id, ",",
    "POSTERIOR_HCA_SITE=", cfg$site, ",",
    "POSTERIOR_HCA_CAMPAIGN=", cfg$campaign, ",",
    "POSTERIOR_HCA_OUTPUT_ROOT=", cfg$output_root, ",",
    "POSTERIOR_HCA_DURATION_SEC=", as.integer(args$duration_sec), ",",
    "POSTERIOR_HCA_FAIL=", fail_flag
  )
  out <- system2(
    "sbatch",
    c(
      "--parsable",
      paste0("--job-name=", jname),
      paste0("--export=", export_spec),
      slurm_script
    ),
    stdout = TRUE,
    stderr = TRUE
  )
  status <- attr(out, "status") %||% 0L
  if (!identical(as.integer(status), 0L)) {
    stop("sbatch failed: ", paste(out, collapse = "\n"), call. = FALSE)
  }
  jid <- sub(";.*$", "", trimws(out[[1L]]))
  list(job_id = jid, job_name = jname)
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
    val <- validate_task_completion(
      claim$cell_type, cfg$output_root, mode = "dummy",
      claim_id = claim$claim_id,
      campaign = claim$campaign %||% cfg$campaign,
      site = claim$site %||% cfg$site
    )
    if (identical(st, "completed") || (identical(st, "failed") && isTRUE(val$ok))) {
      return(list(scheduler = st, validation = val))
    }
    if (identical(st, "failed")) {
      return(list(scheduler = st, validation = val))
    }
    if (isTRUE(val$ok) && identical(st, "unknown")) {
      # Claim-matched completion record present; scheduler accounting lag
      return(list(scheduler = "completed", validation = val))
    }
    if (identical(st, "missing") && isTRUE(val$ok)) {
      return(list(scheduler = "completed", validation = val))
    }
    log_line(
      "waiting cell=", claim$cell_type, " job=", claim$slurm_job_id,
      " scheduler=", st, " complete=", isTRUE(val$ok)
    )
    Sys.sleep(as.numeric(args$poll_seconds))
  }
}

recover_orphan_remote_claims <- function() {
  # GitHub running rows for this site with no local state (crash after claim, before save)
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
    existing <- load_claim_state(cfg$state_root, cfg$site, row$claim_id[[1L]])
    if (!is.null(existing)) next
    log_line("recreate local state for orphan remote claim ", row$cell_type[[1L]])
    local <- list(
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
    )
    save_claim_state(cfg$state_root, local)
  }
  invisible(NULL)
}

recover_local_claims <- function() {
  with_recovery_lock(cfg$state_root, cfg$site, cfg$campaign, {
    recover_orphan_remote_claims()
    states <- list_claim_states(cfg$state_root, cfg$site)
    synced <- 0L
    for (claim in states) {
      phase <- claim$phase %||% ""
      if (identical(phase, "synced") ||
          identical(phase, "released_cmd_only") ||
          identical(phase, "completed")) next
      # Campaign isolation: ignore foreign campaign claim state
      if (!is.null(claim$campaign) && nzchar(as.character(claim$campaign)) &&
          !identical(as.character(claim$campaign), as.character(cfg$campaign))) {
        next
      }
      log_line("recover local claim ", claim$cell_type, " phase=", phase,
               " claim_id=", claim$claim_id)

      if (!nzchar(as.character(claim$slurm_job_id %||% ""))) {
        # Interrupted before/during submit: look up by job name
        jname <- claim$job_name %||% compute_job_name(claim$claim_id)
        looked <- find_slurm_job_by_name(jname)
        if (identical(looked$outcome, "uncertain")) {
          log_line(
            "scheduler lookup uncertain for ", claim$cell_type,
            " — NOT resubmitting; will retry next restart"
          )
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
          # Confirmed no job — submit once
          if (!isTRUE(verify_remote_claim(reg, cfg$campaign, claim$cell_type, claim$claim_id))) {
            log_line("ownership lost for unfinished claim ", claim$cell_type, "; skip")
            claim$phase <- "abandoned"
            save_claim_state(cfg$state_root, claim)
            next
          }
          sub <- submit_offline_compute(claim)
          claim$slurm_job_id <- sub$job_id
          claim$job_name <- sub$job_name
          claim$phase <- "submitted"
          claim$submitted_at <- format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")
          save_claim_state(cfg$state_root, claim)
          update_running_job_id(
            reg, cfg$campaign, claim$cell_type, claim$claim_id, sub$job_id,
            message = sprintf("submitted %s", sub$job_id)
          )
          log_line("submitted recovered compute job ", sub$job_id, " for ", claim$cell_type)
        }
      } else {
        # Have a job id — if scheduler is unknown, do not treat as failed/resubmit
        st0 <- slurm_job_status(claim$slurm_job_id)
        if (identical(st0, "unknown")) {
          log_line(
            "scheduler status unknown for job ", claim$slurm_job_id,
            " — holding claim (no resubmit)"
          )
          claim$phase <- "recovery_uncertain"
          save_claim_state(cfg$state_root, claim)
          next
        }
      }

      wait <- wait_for_compute(claim)
      ok <- identical(wait$scheduler, "completed") && isTRUE(wait$validation$ok)
      final_status <- if (ok) "done" else "failed"
      msg <- if (ok) "ok" else paste(
        "scheduler=", wait$scheduler,
        paste(wait$validation$problems %||% "", collapse = "; ")
      )
      claim$phase <- "completed"
      claim$completed_at <- format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")
      save_claim_state(cfg$state_root, claim)
      upd <- sync_claim_to_github(claim, final_status, msg)
      log_line(
        "recovered sync ", claim$cell_type, " -> ", final_status,
        " ok=", isTRUE(upd$ok)
      )
      if (isTRUE(upd$ok)) synced <- synced + 1L
    }
    synced
  })
}

# Optional readiness barrier for concurrent control-plane tests
if (nzchar(args$ready_file)) {
  log_line("waiting for ready file ", args$ready_file)
  for (i in seq_len(120L)) {
    if (file.exists(args$ready_file)) break
    Sys.sleep(5)
  }
  if (!file.exists(args$ready_file)) {
    stop("Ready file not seen: ", args$ready_file, call. = FALSE)
  }
  log_line("ready barrier observed")
}

n_done <- 0L
if (!isTRUE(args$skip_recover)) {
  n_done <- n_done + recover_local_claims()
}

repeat {
  if (n_done >= args$max_tasks) {
    log_line("max-tasks reached: ", n_done)
    break
  }

  claim <- tryCatch(
    claim_pending_task(reg, cfg$campaign, site = cfg$site, job_id = ""),
    error = function(e) {
      log_line("claim error: ", conditionMessage(e))
      # Transient GitHub failures: back off and continue (recovery keeps local state)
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
  log_line("claimed ", claim$cell_type, " claim_id=", claim$claim_id,
           " attempt=", claim$attempt)

  owned <- tryCatch(
    verify_remote_claim(reg, cfg$campaign, claim$cell_type, claim$claim_id),
    error = function(e) {
      log_line("verify_remote_claim transient error: ", conditionMessage(e))
      Sys.sleep(8)
      tryCatch(
        verify_remote_claim(reg, cfg$campaign, claim$cell_type, claim$claim_id),
        error = function(e2) NA
      )
    }
  )
  if (is.na(owned)) {
    log_line("GitHub unreachable after claim; local state will recover on restart")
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
      claimed_at = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")
    )
    save_claim_state(cfg$state_root, local)
    if (isTRUE(args$once)) break
    next
  }
  if (!isTRUE(owned)) {
    log_line("ownership lost before submit; skip ", claim$cell_type)
    if (isTRUE(args$once)) break
    next
  }

  local <- list(
    cell_type = claim$cell_type,
    claim_id = claim$claim_id,
    site = cfg$site,
    campaign = cfg$campaign,
    attempt = claim$attempt,
    mode = args$mode,
    phase = "claimed",
    slurm_job_id = "",
    job_name = compute_job_name(claim$claim_id),
    output_root = cfg$output_root,
    claimed_at = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")
  )

  # Scientific interface: always construct the batch_run command for the claim.
  if (identical(args$mode, "scientific")) {
    local$exec_command <- build_scientific_exec_command(
      args$site_config, claim$cell_type, pipeline_root
    )
    log_line("scientific_exec_command ", local$exec_command)
  }
  save_claim_state(cfg$state_root, local)

  # Registry orchestration simulation (no Slurm / no batch_run).
  if (!is.null(args$simulate_outcome)) {
    final_status <- args$simulate_outcome
    msg <- sprintf(
      "simulated_%s mode=%s%s",
      final_status,
      args$mode,
      if (!is.null(local$exec_command)) paste0(" cmd=", local$exec_command) else ""
    )
    local$phase <- "completed"
    local$completed_at <- format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")
    save_claim_state(cfg$state_root, local)
    upd <- sync_claim_to_github(local, final_status, msg)
    log_line(
      "simulated remote status -> ", final_status, " for ", local$cell_type,
      " ok=", isTRUE(upd$ok)
    )
    if (isTRUE(upd$ok)) n_done <- n_done + 1L
    if (isTRUE(args$once)) break
    next
  }

  if (identical(args$mode, "scientific")) {
    # Wired but not executed in Phase 3D.1: release claim so campaigns stay usable.
    log_line(
      "scientific live submit disabled (Phase 3D.1); releasing claim after command construction"
    )
    rel <- authorised_release_running(
      reg, cfg$campaign, local$cell_type, local$claim_id,
      termination_verified = TRUE,
      message = sprintf("phase3d1_cmd_only %s", local$exec_command %||% "")
    )
    local$phase <- if (isTRUE(rel$ok)) "released_cmd_only" else "release_pending"
    save_claim_state(cfg$state_root, local)
    if (isTRUE(args$once)) break
    next
  }

  # Dummy mode: offline Slurm compute (unchanged)
  sub <- tryCatch(
    submit_offline_compute(local),
    error = function(e) {
      log_line("sbatch error: ", conditionMessage(e))
      NULL
    }
  )
  if (is.null(sub)) {
    # Leave GitHub as running; local phase=claimed for restart recovery
    log_line("submit failed; local state kept for restart (no auto-release)")
    if (isTRUE(args$once)) break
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
  log_line("submitted offline compute job ", sub$job_id, " name=", sub$job_name)

  wait <- wait_for_compute(local)
  ok <- identical(wait$scheduler, "completed") && isTRUE(wait$validation$ok)
  final_status <- if (ok) "done" else "failed"
  msg <- if (ok) "ok" else paste(
    "scheduler=", wait$scheduler,
    paste(wait$validation$problems %||% "", collapse = "; ")
  )
  local$phase <- "completed"
  local$completed_at <- format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")
  save_claim_state(cfg$state_root, local)

  upd <- sync_claim_to_github(local, final_status, msg)
  if (!isTRUE(upd$ok)) {
    log_line(
      "GitHub status update pending for ", local$cell_type,
      " (", upd$reason %||% "unknown", ") — local completion retained"
    )
  } else {
    log_line("remote status -> ", final_status, " for ", local$cell_type)
    n_done <- n_done + 1L
  }

  if (isTRUE(args$once)) break
}

log_line("distributed_run finished; tasks_synced=", n_done)
quit(save = "no", status = 0)
