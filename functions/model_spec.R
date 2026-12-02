# Explicit statistical specification for Phase 2A (brmDE integration).
# Keep formulas, priors and MCMC settings visible for human review.

`%||%` <- function(a, b) if (!is.null(a)) a else b

# ---------------------------------------------------------------------------
# Approved abundance / dispersion formulas (group discussion)
# ---------------------------------------------------------------------------
# NOTE: abundance formula is ONE-SIDED. brmDE::estimate_gene() appends
# offset(<offset_column>) automatically — do NOT include offset() here.

formula_abundance_onesided <- ~ 1 +
  assay_groups_altered +
  (1 | dataset_id_altered) +
  tissue_groups +
  age_decade:tissue_groups +
  sex:tissue_groups +
  age_decade:sex:tissue_groups +
  ethnicity_groups:tissue_groups

formula_dispersion_onesided <- ~ 1

# Fixed-effect analogue for edgeR dispersion estimation (no '|').
# Dataset random intercept is approximated as a fixed effect here — this is
# NOT statistically equivalent to (1 | dataset); marked for review.
formula_dispersion_design <- ~ 1 +
  assay_groups_altered +
  dataset_id_altered +
  tissue_groups +
  age_decade:tissue_groups +
  sex:tissue_groups +
  age_decade:sex:tissue_groups +
  ethnicity_groups:tissue_groups

# ---------------------------------------------------------------------------
# Prior configuration (ACTIVE path documented — requires approval)
# ---------------------------------------------------------------------------
# ACTIVE DEFAULT (`use_brmde_defaults = TRUE`, prior = NULL):
#   brmDE::default_gene_priors() builds:
#   - Intercept: student_t(3, location, 1.5) with location =
#       log(mean(counts / exp(offset))) via stanvar (dynamic per gene)
#   - class b: student_t(coefficient_prior_df, 0, coefficient_prior_scale)
#       scale is the Stan Student-t *scale* parameter (not SD).
#       For df=3, SD = scale * sqrt(3/1) = scale * sqrt(3).
#   - shape Intercept: student_t(shape_prior_df, 0, scale) with scale chosen
#       so the Student-t SD equals dispersion_prior_log_sd (or 1 if NULL)
#   - Dataset sd / zi: whatever brms supplies when not overridden by the
#       custom prior object (NOT set by build_explicit_priors in the active path)
#
# INACTIVE unless use_brmde_defaults = FALSE:
#   build_explicit_priors() — placeholder intercept location, explicit sd/zi.
#
# Pilot coefficient scale 1.4 (~2 log2FC) is reviewable, not production-final.
# Planned sensitivity (Phase 2C+): 0.7, 1.4, 5 — do not run here.

default_model_priors <- function(
    coefficient_prior_scale = 1.4,
    coefficient_prior_df = 3,
    shape_prior_df = 3,
    shape_prior_scale = 1,
    sd_prior_df = 3,
    sd_prior_scale = 2.5,
    zi_prior_a = 1,
    zi_prior_b = 1,
    use_brmde_defaults = TRUE
) {
  list(
    use_brmde_defaults = isTRUE(use_brmde_defaults),
    coefficient_prior_scale = coefficient_prior_scale,
    coefficient_prior_df = coefficient_prior_df,
    shape_prior_df = shape_prior_df,
    shape_prior_scale = shape_prior_scale,
    sd_prior_df = sd_prior_df,
    sd_prior_scale = sd_prior_scale,
    zi_prior_a = zi_prior_a,
    zi_prior_b = zi_prior_b,
    status = list(
      path = if (isTRUE(use_brmde_defaults)) {
        "ACTIVE: brmDE default_gene_priors (prior=NULL)"
      } else {
        "ACTIVE: build_explicit_priors (overrides brmDE defaults)"
      },
      intercept = "brmDE dynamic student_t(3, log(mean(y/e^o)), 1.5) when prior=NULL",
      b = paste0(
        "ACTIVE student_t(", coefficient_prior_df, ", 0, scale=",
        coefficient_prior_scale, ") via coefficient_prior_scale argument"
      ),
      sd_dataset = if (isTRUE(use_brmde_defaults)) {
        "brms default for class sd (not overridden in active path)"
      } else {
        paste0("explicit student_t(", sd_prior_df, ", 0, ", sd_prior_scale, ") lb=0")
      },
      shape_intercept = "brmDE student_t on log(shape); scale from dispersion_prior_log_sd or 1",
      zi = if (isTRUE(use_brmde_defaults)) {
        "brms default for class zi (not overridden in active path)"
      } else {
        paste0("explicit beta(", zi_prior_a, ", ", zi_prior_b, ")")
      },
      inactive_custom = "build_explicit_priors() unused while use_brmde_defaults=TRUE"
    )
  )
}

