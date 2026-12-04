# Shared helpers for Phase 2K S2Z brms benchmark.
# Sourced by fit / smoke / collect scripts. Not a package.

`%||%` <- function(a, b) if (!is.null(a) && length(a) > 0 && !identical(a, "") && !(length(a) == 1 && is.na(a))) a else b

PHASE2K_ROOT <- Sys.getenv(
  "PHASE2K_ROOT",
  unset = "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/PHASE2K_S2Z_BENCHMARK"
)
PHASE2I_STORE <- Sys.getenv(
  "PHASE2I_STORE",
  unset = "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/NEW_CELL_TYPE_V2A_PILOT_2I/V2A_PILOT_2I_plasma/_targets"
)
PIPELINE_ROOT <- Sys.getenv(
  "POSTERIOR_HCA_PIPELINE_ROOT",
  unset = "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS"
)
PROD_LIBS <- Sys.getenv(
  "R_LIBS_USER",
  unset = "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/RLibs_R46_brmDE"
)
S2Z_LIB <- file.path(PHASE2K_ROOT, "lib")

GENE_TABLE <- data.frame(
  symbol = c("TNFRSF17", "PRDM1", "XBP1", "SDC1", "MZB1"),
  ensembl = c(
    "ENSG00000048462", "ENSG00000057657", "ENSG00000100219",
    "ENSG00000115884", "ENSG00000170476"
  ),
  seed = c(48462L, 57657L, 100219L, 115884L, 170476L),
  stringsAsFactors = FALSE
)

CONFIG_TABLE <- data.frame(
  config_id = c("A", "B", "C", "D", "E"),
  label = c(
    "official_conventional",
    "experimental_conventional",
    "s2z_center_true",
    "s2z_center_false",
    "s2z_center_auto"
  ),
  brms_flavour = c("official", "experimental", "experimental", "experimental", "experimental"),
  stringsAsFactors = FALSE
)

formula_for_config <- function(config_id) {
  re_term <- switch(
    config_id,
    A = "(1 | dataset_id_altered)",
    B = "(1 | dataset_id_altered)",
    C = "(1 | gr(dataset_id_altered, s2z = TRUE, center = TRUE))",
    D = "(1 | gr(dataset_id_altered, s2z = TRUE, center = FALSE))",
    E = "(1 | gr(dataset_id_altered, s2z = TRUE, center = \"auto\"))",
    stop("Unknown config_id: ", config_id, call. = FALSE)
  )
  stats::as.formula(paste(
    "~ 1 + assay_groups_altered +", re_term, "+",
    "tissue_groups + age_decade:tissue_groups + sex:tissue_groups +",
    "age_decade:sex:tissue_groups + ethnicity_groups:tissue_groups"
  ))
}

formula_label <- function(config_id) {
  switch(
    config_id,
    A = "(1 | dataset_id_altered) [official brms]",
    B = "(1 | dataset_id_altered) [experimental brms]",
    C = "(1 | gr(dataset_id_altered, s2z=TRUE, center=TRUE))",
    D = "(1 | gr(dataset_id_altered, s2z=TRUE, center=FALSE))",
    E = "(1 | gr(dataset_id_altered, s2z=TRUE, center=\"auto\"))",
    config_id
  )
}

setup_brms_libpaths <- function(flavour = c("official", "experimental")) {
  flavour <- match.arg(flavour)
  # Drop any previously attached brms so the correct lib is loaded
  if ("brms" %in% loadedNamespaces()) {
    try(unloadNamespace("brms"), silent = TRUE)
  }
  # Keep production + conda libs; strip prior Phase 2K lib entries
  base_libs <- unique(c(
    PROD_LIBS,
    .libPaths()[!grepl("PHASE2K_S2Z_BENCHMARK", .libPaths(), fixed = TRUE)]
  ))
  if (identical(flavour, "experimental")) {
    if (!dir.exists(S2Z_LIB)) {
      stop("Experimental brms library missing: ", S2Z_LIB, call. = FALSE)
    }
    .libPaths(c(normalizePath(S2Z_LIB), base_libs))
  } else {
    .libPaths(base_libs)
  }
  invisible(.libPaths())
}

