#' Project-specific expression adjustment and tissue contrasts (Phase 2B/2D).
#'
#' Under the fixed-effect tissue model there is no tissue random effect.
#'
#' ## Estimand A — Tissue / demographic structure preserved (`adjust_tissue`,
#' `adjust_age_effect`)
#' Uses `brmDE::adjust_gene()`: response-scale residual + fitted construction
#' where selected covariates are set to `NA` in newdata (brmDE nullify) and
#' random effects are dropped (`re_formula = NA`). Offset is set to
#' `offset_reference`.
#'
#' **Phase 2D absolute offset:** model fits use `offset = log(effective_library_size)`.
#' For response-scale adjusted expression that preserves the historical
#' reference-library scale, pass `offset_reference = log(effective_library_size)`
#' of the campaign reference sample (see `reference_scale` target). Do **not**
#' use `0` unless an effective library size of 1 is intended.
#' Linpred contrasts may still use a common offset of 0 (shared term cancels).
#'
#' **Nullify semantics:** brmDE sets columns to `NA`. With treatment contrasts,
#' that is **not** identical to fixing the covariate at its reference level;
#' it asks brms to omit that predictor contribution in the fitted component.
#' Reviewers must treat this as the brmDE-defined operation, not as
#' "set to reference".
#'
#' ### `adjust_tissue` (Estimand A, tissue baseline)
#' Nullify assay, ethnicity, age, sex (and disease if present); drop dataset RE.
#'
#' ### `adjust_age_effect` (Estimand A, age/sex structure retained)
#' Nullify assay and ethnicity only; **retain** tissue + age/sex interactions.
#' This is **not** equivalent to the legacy global-age adjusted matrix.
#' Downstream target name remains `adjust_age` for graph compatibility.
#'
#' ## Estimand B — Within-tissue age-associated contrast (candidate helper)
#' `age_associated_contrast()` returns, per sample,
#'   η(tissue, observed_age, sex, ethnicity) − η(tissue, reference_age, sex, ethnicity)
#' on the linpred scale (dataset RE excluded). This is an age **contrast**,
#' not a residual-based adjusted count matrix.
#'
#' Do not silently replace the `adjust_age` target with Estimand B.

adjust_tissue <- function(fit, sample_ids = NULL, offset_reference = 0, robust = TRUE) {
  nullify <- intersect(
    c(
      "assay_groups_altered", "ethnicity_groups",
      "age_decade", "sex", "disease_groups_altered"
    ),
    names(fit$data)
  )
  out <- brmDE::adjust_gene(
    fit,
    nullify = nullify,
    re_formula = NA,
    offset_column = "offset",
    offset_reference = offset_reference,
    robust = robust,
    sample_id = sample_ids
  )
  dplyr::select(out, dplyr::starts_with("adjusted___"), dplyr::any_of("sample_id"))
}

#' Estimand A (age/sex retained). Used by the existing `adjust_age` target.
adjust_age_effect <- function(fit, sample_ids = NULL, offset_reference = 0, robust = TRUE) {
  nullify <- intersect(
    c("assay_groups_altered", "ethnicity_groups", "disease_groups_altered"),
    names(fit$data)
  )
  out <- brmDE::adjust_gene(
    fit,
    nullify = nullify,
    re_formula = NA,
    offset_column = "offset",
    offset_reference = offset_reference,
    robust = robust,
    sample_id = sample_ids
  )
  dplyr::select(out, dplyr::starts_with("adjusted___"), dplyr::any_of("sample_id"))
}

#' Estimand B (candidate): within-tissue age linpred contrast vs reference age.
#'
#' Not wired into the `adjust_age` target until scientific approval.
age_associated_contrast <- function(
    fit,
    reference_age = "5",
    sample_ids = NULL,
    robust = TRUE
) {
  dat <- fit$data
  stopifnot(all(c("tissue_groups", "age_decade") %in% names(dat)))
  assay_col <- assay_column_name(dat)

  # Use the SAME offset for observed and reference profiles so Δ isolates age.
  nd_obs <- dat
  nd_ref <- dat
  nd_ref$age_decade <- reference_age
  if ("offset" %in% names(dat)) {
    nd_obs$offset <- 0
    nd_ref$offset <- 0
  }
  for (nm in c("dataset_id_altered", "dataset_id")) {
    if (nm %in% names(nd_obs)) {
      nd_obs[[nm]] <- NA
      nd_ref[[nm]] <- NA
    }
  }
  draws_obs <- brms::posterior_linpred(
    fit, newdata = nd_obs, re_formula = NA, allow_new_levels = TRUE
  )
  draws_ref <- brms::posterior_linpred(
    fit, newdata = nd_ref, re_formula = NA, allow_new_levels = TRUE
  )
  stopifnot(identical(dim(draws_obs), dim(draws_ref)))
  delta <- draws_obs - draws_ref
  est <- if (isTRUE(robust)) {
    apply(delta, 2, stats::median)
  } else {
    colMeans(delta)
  }
  out <- tibble::tibble(
    age_contrast___Estimate = as.numeric(est),
    age_contrast___Q2.5 = apply(delta, 2, stats::quantile, probs = 0.025),
    age_contrast___Q97.5 = apply(delta, 2, stats::quantile, probs = 0.975),
    scale = "log_mu_linpred",
    reference_age = as.character(reference_age),
    estimand = "B_within_tissue_age_contrast",
    schema_version = "phase2b_v1"
  )
  if (!is.null(sample_ids)) {
    if (length(sample_ids) != nrow(out)) {
      warning(
        "sample_ids length (", length(sample_ids),
        ") != n rows in fit$data (", nrow(out), "); not binding.",
        call. = FALSE
      )
    } else {
      out$sample_id <- sample_ids
    }
  }
  out
}

