#!/usr/bin/env Rscript
# Phase 2I post-pilot extraction — evidence beyond "ALL done!"

suppressPackageStartupMessages({
  library(targets)
  library(dplyr)
  library(purrr)
  library(tibble)
  library(readr)
  library(cli)
  library(brms)
})

`%||%` <- function(a, b) if (!is.null(a)) a else b

args <- commandArgs(trailingOnly = TRUE)
store <- if (length(args) >= 1) args[[1]] else
  "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/NEW_CELL_TYPE_V2A_PILOT_2I/V2A_PILOT_2I_plasma/_targets"
out_dir <- if (length(args) >= 2) args[[2]] else
  file.path(dirname(store), "phase2i_validation")
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

passfail <- list()
record <- function(name, ok, detail = "") {
  passfail[[name]] <<- list(ok = isTRUE(ok), detail = detail)
  if (isTRUE(ok)) cli_alert_success("{name}: {detail}") else cli_alert_danger("{name}: {detail}")
}

# --- environment ---
env <- tibble(
  item = c("R", "brmDE", "brms", "cmdstanr", "CmdStan", "CMDSTAN", "targets", "crew"),
  value = c(
    R.version.string,
    as.character(packageVersion("brmDE")),
    as.character(packageVersion("brms")),
    as.character(packageVersion("cmdstanr")),
    tryCatch(as.character(cmdstanr::cmdstan_version()), error = function(e) e$message),
    Sys.getenv("CMDSTAN"),
    as.character(packageVersion("targets")),
    as.character(packageVersion("crew"))
  )
)
write_csv(env, file.path(out_dir, "environment_versions.csv"))
record("cmdstan_2.40", grepl("2\\.40", env$value[env$item == "CmdStan"]), env$value[env$item == "CmdStan"])

# --- meta / progress ---
meta <- tar_meta(store = store)
write_csv(meta, file.path(out_dir, "tar_meta.csv"))
prog <- tryCatch(tar_progress(store = store), error = function(e) NULL)
if (!is.null(prog)) write_csv(prog, file.path(out_dir, "tar_progress.csv"))

stem_done <- function(nm) {
  rows <- meta[meta$name == nm | startsWith(meta$name, paste0(nm, "_")), , drop = FALSE]
  any(rows$error == "" | is.na(rows$error), na.rm = TRUE) && nrow(rows) > 0
}

# --- pseudobulk / reference ---
se <- tar_read(pseudobulk_sample, store = store)
ref_meta <- S4Vectors::metadata(se)$reference_se
ref_path <- S4Vectors::metadata(se)$reference_se_path
ref_scale <- tar_read(reference_scale, store = store)
ids <- tar_read(pseudobulk_sample_id, store = store)

prep <- tibble(
  n_samples = ncol(se),
  n_genes = nrow(se),
  n_donors = dplyr::n_distinct(SummarizedExperiment::colData(se)$donor_id),
  n_tissues = dplyr::n_distinct(SummarizedExperiment::colData(se)$tissue_groups),
  n_datasets = dplyr::n_distinct(SummarizedExperiment::colData(se)$dataset_id_altered),
  reference_sample = S4Vectors::metadata(se)$reference_sample %||% NA_character_,
  reference_path = ref_path %||% NA_character_,
  reference_path_exists = isTRUE(file.exists(ref_path %||% "")),
  offset_ref_meta = as.numeric(SummarizedExperiment::colData(ref_meta)$offset[[1]]),
  offset_ref_scale = as.numeric(SummarizedExperiment::colData(ref_scale)$offset[[1]]),
  libsize_ref = as.numeric(SummarizedExperiment::colData(ref_meta)$effective_library_size[[1]] %||%
    SummarizedExperiment::colData(ref_meta)$lib.size[[1]] %||% NA_real_),
  n_ids = length(ids),
  ids_match_colnames = identical(as.character(ids), colnames(se))
)
# exported RDS
ref_rds <- if (isTRUE(file.exists(ref_path))) readRDS(ref_path) else NULL
prep$export_n_samples <- if (!is.null(ref_rds)) ncol(ref_rds) else NA_integer_
prep$export_offset <- if (!is.null(ref_rds)) as.numeric(SummarizedExperiment::colData(ref_rds)$offset[[1]]) else NA_real_
prep$export_matches_meta_offset <- isTRUE(all.equal(prep$offset_ref_meta, prep$export_offset))
prep$scale_matches_meta_offset <- isTRUE(all.equal(prep$offset_ref_meta, prep$offset_ref_scale))
write_csv(prep, file.path(out_dir, "preprocessing_summary.csv"))
record("reference_export_rds", isTRUE(prep$reference_path_exists), prep$reference_path)
record("reference_offset_consistency",
       isTRUE(prep$export_matches_meta_offset) && isTRUE(prep$scale_matches_meta_offset),
       paste0("meta=", prep$offset_ref_meta, " scale=", prep$offset_ref_scale, " export=", prep$export_offset))

