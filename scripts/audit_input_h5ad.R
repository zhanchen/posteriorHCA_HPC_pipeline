#!/usr/bin/env Rscript
# Lightweight / staged audit of the merged HCA 2024–2025 pseudobulk H5AD.
#
# Default mode (metadata): safe on a workflow/login node — does NOT realise the
# expression matrix and does NOT compute SHA256.
#
# Expensive mode (checksum + optional matrix probes): run inside a scheduled
# compute allocation:
#   sbatch scripts/audit_input_h5ad.slurm
# or:
#   Rscript scripts/audit_input_h5ad.R --checksum --config config/phoenix.yml
#
# Never modifies the source H5AD.

suppressPackageStartupMessages({
  library(rhdf5)
  library(dplyr)
  library(tibble)
  library(tidyr)
  library(stringr)
  library(readr)
  library(cli)
})

`%||%` <- function(a, b) if (!is.null(a)) a else b

args <- commandArgs(trailingOnly = TRUE)
do_checksum <- "--checksum" %in% args
do_matrix_probe <- "--matrix-probe" %in% args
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

h5ad_path <- "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/HCA_2024_2025/hca2024_2025_pseudobulk_se.h5ad"
if (!is.null(config_path)) {
  if (!grepl("^/", config_path) && !file.exists(config_path)) {
    alt <- file.path(pipeline_root, config_path)
    if (file.exists(alt)) config_path <- alt
  }
  source(file.path(pipeline_root, "functions", "load_pipeline_config.R"))
  cfg <- load_pipeline_config(config_path, validate = FALSE)
  h5ad_path <- cfg$input_h5ad
}

out_dir <- file.path(pipeline_root, "reports", "audit_scratch")
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
stamp <- format(Sys.time(), "%Y%m%d_%H%M%S")
report_jsonish <- file.path(out_dir, paste0("input_audit_", stamp, ".txt"))

sink(report_jsonish, split = TRUE)
on.exit(sink(), add = TRUE)

cli_h1("H5AD input audit")
cli_alert_info("file: {.path {h5ad_path}}")

if (!file.exists(h5ad_path)) {
  stop("H5AD not found: ", h5ad_path)
}

fi <- file.info(h5ad_path)
cat("exists: TRUE\n")
cat("size_bytes:", fi$size, "\n")
cat("size_GB:", round(fi$size / 1e9, 2), "\n")
cat("mtime:", as.character(fi$mtime), "\n")

if (isTRUE(do_checksum)) {
  cli_alert_warning("Computing SHA256 (expensive I/O)...")
  sha <- system2("sha256sum", shQuote(h5ad_path), stdout = TRUE)
  cat("sha256:", sha, "\n")
  writeLines(sha, file.path(out_dir, paste0("sha256_", stamp, ".txt")))
} else {
  cat("sha256: SKIPPED (pass --checksum on a compute node)\n")
}

h5closeAll()
ls <- h5ls(h5ad_path, recursive = TRUE)
write_csv(ls, file.path(out_dir, paste0("h5ls_", stamp, ".csv")))
cat("n_h5_objects:", nrow(ls), "\n")

layers <- ls[ls$group == "/layers" | grepl("^/layers/", ls$group), , drop = FALSE]
cat("n_layer_objects:", nrow(layers), "\n")
if (nrow(layers) == 0L) {
  cat("ISSUE: /layers is empty — no gene_presence (or other) assay layer in H5AD.\n")
  cat("  zellkonverter maps X -> assay 'counts'. Missing-vs-zero gene status is NOT distinguishable.\n")
  cat("  Merge report kept gene intersection only; cross-atlas gene absence already dropped.\n")
}

x_dim <- ls$dim[ls$group == "/" & ls$name == "X"]
cat("X_dim:", paste(x_dim, collapse = " | "), "\n")
cat("X_dclass:", ls$dclass[ls$group == "/" & ls$name == "X"], "\n")

read_obs_col <- function(path, col) {
  if (col == "age_days") {
    vals <- h5read(path, "obs/age_days/values")
    mask <- h5read(path, "obs/age_days/mask")
    vals[as.logical(mask)] <- NA_integer_
    return(as.integer(vals))
  }
  base <- paste0("obs/", col)
  kids <- ls[ls$group == paste0("/obs/", col), , drop = FALSE]
  if (nrow(kids) > 0 && all(c("categories", "codes") %in% kids$name)) {
    cats <- as.character(h5read(path, paste0(base, "/categories")))
    codes <- as.integer(h5read(path, paste0(base, "/codes")))
    out <- cats[codes + 1L]
    out[codes < 0] <- NA_character_
    return(out)
  }
  as.vector(h5read(path, base))
}

obs_cols <- c(
  "cell_type_unified_ensemble", "atlas_id", "sample_id", "donor_id",
  "dataset_id", "tissue", "sex", "self_reported_ethnicity", "assay",
  "disease", "is_immune", "age_days", "sample_identifier"
)
obs <- as_tibble(setNames(lapply(obs_cols, function(c) read_obs_col(h5ad_path, c)), obs_cols))
genes <- as.character(h5read(h5ad_path, "var/_index"))

