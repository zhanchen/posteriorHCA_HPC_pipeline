# Phase 3D.1 isolated registry orchestration test (no batch_run / no scientific Slurm).
suppressPackageStartupMessages({
  source("functions/task_registry.R")
  source("functions/load_registry_config.R")
})

dir.create(".tmp/logs", recursive = TRUE, showWarnings = FALSE)
campaign <- Sys.getenv("POSTERIOR_HCA_CAMPAIGN", unset = "")
if (!nzchar(campaign)) {
  campaign <- paste0("phase3d1_", format(Sys.time(), "%Y%m%d%H%M%S"))
  Sys.setenv(POSTERIOR_HCA_CAMPAIGN = campaign)
}
cat("campaign=", campaign, "\n", sep = "")

cfg <- load_registry_config(site_config_path = "config/phoenix.yml")
stopifnot(identical(cfg$campaign, campaign))

seed_dir <- file.path(cfg$clone_root, paste0("phase3d1_seed_", Sys.getpid()))
if (dir.exists(seed_dir)) unlink(seed_dir, recursive = TRUE)
reg <- open_registry(cfg$url, seed_dir, branch = cfg$branch)
registry_fetch(reg)
sha <- tryCatch(
  system2("git", c("rev-parse", "--short", "HEAD"), stdout = TRUE)[1],
  error = function(e) "unknown"
)
init_registry_scaffold(
  reg$path,
  campaign = campaign,
  cell_types = c("plasma", "nk"),
  pipeline_commit = sha,
  dataset_version = "v2",
  scientific_config = "phase3d1_orch"
)
.git(c("add", file.path("campaigns", campaign)), dir = reg$path)
.git_commit(reg$path, paste("phase3d1 seed", campaign), check = FALSE)
pushed <- push_ff(reg)
print(pushed)
if (!isTRUE(pushed$ok) && !isTRUE(pushed$uncertain)) {
  stop("seed push failed: ", pushed$detail %||% "", call. = FALSE)
}
tasks <- read_tasks(reg$path, campaign)
cat("seeded_pending=", sum(tasks$status == "pending"), "\n", sep = "")
writeLines(campaign, ".tmp/phase3d1_campaign.txt")

out_root <- file.path(normalizePath("."), ".tmp", "phase3d1_orch")
state_root <- file.path(normalizePath("."), ".tmp", "phase3d1_state")
dir.create(out_root, recursive = TRUE, showWarnings = FALSE)
dir.create(state_root, recursive = TRUE, showWarnings = FALSE)

run_one <- function(outcome, site) {
  clone <- file.path(cfg$clone_root, paste0(site, "_", Sys.getpid()))
  if (dir.exists(clone)) unlink(clone, recursive = TRUE)
  args <- c(
    "distributed_run.R",
    "--site-config", "config/phoenix.yml",
    "--site", site,
    "--mode", "scientific",
    "--simulate-outcome", outcome,
    "--once",
    "--skip-recover",
    "--skip-verification",
    "--campaign", campaign,
    "--registry-dir", clone,
    "--state-root", state_root,
    "--output-root", out_root
  )
  logf <- file.path(".tmp/logs", paste0("phase3d1_", site, "_", outcome, ".log"))
  status <- system2("Rscript", c("--vanilla", args), stdout = logf, stderr = logf)
  list(status = status, log = logf, clone = clone)
}

r_done <- run_one("done", "phoenix_orch_done")
r_fail <- run_one("failed", "phoenix_orch_fail")
cat("done_exit=", r_done$status, " fail_exit=", r_fail$status, "\n", sep = "")

# Inspect remote tasks
chk_dir <- file.path(cfg$clone_root, paste0("phase3d1_check_", Sys.getpid()))
if (dir.exists(chk_dir)) unlink(chk_dir, recursive = TRUE)
reg2 <- open_registry(cfg$url, chk_dir, branch = cfg$branch)
registry_fetch(reg2)
final <- read_tasks(reg2$path, campaign)
print(final[, c("cell_type", "status", "site", "claim_id", "message")])

# Logs must contain constructed scientific command (not executed)
log_txt <- paste(readLines(r_done$log, warn = FALSE), collapse = "\n")
has_cmd <- grepl("scientific_exec_command", log_txt) &&
  grepl("batch_run.R", log_txt) &&
  grepl("--cell-type", log_txt)
has_no_batch_exec <- !grepl("posteriorHCA batch_run", log_txt)
cat("has_scientific_cmd_in_log=", has_cmd, "\n", sep = "")
cat("batch_run_not_executed=", has_no_batch_exec, "\n", sep = "")

ok_done <- any(final$cell_type == "plasma" & final$status == "done") ||
  any(final$status == "done")
ok_fail <- any(final$status == "failed")
# Both cells should be terminal
ok_all <- identical(sort(unique(final$status)), c("done", "failed")) ||
  (ok_done && ok_fail && !any(final$status == "pending"))

results <- data.frame(
  check = c(
    "seed_push",
    "simulate_done_exit0",
    "simulate_failed_exit0",
    "registry_has_done",
    "registry_has_failed",
    "scientific_cmd_logged",
    "batch_run_not_executed",
    "no_pending_left"
  ),
  pass = c(
    isTRUE(pushed$ok) || isTRUE(pushed$uncertain),
    identical(as.integer(r_done$status), 0L),
    identical(as.integer(r_fail$status), 0L),
    ok_done,
    ok_fail,
    has_cmd,
    has_no_batch_exec,
    !any(final$status == "pending")
  ),
  stringsAsFactors = FALSE
)
print(results)
utils::write.csv(results, ".tmp/phase3d1_orch_results.csv", row.names = FALSE)
utils::write.csv(final, ".tmp/phase3d1_final_tasks.csv", row.names = FALSE)

if (!all(results$pass)) {
  quit(save = "no", status = 1)
}
cat("PHASE3D1_ORCH_PASS\n")