# --- estimates ---
est <- tar_read(estimates_chunk, store = store)
n_genes_fit <- nrow(est)
n_null_fit <- sum(vapply(est$brms_fit, is.null, logical(1)))
record("all_genes_fitted", n_null_fit == 0L && n_genes_fit == 5L,
       paste0("n=", n_genes_fit, " null=", n_null_fit))

gene_rows <- list()
for (i in seq_len(nrow(est))) {
  gene <- as.character(est$.feature[[i]])
  fit <- est$brms_fit[[i]]
  row <- list(.feature = gene)
  if (is.null(fit)) {
    row$status <- "null_fit"
    gene_rows[[i]] <- as_tibble(row)
    next
  }
  row$status <- "ok"
  row$has_pseudobulk_id <- "pseudobulk_id" %in% names(fit$data)
  row$n_fit_rows <- nrow(fit$data)
  row$n_fit_ids_unique <- if (row$has_pseudobulk_id) dplyr::n_distinct(fit$data$pseudobulk_id) else NA_integer_
  row$ids_subset_of_campaign <- if (row$has_pseudobulk_id) {
    all(as.character(fit$data$pseudobulk_id) %in% as.character(ids))
  } else FALSE
  # sizes
  row$fit_object_bytes <- as.numeric(object.size(fit))
  # diagnostics from brms summary / nuts
  sm <- tryCatch(summary(fit), error = function(e) NULL)
  if (!is.null(sm) && !is.null(sm$fixed)) {
    row$max_rhat_fixed <- max(sm$fixed$Rhat, na.rm = TRUE)
    row$min_bulk_ess_fixed <- min(sm$fixed$Bulk_ESS, na.rm = TRUE)
    row$min_tail_ess_fixed <- min(sm$fixed$Tail_ESS, na.rm = TRUE)
  } else {
    row$max_rhat_fixed <- NA_real_
    row$min_bulk_ess_fixed <- NA_real_
    row$min_tail_ess_fixed <- NA_real_
  }
  np <- tryCatch(brms::nuts_params(fit), error = function(e) NULL)
  if (!is.null(np)) {
    div <- np[np$Parameter == "divergent__", , drop = FALSE]
    row$n_divergent <- sum(div$Value == 1, na.rm = TRUE)
    td <- np[np$Parameter == "treedepth__", , drop = FALSE]
    # max_treedepth default 10
    row$n_max_treedepth <- sum(td$Value >= 10, na.rm = TRUE)
    row$max_treedepth_obs <- max(td$Value, na.rm = TRUE)
  } else {
    row$n_divergent <- NA_integer_
    row$n_max_treedepth <- NA_integer_
    row$max_treedepth_obs <- NA_real_
  }
  # timing from meta if available
  mrow <- meta[meta$name == paste0("estimates_chunk_", sprintf("%07d", i)) |
                 (meta$name == "estimates_chunk" & i == 1), , drop = FALSE]
  # dynamic branches named estimates_chunk_*
  branch_meta <- meta[grepl(paste0("^estimates_chunk"), meta$name) & !is.na(meta$seconds), , drop = FALSE]
  row$meta_seconds <- NA_real_
  gene_rows[[i]] <- as_tibble(row)
}
gene_df <- bind_rows(gene_rows)

# attach branch timings by matching warnings / order
branch_names <- meta$name[grepl("^estimates_chunk_", meta$name)]
branch_names <- sort(branch_names)
if (length(branch_names) == nrow(gene_df)) {
  gene_df$branch <- branch_names
  gene_df$meta_seconds <- meta$seconds[match(branch_names, meta$name)]
  gene_df$meta_bytes <- meta$bytes[match(branch_names, meta$name)]
}

# reload + predict test on first gene
reload_ok <- FALSE
adjust_reload_ok <- FALSE
reload_detail <- ""
if (!is.null(est$brms_fit[[1]])) {
  # write temporary RDS and reload in isolation within this process first
  tmp <- file.path(out_dir, "tmp_fit_gene1.rds")
  saveRDS(est$brms_fit[[1]], tmp)
  fit2 <- readRDS(tmp)
  reload_ok <- inherits(fit2, "brmsfit")
  # posterior_linpred
  lp <- tryCatch(
    brms::posterior_linpred(fit2, newdata = fit2$data[1:5, , drop = FALSE],
                            re_formula = NA, allow_new_levels = TRUE),
    error = function(e) e
  )
  reload_detail <- if (inherits(lp, "error")) lp$message else paste0("linpred_dim=", paste(dim(lp), collapse = "x"))
  # adjust_gene with reference offset
  ref_off <- prep$offset_ref_scale
  adj <- tryCatch(
    brmDE::adjust_gene(
      fit2,
      nullify = intersect(
        c("assay_groups_altered", "ethnicity_groups", "age_decade", "sex", "disease_groups_altered"),
        names(fit2$data)
      ),
      re_formula = NA,
      offset_column = "offset",
      offset_reference = ref_off,
      robust = TRUE,
      sample_id = if ("pseudobulk_id" %in% names(fit2$data)) as.character(fit2$data$pseudobulk_id) else NULL
    ),
    error = function(e) e
  )
  if (inherits(adj, "error")) {
    adjust_reload_ok <- FALSE
    reload_detail <- paste0(reload_detail, "; adjust_err=", adj$message)
  } else {
    adjust_reload_ok <- is.data.frame(adj) && nrow(adj) > 0 && "adjusted___Estimate" %in% names(adj)
    reload_detail <- paste0(reload_detail, "; adjust_nrow=", nrow(adj))
  }
  # environment capture heuristic
  fe <- tryCatch(environment(fit2$formula$formula), error = function(e) NULL)
  gene_df$formula_env_objects[1] <- if (!is.null(fe)) length(ls(fe, all.names = TRUE)) else NA_integer_
}
record("reload_fit", reload_ok, reload_detail)
record("adjust_after_reload", adjust_reload_ok, reload_detail)

