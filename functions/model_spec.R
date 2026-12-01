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
# Prior configuration (PROPOSED — requires human approval before runtime)
# ---------------------------------------------------------------------------
# Legacy used student_t(3, 0, 5) on b; brmDE default is 0.7 (~1 log2FC).
# With tissue-specific FIXED effects (no hierarchical pooling), moderate
# regularisation of coefficients is important. We propose 1.4 (~2 log2FC)
# as a compromise between legacy breadth and brmDE's DE-scale default.
#
# Intercept location is set dynamically by brmDE from
# log(mean(counts/exp(offset))) when prior = NULL.
# For custom priors below we still prefer prior = NULL so brmDE injects
# dynamic intercept + shape scale stanvars, OR we build an explicit set.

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
    # status labels for the review report
    status = list(
      intercept = "brmDE default (dynamic location) — PROPOSED retain",
      b = paste0(
        "PROPOSED student_t(", coefficient_prior_df, ", 0, ",
        coefficient_prior_scale, ") — between legacy scale=5 and brmDE 0.7"
      ),
      sd_dataset = paste0(
        "PROPOSED explicit student_t(", sd_prior_df, ", 0, ",
        sd_prior_scale, ") lb=0 (matches brms default; made explicit)"
      ),
      shape_intercept = "brmDE default student_t on log(shape) — PROPOSED retain",
      zi = paste0(
        "PROPOSED beta(", zi_prior_a, ", ", zi_prior_b,
        ") — brms default; legacy left zi flat/unspecified in active prior"
      )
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

mcmc_settings <- function(profile = c("pilot", "production", "legacy_like")) {
  profile <- match.arg(profile)
  switch(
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
      notes = "Pilot: legacy-like draw count; for single-gene / small pilots only"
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
      notes = "PROPOSED production: more post-warmup draws; adapt_delta raised for FE model"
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
      notes = "Match legacy iteration counts"
    )
  )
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
  if (isTRUE(use_dispersion_prior)) {
    rd <- SummarizedExperiment::rowData(se_one_gene)
    if ("dispersion_prior_log_mean" %in% colnames(rd) &&
        "dispersion_prior_log_sd" %in% colnames(rd)) {
      disp_mean <- "dispersion_prior_log_mean"
      disp_sd <- "dispersion_prior_log_sd"
    } else {
      warning(
        "use_dispersion_prior=TRUE but rowData lacks dispersion prior columns; proceeding without.",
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
    sanitize_names = TRUE,
    feature = feature,
    chains = mcmc$chains,
    draws_warmup = mcmc$draws_warmup,
    draws_sampling = mcmc$draws_sampling,
    sample_prior = mcmc$sample_prior,
    backend = mcmc$backend,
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

  # Use brmDE defaults (dynamic intercept) unless explicitly disabled
  if (!isTRUE(prior_cfg$use_brmde_defaults)) {
    args$prior <- build_explicit_priors(prior_cfg)
  }

  do.call(brmDE::estimate_gene, args)
}
