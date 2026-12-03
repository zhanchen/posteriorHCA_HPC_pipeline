#!/usr/bin/env Rscript
# Lightweight Phase 1 static validation (no MCMC, no Slurm jobs).

suppressPackageStartupMessages({
  library(cli)
})

root <- {
  fa <- grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE)
  if (length(fa) == 1L) dirname(dirname(normalizePath(sub("^--file=", "", fa))))
  else normalizePath("..", winslash = "/", mustWork = TRUE)
}
setwd(root)

fail <- function(msg) {
  cli_alert_danger(msg)
  quit(save = "no", status = 1)
}

cli_h1("Phase 1 static tests")

for (f in c(
  "batch_run.R", "dynamic_tar_script.R",
  "functions/load_pipeline_config.R", "functions/select_cell_types.R",
  "functions/watchdog_tar_make.R", "scripts/audit_input_h5ad.R",
  "scripts/build_cell_type_manifest.R", "scripts/check_environment.R"
)) {
  tryCatch(parse(file = f), error = function(e) fail(paste(f, e$message)))
  cli_alert_success("parse OK: {f}")
}

source("functions/load_pipeline_config.R")
source("functions/select_cell_types.R")

cfg <- load_pipeline_config("config/phoenix.yml", validate = FALSE)
stopifnot(identical(cfg$version_prefix, "V2A"))
stopifnot(grepl("NEW_CELL_TYPE_V2A", cfg$output_root))
stopifnot(file.exists(cfg$input_h5ad))
cli_alert_success("phoenix config paths OK")

val <- validate_pipeline_config(cfg, strict_paths = TRUE)
if (!val$ok) fail(paste(val$problems, collapse = "; "))

m <- "config/cell_type_manifest.csv"
if (!file.exists(m)) fail("missing manifest")
sel <- select_cell_types("cd4.th1.th17.em", manifest_path = m)
stopifnot(identical(sel, "cd4 th1/th17 em"))
n <- length(select_cell_types(from_manifest = TRUE, manifest_path = m))
stopifnot(n == 34L)
cli_alert_success("manifest selection OK ({n} include_in_v2)")

# Store isolation
v1 <- "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/NEW_CELL_TYPE"
stopifnot(!identical(
  normalizePath(cfg$output_root, mustWork = FALSE),
  normalizePath(v1, mustWork = FALSE)
))
cli_alert_success("output root isolated from legacy NEW_CELL_TYPE")

cli_alert_success("All Phase 1 static tests passed")
