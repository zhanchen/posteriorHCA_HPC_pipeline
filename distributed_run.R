#!/usr/bin/env Rscript
# Distributed coordinator: claim cell-type tasks from a Git registry and execute.
#
# Phase 3B: --mode dummy (default). Scientific path will call batch_run.R later.
#
# Examples:
#   Rscript distributed_run.R \
#     --registry-url git@github.com:zhanchen/posteriorHCA_registry.git \
#     --registry-dir /path/to/registry_clone \
#     --campaign test --site phoenix --mode dummy
#
# Recovery (only after verified process termination):
#   Rscript distributed_run.R ... --authorise-recovery \
#     --recover-cell-type dummy_01 --recover-claim-id <uuid>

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

parse_args <- function(argv) {
  out <- list(
    registry_url = Sys.getenv("POSTERIOR_HCA_REGISTRY_URL", unset = ""),
    registry_dir = Sys.getenv("POSTERIOR_HCA_REGISTRY_DIR", unset = ""),
    campaign = "test",
    site = Sys.getenv("POSTERIOR_HCA_SITE", unset = "phoenix"),
    mode = "dummy",
    output_root = file.path(pipeline_root, ".tmp", "phase3b_dummy"),
    config = NULL,
    max_tasks = Inf,
    duration_sec = 45,
    fail_cell_types = character(),
    authorise_recovery = FALSE,
    recover_cell_type = NULL,
    recover_claim_id = NULL,
    once = FALSE,
    help = FALSE
  )
  i <- 1L
  while (i <= length(argv)) {
    a <- argv[[i]]
    if (a %in% c("-h", "--help")) {
      out$help <- TRUE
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
    } else if (a == "--config") {
      i <- i + 1L; out$config <- argv[[i]]
    } else if (a == "--max-tasks") {
      i <- i + 1L; out$max_tasks <- as.numeric(argv[[i]])
    } else if (a == "--duration-sec") {
      i <- i + 1L; out$duration_sec <- as.numeric(argv[[i]])
    } else if (a == "--fail-cell-type") {
      i <- i + 1L; out$fail_cell_types <- c(out$fail_cell_types, argv[[i]])
    } else if (a == "--authorise-recovery") {
      out$authorise_recovery <- TRUE
    } else if (a == "--recover-cell-type") {
      i <- i + 1L; out$recover_cell_type <- argv[[i]]
    } else if (a == "--recover-claim-id") {
      i <- i + 1L; out$recover_claim_id <- argv[[i]]
    } else if (a == "--once") {
      out$once <- TRUE
    } else {
      stop("Unknown argument: ", a, call. = FALSE)
    }
    i <- i + 1L
  }
  out
}

print_help <- function() {
  cat("distributed_run.R — Git registry coordinator\n\n")
  cat("Required:\n")
  cat("  --registry-url URL   Git remote (SSH preferred)\n")
  cat("  --registry-dir PATH  Local clone path (unique per coordinator)\n")
  cat("  --campaign NAME      Campaign under campaigns/\n")
  cat("  --site NAME          Site label (phoenix|pawsey|gadi|local_*)\n\n")
  cat("Options:\n")
  cat("  --mode dummy|batch   Phase 3B uses dummy (default)\n")
  cat("  --output-root PATH   Dummy/scientific outputs root\n")
  cat("  --config PATH        For future batch_run.R mode\n")
  cat("  --max-tasks N        Stop after N successful claims\n")
  cat("  --duration-sec N     Dummy sleep seconds (default 45)\n")
  cat("  --once               Claim and run at most one task\n")
  cat("  --fail-cell-type X   Intentional dummy failure (repeatable)\n")
  cat("  --authorise-recovery --recover-cell-type X --recover-claim-id ID\n")
}

args <- parse_args(commandArgs(trailingOnly = TRUE))
if (isTRUE(args$help)) {
  print_help()
  quit(save = "no", status = 0)
}
if (!nzchar(args$registry_url) || !nzchar(args$registry_dir)) {
  print_help()
  stop("--registry-url and --registry-dir are required", call. = FALSE)
}
if (!args$mode %in% c("dummy", "batch")) {
  stop("--mode must be dummy or batch", call. = FALSE)
}

job_id <- Sys.getenv("SLURM_JOB_ID", unset = "")
host <- Sys.info()[["nodename"]]
cat("distributed_run start\n")
cat("  host:", host, "\n")
cat("  site:", args$site, "\n")
cat("  job_id:", if (nzchar(job_id)) job_id else "none", "\n")
cat("  mode:", args$mode, "\n")
cat("  campaign:", args$campaign, "\n")
cat("  registry_url:", args$registry_url, "\n")
cat("  registry_dir:", args$registry_dir, "\n")

# Do not propagate registry credentials into gene-level crew workers.
# Coordinator-only env; crew workers inherit site activate scripts without these.
Sys.setenv(POSTERIOR_HCA_REGISTRY_URL = "")
# Keep path for this process only via args$registry_dir

