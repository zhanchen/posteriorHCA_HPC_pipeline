# Install remaining Phase 2C runtime packages into isolated R46_brmDE library.
# Run after: source scripts/env/activate_R46_phoenix.sh

stopifnot(getRversion() >= "4.6.0")
libs <- Sys.getenv("R_LIBS_USER")
stopifnot(nzchar(libs), dir.exists(libs))
.libPaths(c(libs, .libPaths()))
cat("Installing into: ", libs, "\n", sep = "")
cat("libPaths:\n"); print(.libPaths())

options(Ncpus = max(1L, parallel::detectCores() - 1L))
options(repos = c(CRAN = "https://cloud.r-project.org"))

need_cran <- c(
  "tidyverse", "nanonext", "crew", "crew.cluster",
  "readr", "forcats", "magrittr", "future", "future.apply",
  "mirai", "ps", "processx", "callr", "R6", "getip"
)
need_bioc <- c(
  "BiocParallel", "HDF5Array", "SingleCellExperiment",
  "zellkonverter", "rhdf5", "S4Vectors", "GenomeInfoDb"
)

missing <- function(pkgs) pkgs[!vapply(pkgs, requireNamespace, logical(1), quietly = TRUE)]

m_cran <- missing(need_cran)
m_bioc <- missing(need_bioc)
cat("Missing CRAN/GitHub: ", paste(m_cran, collapse = ", "), "\n", sep = "")
cat("Missing Bioc: ", paste(m_bioc, collapse = ", "), "\n", sep = "")

if (!requireNamespace("pak", quietly = TRUE)) {
  install.packages("pak")
}

if (length(m_cran)) {
  cat("Installing CRAN packages via pak...\n")
  pak::pak(m_cran, lib = libs)
}

if (length(m_bioc)) {
  if (!requireNamespace("BiocManager", quietly = TRUE)) {
    install.packages("BiocManager")
  }
  cat("Installing Bioconductor packages...\n")
  BiocManager::install(m_bioc, ask = FALSE, update = FALSE, lib = libs)
}

# Ensure brmDE is installed from the pinned checkout and records RemoteSha
brmde_src <- Sys.getenv(
  "POSTERIOR_HCA_BRMDE_SRC",
  unset = "/home/a1237163/lab/chen/brmDE"
)
intended <- "492fc89c7c13f15e6cd02ac54a3377d0eded327b"
sha <- system2("git", c("-C", brmde_src, "rev-parse", "HEAD"), stdout = TRUE)
cat("brmDE src=", brmde_src, " HEAD=", sha, "\n", sep = "")
if (!identical(sha, intended)) {
  stop(
    "brmDE source SHA mismatch: observed=", sha,
    " intended=", intended, call. = FALSE
  )
}
cat("Reinstalling brmDE from pinned local source...\n")
pak::pak(paste0("local::", brmde_src), lib = libs)

# Final audit
pkgs <- c(
  "brmDE", "brms", "cmdstanr", "targets", "tarchetypes", "crew", "crew.cluster",
  "tidytargets", "tidybulk", "zellkonverter", "HDF5Array", "SingleCellExperiment",
  "tidyverse", "nanonext", "edgeR", "tidySummarizedExperiment"
)
for (p in pkgs) {
  ok <- requireNamespace(p, quietly = TRUE)
  ver <- if (ok) as.character(utils::packageVersion(p)) else "MISSING"
  cat(sprintf("%-28s %s\n", p, ver))
}
desc <- as.data.frame(read.dcf(file.path(find.package("brmDE"), "DESCRIPTION")), stringsAsFactors = FALSE)
cat("brmDE RemoteSha=", if ("RemoteSha" %in% names(desc)) desc$RemoteSha else NA, "\n", sep = "")
cat("brmDE RemoteUrl=", if ("RemoteUrl" %in% names(desc)) desc$RemoteUrl else NA, "\n", sep = "")
cat("DONE\n")
