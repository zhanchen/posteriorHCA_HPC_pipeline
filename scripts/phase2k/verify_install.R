#!/usr/bin/env Rscript
# Verify official vs experimental brms isolation and gr() S2Z args.

pipeline_root <- Sys.getenv(
  "POSTERIOR_HCA_PIPELINE_ROOT",
  unset = "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS"
)
source(file.path(pipeline_root, "scripts/phase2k/phase2k_common.R"), local = FALSE)

cat("=== Official brms ===\n")
setup_brms_libpaths("official")
suppressPackageStartupMessages(library(brms))
po <- brms_provenance()
print(po)
unloadNamespace("brms")

cat("\n=== Experimental brms ===\n")
setup_brms_libpaths("experimental")
suppressPackageStartupMessages(library(brms))
pe <- brms_provenance()
print(pe)

has_s2z <- grepl("s2z", pe$gr_formals)
has_center <- grepl("center", pe$gr_formals)
cat("\ns2z in gr():", has_s2z, " center in gr():", has_center, "\n")
cat("Production brms still at:", file.path(PROD_LIBS, "brms"), "exists=", dir.exists(file.path(PROD_LIBS, "brms")), "\n")

# brmDE still loads
suppressPackageStartupMessages(library(brmDE))
cat("brmDE:", as.character(packageVersion("brmDE")), "\n")
cat("cmdstanr:", as.character(packageVersion("cmdstanr")), "\n")
cat("CmdStan:", as.character(cmdstanr::cmdstan_version()), "\n")

stopifnot(has_s2z, has_center)
stopifnot(identical(as.character(packageVersion("brmDE")), "0.1.3"))
cat("\nVERIFY_OK\n")
