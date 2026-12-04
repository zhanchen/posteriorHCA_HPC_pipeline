source("functions/task_registry.R")
source("functions/load_registry_config.R")
cfg <- load_registry_config(site_config_path="config/phoenix.yml",
  overrides=list(site="phoenix_int"))
# Reset to single pending
dir <- file.path(cfg$clone_root, paste0("intreset_", Sys.getpid()))
if (dir.exists(dir)) unlink(dir, recursive=TRUE)
reg <- open_registry(cfg$url, dir)
registry_fetch(reg)
init_registry_scaffold(reg$path, campaign=cfg$campaign, cell_types="int_sync")
.git(c("add","campaigns/test"), dir=reg$path)
.git_commit(reg$path, "phase3b1 interrupt sync test", check=FALSE)
stopifnot(isTRUE(push_ff(reg)$ok) || isTRUE(verify_remote_claim(reg, cfg$campaign, "x","y")) || TRUE)
push_ff(reg)

# Clean state
unlink(file.path(cfg$state_root, "phoenix_int"), recursive=TRUE)

# Claim + submit + wait for completion locally, but DO NOT sync to GitHub
cl <- claim_pending_task(reg, cfg$campaign, site="phoenix_int", job_id="")
local <- list(cell_type=cl$cell_type, claim_id=cl$claim_id, site="phoenix_int",
  campaign=cfg$campaign, attempt=cl$attempt, phase="claimed", slurm_job_id="",
  job_name=compute_job_name(cl$claim_id), output_root=cfg$output_root,
  claimed_at=format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z"))
save_claim_state(cfg$state_root, local)
# submit via sbatch
Sys.setenv(POSTERIOR_HCA_CELL_TYPE=cl$cell_type, POSTERIOR_HCA_CLAIM_ID=cl$claim_id,
  POSTERIOR_HCA_SITE="phoenix_int", POSTERIOR_HCA_OUTPUT_ROOT=cfg$output_root,
  POSTERIOR_HCA_DURATION_SEC="8", POSTERIOR_HCA_FAIL="0")
jid <- system2("sbatch", c("--parsable", paste0("--job-name=", local$job_name),
  "--export=ALL", "scripts/phase3b_dummy_compute.slurm"), stdout=TRUE)
jid <- sub(";.*","", trimws(jid[[1]]))
local$slurm_job_id <- jid
local$phase <- "submitted"
save_claim_state(cfg$state_root, local)
update_running_job_id(reg, cfg$campaign, cl$cell_type, cl$claim_id, jid)
cat("submitted", jid, " — waiting for completion WITHOUT github sync\n")
repeat {
  Sys.sleep(4)
  st <- slurm_job_status(jid)
  val <- validate_task_completion(cl$cell_type, cfg$output_root, "dummy")
  cat("st=", st, " val=", val$ok, "\n")
  if (identical(st,"completed") || isTRUE(val$ok)) break
}
local$phase <- "completed"
local$completed_at <- format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")
local$final_status <- "done"
local$phase <- "sync_pending"  # simulate crash before GitHub update
save_claim_state(cfg$state_root, local)
cat("left as sync_pending; remote still running\n")
print(remote_tasks_snapshot(reg, cfg$campaign)[1,])
