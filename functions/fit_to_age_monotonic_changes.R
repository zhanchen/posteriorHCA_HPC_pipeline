#' Tissue-specific age monotonic contrasts under the Phase 2A fixed-effect model.
#'
#' Legacy estimand used `brms::hypothesis(..., scope = "coef", group = "tissue_groups")`
#' on global `age_decade` coefficients combined with tissue random slopes.
#'
#' Updated model has NO global age main effect and NO tissue random slopes.
#' Age enters only through `age_decade:tissue_groups` (and `age_decade:sex:tissue_groups`).
#'
#' This implementation builds **prediction contrasts** on the linear predictor
#' (`posterior_linpred`, population-level only) by comparing mean fitted values
#' at older vs younger age decades within each tissue, at a fixed reference
#' sex / ethnicity / assay profile.
#'
#' Mathematical estimand (proposed):
#'   For tissue t and split after decade set Y vs O:
#'     Δ(t) = mean_{d in O} η(t, d, sex=ref, eth=ref, assay=ref)
#'          - mean_{d in Y} η(t, d, sex=ref, eth=ref, assay=ref)
#'   Report posterior mean, CI, and P(Δ > 0).
#'
#' @param fit A `brmsfit` from `fit_gene_brmde()` / `brmDE::estimate_gene()`.
#' @param sex_ref Reference sex level used in the contrast grid.
#' @param ethnicity_ref Reference ethnicity level.
#' @param assay_ref Reference assay level (sanitized name column).
#' @param robust Use median summaries.
#' @return A tibble of contrasts (may be empty if <2 age decades present).
fit_to_age_monotonic_changes <- function(
    fit,
    sex_ref = NULL,
    ethnicity_ref = NULL,
    assay_ref = NULL,
    robust = TRUE
) {
  dat <- fit$data
  stopifnot(all(c("tissue_groups", "age_decade") %in% names(dat)))

  tissues <- levels(factor(dat$tissue_groups))
  decades <- levels(factor(dat$age_decade))
  if (length(decades) < 2L) {
    return(tibble::tibble())
  }

  sex_ref <- sex_ref %||% {
    if ("sex" %in% names(dat)) levels(factor(dat$sex))[[1]] else NA_character_
  }
  ethnicity_ref <- ethnicity_ref %||% {
    if ("ethnicity_groups" %in% names(dat)) {
      levels(factor(dat$ethnicity_groups))[[1]]
    } else {
      NA_character_
    }
  }
  assay_col <- if ("assay_groups_altered" %in% names(dat)) {
    "assay_groups_altered"
  } else if ("assay_groups" %in% names(dat)) {
    "assay_groups"
  } else {
    NA_character_
  }
  assay_ref <- assay_ref %||% {
    if (!is.na(assay_col)) levels(factor(dat[[assay_col]]))[[1]] else NA_character_
  }

  build_row <- function(tissue, decade) {
    row <- dat[1, , drop = FALSE]
    row$tissue_groups <- tissue
    row$age_decade <- decade
    if ("sex" %in% names(row) && !is.na(sex_ref)) row$sex <- sex_ref
    if ("ethnicity_groups" %in% names(row) && !is.na(ethnicity_ref)) {
      row$ethnicity_groups <- ethnicity_ref
    }
    if (!is.na(assay_col) && !is.na(assay_ref)) row[[assay_col]] <- assay_ref
    if ("offset" %in% names(row)) row$offset <- 0
    # Drop dataset RE contribution via missing / new level handling at predict time
    if ("dataset_id_altered" %in% names(row)) {
      row$dataset_id_altered <- NA
    }
    row
  }

  purrr::map_dfr(seq_len(length(decades) - 1L), function(k) {
    younger <- decades[seq_len(k)]
    older <- decades[seq.int(k + 1L, length(decades))]

    purrr::map_dfr(tissues, function(tissue) {
      nd_y <- dplyr::bind_rows(lapply(younger, function(d) build_row(tissue, d)))
      nd_o <- dplyr::bind_rows(lapply(older, function(d) build_row(tissue, d)))

      # Population-level linpred (exclude dataset RE)
      ly <- brms::posterior_linpred(
        fit, newdata = nd_y, re_formula = NA, allow_new_levels = TRUE
      )
      lo <- brms::posterior_linpred(
        fit, newdata = nd_o, re_formula = NA, allow_new_levels = TRUE
      )
      # Average over decade profiles within split
      delta <- rowMeans(lo) - rowMeans(ly)

      tibble::tibble(
        component = "fixed",
        tissue = tissue,
        split_after = younger[length(younger)],
        younger_bins = paste(younger, collapse = ","),
        older_bins = paste(older, collapse = ","),
        estimate = if (isTRUE(robust)) stats::median(delta) else mean(delta),
        ci_lower = as.numeric(stats::quantile(delta, 0.025)),
        ci_upper = as.numeric(stats::quantile(delta, 0.975)),
        post_prob = mean(delta > 0)
      )
    })
  })
}

`%||%` <- function(a, b) if (!is.null(a)) a else b
