#' Tissue-specific age contrasts under the Phase 2B fixed-effect model.
#'
#' ## Estimand (prediction contrast; not a coefficient)
#' For tissue `t` and chronological split after decade set Y vs O:
#'   Δ(t) = mean_{d in O} η(t, d, sex=ref, eth=ref, assay=ref)
#'        - mean_{d in Y} η(t, d, sex=ref, eth=ref, assay=ref)
#' on the population-level linear predictor (`re_formula = NA`, common offset 0).
#'
#' ## Chronological ordering
#' Age labels are ordered numerically (`"5" < "10"`), independent of factor
#' levels (preprocessing often releveis `"5"` first for model coding).
#'
#' ## Reference decade and legacy behaviour
#' Legacy RE hypotheses effectively excluded the reference decade from named
#' coefficients. This prediction contrast **includes** every observed decade in
#' the younger or older set — including the model reference level — because the
#' estimand is a profile average, not a single treatment-contrast coefficient.
#'
#' Δ(t) is an average older-vs-younger contrast, **not** proof of a strictly
#' monotonic age trajectory.
#'
#' @param fit A `brmsfit`.
#' @param include_reference_decade Logical; documented only. Always TRUE for
#'   prediction contrasts (reference decade participates when observed).
#' @return Tibble (`schema_version = phase2b_v1`). Empty if <2 chronological ages.
fit_to_age_monotonic_changes <- function(
    fit,
    sex_ref = NULL,
    ethnicity_ref = NULL,
    assay_ref = NULL,
    robust = TRUE,
    include_reference_decade = TRUE
) {
  if (!exists("%||%", mode = "function") || !exists("chronological_age_labels", mode = "function")) {
    # sourced via contrast_utils.R in the targets script
  }
  dat <- fit$data
  stopifnot(all(c("tissue_groups", "age_decade") %in% names(dat)))

  tissues <- levels(factor(dat$tissue_groups))
  decades <- chronological_age_labels(dat$age_decade)
  if (length(decades) < 2L) {
    return(tibble::tibble(
      component = character(),
      tissue = character(),
      split_after = character(),
      younger_bins = character(),
      older_bins = character(),
      estimate = numeric(),
      ci_lower = numeric(),
      ci_upper = numeric(),
      post_prob = numeric(),
      scale = character(),
      support = character(),
      n_samples_tissue = integer(),
      n_donors_tissue = integer(),
      schema_version = character(),
      note = character()
    ))
  }

  # Document: reference decade is included in profile averages when observed.
  force(include_reference_decade)

  sex_ref <- sex_ref %||% {
    if ("sex" %in% names(dat)) default_ref_level(dat$sex) else NA_character_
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

  purrr::map_dfr(seq_len(length(decades) - 1L), function(k) {
    younger <- decades[seq_len(k)]
    older <- decades[seq.int(k + 1L, length(decades))]

    purrr::map_dfr(tissues, function(tissue) {
      cov <- tissue_profile_coverage(
        dat, tissue,
        ethnicity = if (!is.na(ethnicity_ref)) ethnicity_ref else NULL,
        assay = if (!is.na(assay_ref)) assay_ref else NULL,
        assay_col = assay_col
      )
      # Decade-specific support: any younger/older decade observed in tissue
      n_y <- sum(as.character(dat$tissue_groups) == tissue &
                   as.character(dat$age_decade) %in% younger)
      n_o <- sum(as.character(dat$tissue_groups) == tissue &
                   as.character(dat$age_decade) %in% older)
      support <- if (n_y > 0L && n_o > 0L) "observed_both_sides" else "weak_or_extrapolated"

      nd_y <- dplyr::bind_rows(lapply(younger, function(d) {
        build_contrast_row(
          template, tissue, age_decade = d, sex = sex_ref,
          ethnicity = ethnicity_ref, assay = assay_ref, assay_col = assay_col
        )
      }))
      nd_o <- dplyr::bind_rows(lapply(older, function(d) {
        build_contrast_row(
          template, tissue, age_decade = d, sex = sex_ref,
          ethnicity = ethnicity_ref, assay = assay_ref, assay_col = assay_col
        )
      }))

      ly <- brms::posterior_linpred(
        fit, newdata = nd_y, re_formula = NA, allow_new_levels = TRUE
      )
      lo <- brms::posterior_linpred(
        fit, newdata = nd_o, re_formula = NA, allow_new_levels = TRUE
      )
      stopifnot(nrow(ly) == nrow(lo))
      delta <- rowMeans(lo) - rowMeans(ly)
      sm <- summarise_delta_draws(delta, robust = robust)

      tibble::tibble(
        component = "fixed",
        tissue = tissue,
        split_after = younger[length(younger)],
        younger_bins = paste(younger, collapse = ","),
        older_bins = paste(older, collapse = ","),
        estimate = sm$estimate,
        ci_lower = sm$ci_lower,
        ci_upper = sm$ci_upper,
        post_prob = sm$post_prob,
        scale = sm$scale,
        support = support,
        n_samples_tissue = cov$n_samples_tissue,
        n_donors_tissue = cov$n_donors_tissue,
        n_samples_younger = n_y,
        n_samples_older = n_o,
        schema_version = sm$schema_version,
        note = "Average older-vs-younger linpred contrast; not a monotonicity test. Reference decade included when observed."
      )
    })
  })
}
