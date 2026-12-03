#!/usr/bin/env Rscript
# One-off Phase 2D preprocessing summary for plasma (no model fitting).
# Writes reports/phase_02d_preprocess_summary.txt

suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(tibble)
  library(stringr)
  library(purrr)
  library(forcats)
  library(magrittr)
  library(SummarizedExperiment)
  library(S4Vectors)
  library(tidySummarizedExperiment)
  library(tidybulk)
  library(zellkonverter)
  library(cli)
})

root <- Sys.getenv(
  "POSTERIOR_HCA_PIPELINE_ROOT",
  unset = "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS"
)
h5ad <- Sys.getenv(
  "POSTERIOR_HCA_INPUT_H5AD",
  unset = "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/HCA_2024_2025/hca2024_2025_pseudobulk_se_v2.h5ad"
)
ct <- "plasma"
out <- file.path(root, "reports", "phase_02d_preprocess_summary.txt")

source(file.path(root, "functions", "edit_covariates.R"), local = FALSE)
sanitize_se_colnames <- function(se) {
  cd <- SummarizedExperiment::colData(se)
  names(cd) <- gsub("_+", "_", names(cd))
  SummarizedExperiment::colData(se) <- cd
  rd <- SummarizedExperiment::rowData(se)
  if (!is.null(rd) && ncol(rd)) {
    names(rd) <- gsub("_+", "_", names(rd))
    SummarizedExperiment::rowData(se) <- rd
  }
  se
}
Sys.setenv(
  DISEASE_GROUPS_FURTHER_CSV = file.path(
    root, "config/resources/disease_data_grouped_further.csv"
  )
)

lines <- character()
add <- function(...) {
  msg <- paste0(...)
  cli::cli_alert_info(msg)
  lines <<- c(lines, msg)
}

add("Phase 2D preprocess summary")
add("h5ad: ", h5ad)
add("cell_type: ", ct)

se <- zellkonverter::readH5AD(h5ad, use_hdf5 = TRUE, reader = "R") %>%
  filter(cell_type_unified_ensemble == ct)
rownames(se) <- str_remove(rownames(se), "_X$")
add("raw plasma columns: ", ncol(se), " genes: ", nrow(se))
add("colnames unique: ", !anyDuplicated(colnames(se)))
sid <- as.character(colData(se)$sample_id)
add(
  "biological sample_id unique: ", !anyDuplicated(sid),
  " (n=", length(sid), " unique=", dplyr::n_distinct(sid), ")"
)

cd <- as.data.frame(colData(se), optional = TRUE)
cd$pseudobulk_id <- colnames(se)
tbl <- as_tibble(cd) %>% mutate(cell_type = cell_type_unified_ensemble)
tbl <- edit_covariates(tbl)

add(
  "after edit_covariates: profiles=", nrow(tbl),
  " healthy=", sum(tbl$disease_groups == "Normal", na.rm = TRUE),
  " non-healthy=", sum(tbl$disease_groups != "Normal", na.rm = TRUE)
)
add(
  "  donors=", dplyr::n_distinct(tbl$donor_id),
  " datasets=", dplyr::n_distinct(tbl$dataset_id),
  " tissues=", dplyr::n_distinct(tbl$tissue_groups)
)
add(
  "  healthy donors=", dplyr::n_distinct(tbl$donor_id[tbl$disease_groups == "Normal"]),
  " datasets=", dplyr::n_distinct(tbl$dataset_id[tbl$disease_groups == "Normal"]),
  " tissues=", dplyr::n_distinct(tbl$tissue_groups[tbl$disease_groups == "Normal"])
)

tbl <- tbl %>% filter(disease_groups == "Normal")
idx <- match(tbl$pseudobulk_id, colnames(se))
se <- se[, idx, drop = FALSE]
cd2 <- as.data.frame(tbl, optional = TRUE)
rownames(cd2) <- colnames(se)
colData(se) <- DataFrame(cd2, check.names = FALSE)

keep <- (assay(se) > 0) |> colSums() |> divide_by(nrow(se)) |> dplyr::between(0.1, 1)
se <- se[, keep]
se <- se |>
  mutate(
    sex = if_else(is.na(sex), "unknown", sex),
    ethnicity_groups = if_else(is.na(ethnicity_groups), "Other/Unknown", ethnicity_groups)
  ) |>
  filter(sex != "unknown") |>
  filter(!is.na(age_bin))

add("after expr/sex/age filters: profiles=", ncol(se), " genes=", nrow(se))

counts_mat <- assay(se, "counts")
set.seed(1L)
gene_idx <- if (nrow(counts_mat) > 2000L) sort(sample.int(nrow(counts_mat), 2000L)) else seq_len(nrow(counts_mat))
lib_sizes_subset <- colSums(counts_mat[gene_idx, , drop = FALSE])
reference_index <- which.min(abs(lib_sizes_subset - mean(as.numeric(lib_sizes_subset))))
reference_sample <- colnames(se)[reference_index]

se_for_design <- se |> tidybulk::resolve_complete_confounders_of_non_interest(sex, age_decade)
cd_design <- droplevels(as.data.frame(colData(se_for_design)))
design <- model.matrix(~ sex___altered + age_decade___altered, data = cd_design)
n_before <- nrow(se_for_design)
se <- se_for_design |>
  keep_abundant(
    design = design,
    minimum_count_per_million = 60,
    minimum_proportion = 0.7
  )
if (".abundant" %in% colnames(rowData(se))) {
  se <- se[rowData(se)$.abundant %in% TRUE, , drop = FALSE]
}
add("abundance CPM>=60 prop>=0.7: genes ", n_before, " -> ", nrow(se))
add("design dim=", paste(dim(design), collapse = "x"), " rank=", qr(design)$rank)

se <- se |>
  scale_abundance(method = "TMMwsp", reference_sample = reference_sample) |>
  tidybulk:::resolve_complete_confounders_of_non_interest(assay_groups, dataset_id)
se <- sanitize_se_colnames(se)
se <- se |> mutate(offset = log(effective_library_size))

offs <- colData(se)$offset
els <- colData(se)$effective_library_size
add(
  "offset=log(effective_library_size): median=", round(median(offs), 3),
  " IQR=[", round(quantile(offs, 0.25), 3), ", ", round(quantile(offs, 0.75), 3), "]"
)
add(
  "effective_library_size: median=", round(median(els), 1),
  " IQR=[", round(quantile(els, 0.25), 1), ", ", round(quantile(els, 0.75), 1), "]"
)
add("reference_sample=", reference_sample, " reference_offset=", round(offs[[reference_index]], 3))
add("final SE: ", nrow(se), " genes x ", ncol(se), " profiles")

pilot <- c(
  "ENSG00000170476", "ENSG00000100219", "ENSG00000048462",
  "ENSG00000057657", "ENSG00000115884"
)
have <- intersect(pilot, rownames(se))
miss <- setdiff(pilot, rownames(se))
add("pilot genes eligible: ", paste(have, collapse = ", "))
add("pilot genes ineligible: ", if (length(miss)) paste(miss, collapse = ", ") else "(none)")

writeLines(lines, out)
cli::cli_alert_success("Wrote {out}")
