suppressPackageStartupMessages({
  library(targets); library(dplyr); library(purrr); library(tibble); library(readr); library(brms)
})
`%||%` <- function(a, b) if (!is.null(a)) a else b
store <- "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/NEW_CELL_TYPE_V2A_PILOT_2I/V2A_PILOT_2I_plasma/_targets"
out <- file.path(dirname(store), "phase2i_validation")
dir.create(out, showWarnings = FALSE, recursive = TRUE)

est <- tar_read(estimates_chunk, store = store)
se <- tar_read(pseudobulk_sample, store = store)
ids <- tar_read(pseudobulk_sample_id, store = store)
meta <- tar_meta(store = store)

fit0 <- est$brms_fit[[1]]
writeLines(c(
  paste("fit$data columns:", paste(names(fit0$data), collapse = ", ")),
  paste("nrow fit$data:", nrow(fit0$data)),
  paste("ncol se:", ncol(se)),
  paste("n_ids:", length(ids)),
  paste("idish:", paste(grep("id|sample|pseudobulk", names(fit0$data), value = TRUE, ignore.case = TRUE), collapse = ", "))
), file.path(out, "fit_data_columns.txt"))
print(readLines(file.path(out, "fit_data_columns.txt")))

ref_path_meta <- S4Vectors::metadata(se)$reference_se_path
cand <- c(ref_path_meta, file.path(store, "reference_sample_plasma.rds"),
          file.path(dirname(store), "reference_sample_plasma.rds"))
exists_v <- file.exists(cand)
print(tibble(path = cand, exists = exists_v))
ref_file <- cand[exists_v][1]
ref_rds <- if (!is.na(ref_file) && length(ref_file)) readRDS(ref_file) else NULL
ref_meta <- S4Vectors::metadata(se)$reference_se

rows <- list()
for (i in seq_len(nrow(est))) {
  gene <- as.character(est$.feature[[i]])
  fit <- est$brms_fit[[i]]
  sm <- summary(fit)
  np <- brms::nuts_params(fit)
  div <- sum(np$Parameter == "divergent__" & np$Value == 1, na.rm = TRUE)
  td <- np$Value[np$Parameter == "treedepth__"]
  tf <- tempfile(fileext = ".rds")
  saveRDS(fit, tf)
  ser <- file.info(tf)$size
  unlink(tf)
  n_env <- tryCatch(length(ls(environment(fit$formula$formula), all.names = TRUE)), error = function(e) NA_integer_)
  rows[[i]] <- tibble(
    .feature = gene,
    n_fit_rows = nrow(fit$data),
    has_pseudobulk_id = ("pseudobulk_id" %in% names(fit$data)),
    max_rhat = max(sm$fixed$Rhat, na.rm = TRUE),
    min_bulk_ess = min(sm$fixed$Bulk_ESS, na.rm = TRUE),
    min_tail_ess = min(sm$fixed$Tail_ESS, na.rm = TRUE),
    n_divergent = div,
    max_treedepth = max(td, na.rm = TRUE),
    n_treedepth_ge10 = sum(td >= 10, na.rm = TRUE),
    object_bytes = as.numeric(object.size(fit)),
    serialized_rds_bytes = ser,
    formula_env_nobjects = n_env,
    n_chains = fit$fit@sim$chains,
    n_iter_sampling = fit$fit@sim$iter - fit$fit@sim$warmup,
    n_warmup = fit$fit@sim$warmup
  )
}
gene <- bind_rows(rows)
w <- tar_meta(fields = warnings, complete_only = TRUE, store = store)
w2 <- w %>% filter(grepl("^estimates_chunk_", name)) %>%
  mutate(.feature = sub(".*Gene:___(ENSG[0-9]+)___.*", "\\1", warnings)) %>%
  select(branch = name, .feature)
bmeta <- meta %>% filter(grepl("^estimates_chunk_", name)) %>%
  select(branch = name, branch_seconds = seconds, branch_bytes = bytes)
