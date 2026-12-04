#!/usr/bin/env Rscript
# Fit one gene × one Phase 2K configuration with detailed timing / diagnostics.

suppressPackageStartupMessages({
  library(methods)
})

args <- commandArgs(trailingOnly = TRUE)
parse_arg <- function(flag, default = NULL) {
  hit <- grep(paste0("^", flag, "="), args, value = TRUE)
  if (!length(hit)) return(default)
  sub(paste0("^", flag, "="), "", hit[[1]])
}

config_id <- parse_arg("--config")
ensembl <- parse_arg("--gene")
mode <- parse_arg("--mode", "full") # full | smoke
force <- identical(parse_arg("--force", "false"), "true")
out_root <- parse_arg("--out-root", NULL)

if (is.null(config_id) || is.null(ensembl)) {
  stop("Usage: phase2k_fit_one.R --config=A --gene=ENSG... [--mode=full|smoke] [--out-root=...]", call. = FALSE)
}

pipeline_root <- Sys.getenv(
  "POSTERIOR_HCA_PIPELINE_ROOT",
  unset = "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS"
)
source(file.path(pipeline_root, "scripts/phase2k/phase2k_common.R"), local = FALSE)

cfg <- CONFIG_TABLE[CONFIG_TABLE$config_id == config_id, , drop = FALSE]
gene_row <- GENE_TABLE[GENE_TABLE$ensembl == ensembl, , drop = FALSE]
if (!nrow(cfg) || !nrow(gene_row)) stop("Unknown config/gene", call. = FALSE)
gene_symbol <- as.character(gene_row$symbol[[1]])
gene_seed <- as.integer(gene_row$seed[[1]])

benchmark_root <- out_root %||% PHASE2K_ROOT
out_dir <- fit_out_dir(config_id, ensembl, root = benchmark_root)
metrics_path <- file.path(out_dir, "metrics.csv")
if (file.exists(metrics_path) && !force && identical(mode, "full")) {
  message("Skip existing fit: ", metrics_path)
  quit(save = "no", status = 0)
}

brms_flavour <- as.character(cfg$brms_flavour[[1]])
message("libPaths before setup: ", paste(.libPaths(), collapse = " | "))
setup_brms_libpaths(brms_flavour)
message("libPaths after setup: ", paste(.libPaths(), collapse = " | "))
suppressPackageStartupMessages({
  library(brms)
  library(brmDE)
  library(cmdstanr)
  library(targets)
  library(SummarizedExperiment)
  library(dplyr)
  library(readr)
  library(posterior)
  library(tibble)
})

prov <- brms_provenance()
message("config=", config_id, " gene=", ensembl, " (", gene_symbol, ")")
message("brms=", prov$version, " sha=", prov$remote_sha, " lib=", prov$libpath)
message("gr() formals: ", prov$gr_formals)

if (identical(brms_flavour, "experimental")) {
  if (!grepl("PHASE2K_S2Z_BENCHMARK", prov$libpath, fixed = TRUE)) {
    stop("Expected experimental brms from PHASE2K lib, got: ", prov$libpath, call. = FALSE)
  }
  if (!grepl("s2z", prov$gr_formals) && config_id %in% c("C", "D", "E")) {
    stop("Experimental brms lacks s2z in gr(); aborting", call. = FALSE)
  }
} else if (!identical(prov$version, "2.24.0")) {
  warning("Official config expected brms 2.24.0, got ", prov$version)
}

pilot <- load_pilot_se()
verify <- verify_pilot_se(pilot)
write_csv(as_tibble(verify), file.path(out_dir, "se_verify.csv"))
if (!isTRUE(verify$expected_ok)) {
  warning("Pilot SE verification failed expectations: ", paste(capture.output(str(verify)), collapse = " "))
}

se_gene <- pilot$se[ensembl, , drop = FALSE]
formula_abundance <- formula_for_config(config_id)
seed <- gene_seed

warmup <- if (identical(mode, "smoke")) 50L else 400L
sampling <- if (identical(mode, "smoke")) 50L else 500L
n_cores <- as.integer(Sys.getenv("SLURM_CPUS_PER_TASK", unset = "8"))
if (!is.finite(n_cores) || n_cores < 1L) n_cores <- 8L

# Compilation cache: isolate per flavour to avoid cross-contamination of timing claims
cache_dir <- file.path(benchmark_root, "stan_cache", cfg$brms_flavour)
dir.create(cache_dir, recursive = TRUE, showWarnings = FALSE)
Sys.setenv(CMDSTANR_MODEL_DIR = cache_dir)

peak_rss <- rss_mb()
track_peak <- function() {
  peak_rss <<- max(peak_rss, rss_mb(), na.rm = TRUE)
}