brms_provenance <- function() {
  desc <- utils::packageDescription("brms")
  list(
    package = "brms",
    version = as.character(utils::packageVersion("brms")),
    libpath = dirname(system.file(package = "brms")),
    remote_sha = desc$RemoteSha %||% NA_character_,
    remote_repo = if (!is.null(desc$RemoteUsername)) {
      paste0(desc$RemoteUsername, "/", desc$RemoteRepo)
    } else {
      NA_character_
    },
    remote_ref = desc$RemoteRef %||% NA_character_,
    gr_formals = paste(names(formals(brms::gr)), collapse = ", ")
  )
}

fit_out_dir <- function(config_id, ensembl, root = PHASE2K_ROOT) {
  cfg <- CONFIG_TABLE[CONFIG_TABLE$config_id == config_id, , drop = FALSE]
  d <- file.path(root, "fits", paste0(config_id, "_", cfg$label), ensembl)
  dir.create(d, recursive = TRUE, showWarnings = FALSE)
  d
}

load_pilot_se <- function(store = PHASE2I_STORE) {
  se <- targets::tar_read(pseudobulk_sample, store = store)
  ids <- targets::tar_read(pseudobulk_sample_id, store = store)
  ref <- targets::tar_read(reference_scale, store = store)
  list(se = se, sample_ids = ids, reference = ref, store = store)
}

verify_pilot_se <- function(pilot) {
  se <- pilot$se
  cd <- as.data.frame(SummarizedExperiment::colData(se))
  checks <- list(
    n_samples = ncol(se),
    n_genes = nrow(se),
    n_datasets = length(unique(cd$dataset_id_altered)),
    n_tissues = length(unique(cd$tissue_groups)),
    ids_match = identical(as.character(pilot$sample_ids), colnames(se)),
    has_offset = "offset" %in% names(cd),
    has_effective_library_size = "effective_library_size" %in% names(cd),
    genes_present = all(GENE_TABLE$ensembl %in% rownames(se))
  )
  checks$expected_ok <- isTRUE(
    checks$n_samples == 3171L &&
      checks$n_datasets == 72L &&
      checks$n_tissues == 27L &&
      checks$ids_match &&
      checks$has_offset &&
      checks$genes_present
  )
  checks
}

rss_mb <- function() {
  # Linux VmRSS in MB
  status <- tryCatch(readLines("/proc/self/status"), error = function(e) character())
  hit <- grep("^VmRSS:", status, value = TRUE)
  if (!length(hit)) return(NA_real_)
  kb <- as.numeric(sub(".*?([0-9]+).*", "\\1", hit[[1]]))
  kb / 1024
}

extract_fit_timings <- function(fit) {
  # cmdstanr / brms timing structure varies; be defensive
  out <- list(
    warmup_seconds = NA_real_,
    sampling_seconds = NA_real_,
    total_chain_seconds = NA_real_
  )
  tinfo <- tryCatch(fit$fit$time(), error = function(e) NULL)
  if (is.null(tinfo) && requireNamespace("rstan", quietly = TRUE)) {
    tinfo <- tryCatch(rstan::get_elapsed_time(fit$fit), error = function(e) NULL)
  }
  if (is.data.frame(tinfo) || is.matrix(tinfo)) {
    cn <- tolower(colnames(tinfo))
    if ("warmup" %in% cn) out$warmup_seconds <- mean(as.numeric(tinfo[, which(cn == "warmup")]))
    if ("sample" %in% cn) out$sampling_seconds <- mean(as.numeric(tinfo[, which(cn == "sample")]))
    if ("total" %in% cn) {
      out$total_chain_seconds <- mean(as.numeric(tinfo[, which(cn == "total")]))
    } else if (!is.na(out$warmup_seconds) && !is.na(out$sampling_seconds)) {
      out$total_chain_seconds <- out$warmup_seconds + out$sampling_seconds
    }
  } else if (is.list(tinfo) && !is.null(tinfo$total)) {
    tot <- tinfo$total
    if (is.data.frame(tot) || is.matrix(tot)) {
      cn <- tolower(colnames(tot))
      if ("warmup" %in% cn) out$warmup_seconds <- mean(as.numeric(tot[, which(cn == "warmup")]))
      if ("sampling" %in% cn || "sample" %in% cn) {
        j <- which(cn %in% c("sampling", "sample"))[1]
        out$sampling_seconds <- mean(as.numeric(tot[, j]))
      }
    }
  }
  out
}

