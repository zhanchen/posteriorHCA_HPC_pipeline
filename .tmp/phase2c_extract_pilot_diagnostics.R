#!/usr/bin/env Rscript
# Extract Phase 2C pilot diagnostics from a completed targets store.
# Usage:
#   Rscript --vanilla .tmp/phase2c_extract_pilot_diagnostics.R \
#     --store .../NEW_CELL_TYPE_V2A_PILOT_1GENE/V2A_PILOT_1GENE_plasma/_targets \
#     --out  .../reports/phase2c_artifacts_1gene

suppressPackageStartupMessages({
  library(targets)
  library(dplyr)
  library(tidyr)
  library(readr)
  library(ggplot2)
  library(brms)
  library(SummarizedExperiment)
})

args <- commandArgs(trailingOnly = TRUE)
store <- NULL
out_dir <- NULL
i <- 1L
while (i <= length(args)) {
  if (args[[i]] == "--store") {
    store <- args[[i + 1L]]; i <- i + 2L
  } else if (args[[i]] == "--out") {
    out_dir <- args[[i + 1L]]; i <- i + 2L
  } else {
    stop("Unknown arg: ", args[[i]], call. = FALSE)
  }
}
stopifnot(!is.null(store), dir.exists(store))
if (is.null(out_dir)) {
  out_dir <- file.path(dirname(store), "phase2c_diagnostics")
}
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

safe_read <- function(name) {
  tryCatch(tar_read_raw(name, store = store), error = function(e) NULL)
}

se <- safe_read("pseudobulk_sample")
est <- safe_read("estimates_chunk")
hyp_age <- safe_read("hypothesis_age_monotonic_and_adjust_tissue")
hyp_sex <- safe_read("hypothesis_sex_differ_at_decades")
adj_age <- safe_read("adjust_age")

meta_summary <- list()
if (!is.null(se)) {
  cd <- as.data.frame(SummarizedExperiment::colData(se), optional = TRUE)
  # Flatten list-columns for CSV / dplyr count
  for (nm in names(cd)) {
    if (is.list(cd[[nm]]) && !is.data.frame(cd[[nm]])) {
      cd[[nm]] <- vapply(cd[[nm]], function(x) paste(as.character(unlist(x)), collapse = "|"), character(1))
    }
  }
  meta_summary$n_profiles <- ncol(se)
  meta_summary$n_genes <- nrow(se)
  meta_summary$n_donors <- length(unique(as.character(cd$donor_id)))
  ds <- if ("dataset_id_altered" %in% names(cd)) cd$dataset_id_altered else cd$dataset_id
  meta_summary$n_datasets <- length(unique(as.character(ds)))
  meta_summary$n_tissues <- length(unique(as.character(cd$tissue_groups)))
  meta_summary$duplicated_sample_id <- anyDuplicated(as.character(cd$sample_id)) > 0
  write_csv(as_tibble(cd), file.path(out_dir, "pseudobulk_coldata.csv"))
  if ("offset" %in% names(cd)) {
    p <- ggplot(cd, aes(x = as.numeric(offset))) +
      geom_histogram(bins = 40, colour = "grey20", fill = "grey70") +
      theme_bw() +
      labs(title = "Offset distribution (legacy reciprocal multiplier)", x = "offset", y = "n")
    ggsave(file.path(out_dir, "offset_hist.png"), p, width = 6, height = 4, dpi = 120)
  }
  cov <- cd %>%
    transmute(
      tissue_groups = as.character(tissue_groups),
      sex = as.character(sex),
      ethnicity_groups = as.character(ethnicity_groups)
    ) %>%
    count(tissue_groups, sex, ethnicity_groups, name = "n")
  write_csv(cov, file.path(out_dir, "coverage_tissue_sex_ethnicity.csv"))
}