#' Tissue leave-one-out prediction contrast (includes reference tissue).
#'
#' For each tissue t at a fixed demographic/assay reference profile:
#'   Δ(t) = η(t) − mean_{u ≠ t} η(u)
#' Equal tissue weights. Dataset RE excluded; common offset 0.
#' Independent of treatment-contrast reference coding.
hypothesis_tissue_fixed_effects <- function(
    fit,
    sex_ref = NULL,
    ethnicity_ref = NULL,
    assay_ref = NULL,
    age_ref = NULL,
    robust = TRUE,
    test_above_log2FC = 0
) {
  dat <- fit$data
  stopifnot("tissue_groups" %in% names(dat))
  tissues <- levels(factor(dat$tissue_groups))
  if (length(tissues) < 2L) {
    return(tibble::tibble(
      tissue = character(),
      estimate = numeric(),
      ci_lower = numeric(),
      ci_upper = numeric(),
      post_prob = numeric(),
      support = character(),
      note = character(),
      schema_version = character()
    ))
  }

  sex_ref <- sex_ref %||% {
    if ("sex" %in% names(dat)) default_ref_level(dat$sex) else NA_character_
  }
  ethnicity_ref <- ethnicity_ref %||% {
    if ("ethnicity_groups" %in% names(dat)) default_ref_level(dat$ethnicity_groups) else NA_character_
  }
  age_ref <- age_ref %||% {
    if ("age_decade" %in% names(dat)) default_ref_level(dat$age_decade) else NA_character_
  }
  assay_col <- assay_column_name(dat)
  assay_ref <- assay_ref %||% {
    if (!is.na(assay_col)) default_ref_level(dat[[assay_col]]) else NA_character_
  }

  template <- dat[1, , drop = FALSE]
  nd <- dplyr::bind_rows(lapply(tissues, function(tissue) {
    build_contrast_row(
      template, tissue,
      age_decade = age_ref, sex = sex_ref,
      ethnicity = ethnicity_ref, assay = assay_ref, assay_col = assay_col
    )
  }))

  # Matrix: draws × tissues
  lp <- brms::posterior_linpred(
    fit, newdata = nd, re_formula = NA, allow_new_levels = TRUE
  )
  stopifnot(ncol(lp) == length(tissues))

  purrr::map_dfr(seq_along(tissues), function(i) {
    tissue <- tissues[[i]]
    others <- setdiff(seq_along(tissues), i)
    delta <- lp[, i] - rowMeans(lp[, others, drop = FALSE])
    sm <- summarise_delta_draws(delta, robust = robust)
    cov <- tissue_profile_coverage(
      dat, tissue,
      age = if (!is.na(age_ref)) age_ref else NULL,
      sex = if (!is.na(sex_ref)) sex_ref else NULL,
      ethnicity = if (!is.na(ethnicity_ref)) ethnicity_ref else NULL,
      assay = if (!is.na(assay_ref)) assay_ref else NULL,
      assay_col = assay_col
    )
    tibble::tibble(
      tissue = tissue,
      hypothesis = paste0(tissue, " - mean(other tissues)"),
      estimate = sm$estimate,
      ci_lower = sm$ci_lower,
      ci_upper = sm$ci_upper,
      post_prob = sm$post_prob,
      post_prob_above_log2FC = mean(delta > test_above_log2FC * log(2)),
      scale = sm$scale,
      weighting = "equal_tissue",
      support = cov$support,
      n_samples_profile = cov$n_samples_profile,
      n_samples_tissue = cov$n_samples_tissue,
      n_donors_tissue = cov$n_donors_tissue,
      sex_ref = sex_ref,
      age_ref = age_ref,
      ethnicity_ref = ethnicity_ref,
      assay_ref = assay_ref,
      schema_version = sm$schema_version,
      note = "Prediction contrast at fixed demographic/assay profile; includes reference tissue."
    )
  })
}