param_groups <- function(variable_names) {
  v <- as.character(variable_names)
  dplyr::case_when(
    grepl("^b_", v) & !grepl("zi_", v) ~ "population_fixed",
    grepl("^r_dataset_id_altered(\\[|__)", v) | grepl("^r_.*dataset_id", v) ~ "dataset_re",
    grepl("^sd_dataset_id_altered(__|\\[)|sd_.*dataset_id", v) ~ "dataset_sd",
    grepl("^shape$|^Intercep.*shape|b_shape", v) | v == "shape" ~ "nb_shape",
    grepl("^zi_|^b_zi", v) ~ "zero_inflation",
    TRUE ~ "other"
  )
}

safe_summary_draws <- function(fit) {
  dr <- tryCatch(posterior::as_draws_df(fit), error = function(e) NULL)
  if (is.null(dr)) return(NULL)
  vars <- setdiff(names(dr), c(".chain", ".iteration", ".draw"))
  # Prefer reconstructed conventional names; drop internal S2Z latents if present
  drop <- grepl("^(z_|zsd_|mean_|s2z_|L_)", vars) & !grepl("^zi_", vars)
  # Keep sd_, r_, b_, shape, Intercept-related
  keep <- grepl("^(b_|r_|sd_|shape|Intercept|zi_)", vars) | grepl("dataset_id", vars)
  vars <- vars[keep | !drop]
  vars <- unique(vars)
  sm <- posterior::summarise_draws(dr[, c(vars, ".chain", ".iteration", ".draw")])
  sm$param_group <- param_groups(sm$variable)
  sm
}

diagnostics_from_fit <- function(fit) {
  np <- tryCatch(brms::nuts_params(fit), error = function(e) NULL)
  n_div <- if (!is.null(np)) {
    sum(np$Parameter == "divergent__" & np$Value > 0, na.rm = TRUE)
  } else NA_integer_
  max_td <- if (!is.null(np)) {
    max(np$Value[np$Parameter == "treedepth__"], na.rm = TRUE)
  } else NA_real_
  n_td_sat <- if (!is.null(np)) {
    sum(np$Parameter == "treedepth__" & np$Value >= 10, na.rm = TRUE)
  } else NA_integer_
  mean_leapfrog <- if (!is.null(np)) {
    mean(np$Value[np$Parameter == "n_leapfrog__"], na.rm = TRUE)
  } else NA_real_
  step_size <- if (!is.null(np)) {
    mean(np$Value[np$Parameter == "stepsize__"], na.rm = TRUE)
  } else NA_real_
  ebfmi <- tryCatch({
    energy <- np[np$Parameter == "energy__", ]
    if (is.null(np) || !nrow(energy)) return(NA_real_)
    vals <- tapply(energy$Value, energy$Chain, function(e) {
      if (length(e) < 3) return(NA_real_)
      sum(diff(e)^2) / sum((e - mean(e))^2) * (length(e) / (length(e) - 1))
    })
    min(as.numeric(vals), na.rm = TRUE)
  }, error = function(e) NA_real_)

  sm <- safe_summary_draws(fit)
  list(
    n_divergent = as.integer(n_div),
    max_treedepth = as.numeric(max_td),
    n_treedepth_ge10 = as.integer(n_td_sat),
    mean_leapfrog = as.numeric(mean_leapfrog),
    mean_step_size = as.numeric(step_size),
    min_ebfmi = as.numeric(ebfmi),
    draws_summary = sm
  )
}