# Explicit prior set used when use_brmde_defaults = FALSE.
# WARNING: replaces ALL brmDE defaults; intercept location is a placeholder
# and should be overridden gene-wise if this path is enabled.
build_explicit_priors <- function(cfg = default_model_priors(use_brmde_defaults = FALSE),
                                  intercept_location = 0) {
  c(
    brms::prior_string(
      paste0("student_t(3, ", intercept_location, ", 1.5)"),
      class = "Intercept"
    ),
    brms::prior(
      student_t(cfg$coefficient_prior_df, 0, cfg$coefficient_prior_scale),
      class = "b"
    ),
    brms::prior(
      student_t(cfg$shape_prior_df, 0, cfg$shape_prior_scale),
      class = "Intercept",
      dpar = "shape"
    ),
    brms::prior(
      student_t(cfg$sd_prior_df, 0, cfg$sd_prior_scale),
      class = "sd",
      lb = 0
    ),
    brms::prior(
      beta(cfg$zi_prior_a, cfg$zi_prior_b),
      class = "zi",
      lb = 0,
      ub = 1
    )
  )
}

# ---------------------------------------------------------------------------
# MCMC settings (PROPOSED — pilot vs production)
# ---------------------------------------------------------------------------
# Legacy: chains=2, warmup=400, iter=600 → 200 post-warmup / chain.
# brmDE default: warmup=300, sampling=500 → 500 post-warmup / chain.
# New fixed-effect model may need more sampling; pilot starts closer to legacy
# walltime, production proposal uses brmDE-like draws.

# fitting_cores must be >= chains. brmDE sets within-chain threads =
# floor(cores / chains). Keep fitting_cores <= Slurm cpus_per_task.
mcmc_settings <- function(
    profile = c("pilot", "production", "legacy_like"),
    fitting_cores = NULL
) {
  profile <- match.arg(profile)
  base <- switch(
    profile,
    pilot = list(
      chains = 2L,
      draws_warmup = 400L,
      draws_sampling = 200L,
      adapt_delta = 0.8,
      max_treedepth = 10L,
      sample_prior = "no",
      backend = "cmdstanr",
      refresh = 10L,
      fitting_cores = 2L,
      notes = "Pilot: cores=chains=2 (no within-chain threading)"
    ),
    production = list(
      chains = 2L,
      draws_warmup = 400L,
      draws_sampling = 500L,
      adapt_delta = 0.9,
      max_treedepth = 12L,
      sample_prior = "no",
      backend = "cmdstanr",
      refresh = 25L,
      fitting_cores = 2L,
      notes = "PROPOSED production draws; default cores=2 — raise only with matching Slurm CPUs"
    ),
    legacy_like = list(
      chains = 2L,
      draws_warmup = 400L,
      draws_sampling = 200L,
      adapt_delta = 0.8,
      max_treedepth = 10L,
      sample_prior = "no",
      backend = "cmdstanr",
      refresh = 10L,
      fitting_cores = 2L,
      notes = "Match legacy iteration counts"
    )
  )
  if (!is.null(fitting_cores)) {
    base$fitting_cores <- as.integer(fitting_cores)
  }
  if (base$fitting_cores < base$chains) {
    stop(
      "fitting_cores (", base$fitting_cores, ") < chains (", base$chains,
      "); would oversubscribe chain parallelism.",
      call. = FALSE
    )
  }
  base$threads_per_chain <- floor(base$fitting_cores / base$chains)
  base
}

# ---------------------------------------------------------------------------
# Offset convention
# ---------------------------------------------------------------------------
# tidybulk::scale_abundance TMMwsp:
#   multiplier_i = (lib_ref * nf_ref) / (lib_i * nf_i)
#                = effective_library_size_ref / effective_library_size_i
# Primary (legacy) offset:
#   offset_i = log(1 / multiplier_i)
#            = log(effective_library_size_i) - log(effective_library_size_ref)
# Differs from brmDE-recommended log(effective_library_size) by a GLOBAL
# constant (reference effective library size). Intercept absorbs the constant;
# contrasts are unchanged. Response-scale predictions differ by the constant.
#
# PROPOSED: keep legacy offset in production until group approves switch.

add_library_offsets <- function(se, convention = c("legacy_reciprocal_multiplier", "log_effective_library_size")) {
  convention <- match.arg(convention)
  stopifnot("multiplier" %in% colnames(SummarizedExperiment::colData(se)))
  cd <- SummarizedExperiment::colData(se)
  # Always store both for diagnostics / sensitivity
  # effective_library_size_i ∝ 1/multiplier_i; absolute scale needs ref*nf_ref.
  # Without storing lib_ref*nf_ref explicitly we keep reciprocal form as primary.
  if (convention == "legacy_reciprocal_multiplier") {
    se <- tidySummarizedExperiment::mutate(se, offset = log(1 / multiplier))
  } else {
    # Requires tidybulk column if available; else reconstruct up to constant
    if ("effective_library_size" %in% colnames(cd)) {
      se <- tidySummarizedExperiment::mutate(se, offset = log(effective_library_size))
    } else {
      warning(
        "effective_library_size not in colData; using -log(multiplier) ",
        "(= log(eff_lib) - log(eff_lib_ref))",
        call. = FALSE
      )
      se <- tidySummarizedExperiment::mutate(se, offset = -log(multiplier))
    }
  }
  se
}

