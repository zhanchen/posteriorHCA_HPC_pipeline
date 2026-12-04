#!/usr/bin/env Rscript
# Install experimental S2Z brms into an isolated benchmark library.
# Does NOT replace production brms 2.24.0 in RLibs_R46_brmDE.

suppressPackageStartupMessages({
  if (!requireNamespace("remotes", quietly = TRUE)) {
    stop("remotes package required", call. = FALSE)
  }
})

`%||%` <- function(a, b) if (!is.null(a) && !identical(a, "") && !is.na(a)) a else b

args <- commandArgs(trailingOnly = TRUE)
parse_arg <- function(flag, default = NULL) {
  hit <- grep(paste0("^", flag, "="), args, value = TRUE)
  if (!length(hit)) return(default)
  sub(paste0("^", flag, "="), "", hit[[1]])
}

repo <- parse_arg("--repo", "spinkney/brms")
ref <- parse_arg(
  "--ref",
  "73cf607889879cb2a55f50b88d8141d76ff43279"
)
benchmark_root <- parse_arg(
  "--root",
  "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/PHASE2K_S2Z_BENCHMARK"
)
lib <- parse_arg("--lib", file.path(benchmark_root, "lib"))
dir.create(lib, recursive = TRUE, showWarnings = FALSE)

prod_libs <- Sys.getenv(
  "R_LIBS_USER",
  unset = "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/RLibs_R46_brmDE"
)

message("Installing ", repo, "@", ref, " into ", lib)
message("Production libs (unchanged): ", prod_libs)

# Keep production packages visible for dependencies, but install brms into lib.
.libPaths(c(lib, .libPaths()))

remotes::install_github(
  repo,
  ref = ref,
  lib = lib,
  upgrade = "never",
  force = TRUE,
  dependencies = FALSE
)

# Stamp provenance
desc <- packageDescription("brms", lib.loc = lib)
sha <- desc$RemoteSha %||% ref
stamp <- data.frame(
  package = "brms",
  version = as.character(desc$Version),
  remote_repo = paste0(desc$RemoteUsername %||% NA, "/", desc$RemoteRepo %||% NA),
  remote_ref = desc$RemoteRef %||% ref,
  remote_sha = sha,
  install_lib = normalizePath(lib),
  installed_at = format(Sys.time(), tz = "UTC", usetz = TRUE),
  stringsAsFactors = FALSE
)
write.csv(stamp, file.path(lib, "brms_S2Z_SOURCE.csv"), row.names = FALSE)
writeLines(sha, file.path(lib, "brms_S2Z_SOURCE_SHA.txt"))

message("Installed brms ", stamp$version, " SHA ", sha)
message("Wrote ", file.path(lib, "brms_S2Z_SOURCE.csv"))