run_downstream_checks <- function(fit, sample_ids, reference, functions_dir) {
  source(file.path(functions_dir, "fit_to_age_monotonic_changes.R"), local = TRUE)
  source(file.path(functions_dir, "fit_to_sex_differ_at_decades.R"), local = TRUE)
  source(file.path(functions_dir, "contrast_utils.R"), local = TRUE)

  ref_off <- SummarizedExperiment::colData(reference)$offset[[1]]
  results <- list()

  results$hypothesis_age <- tryCatch({
    h <- fit_to_age_monotonic_changes(fit)
    list(ok = TRUE, n = NROW(h), detail = "ok")
  }, error = function(e) list(ok = FALSE, n = NA_integer_, detail = conditionMessage(e)))

  results$hypothesis_tissue <- tryCatch({
    h <- hypothesis_tissue_fixed_effects(fit)
    list(ok = TRUE, n = NROW(h), detail = "ok")
  }, error = function(e) list(ok = FALSE, n = NA_integer_, detail = conditionMessage(e)))

  results$hypothesis_sex <- tryCatch({
    h <- fit_to_sex_differ_at_decades(fit)
    list(ok = TRUE, n = NROW(h), detail = "ok")
  }, error = function(e) list(ok = FALSE, n = NA_integer_, detail = conditionMessage(e)))

  nullify <- intersect(
    c("assay_groups_altered", "ethnicity_groups", "age_decade", "sex", "disease_groups_altered"),
    names(fit$data)
  )

  results$adjust_tissue <- tryCatch({
    df <- brmDE::adjust_gene(
      fit, nullify = nullify, re_formula = NA,
      offset_column = "offset", offset_reference = ref_off, robust = TRUE
    )
    df <- dplyr::select(df, adjusted___Estimate)
    ok_dim <- nrow(df) == length(sample_ids)
    if (ok_dim) df$sample_id <- sample_ids
    list(
      ok = ok_dim, n = nrow(df),
      detail = if (ok_dim) "ok" else paste0("nrow=", nrow(df), " n_ids=", length(sample_ids)),
      median = stats::median(df$adjusted___Estimate, na.rm = TRUE)
    )
  }, error = function(e) list(ok = FALSE, n = NA_integer_, detail = conditionMessage(e), median = NA_real_))

  results$adjust_age <- tryCatch({
    df <- brmDE::adjust_gene(
      fit,
      nullify = intersect(c("assay_groups_altered", "ethnicity_groups", "disease_groups_altered"), names(fit$data)),
      re_formula = NA,
      offset_column = "offset", offset_reference = ref_off, robust = TRUE
    )
    df <- dplyr::select(df, adjusted___Estimate)
    ok_dim <- nrow(df) == length(sample_ids)
    if (ok_dim) df$sample_id <- sample_ids
    list(
      ok = ok_dim, n = nrow(df),
      detail = if (ok_dim) "ok" else paste0("nrow=", nrow(df), " n_ids=", length(sample_ids)),
      median = stats::median(df$adjusted___Estimate, na.rm = TRUE)
    )
  }, error = function(e) list(ok = FALSE, n = NA_integer_, detail = conditionMessage(e), median = NA_real_))

  # Prediction APIs
  results$posterior_linpred <- tryCatch({
    p <- brms::posterior_linpred(fit, ndraws = 10, re_formula = NULL)
    list(ok = TRUE, detail = paste0("dim=", paste(dim(p), collapse = "x")))
  }, error = function(e) list(ok = FALSE, detail = conditionMessage(e)))

  results$posterior_epred <- tryCatch({
    p <- brms::posterior_epred(fit, ndraws = 10, re_formula = NULL)
    list(ok = TRUE, detail = paste0("dim=", paste(dim(p), collapse = "x")))
  }, error = function(e) list(ok = FALSE, detail = conditionMessage(e)))

  results$fitted_re_na <- tryCatch({
    p <- fitted(fit, ndraws = 10, re_formula = NA, scale = "response")
    list(ok = TRUE, detail = paste0("nrow=", NROW(p)))
  }, error = function(e) list(ok = FALSE, detail = conditionMessage(e)))

  results$residuals <- tryCatch({
    r <- residuals(fit, summary = TRUE)
    list(ok = TRUE, detail = paste0("nrow=", NROW(r)))
  }, error = function(e) list(ok = FALSE, detail = conditionMessage(e)))

  results
}