gene_rows <- list()
if (!is.null(est) && nrow(est)) {
  for (i in seq_len(nrow(est))) {
    feat <- as.character(est$.feature[[i]])
    fit <- est$brms_fit[[i]]
    st <- if ("gene_status" %in% names(est)) est$gene_status[[i]] else NULL
    row <- tibble(
      .feature = feat,
      fit_ok = !is.null(fit),
      status = if (!is.null(st)) st$status %||% NA_character_ else NA_character_,
      message = if (!is.null(st)) st$message %||% NA_character_ else NA_character_,
      n_fit_rows = if (!is.null(fit)) nrow(fit$data) else NA_integer_
    )
    if (!is.null(fit)) {
      dr <- tryCatch(brms::diagnostic_summary(fit), error = function(e) NULL)
      sm <- tryCatch(summary(fit), error = function(e) NULL)
      row$n_divergent <- if (!is.null(dr)) sum(dr$num_divergent, na.rm = TRUE) else NA_real_
      row$max_rhat <- if (!is.null(sm) && !is.null(sm$fixed)) max(sm$fixed$Rhat, na.rm = TRUE) else NA_real_
      row$min_ess_bulk <- if (!is.null(sm) && !is.null(sm$fixed) && "Bulk_ESS" %in% names(sm$fixed)) {
        min(sm$fixed$Bulk_ESS, na.rm = TRUE)
      } else NA_real_
      row$min_ess_tail <- if (!is.null(sm) && !is.null(sm$fixed) && "Tail_ESS" %in% names(sm$fixed)) {
        min(sm$fixed$Tail_ESS, na.rm = TRUE)
      } else NA_real_
      # Save parameter summary
      if (!is.null(sm) && !is.null(sm$fixed)) {
        write_csv(
          as_tibble(sm$fixed, rownames = "parameter"),
          file.path(out_dir, paste0("fixed_", feat, ".csv"))
        )
      }
      # PPC for first gene only to keep IO light
      if (i == 1L) {
        yrep <- tryCatch(
          posterior_predict(fit, ndraws = min(50L, nrow(as_draws_df(fit)))),
          error = function(e) NULL
        )
        if (!is.null(yrep)) {
          obs <- fit$data$counts
          df <- tibble(
            observed = obs,
            yrep_mean = colMeans(yrep)
          )
          p <- ggplot(df, aes(x = observed, y = yrep_mean)) +
            geom_point(alpha = 0.4, size = 1) +
            geom_abline(slope = 1, intercept = 0, linetype = 2) +
            scale_x_continuous(trans = "log1p") +
            scale_y_continuous(trans = "log1p") +
            theme_bw() +
            labs(title = paste("PPC mean yrep vs observed:", feat))
          ggsave(file.path(out_dir, paste0("ppc_", feat, ".png")), p, width = 5.5, height = 4.5, dpi = 120)
        }
      }
    }
    gene_rows[[i]] <- row
  }
  gene_tbl <- bind_rows(gene_rows)
  write_csv(gene_tbl, file.path(out_dir, "gene_fit_diagnostics.csv"))
}

# Stage statuses
collect_status <- function(obj, cols) {
  if (is.null(obj) || !nrow(obj)) return(NULL)
  out <- list()
  for (col in intersect(cols, names(obj))) {
    out[[col]] <- bind_rows(obj[[col]])
  }
  if (!length(out)) return(NULL)
  bind_rows(out, .id = "status_column")
}

st_all <- bind_rows(
  collect_status(hyp_age, c("hypothesis_age_status", "hypothesis_tissue_status", "adjust_tissue_status")),
  collect_status(hyp_sex, c("hypothesis_sex_status")),
  collect_status(adj_age, c("adjust_age_status"))
)
if (!is.null(st_all) && nrow(st_all)) {
  write_csv(st_all, file.path(out_dir, "downstream_status.csv"))
}

jsonlite::write_json(meta_summary, file.path(out_dir, "meta_summary.json"), auto_unbox = TRUE, pretty = TRUE)
cat("Wrote diagnostics to ", out_dir, "\n", sep = "")
print(meta_summary)
if (exists("gene_tbl")) print(gene_tbl)
