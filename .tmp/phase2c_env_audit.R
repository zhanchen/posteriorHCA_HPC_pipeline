pkgs <- c(
  "brmDE", "brms", "cmdstanr", "targets", "tarchetypes", "crew", "crew.cluster",
  "tidytargets", "tidybulk", "SummarizedExperiment", "SingleCellExperiment",
  "zellkonverter", "HDF5Array", "DelayedArray", "BiocParallel", "Matrix",
  "tidyverse", "cli", "glue", "yaml", "nanonext", "posterior", "bayesplot",
  "tidySummarizedExperiment", "edgeR"
)
for (p in pkgs) {
  ok <- requireNamespace(p, quietly = TRUE)
  ver <- if (ok) as.character(utils::packageVersion(p)) else "MISSING"
  cat(sprintf("%-28s %s\n", p, ver))
}
cat("CMDSTAN=", Sys.getenv("CMDSTAN"), "\n", sep = "")
cat(
  "cmdstan_path=",
  tryCatch(cmdstanr::cmdstan_path(), error = function(e) e$message),
  "\n",
  sep = ""
)
cat(
  "cmdstan_version=",
  tryCatch(as.character(cmdstanr::cmdstan_version()), error = function(e) e$message),
  "\n",
  sep = ""
)

d <- find.package("brmDE")
desc <- as.data.frame(read.dcf(file.path(d, "DESCRIPTION")), stringsAsFactors = FALSE)
for (nm in c("RemoteType", "RemoteSha", "RemoteUrl", "GithubSHA1", "RemoteRef")) {
  cat("brmDE ", nm, "=", if (nm %in% names(desc)) desc[[nm]] else NA, "\n", sep = "")
}

src_cands <- c(
  "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/brmDE",
  "/home/a1237163/lab/chen/HPC_posterior/brmDE"
)
for (s in src_cands) {
  if (dir.exists(file.path(s, ".git"))) {
    sha <- system2("git", c("-C", s, "rev-parse", "HEAD"), stdout = TRUE)
    cat("local brmDE repo ", s, " SHA=", sha, "\n", sep = "")
  }
}

intended <- "492fc89c7c13f15e6cd02ac54a3377d0eded327b"
obs <- if ("RemoteSha" %in% names(desc) && nzchar(desc$RemoteSha)) {
  desc$RemoteSha
} else if ("GithubSHA1" %in% names(desc) && nzchar(desc$GithubSHA1)) {
  desc$GithubSHA1
} else {
  NA_character_
}
cat("intended_sha=", intended, "\n", sep = "")
cat("observed_sha=", obs, "\n", sep = "")
cat("sha_match=", identical(obs, intended), "\n", sep = "")