# Collapse tidybulk "___altered" names to single underscores so dispersion
# estimation and abundance formulas share one naming convention.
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

#' Validate optional empirical dispersion prior columns before estimate_gene.
#' Returns list(ok, mean_col, sd_col, message). Never claims success on failure.
validate_dispersion_prior_rowdata <- function(se_one_gene) {
  rd <- as.data.frame(SummarizedExperiment::rowData(se_one_gene))
  need <- c("dispersion_prior_log_mean", "dispersion_prior_log_sd")
  if (!all(need %in% colnames(rd))) {
    return(list(
      ok = FALSE, mean_col = NULL, sd_col = NULL,
      message = paste("Missing rowData columns:", paste(setdiff(need, colnames(rd)), collapse = ", "))
    ))
  }
  mu <- as.numeric(rd[["dispersion_prior_log_mean"]][[1]])
  sdv <- as.numeric(rd[["dispersion_prior_log_sd"]][[1]])
  if (!is.finite(mu) || mu <= 0) {
    return(list(
      ok = FALSE, mean_col = NULL, sd_col = NULL,
      message = paste0("dispersion_prior_log_mean not finite/positive: ", mu)
    ))
  }
  if (!is.finite(sdv) || sdv <= 0) {
    return(list(
      ok = FALSE, mean_col = NULL, sd_col = NULL,
      message = paste0("dispersion_prior_log_sd not finite/positive: ", sdv)
    ))
  }
  list(
    ok = TRUE,
    mean_col = "dispersion_prior_log_mean",
    sd_col = "dispersion_prior_log_sd",
    message = "dispersion prior columns validated"
  )
}

# ---------------------------------------------------------------------------
# Fit one gene via brmDE
# ---------------------------------------------------------------------------
fit_gene_brmde <- function(
    se_one_gene,
    prior_cfg = default_model_priors(),
    mcmc = mcmc_settings("pilot"),
    use_dispersion_prior = FALSE,
    seed = NULL
) {
  feature <- rownames(se_one_gene)[[1]]
  disp_mean <- NULL
  disp_sd <- NULL
  dispersion_prior_status <- "disabled"
  if (isTRUE(use_dispersion_prior)) {
    chk <- validate_dispersion_prior_rowdata(se_one_gene)
    if (isTRUE(chk$ok)) {
      disp_mean <- chk$mean_col
      disp_sd <- chk$sd_col
      dispersion_prior_status <- "enabled_validated"
    } else {
      dispersion_prior_status <- paste0("requested_but_unavailable: ", chk$message)
      warning(
        "use_dispersion_prior=TRUE but prior unavailable for ", feature, ": ",
        chk$message, " — fitting WITHOUT empirical dispersion prior.",
        call. = FALSE
      )
    }
  }

  args <- list(
    data = se_one_gene,
    formula_abundance = formula_abundance_onesided,
    formula_dispersion = formula_dispersion_onesided,
    offset_column = "offset",
    abundance = "counts",
    family = brms::zero_inflated_negbinomial(),
    # Names already sanitised upstream; keep TRUE as a safety net
    sanitize_names = TRUE,
    feature = feature,
    chains = mcmc$chains,
    draws_warmup = mcmc$draws_warmup,
    draws_sampling = mcmc$draws_sampling,
    sample_prior = mcmc$sample_prior,
    backend = mcmc$backend,
    cores = mcmc$fitting_cores %||% mcmc$chains,
    dispersion_prior_log_mean = disp_mean,
    dispersion_prior_log_sd = disp_sd,
    coefficient_prior_scale = prior_cfg$coefficient_prior_scale,
    coefficient_prior_df = prior_cfg$coefficient_prior_df,
    shape_prior_df = prior_cfg$shape_prior_df,
    control = list(
      adapt_delta = mcmc$adapt_delta,
      max_treedepth = mcmc$max_treedepth
    ),
    refresh = mcmc$refresh
  )
  if (!is.null(seed)) args$seed <- seed

  if (!isTRUE(prior_cfg$use_brmde_defaults)) {
    args$prior <- build_explicit_priors(prior_cfg)
  }

  fit <- do.call(brmDE::estimate_gene, args)
  attr(fit, "dispersion_prior_status") <- dispersion_prior_status
  attr(fit, "fitting_cores") <- args$cores
  fit
}
