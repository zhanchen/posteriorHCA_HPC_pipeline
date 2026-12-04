#!/usr/bin/env Rscript
# Minimal Slurm crew worker probe (Phase 3B.2). Writes worker evidence list.
suppressPackageStartupMessages({
  library(targets)
  library(crew)
  library(crew.cluster)
})

`%||%` <- function(a, b) if (!is.null(a) && length(a)) a else b

root <- Sys.getenv(
  "POSTERIOR_HCA_PIPELINE_ROOT",
  unset = "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS"
)
act <- Sys.getenv(
  "POSTERIOR_HCA_ACTIVATION",
  unset = file.path(root, "scripts/env/activate_R46_phoenix.sh")
)
account <- Sys.getenv("POSTERIOR_HCA_SLURM_ACCOUNT", unset = "saigencir003")
partition <- Sys.getenv("POSTERIOR_HCA_SLURM_PARTITION", unset = "icelake")
h5ad <- Sys.getenv("POSTERIOR_HCA_INPUT_H5AD", unset = "")
stopifnot(file.exists(act))

source(file.path(root, "functions/crew_listen_host.R"), local = FALSE)

td <- file.path(
  Sys.getenv("TMPDIR", unset = tempdir()),
  paste0("smoke_crew_", Sys.getpid())
)
unlink(td, recursive = TRUE)
dir.create(td, recursive = TRUE, showWarnings = FALSE)
setwd(td)

log_dir <- file.path(root, ".tmp/logs")
dir.create(log_dir, recursive = TRUE, showWarnings = FALSE)
worker_log <- file.path(log_dir, "phase3b2_smoke_crew_worker_%A_%a.log")

script_lines <- paste(
  c(
    paste0("#SBATCH -A ", account),
    if (nzchar(partition)) paste0("#SBATCH -p ", partition) else NULL,
    "#SBATCH --export=ALL",
    paste0("#SBATCH -o ", worker_log),
    paste0("#SBATCH -e ", worker_log),
    "set -euo pipefail",
    paste0("source ", act),
    "export R_MAKEVARS_USER=/dev/null",
    "export R_PROFILE_USER=/dev/null",
    paste0("export POSTERIOR_HCA_PIPELINE_ROOT=", root)
  ),
  collapse = "\n"
)

crew_host <- resolve_crew_listen_host(site = "phoenix")
cat("SMOKE_CREW_HOST=", crew_host %||% "NULL", "\n", sep = "")

controller <- crew.cluster::crew_controller_slurm(
  name = "smoke_slurm",
  workers = 1L,
  host = crew_host,
  seconds_idle = 120,
  seconds_launch = 1800,
  crashes_max = 3L,
  options_cluster = crew.cluster::crew_options_slurm(
    script_lines = script_lines,
    memory_gigabytes_required = 8,
    cpus_per_task = 1,
    time_minutes = 30
  )
)

tar_option_set(controller = controller, storage = "worker", retrieval = "worker")

tar_script({
  library(targets)
  list(
    tar_target(
      worker_probe,
      {
        list(
          hostname = Sys.info()[["nodename"]],
          R = R.home("bin"),
          Rscript = Sys.which("Rscript"),
          libPaths = .libPaths(),
          R_LIBS_USER = Sys.getenv("R_LIBS_USER"),
          CMDSTAN = Sys.getenv("CMDSTAN"),
          CONDA_DEFAULT_ENV = Sys.getenv("CONDA_DEFAULT_ENV"),
          POSTERIOR_HCA_ENV_NAME = Sys.getenv("POSTERIOR_HCA_ENV_NAME"),
          brmDE = as.character(utils::packageVersion("brmDE")),
          cmdstanr = as.character(utils::packageVersion("cmdstanr")),
          crew = as.character(utils::packageVersion("crew")),
          pipeline_root_exists = dir.exists(Sys.getenv("POSTERIOR_HCA_PIPELINE_ROOT")),
          h5ad_exists = {
            p <- Sys.getenv("POSTERIOR_HCA_INPUT_H5AD", unset = "")
            nzchar(p) && file.exists(p)
          }
        )
      }
    )
  )
}, ask = FALSE)

# Ensure worker sees H5AD path
Sys.setenv(POSTERIOR_HCA_INPUT_H5AD = h5ad)
tar_make(callr_function = NULL)
probe <- tar_read(worker_probe)
print(probe)
stopifnot(isTRUE(probe$pipeline_root_exists))
stopifnot(identical(probe$brmDE, "0.1.3"))
if (nzchar(h5ad)) stopifnot(isTRUE(probe$h5ad_exists))
cat("SMOKE_CREW_SLURM_OK\n")
# Persist probe for the orchestrator
out <- Sys.getenv("POSTERIOR_HCA_SMOKE_PROBE_RDS", unset = "")
if (nzchar(out)) saveRDS(probe, out)
