#' Project-specific expression adjustment and tissue contrasts.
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
#' **Absolute offset:** model fits use `offset = log(effective_library_size)`.
#' For response-scale adjusted expression that preserves the reference-library
#' scale, pass `offset_reference = log(effective_library_size)` of the campaign
#' reference sample (`colData(reference_scale)$offset`). An offset of `0` is
#' **not** a valid fallback under this convention.
#' Linpred contrasts may still use a common offset of 0 (shared term cancels).
#'
#' **Nullify semantics:** brmDE sets columns to `NA`. With treatment contrasts,
#' that is **not** identical to fixing the covariate at its reference level.
#'
#' ### `adjust_tissue` (Estimand A, tissue baseline)
#' Nullify assay, ethnicity, age, sex (and disease if present); drop dataset RE.
#'
#' ### `adjust_age_effect` (Estimand A, age/sex structure retained)
#' Nullify assay and ethnicity only; **retain** tissue + age/sex interactions.
#' This is **not** equivalent to the legacy global-age adjusted matrix.
#' Downstream target name remains `adjust_age` for graph compatibility.
#'
#' Experimental within-tissue age contrast lives in
#' `scripts/experimental/age_associated_contrast.R` (not wired into production).

adjust_tissue <- function(fit, sample_ids = NULL, offset_reference, robust = TRUE) {
  if (missing(offset_reference) || length(offset_reference) != 1L || is.na(offset_reference)) {
    stop(
      "offset_reference is required (log effective library size of the reference sample)",
      call. = FALSE
    )
  }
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
adjust_age_effect <- function(fit, sample_ids = NULL, offset_reference, robust = TRUE) {
  if (missing(offset_reference) || length(offset_reference) != 1L || is.na(offset_reference)) {
    stop(
      "offset_reference is required (log effective library size of the reference sample)",
      call. = FALSE
    )
  }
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

#' Tissue leave-one-out prediction contrast (includes reference tissue).
#'
#' For each tissue t at a fixed demographic/assay reference profile:
#'   Δ(t) = η(t) − mean_{u ≠ t} η(u)
#' Equal tissue weights. Dataset RE excluded; common offset 0.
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
