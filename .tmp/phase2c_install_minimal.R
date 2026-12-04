# Minimal installs — avoid tidyverse metapackage (pulls textshaping/harfbuzz).
stopifnot(getRversion() >= "4.6.0")
libs <- Sys.getenv("R_LIBS_USER")
stopifnot(nzchar(libs), dir.exists(libs))
.libPaths(c(libs, .libPaths()))
options(Ncpus = max(1L, parallel::detectCores() - 1L))
options(repos = c(CRAN = "https://cloud.r-project.org"))
cat("lib=", libs, "\n", sep = "")

need <- function(pkgs) {
  pkgs[!vapply(pkgs, requireNamespace, logical(1), quietly = TRUE)]
}

# Core tidyverse components already partially present; skip metapackage
cran_core <- c(
  "readr", "forcats", "magrittr", "R6", "ps", "processx", "callr",
  "future", "future.apply", "getip", "mirai", "nanonext", "crew", "crew.cluster"
)
# Prefer binary-friendly install.packages for CRAN when possible
m <- need(cran_core)
cat("Missing CRAN core: ", paste(m, collapse = ", "), "\n", sep = "")
if (length(m)) {
  install.packages(m, lib = libs, dependencies = TRUE)
}

bioc <- c(
  "BiocParallel", "HDF5Array", "SingleCellExperiment",
  "zellkonverter", "rhdf5", "GenomeInfoDb", "S4Vectors"
)
mb <- need(bioc)
cat("Missing Bioc: ", paste(mb, collapse = ", "), "\n", sep = "")
if (length(mb)) {
  if (!requireNamespace("BiocManager", quietly = TRUE)) {
    install.packages("BiocManager", lib = libs)
  }
  BiocManager::install(mb, ask = FALSE, update = FALSE, lib = libs)
}

# Reinstall brmDE from pinned source and record RemoteSha via remotes
brmde_src <- Sys.getenv("POSTERIOR_HCA_BRMDE_SRC", unset = "/home/a1237163/lab/chen/brmDE")
intended <- "492fc89c7c13f15e6cd02ac54a3377d0eded327b"
sha <- system2("git", c("-C", brmde_src, "rev-parse", "HEAD"), stdout = TRUE)
cat("brmDE HEAD=", sha, "\n", sep = "")
if (!identical(sha, intended)) {
  stop("brmDE SHA mismatch: ", sha, " != ", intended, call. = FALSE)
}
if (!requireNamespace("remotes", quietly = TRUE)) {
  install.packages("remotes", lib = libs)
}
remotes::install_local(brmde_src, lib = libs, force = TRUE, upgrade = "never")

pkgs <- c(
  "brmDE", "brms", "cmdstanr", "targets", "tarchetypes", "crew", "crew.cluster",
  "tidytargets", "tidybulk", "zellkonverter", "HDF5Array", "SingleCellExperiment",
  "nanonext", "edgeR", "tidySummarizedExperiment", "dplyr", "tidyr", "readr",
  "purrr", "stringr", "forcats", "tibble", "ggplot2", "cli", "glue", "yaml"
)
for (p in pkgs) {
  ok <- requireNamespace(p, quietly = TRUE)
  ver <- if (ok) as.character(utils::packageVersion(p)) else "MISSING"
  cat(sprintf("%-28s %s\n", p, ver))
}
desc <- as.data.frame(read.dcf(file.path(find.package("brmDE"), "DESCRIPTION")), stringsAsFactors = FALSE)
cat("brmDE RemoteSha=", if ("RemoteSha" %in% names(desc)) desc$RemoteSha else NA, "\n", sep = "")
cat("brmDE RemoteUrl=", if ("RemoteUrl" %in% names(desc)) desc$RemoteUrl else NA, "\n", sep = "")
still <- need(c("crew", "crew.cluster", "nanonext", "zellkonverter", "HDF5Array", "SingleCellExperiment"))
if (length(still)) {
  cat("STILL_MISSING=", paste(still, collapse = ","), "\n", sep = "")
  quit(save = "no", status = 2)
}
cat("DONE\n")
