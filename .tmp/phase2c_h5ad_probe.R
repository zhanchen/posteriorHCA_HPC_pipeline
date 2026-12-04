suppressPackageStartupMessages({
  library(zellkonverter)
  library(SummarizedExperiment)
  library(SingleCellExperiment)
})

h5 <- "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/HCA_2024_2025/hca2024_2025_pseudobulk_se_v2.h5ad"
stopifnot(file.exists(h5))
fi <- file.info(h5)
cat("path=", h5, "\n", sep = "")
cat("size_bytes=", fi$size, " mtime=", as.character(fi$mtime), "\n", sep = "")

cat("Reading H5AD (use_hdf5)...\n")
se <- readH5AD(h5, use_hdf5 = TRUE, reader = "R")
cat("dims=", paste(dim(se), collapse = " x "), "\n", sep = "")
cat("assays=", paste(assayNames(se), collapse = ", "), "\n", sep = "")

rn <- rownames(se)
cat("rownames_sample=", paste(utils::head(rn, 5), collapse = ", "), "\n", sep = "")
cat("ENSG_fraction=", mean(grepl("^ENSG", rn)), "\n", sep = "")

rd <- as.data.frame(rowData(se))
cat("rowData_cols=", paste(colnames(rd), collapse = ", "), "\n", sep = "")
sym_col <- intersect(
  c("feature_name", "gene_symbol", "Symbol", "symbol", "gene_name"),
  colnames(rd)
)
cat("symbol_cols=", paste(sym_col, collapse = ", "), "\n", sep = "")

cd <- as.data.frame(colData(se))
cat("n_cols=", nrow(cd), "\n", sep = "")
cat("colData_cols_head=", paste(utils::head(colnames(cd), 40), collapse = ", "), "\n", sep = "")

ct_col <- intersect(c("cell_type_unified_ensemble", "cell_type"), colnames(cd))[1]
stopifnot(!is.na(ct_col))
n_plasma <- sum(cd[[ct_col]] == "plasma", na.rm = TRUE)
cat("plasma_profiles=", n_plasma, " via=", ct_col, "\n", sep = "")

cands <- c("JCHAIN", "MZB1", "IGKC", "IGHG1", "DERL3", "XBP1", "SSR4", "TNFRSF17", "SDC1", "PRDM1")
if (length(sym_col)) {
  sc <- sym_col[[1]]
  hit <- which(rd[[sc]] %in% cands)
  cat("symbol_hits:\n")
  print(data.frame(ensembl = rn[hit], symbol = rd[[sc]][hit], stringsAsFactors = FALSE))
} else if (any(rn %in% cands)) {
  cat("rownames_are_symbols hits=", paste(intersect(rn, cands), collapse = ", "), "\n", sep = "")
} else {
  cat("Cannot map candidate symbols from rownames/rowData\n")
}

need <- c(
  "tissue", "assay", "sex", "age_days", "self_reported_ethnicity",
  "dataset_id", "donor_id", "sample_id", "disease", "cell_type_unified_ensemble"
)
for (nm in need) {
  cat("meta_", nm, "=", nm %in% colnames(cd), "\n", sep = "")
}

# Missingness representation in counts for plasma subset (sample a few genes)
plasma_idx <- which(cd[[ct_col]] == "plasma")
if (length(plasma_idx)) {
  se_p <- se[, utils::head(plasma_idx, 50), drop = FALSE]
  mat <- as.matrix(assay(se_p, "counts")[utils::head(seq_len(nrow(se_p)), 200), , drop = FALSE])
  cat("plasma_probe_na=", sum(is.na(mat)), " zero=", sum(mat == 0, na.rm = TRUE),
      " nonzero=", sum(mat > 0, na.rm = TRUE), "\n", sep = "")
}
