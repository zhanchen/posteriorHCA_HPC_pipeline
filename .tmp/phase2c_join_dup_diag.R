suppressPackageStartupMessages({
  library(zellkonverter)
  library(SummarizedExperiment)
  library(dplyr)
  library(tibble)
  library(stringr)
})
source("functions/edit_covariates.R")
h5 <- "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/HCA_2024_2025/hca2024_2025_pseudobulk_se_v2.h5ad"
cat("Reading H5AD (plasma only)...\n")
se <- readH5AD(h5, use_hdf5 = TRUE, reader = "R")
se <- se[, se$cell_type_unified_ensemble == "plasma"]
cat("plasma ncol=", ncol(se), "\n")
cd <- as.data.frame(colData(se))
cd$sample_id <- as.character(cd$sample_id)
cat("dup sample_id in raw colData:", sum(duplicated(cd$sample_id)), "\n")
cat("n unique sample_id:", length(unique(cd$sample_id)), " n rows:", nrow(cd), "\n")
tbl <- as_tibble(cd) %>% mutate(cell_type = cell_type_unified_ensemble)
cat("tbl rows before edit:", nrow(tbl), "\n")
tbl2 <- edit_covariates(tbl)
cat("tbl rows after edit:", nrow(tbl2), "\n")
cat("dup sample_id after edit:", sum(duplicated(as.character(tbl2$sample_id))), "\n")
if (anyDuplicated(as.character(tbl2$sample_id))) {
  dups <- as.character(tbl2$sample_id)[duplicated(as.character(tbl2$sample_id))]
  dups <- unique(dups)
  cat("n dup ids:", length(dups), " example:", paste(head(dups, 5), collapse=", "), "\n")
  ex <- dups[[1]]
  print(tbl2 %>% filter(sample_id == ex) %>% select(any_of(c("sample_id","tissue","tissue_groups","disease","disease_groups","assay","assay_groups","self_reported_ethnicity","ethnicity_groups"))) %>% as.data.frame())
  # compare to before
  print(tbl %>% filter(sample_id == ex) %>% select(any_of(c("sample_id","tissue","disease","assay","self_reported_ethnicity"))) %>% as.data.frame())
}
