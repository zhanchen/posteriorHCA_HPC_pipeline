# Minimal Slurm-backed crew graph with one worker (Phase 2C smoke).
suppressPackageStartupMessages({
  library(targets)
  library(crew)
  library(crew.cluster)
})

root <- Sys.getenv(
  "POSTERIOR_HCA_PIPELINE_ROOT",
  unset = "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS"
)
act <- file.path(root, "scripts/env/activate_R46_phoenix.sh")
stopifnot(file.exists(act))

td <- file.path(
  "/scratchdata1/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior",
  "tmp_r46", "smoke_crew_slurm"
)
unlink(td, recursive = TRUE)
dir.create(td, recursive = TRUE, showWarnings = FALSE)
setwd(td)

log_dir <- file.path(root, ".tmp/logs")
dir.create(log_dir, recursive = TRUE, showWarnings = FALSE)
worker_log <- file.path(log_dir, "phase2c_smoke_crew_worker_%A_%a.log")

script_lines <- paste(
  c(
    "#SBATCH -A saigencir003",
    "#SBATCH -p icelake",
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

source(file.path(root, "functions/load_pipeline_config.R"))
crew_host <- crew_listen_host()
cat("SMOKE_CREW_HOST=", crew_host %||% "NULL", "\n", sep = "")
cat("SMOKE_CREW_IPS=", paste(names(nanonext::ip_addr()), nanonext::ip_addr(), sep = "=", collapse = ", "), "\n", sep = "")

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

tar_option_set(
  controller = controller,
  storage = "worker",
  retrieval = "worker"
)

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
          CC = Sys.getenv("CC"),
          brmDE = as.character(utils::packageVersion("brmDE")),
          crew = as.character(utils::packageVersion("crew")),
          worker_ips = as.list(nanonext::ip_addr()),
          pipeline_root_exists = dir.exists(Sys.getenv("POSTERIOR_HCA_PIPELINE_ROOT")),
          h5ad_exists = file.exists(
            "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/HCA_2024_2025/hca2024_2025_pseudobulk_se_v2.h5ad"
          )
        )
      }
    )
  )
}, ask = FALSE)

tar_make(callr_function = NULL)
probe <- tar_read(worker_probe)
print(probe)
stopifnot(isTRUE(probe$pipeline_root_exists), isTRUE(probe$h5ad_exists))
stopifnot(identical(probe$brmDE, "0.1.3"))
cat("SMOKE_CREW_SLURM_OK host=", probe$hostname, "\n", sep = "")
controller$terminate()