gene <- gene %>% left_join(w2, by = ".feature") %>% left_join(bmeta, by = "branch")
write_csv(gene, file.path(out, "gene_fit_diagnostics.csv"))
print(gene)

cd <- as.data.frame(SummarizedExperiment::colData(se))
prep2 <- tibble(
  n_samples_model = ncol(se),
  n_genes_model = nrow(se),
  n_donors = n_distinct(cd$donor_id),
  n_tissues = n_distinct(cd$tissue_groups),
  n_datasets = n_distinct(cd$dataset_id_altered),
  disease_levels = paste(unique(as.character(cd$disease_groups)), collapse = ";"),
  offset_min = min(cd$offset, na.rm = TRUE),
  offset_max = max(cd$offset, na.rm = TRUE),
  offset_median = median(cd$offset, na.rm = TRUE),
  ref_sample = S4Vectors::metadata(se)$reference_sample,
  ref_offset = as.numeric(SummarizedExperiment::colData(ref_meta)$offset[[1]]),
  ref_export_path = ref_file %||% NA_character_,
  ref_export_ok = !is.null(ref_rds),
  ref_export_offset = if (!is.null(ref_rds)) as.numeric(SummarizedExperiment::colData(ref_rds)$offset[[1]]) else NA_real_,
  counts_identical = if (!is.null(ref_rds)) identical(
    as.matrix(SummarizedExperiment::assay(ref_rds, "counts")),
    as.matrix(SummarizedExperiment::assay(ref_meta, "counts"))
  ) else FALSE
)
write_csv(prep2, file.path(out, "preprocessing_summary.csv"))
print(prep2)

tim <- meta %>% filter(!is.na(seconds)) %>%
  select(name, type, seconds, bytes) %>% arrange(desc(seconds))
write_csv(tim, file.path(out, "tar_timings.csv"))
print(head(tim, 25))

sz <- system2("du", c("-sb", store), stdout = TRUE)
store_bytes <- as.numeric(strsplit(sz, "\t", fixed = TRUE)[[1]][[1]])
write_csv(tibble(store = store, bytes = store_bytes), file.path(out, "store_size.csv"))
cat("STORE_BYTES=", store_bytes, "\n", sep = "")

writeLines(c(
  "ISSUE: fit$data lacks pseudobulk_id after brmDE::estimate_gene()",
  paste("fit$data columns:", paste(names(fit0$data), collapse = ", ")),
  paste("n_fit_rows:", nrow(fit0$data), " campaign samples:", ncol(se)),
  "Consequence: align_sample_ids() returns NULL; adjust_tissue/adjust_age persist NULL for all 5 genes.",
  "Evidence adjust works without ID column: brmDE::adjust_gene on reloaded fit returned 3171 rows.",
  "Recommended fix (for human review, not applied in 2I): ensure sample IDs retained in fit$data",
  "  (brms unused= / post-hoc attach from SE colnames with documented order guarantee).",
  "Do not silently change abundance formula or estimands in this phase."
), file.path(out, "issue_pseudobulk_id.txt"))

saveRDS(est$brms_fit[[1]], file.path(out, "fit_gene1.rds"))

# Update pass_fail with corrected reference check
pf <- read_csv(file.path(out, "pass_fail.csv"), show_col_types = FALSE)
pf <- pf %>% filter(!check %in% c("reference_export_rds", "reference_offset_consistency"))
pf <- bind_rows(pf, tibble(
  check = c("reference_export_rds", "reference_offset_consistency", "pseudobulk_id_in_fit_data"),
  pass = c(isTRUE(prep2$ref_export_ok),
           isTRUE(all.equal(prep2$ref_offset, prep2$ref_export_offset)),
           FALSE),
  detail = c(prep2$ref_export_path %||% "missing",
             paste0("meta=", prep2$ref_offset, " export=", prep2$ref_export_offset),
             "absent from fit$data; blocks pipeline adjust_*")
))
write_csv(pf, file.path(out, "pass_fail.csv"))
print(pf)
cat("DONE_DEEP\n")