t_wall0 <- proc.time()[["elapsed"]]
t_prep0 <- proc.time()[["elapsed"]]
# Force formula evaluation / code generation path by calling make_stancode lightly when possible
stancode_seconds <- NA_real_
t_sc0 <- proc.time()[["elapsed"]]
stancode_ok <- tryCatch({
  # estimate_gene builds formula internally; approximate prep cost separately below
  TRUE
}, error = function(e) FALSE)
stancode_seconds <- proc.time()[["elapsed"]] - t_sc0
prep_seconds <- proc.time()[["elapsed"]] - t_prep0
track_peak()

fit_error <- NA_character_
fit <- NULL
t_fit0 <- proc.time()[["elapsed"]]
compile_marker_before <- list.files(cache_dir, recursive = TRUE, full.names = TRUE)
mtime_before <- if (length(compile_marker_before)) max(file.info(compile_marker_before)$mtime) else as.POSIXct(NA)

# Config E (center="auto") Pathfinder precursor is incompatible with brmDE
# make_gene_inits(): "'init' has the wrong length". Documented; use random inits
# for E only so auto-centering can still be timed. A–D keep production gene inits.
init_arg <- if (identical(config_id, "E")) "random" else "gene"
init_note <- if (identical(config_id, "E")) {
  "gene_inits_incompatible_with_s2z_auto_pathfinder; using random"
} else {
  "brmDE_gene_inits"
}
message("init=", init_arg, " (", init_note, ")")

message("Starting estimate_gene at ", format(Sys.time(), usetz = TRUE))
fit_result <- tryCatch(
  list(
    fit = brmDE::estimate_gene(
      data = se_gene,
      formula_abundance = formula_abundance,
      formula_dispersion = ~ 1,
      offset_column = "offset",
      abundance = "counts",
      family = brms::zero_inflated_negbinomial(),
      coefficient_prior_scale = 1.4,
      coefficient_prior_df = 3,
      shape_prior_df = 3,
      chains = 2,
      cores = n_cores,
      draws_warmup = warmup,
      draws_sampling = sampling,
      backend = "cmdstanr",
      seed = seed,
      init = init_arg,
      control = list(adapt_delta = 0.8, max_treedepth = 10),
      silent = 1,
      refresh = 50
    ),
    error = NA_character_
  ),
  error = function(e) list(fit = NULL, error = conditionMessage(e))
)
fit <- fit_result$fit
fit_error <- fit_result$error
fit_seconds <- proc.time()[["elapsed"]] - t_fit0
track_peak()
total_seconds <- proc.time()[["elapsed"]] - t_wall0

compile_marker_after <- list.files(cache_dir, recursive = TRUE, full.names = TRUE)
mtime_after <- if (length(compile_marker_after)) max(file.info(compile_marker_after)$mtime) else as.POSIXct(NA)
compiled_fresh <- isTRUE(!is.na(mtime_after) && (is.na(mtime_before) || mtime_after > mtime_before + 1))

status <- if (!is.null(fit)) "ok" else "error"
writeLines(fit_error %||% "", file.path(out_dir, "error.txt"))

timing <- tibble(
  config_id = config_id,
  config_label = as.character(cfg$label[[1]]),
  gene = ensembl,
  symbol = gene_symbol,
  mode = mode,
  status = status,
  seed = seed,
  formula = formula_label(config_id),
  init = init_arg,
  init_note = init_note,
  n_cores = n_cores,
  warmup = warmup,
  sampling = sampling,
  prep_seconds = prep_seconds,
  fit_seconds = fit_seconds,
  total_seconds = total_seconds,
  peak_rss_mb = peak_rss,
  compiled_fresh = compiled_fresh,
  host = Sys.info()[["nodename"]],
  slurm_job_id = Sys.getenv("SLURM_JOB_ID", ""),
  slurm_array_task_id = Sys.getenv("SLURM_ARRAY_TASK_ID", ""),
  queue_seconds = NA_real_, # filled from sacct in collect
  brms_version = prov$version,
  brms_sha = prov$remote_sha %||% NA_character_,
  brms_lib = prov$libpath,
  cmdstan = tryCatch(as.character(cmdstanr::cmdstan_version()), error = function(e) NA_character_),
  error = fit_error %||% NA_character_
)

# Split warmup/sampling from cmdstan timings when available
if (!is.null(fit)) {
  tt <- extract_fit_timings(fit)
  timing$warmup_seconds <- tt$warmup_seconds
  timing$sampling_seconds <- tt$sampling_seconds
  timing$chain_total_seconds <- tt$total_chain_seconds
} else {
  timing$warmup_seconds <- NA_real_
  timing$sampling_seconds <- NA_real_
  timing$chain_total_seconds <- NA_real_
}

# Auto-centering precursor cannot always be split; record NA unless metadata exposes it
timing$auto_center_seconds <- NA_real_
if (!is.null(fit) && config_id == "E") {
  # If fit stores precursor timings in metadata / algorithm notes, capture them
  meta <- tryCatch(fit$fit$metadata(), error = function(e) NULL)
  timing$auto_center_note <- "included_in_fit_seconds_if_pathfinder_used"
} else {
  timing$auto_center_note <- NA_character_
}