reg <- open_registry(args$registry_url, args$registry_dir)
registry_fetch(reg)

if (isTRUE(args$authorise_recovery)) {
  if (is.null(args$recover_cell_type) || is.null(args$recover_claim_id)) {
    stop("Recovery requires --recover-cell-type and --recover-claim-id", call. = FALSE)
  }
  cat("AUTHORISED RECOVERY for", args$recover_cell_type, args$recover_claim_id, "\n")
  res <- authorised_release_running(
    reg, args$campaign, args$recover_cell_type, args$recover_claim_id,
    termination_verified = TRUE,
    message = sprintf("authorised recovery by %s job=%s", args$site, job_id)
  )
  print(res)
  quit(save = "no", status = if (isTRUE(res$ok)) 0 else 2)
}

dir.create(args$output_root, recursive = TRUE, showWarnings = FALSE)
log_dir <- file.path(args$output_root, "coordinator_logs")
dir.create(log_dir, recursive = TRUE, showWarnings = FALSE)
exec_log <- file.path(
  log_dir,
  sprintf("%s_%s_%s.log", args$site, if (nzchar(job_id)) job_id else "noj", format(Sys.time(), "%Y%m%d%H%M%S"))
)
log_line <- function(...) {
  msg <- paste0(format(Sys.time(), "%Y-%m-%dT%H:%M:%S"), " ", paste0(..., collapse = ""))
  cat(msg, "\n")
  cat(msg, "\n", file = exec_log, append = TRUE)
}

n_done <- 0L
repeat {
  if (n_done >= args$max_tasks) {
    log_line("max-tasks reached: ", n_done)
    break
  }
  claim <- tryCatch(
    claim_pending_task(reg, args$campaign, site = args$site, job_id = job_id),
    error = function(e) {
      log_line("claim error: ", conditionMessage(e))
      structure(list(), class = "claim_error", message = conditionMessage(e))
    }
  )
  if (inherits(claim, "claim_error")) {
    quit(save = "no", status = 3)
  }
  if (is.null(claim)) {
    log_line("no pending tasks; clean exit")
    break
  }
  log_line(
    "claimed ", claim$cell_type, " claim_id=", claim$claim_id,
    " attempt=", claim$attempt
  )

  # Re-confirm ownership immediately before computation (uncertain-push safety)
  if (!isTRUE(verify_remote_claim(reg, args$campaign, claim$cell_type, claim$claim_id))) {
    log_line("ownership lost before execute; skipping computation for ", claim$cell_type)
    if (isTRUE(args$once)) break
    next
  }

  ok_exec <- FALSE
  exec_msg <- ""
  if (identical(args$mode, "dummy")) {
    fail <- claim$cell_type %in% args$fail_cell_types
    ok_exec <- tryCatch({
      run_dummy_task(
        cell_type = claim$cell_type,
        output_root = args$output_root,
        claim_id = claim$claim_id,
        site = args$site,
        duration_sec = args$duration_sec,
        fail = fail
      )
      TRUE
    }, error = function(e) {
      exec_msg <<- conditionMessage(e)
      FALSE
    })
  } else {
    # Future: batch_run.R --config ... --cell-type ...
    if (is.null(args$config)) {
      exec_msg <- "batch mode requires --config (deferred to Phase 3D)"
      ok_exec <- FALSE
    } else {
      cmd <- c(
        file.path(pipeline_root, "batch_run.R"),
        "--config", args$config,
        "--cell-type", claim$cell_type
      )
      log_line("would exec: Rscript ", paste(cmd, collapse = " "))
      exec_msg <- "batch mode not enabled in Phase 3B"
      ok_exec <- FALSE
    }
  }

  if (ok_exec) {
    val <- validate_task_completion(
      claim$cell_type, args$output_root, mode = "dummy"
    )
    if (!isTRUE(val$ok)) {
      ok_exec <- FALSE
      exec_msg <- paste(val$problems, collapse = "; ")
      log_line("completion validation FAILED: ", exec_msg)
    } else {
      log_line("completion validation PASS for ", claim$cell_type)
    }
  }

  final_status <- if (ok_exec) "done" else "failed"
  upd <- update_task_status(
    reg, args$campaign, claim$cell_type, claim$claim_id,
    status = final_status,
    message = if (ok_exec) "ok" else exec_msg
  )
  if (!isTRUE(upd$ok)) {
    log_line(
      "status update rejected (", upd$reason %||% "unknown",
      ") for ", claim$cell_type, " — leaving remote state unchanged"
    )
    # If we finished work but could not publish status (stale), record locally
    writeLines(
      c(final_status, exec_msg, claim$claim_id),
      file.path(dummy_task_dir(args$output_root, claim$cell_type), "status_sync_pending.txt")
    )
  } else {
    log_line("remote status -> ", final_status, " for ", claim$cell_type)
    n_done <- n_done + 1L
  }

  if (isTRUE(args$once)) break
}

log_line("distributed_run finished; tasks_updated=", n_done)
quit(save = "no", status = 0)
