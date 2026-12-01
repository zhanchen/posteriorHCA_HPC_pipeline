#!/usr/bin/env Rscript
# Environment and connectivity preflight for Phase 1.
# Safe to run on a coordination / workflow node. Does not submit jobs.

suppressPackageStartupMessages({
  library(cli)
})

`%||%` <- function(a, b) if (!is.null(a)) a else b

args <- commandArgs(trailingOnly = TRUE)
config_path <- NULL
if ("--config" %in% args) {
  config_path <- args[which(args == "--config") + 1L]
}

pipeline_root <- {
  fa <- grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE)
  if (length(fa) == 1L) {
    dirname(dirname(normalizePath(sub("^--file=", "", fa))))
  } else {
    normalizePath(".", winslash = "/", mustWork = FALSE)
  }
}

cli_h1("Environment / connectivity check")
cat("host:", Sys.info()[["nodename"]], "\n")
cat("user:", Sys.getenv("USER"), "\n")
cat("time:", as.character(Sys.time()), "\n")
cat("SLURM_JOB_ID:", Sys.getenv("SLURM_JOB_ID", unset = "none"), "\n")

cli_h2("R")
cat(R.version.string, "\n")
cat("libPaths:\n")
writeLines(paste0("  - ", .libPaths()))

pkgs <- c(
  "targets", "tarchetypes", "crew", "crew.cluster", "callr", "brms",
  "cmdstanr", "tidyverse", "yaml", "zellkonverter", "HDF5Array",
  "tidySummarizedExperiment", "tidybulk", "qs", "qs2", "cli", "glue",
  "rhdf5", "SummarizedExperiment"
)
pkg_ver <- function(p) {
  if (requireNamespace(p, quietly = TRUE)) as.character(utils::packageVersion(p)) else "NOT_INSTALLED"
}
cli_h2("Packages")
for (p in pkgs) {
  cat(sprintf("  %-28s %s\n", p, pkg_ver(p)))
}

cli_h2("brmDE (Phase 2 candidate; not used in production yet)")
cat("  brmDE:", pkg_ver("brmDE"), "\n")
if (requireNamespace("brmDE", quietly = TRUE)) {
  ns <- getNamespaceExports("brmDE")
  want <- c("estimate_gene", "hypothesis_gene", "adjust_gene", "estimate_dispersion_prior")
  cat("  exports present:", paste(intersect(want, ns), collapse = ", "), "\n")
  cat("  missing exports:", paste(setdiff(want, ns), collapse = ", "), "\n")
  desc <- utils::packageDescription("brmDE")
  cat("  Depends:", desc$Depends %||% NA, "\n")
}

cli_h2("CmdStan")
cmdstan_ok <- FALSE
if (requireNamespace("cmdstanr", quietly = TRUE)) {
  path <- tryCatch(cmdstanr::cmdstan_path(), error = function(e) NA_character_)
  cat("  cmdstan_path:", path, "\n")
  ver <- tryCatch(cmdstanr::cmdstan_version(), error = function(e) e$message)
  cat("  cmdstan_version:", ver, "\n")
  cmdstan_ok <- is.character(path) && dir.exists(path)
} else {
  cat("  cmdstanr not installed\n")
}

cli_h2("Slurm")
for (cmd in c("sbatch", "squeue", "scancel", "sinfo")) {
  p <- Sys.which(cmd)
  cat(sprintf("  %-8s %s\n", cmd, if (nzchar(p)) p else "NOT_FOUND"))
}
sq <- tryCatch(
  system2("squeue", c("-u", Sys.getenv("USER"), "-h"), stdout = TRUE, stderr = TRUE),
  error = function(e) conditionMessage(e)
)
cat("  squeue probe:", paste(head(sq, 3), collapse = " | "), "\n")

cli_h2("Filesystem / config")
if (!is.null(config_path)) {
  if (!grepl("^/", config_path) && !file.exists(config_path)) {
    alt <- file.path(pipeline_root, config_path)
    if (file.exists(alt)) config_path <- alt
  }
  source(file.path(pipeline_root, "functions", "load_pipeline_config.R"))
  cfg <- load_pipeline_config(config_path, validate = FALSE)
  cat("  config:", cfg$config_path, "\n")
  cat("  input exists:", file.exists(cfg$input_h5ad), cfg$input_h5ad, "\n")
  cat("  output root:", cfg$output_root, " exists:", dir.exists(cfg$output_root), "\n")
  cat("  pipeline_root:", cfg$pipeline_root, "\n")
  # Isolation check vs known V1 roots
  v1_roots <- c(
    "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/Nectar/V1",
    "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/NEW_CELL_TYPE"
  )
  for (r in v1_roots) {
    same <- identical(
      normalizePath(cfg$output_root, mustWork = FALSE),
      normalizePath(r, mustWork = FALSE)
    )
    cat("  output equals V1 root", r, "?:", same, "\n")
  }
} else {
  cat("  (pass --config config/phoenix.yml for path checks)\n")
}

cli_h2("GitHub connectivity (coordination node)")
gh <- tryCatch({
  con <- url("https://github.com", open = "rb")
  close(con)
  "OK"
}, error = function(e) paste("FAIL:", conditionMessage(e)))
cat("  github.com:", gh, "\n")
cat("  NOTE: compute workers must NOT require internet.\n")

cli_h2("deployment=main targets (resource caution)")
cat("  pseudobulk_sample_id : deployment=main\n")
cat("  feature_df           : deployment=main (groups all features)\n")
cat("  Assess whether these exceed login/workflow node limits before long runs.\n")
cat("  Prefer submitting the batch master as a Slurm job / workflow-node session.\n")

cli_h2("Watchdog note")
cat("  count_slurm_crew_jobs() greps user-wide 'crew-worker' jobs.\n")
cat("  Concurrent pipelines for the same user can false-trigger or mask hangs.\n")
cat("  Future: filter by job name prefix / working directory / account.\n")

cli_alert_success("Environment check complete")
