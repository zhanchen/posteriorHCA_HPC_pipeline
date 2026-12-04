suppressPackageStartupMessages({
  library(targets); library(dplyr); library(readr); library(brms); library(jsonlite)
  library(SummarizedExperiment); library(tibble)
})
`%||%` <- function(a,b) if (!is.null(a)) a else b
store <- "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/NEW_CELL_TYPE_V2A_PILOT_5GENE/V2A_PILOT_5GENE_plasma/_targets"
out <- "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/NEW_CELL_TYPE_V2A_PILOT_5GENE/V2A_PILOT_5GENE_plasma/phase2c_diagnostics"
dir.create(out, recursive=TRUE, showWarnings=FALSE)
symbols <- c(
  ENSG00000170476="MZB1", ENSG00000100219="XBP1", ENSG00000048462="TNFRSF17",
  ENSG00000057657="PRDM1", ENSG00000115884="SDC1"
)
est <- tar_read(estimates_chunk, store=store)
stopifnot(nrow(est)==5)
gene_rows <- list()
for (i in seq_len(nrow(est))) {
  feat <- as.character(est$.feature[[i]])
  fit <- est$brms_fit[[i]]
  st <- if ("gene_status" %in% names(est)) est$gene_status[[i]] else NULL
  row <- tibble(
    .feature=feat, symbol=unname(symbols[feat] %||% NA_character_),
    fit_ok=!is.null(fit),
    status=if (!is.null(st)) st$status %||% NA_character_ else NA_character_,
    n_fit_rows=if (!is.null(fit)) nrow(fit$data) else NA_integer_
  )
  if (!is.null(fit)) {
    sm <- tryCatch(summary(fit), error=function(e) NULL)
    dr <- tryCatch(brms::diagnostic_summary(fit), error=function(e) NULL)
    row$n_divergent <- if (!is.null(dr)) sum(dr$num_divergent, na.rm=TRUE) else NA_real_
    row$max_rhat <- if (!is.null(sm)&&!is.null(sm$fixed)) max(sm$fixed$Rhat, na.rm=TRUE) else NA_real_
    row$min_bulk_ess <- if (!is.null(sm)&&!is.null(sm$fixed)&&"Bulk_ESS"%in%names(sm$fixed)) min(sm$fixed$Bulk_ESS, na.rm=TRUE) else NA_real_
  }
  gene_rows[[i]] <- row
}
gene_tbl <- bind_rows(gene_rows)
write_csv(gene_tbl, file.path(out,"gene_fit_diagnostics.csv"))
# downstream statuses
hyp <- tar_read(hypothesis_age_monotonic_and_adjust_tissue, store=store)
sex <- tar_read(hypothesis_sex_differ_at_decades, store=store)
adj <- tar_read(adjust_age, store=store)
collect <- function(obj, cols) {
  bind_rows(lapply(cols, function(col) {
    if (!col %in% names(obj)) return(NULL)
    bind_rows(obj[[col]]) %>% mutate(status_column=col)
  }))
}
st <- bind_rows(
  collect(hyp, c("hypothesis_age_status","hypothesis_tissue_status","adjust_tissue_status")),
  collect(sex, c("hypothesis_sex_status")),
  collect(adj, c("adjust_age_status"))
)
write_csv(st, file.path(out,"downstream_status.csv"))
# null check adjusted
n_null_adj <- sum(vapply(adj$brms_fit_adjusted_age_estimate, is.null, logical(1)))
meta <- list(
  n_genes_requested=5L, n_fits=nrow(est), n_fit_ok=sum(gene_tbl$fit_ok),
  n_null_adjust_age=n_null_adj,
  gene_features=as.character(est$.feature)
)
write_json(meta, file.path(out,"meta_summary.json"), auto_unbox=TRUE, pretty=TRUE)
print(gene_tbl)
print(as_tibble(st) %>% count(status_column, status))
cat("n_null_adjust_age=", n_null_adj, "\n")
# pilot csv from batch_run
pg <- file.path(dirname(store), "pilot_gene_status.csv")
if (file.exists(pg)) cat(readLines(pg), sep="\n")
cat("OK\n")
