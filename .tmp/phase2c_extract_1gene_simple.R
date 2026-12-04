suppressPackageStartupMessages({
  library(targets); library(dplyr); library(readr); library(brms); library(jsonlite)
  library(SummarizedExperiment)
})
store <- "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/NEW_CELL_TYPE_V2A_PILOT_1GENE/V2A_PILOT_1GENE_plasma/_targets"
out <- "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/NEW_CELL_TYPE_V2A_PILOT_1GENE/V2A_PILOT_1GENE_plasma/phase2c_diagnostics"
dir.create(out, recursive=TRUE, showWarnings=FALSE)
se <- tar_read(pseudobulk_sample, store=store)
cd <- as.data.frame(colData(se))
meta <- list(
  n_profiles=ncol(se), n_genes=nrow(se),
  n_donors=length(unique(as.character(cd$donor_id))),
  n_datasets=length(unique(as.character(cd$dataset_id_altered %||% cd$dataset_id))),
  n_tissues=length(unique(as.character(cd$tissue_groups))),
  duplicated_sample_id=anyDuplicated(as.character(cd$sample_id))>0,
  offset_summary=if ("offset" %in% names(cd)) as.list(summary(as.numeric(cd$offset))) else NULL
)
`%||%` <- function(a,b) if (!is.null(a)) a else b
# redefine after use - fix order
meta$n_datasets <- length(unique(as.character(if ("dataset_id_altered" %in% names(cd)) cd$dataset_id_altered else cd$dataset_id)))
write_json(meta, file.path(out,"meta_summary.json"), auto_unbox=TRUE, pretty=TRUE)
# coverage via table
cov <- as.data.frame(table(
  tissue=as.character(cd$tissue_groups),
  sex=as.character(cd$sex),
  ethnicity=as.character(cd$ethnicity_groups)
), stringsAsFactors=FALSE)
names(cov)[4] <- "n"
write_csv(as_tibble(cov), file.path(out,"coverage_tissue_sex_ethnicity.csv"))
if ("offset" %in% names(cd)) {
  png(file.path(out,"offset_hist.png"), width=600, height=400)
  hist(as.numeric(cd$offset), breaks=40, main="Offset distribution", xlab="offset", col="grey70")
  dev.off()
}
est <- tar_read(estimates_chunk, store=store)
gene_rows <- list()
for (i in seq_len(nrow(est))) {
  feat <- as.character(est$.feature[[i]])
  fit <- est$brms_fit[[i]]
  st <- if ("gene_status" %in% names(est)) est$gene_status[[i]] else NULL
  row <- tibble(
    .feature=feat, fit_ok=!is.null(fit),
    status=if (!is.null(st)) st$status %||% NA_character_ else NA_character_,
    n_fit_rows=if (!is.null(fit)) nrow(fit$data) else NA_integer_
  )
  if (!is.null(fit)) {
    sm <- tryCatch(summary(fit), error=function(e) NULL)
    dr <- tryCatch(brms::diagnostic_summary(fit), error=function(e) NULL)
    row$n_divergent <- if (!is.null(dr)) sum(dr$num_divergent, na.rm=TRUE) else NA_real_
    row$max_rhat <- if (!is.null(sm)&&!is.null(sm$fixed)) max(sm$fixed$Rhat, na.rm=TRUE) else NA_real_
    if (!is.null(sm)&&!is.null(sm$fixed)) {
      write_csv(as_tibble(sm$fixed, rownames="parameter"), file.path(out, paste0("fixed_", feat, ".csv")))
    }
  }
  gene_rows[[i]] <- row
}
gene_tbl <- bind_rows(gene_rows)
write_csv(gene_tbl, file.path(out,"gene_fit_diagnostics.csv"))
print(meta)
print(gene_tbl)
cat("OK wrote ", out, "\n")