cat("n_obs:", nrow(obs), "\n")
cat("n_genes:", length(genes), "\n")
cat("gene_ENSG:", sum(str_detect(genes, "^ENSG")), "\n")
cat("gene_suffix_X:", sum(str_detect(genes, "_X$")), "\n")
cat("assay_names_expected_via_zellkonverter: counts (from X); layers empty\n")

cat("\n--- atlas counts ---\n")
print(count(obs, atlas_id))

cat("\n--- covariate missingness (model-relevant) ---\n")
needed <- c(
  "sample_id", "donor_id", "dataset_id", "tissue", "sex",
  "self_reported_ethnicity", "assay", "disease", "age_days",
  "cell_type_unified_ensemble"
)
miss <- sapply(needed, function(x) {
  v <- obs[[x]]
  sum(is.na(v) | (is.character(v) & !nzchar(as.character(v))))
})
print(miss)
write_csv(enframe(miss, name = "column", value = "n_missing"), file.path(out_dir, paste0("missingness_", stamp, ".csv")))

cat("\n--- biological duplication HCA2024 vs 2025 ---\n")
so <- obs %>%
  distinct(atlas_id, sample_id) %>%
  mutate(present = TRUE) %>%
  pivot_wider(names_from = atlas_id, values_from = present, values_fill = list(present = FALSE))
atlas_cols <- setdiff(names(so), "sample_id")
overlap_sample <- 0L
if (length(atlas_cols) >= 2L) {
  overlap_sample <- nrow(filter(so, .data[[atlas_cols[1]]], .data[[atlas_cols[2]]]))
}
cat("overlapping sample_id across atlases:", overlap_sample, "\n")

dd <- obs %>% distinct(atlas_id, dataset_id, donor_id)
ddw <- dd %>%
  mutate(flag = TRUE) %>%
  pivot_wider(names_from = atlas_id, values_from = flag, values_fill = list(flag = FALSE))
atlas_cols3 <- setdiff(names(ddw), c("dataset_id", "donor_id"))
overlap_donor <- 0L
if (length(atlas_cols3) >= 2L) {
  overlap_donor <- nrow(filter(ddw, .data[[atlas_cols3[1]]], .data[[atlas_cols3[2]]]))
}
cat("overlapping dataset_id+donor_id across atlases:", overlap_donor, "\n")

cat("\n--- cell_type_unified_ensemble (candidate L3) ---\n")
ct_tab <- obs %>% count(cell_type_unified_ensemble, is_immune, sort = TRUE)
print(ct_tab, n = 200)
write_csv(ct_tab, file.path(out_dir, paste0("celltypes_", stamp, ".csv")))

# Compare to immune_tree leaves
tree_path <- "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/HCA_2024_2025/data/immune_tree.csv"
if (file.exists(tree_path)) {
  tree <- read.csv(tree_path, check.names = FALSE)
  nodes <- tree[[1]]
  mat <- as.matrix(tree[, -1, drop = FALSE])
  storage.mode(mat) <- "numeric"
  # leaf: no outgoing edges
  leaves <- nodes[rowSums(mat, na.rm = TRUE) == 0]
  cat("\nimmune_tree leaves:", length(leaves), "\n")
  cat("leaves in data:", sum(leaves %in% obs$cell_type_unified_ensemble), "\n")
  cat("leaves missing from data:", paste(setdiff(leaves, obs$cell_type_unified_ensemble), collapse = ", "), "\n")
  cat(
    "NOTE: cell_type_unified_ensemble matches published L3 labels for modelled types; ",
    "parent aggregates (t, b, monocytic, dc, cytotoxic, ...) also present.\n"
  )
}

cat("\n--- is_immune consistency issues (flag for scientific review) ---\n")
odd <- ct_tab %>%
  filter(
    (cell_type_unified_ensemble == "immune" & as.character(is_immune) == "FALSE") |
      (cell_type_unified_ensemble == "non immune" & as.character(is_immune) == "TRUE") |
      (cell_type_unified_ensemble == "Unknown")
  )
print(odd)

if (isTRUE(do_matrix_probe)) {
  cli_alert_warning("Matrix probe via DelayedArray (do not realise full matrix)...")
  suppressPackageStartupMessages({
    library(zellkonverter)
    library(SummarizedExperiment)
  })
  se <- zellkonverter::readH5AD(h5ad_path, use_hdf5 = TRUE, reader = "R")
  cat("SE dims:", paste(dim(se), collapse = " x "), "\n")
  cat("assayNames:", paste(assayNames(se), collapse = ", "), "\n")
  a <- assay(se, "counts")
  # tiny slice only
  slice <- as.matrix(a[seq_len(min(20L, nrow(se))), seq_len(min(20L, ncol(se)))])
  cat("slice min/max:", min(slice, na.rm = TRUE), max(slice, na.rm = TRUE), "\n")
  cat("slice non-integer count:", sum(abs(slice - round(slice)) > 1e-8, na.rm = TRUE), "\n")
  cat("NA in slice:", sum(is.na(slice)), "\n")
}

cat("\nAudit finished. Report:", report_jsonish, "\n")
cli_alert_success("Wrote {.path {report_jsonish}}")
