#' Tissue-specific sex differences at selected age decades (Phase 2B).
#'
#' ## Estimand
#'   Δ(t, d) = η(t, d, sex=male, eth=ref, assay=ref)
#'           - η(t, d, sex=female, eth=ref, assay=ref)
#' on the population-level linear predictor (`re_formula = NA`, offset 0).
#'
#' This is the **full** male−female difference at age `d` in tissue `t`,
#' combining tissue-specific sex and age-by-sex interaction contributions.
#' It is intentionally **not** equal to the age-by-sex interaction coefficient
#' alone (legacy RE coefficient hypotheses could emphasise interactions).
#'
#' ## Decade selection
#' Requested decades are matched to observed labels. Missing requested decades
#' are reported as unsupported rows; the function does **not** silently expand
#' to all available decades.
#'
#' @param decades Character or integer decade labels (default `5:7`).
#' @return Tibble including unsupported contrast rows when requested.
fit_to_sex_differ_at_decades <- function(
    fit,
    decades = 5:7,
    male_level = "male",
    female_level = "female",
    ethnicity_ref = NULL,
    assay_ref = NULL,
    robust = TRUE
) {
  dat <- fit$data
  stopifnot(all(c("tissue_groups", "age_decade", "sex") %in% names(dat)))

  tissues <- levels(factor(dat$tissue_groups))
  available_decades <- chronological_age_labels(dat$age_decade)
  requested <- as.character(decades)
  # Accept "5" or "age_decade5" style requests
  requested_norm <- sub("^age_decade", "", requested, ignore.case = TRUE)
  available_norm <- sub("^age_decade", "", available_decades, ignore.case = TRUE)

  matched <- requested_norm[requested_norm %in% available_norm]
  # Map back to the actual label spelling present in data
  decade_labs <- vapply(matched, function(x) {
    available_decades[match(x, available_norm)]
  }, character(1))
  missing_req <- requested_norm[!requested_norm %in% available_norm]

  empty_schema <- function(note) {
    tibble::tibble(
      component = "fixed",
      tissue = NA_character_,
      age_decade = NA_character_,
      estimate = NA_real_,
      ci_lower = NA_real_,
      ci_upper = NA_real_,
      post_prob = NA_real_,
      scale = "log_mu_linpred",
      support = "unavailable",
      n_samples_profile = NA_integer_,
      n_samples_tissue = NA_integer_,
      n_donors_tissue = NA_integer_,
      schema_version = "phase2b_v1",
      note = note
    )
  }

  sex_levels <- levels(factor(dat$sex))
  if (!all(c(male_level, female_level) %in% sex_levels)) {
    return(empty_schema(paste0(
      "Requested sex levels not in fit$data; available: ",
      paste(sex_levels, collapse = ", ")
    )))
  }

  if (!length(decade_labs)) {
    return(empty_schema(paste0(
      "None of the requested decades are available. requested=",
      paste(requested_norm, collapse = ","),
      "; available=",
      paste(available_norm, collapse = ",")
    )))
  }

  ethnicity_ref <- ethnicity_ref %||% {
    if ("ethnicity_groups" %in% names(dat)) {
      default_ref_level(dat$ethnicity_groups)
    } else {
      NA_character_
    }
  }
  assay_col <- assay_column_name(dat)
  assay_ref <- assay_ref %||% {
    if (!is.na(assay_col)) default_ref_level(dat[[assay_col]]) else NA_character_
  }

  template <- dat[1, , drop = FALSE]
  missing_note <- if (length(missing_req)) {
    paste0("Unavailable requested decades: ", paste(missing_req, collapse = ","))
  } else {
    NA_character_
  }

  out <- purrr::map_dfr(tissues, function(tissue) {
    purrr::map_dfr(decade_labs, function(decade) {
      cov_m <- tissue_profile_coverage(
        dat, tissue, age = decade, sex = male_level,
        ethnicity = if (!is.na(ethnicity_ref)) ethnicity_ref else NULL,
        assay = if (!is.na(assay_ref)) assay_ref else NULL,
        assay_col = assay_col
      )
      cov_f <- tissue_profile_coverage(
        dat, tissue, age = decade, sex = female_level,
        ethnicity = if (!is.na(ethnicity_ref)) ethnicity_ref else NULL,
        assay = if (!is.na(assay_ref)) assay_ref else NULL,
        assay_col = assay_col
      )
      support <- if (cov_m$n_samples_profile > 0L && cov_f$n_samples_profile > 0L) {
        "observed"
      } else if (cov_m$n_samples_tissue > 0L) {
        "extrapolated_or_partial"
      } else {
        "unsupported_tissue"
      }

      nd_m <- build_contrast_row(
        template, tissue, age_decade = decade, sex = male_level,
        ethnicity = ethnicity_ref, assay = assay_ref, assay_col = assay_col
      )
      nd_f <- build_contrast_row(
        template, tissue, age_decade = decade, sex = female_level,
        ethnicity = ethnicity_ref, assay = assay_ref, assay_col = assay_col
      )
      lm <- brms::posterior_linpred(
        fit, newdata = nd_m, re_formula = NA, allow_new_levels = TRUE
      )
      lf <- brms::posterior_linpred(
        fit, newdata = nd_f, re_formula = NA, allow_new_levels = TRUE
      )
      stopifnot(length(lm) == length(lf))
      delta <- as.numeric(lm) - as.numeric(lf)
      sm <- summarise_delta_draws(delta, robust = robust)

      tibble::tibble(
        component = "fixed",
        tissue = tissue,
        age_decade = as.character(decade),
        estimate = sm$estimate,
        ci_lower = sm$ci_lower,
        ci_upper = sm$ci_upper,
        post_prob = sm$post_prob,
        scale = sm$scale,
        support = support,
        n_samples_profile = cov_m$n_samples_profile + cov_f$n_samples_profile,
        n_samples_male = cov_m$n_samples_profile,
        n_samples_female = cov_f$n_samples_profile,
        n_samples_tissue = cov_m$n_samples_tissue,
        n_donors_tissue = cov_m$n_donors_tissue,
        schema_version = sm$schema_version,
        note = paste(
          "Full male-female linpred difference at age (not interaction coef alone).",
          if (!is.na(missing_note)) missing_note else ""
        )
      )
    })
  })

  # Explicit rows for unavailable requested decades (once, not per tissue)
  if (length(missing_req)) {
    unavailable <- tibble::tibble(
      component = "fixed",
      tissue = NA_character_,
      age_decade = missing_req,
      estimate = NA_real_,
      ci_lower = NA_real_,
      ci_upper = NA_real_,
      post_prob = NA_real_,
      scale = "log_mu_linpred",
      support = "unavailable_requested_decade",
      n_samples_profile = NA_integer_,
      n_samples_male = NA_integer_,
      n_samples_female = NA_integer_,
      n_samples_tissue = NA_integer_,
      n_donors_tissue = NA_integer_,
      schema_version = "phase2b_v1",
      note = "Requested decade absent from fit$data; not replaced by all available decades."
    )
    out <- dplyr::bind_rows(out, unavailable)
  }
  out
}