write_csv(gene_df, file.path(out_dir, "gene_fit_diagnostics.csv"))

# --- downstream ---
downstream <- c("hypothesis_age", "hypothesis_tissue", "hypothesis_sex", "adjust_tissue", "adjust_age")
ds_summary <- list()
for (nm in downstream) {
  obj <- tryCatch(tar_read_raw(nm, store = store), error = function(e) e)
  if (inherits(obj, "error")) {
    record(paste0("downstream_", nm), FALSE, obj$message)
    ds_summary[[nm]] <- tibble(target = nm, ok = FALSE, n_rows = NA_integer_, n_null = NA_integer_)
    next
  }
  n_rows <- if (is.data.frame(obj)) nrow(obj) else NA_integer_
  # count null list-cols
  list_cols <- names(obj)[vapply(obj, is.list, logical(1))]
  n_null <- 0L
  for (lc in list_cols) {
    n_null <- n_null + sum(vapply(obj[[lc]], is.null, logical(1)))
  }
  ok <- is.data.frame(obj) && n_rows >= 5L && n_null == 0L
  # special: hypothesis_tissue has Rhat_tissue
  if (nm == "hypothesis_tissue") {
    ok <- ok && "Rhat_tissue" %in% names(obj)
    detail <- paste0("rows=", n_rows, " null=", n_null, " Rhat_tissue=", "Rhat_tissue" %in% names(obj),
                     " maxRhat=", if ("Rhat_tissue" %in% names(obj)) max(obj$Rhat_tissue, na.rm = TRUE) else NA)
  } else if (nm %in% c("adjust_tissue", "adjust_age")) {
    col <- if (nm == "adjust_tissue") "brms_fit_adjusted_tissue_estimate" else "brms_fit_adjusted_age_estimate"
    # check sample_id alignment for first non-null
    sample_ok <- TRUE
    dims <- character()
    for (j in seq_len(nrow(obj))) {
      x <- obj[[col]][[j]]
      if (is.null(x)) { sample_ok <- FALSE; next }
      if (!all(c("adjusted___Estimate", "sample_id") %in% names(x))) sample_ok <- FALSE
      dims <- c(dims, paste0(obj$.feature[[j]], "=", nrow(x)))
      if (!identical(sort(as.character(x$sample_id)), sort(as.character(ids)))) {
        # allow subset equal to fit rows
        if (!all(as.character(x$sample_id) %in% as.character(ids))) sample_ok <- FALSE
      }
    }
    ok <- ok && sample_ok
    detail <- paste0("rows=", n_rows, " null=", n_null, " sample_ok=", sample_ok, " dims=", paste(dims, collapse = ";"))
  } else {
    detail <- paste0("rows=", n_rows, " null=", n_null)
  }
  record(paste0("downstream_", nm), ok, detail)
  ds_summary[[nm]] <- tibble(target = nm, ok = ok, n_rows = n_rows, n_null = n_null, detail = detail)
}
ds_df <- bind_rows(ds_summary)
write_csv(ds_df, file.path(out_dir, "downstream_summary.csv"))

# pass/fail table
pf <- bind_rows(lapply(names(passfail), function(nm) {
  tibble(check = nm, pass = passfail[[nm]]$ok, detail = passfail[[nm]]$detail)
}))
write_csv(pf, file.path(out_dir, "pass_fail.csv"))

# store size
store_bytes <- as.numeric(system2("du", c("-sb", store), stdout = TRUE))
cat("STORE_BYTES=", store_bytes, "\n", sep = "")
write_csv(tibble(store = store, bytes = store_bytes), file.path(out_dir, "store_size.csv"))

# save representative objects for plotting in qmd
saveRDS(list(
  prep = prep,
  gene_df = gene_df,
  ds_df = ds_df,
  pf = pf,
  env = env,
  hypothesis_tissue = tryCatch(tar_read(hypothesis_tissue, store = store), error = function(e) NULL),
  adjust_tissue = tryCatch(tar_read(adjust_tissue, store = store), error = function(e) NULL),
  meta = meta
), file.path(out_dir, "phase2i_bundle.rds"))

cli_alert_info("Wrote validation artefacts to {out_dir}")
print(pf)