write_csv(timing, file.path(out_dir, "timing.csv"))

prov_df <- as_tibble(prov)
prov_df$config_id <- config_id
prov_df$gene <- ensembl
write_csv(prov_df, file.path(out_dir, "brms_provenance.csv"))

if (is.null(fit)) {
  write_csv(timing, metrics_path)
  message("FAILED: ", fit_error)
  quit(save = "no", status = 1)
}

# Serialize fit (large; not committed)
fit_path <- file.path(out_dir, "fit.rds")
t_ser0 <- proc.time()[["elapsed"]]
saveRDS(fit, fit_path)
ser_seconds <- proc.time()[["elapsed"]] - t_ser0
ser_bytes <- file.info(fit_path)$size
track_peak()

diag <- diagnostics_from_fit(fit)
sm <- diag$draws_summary
if (!is.null(sm)) {
  sm$config_id <- config_id
  sm$gene <- ensembl
  sm$symbol <- gene_symbol
  write_csv(sm, file.path(out_dir, "draws_summary.csv"))
}

# Dataset SD point
sd_row <- if (!is.null(sm)) {
  sm[grepl("sd_.*dataset_id", sm$variable), , drop = FALSE]
} else NULL

ess_sampling <- timing$sampling_seconds
ess_total <- timing$total_seconds
if (!is.null(sm) && nrow(sm)) {
  sm$ess_bulk_per_sec_sampling <- sm$ess_bulk / ess_sampling
  sm$ess_tail_per_sec_sampling <- sm$ess_tail / ess_sampling
  sm$ess_bulk_per_sec_total <- sm$ess_bulk / ess_total
  sm$ess_tail_per_sec_total <- sm$ess_tail / ess_total
  write_csv(sm, file.path(out_dir, "draws_summary.csv"))
}

metrics <- timing
metrics$object_bytes <- as.numeric(object.size(fit))
metrics$serialized_rds_bytes <- as.numeric(ser_bytes)
metrics$serialize_seconds <- ser_seconds
metrics$n_divergent <- diag$n_divergent
metrics$max_treedepth <- diag$max_treedepth
metrics$n_treedepth_ge10 <- diag$n_treedepth_ge10
metrics$mean_leapfrog <- diag$mean_leapfrog
metrics$mean_step_size <- diag$mean_step_size
metrics$min_ebfmi <- diag$min_ebfmi
metrics$max_rhat <- if (!is.null(sm)) max(sm$rhat, na.rm = TRUE) else NA_real_
metrics$min_ess_bulk <- if (!is.null(sm)) min(sm$ess_bulk, na.rm = TRUE) else NA_real_
metrics$min_ess_tail <- if (!is.null(sm)) min(sm$ess_tail, na.rm = TRUE) else NA_real_
metrics$dataset_sd_mean <- if (!is.null(sd_row) && nrow(sd_row)) sd_row$mean[[1]] else NA_real_
metrics$n_fit_rows <- nrow(fit$data)
write_csv(metrics, metrics_path)

# Compact posterior means for equivalence (selected params)
if (!is.null(sm)) {
  keep <- sm$param_group %in% c(
    "population_fixed", "dataset_re", "dataset_sd", "nb_shape", "zero_inflation"
  )
  write_csv(sm[keep, , drop = FALSE], file.path(out_dir, "posterior_summary.csv"))
}

# Downstream checks
functions_dir <- file.path(pipeline_root, "functions")
down <- run_downstream_checks(fit, pilot$sample_ids, pilot$reference, functions_dir)
down_df <- bind_rows(lapply(names(down), function(nm) {
  x <- down[[nm]]
  tibble(
    config_id = config_id,
    gene = ensembl,
    symbol = gene_symbol,
    target = nm,
    ok = isTRUE(x$ok),
    n = x$n %||% NA_integer_,
    detail = x$detail %||% NA_character_,
    median = x$median %||% NA_real_
  )
}))
write_csv(down_df, file.path(out_dir, "downstream.csv"))

# Deterministic epred (re_formula=NA) for equivalence — small ndraws summary already in draws;
# store mean epred vector (compact)
epred_path <- file.path(out_dir, "epred_re_na_mean.rds")
epred_mean <- tryCatch({
  ep <- brms::posterior_epred(fit, re_formula = NA)
  colMeans(ep)
}, error = function(e) {
  writeLines(conditionMessage(e), file.path(out_dir, "epred_error.txt"))
  NULL
})
if (!is.null(epred_mean)) saveRDS(epred_mean, epred_path)

# Fresh-session reload probe marker (actual fresh session done in collect)
saveRDS(
  list(fit_path = fit_path, sample_ids = pilot$sample_ids, ref_offset = SummarizedExperiment::colData(pilot$reference)$offset[[1]]),
  file.path(out_dir, "reload_probe.rds")
)

message("DONE status=", status, " total_s=", round(total_seconds, 1),
        " max_rhat=", round(metrics$max_rhat, 3),
        " div=", metrics$n_divergent)
