#' Tissue-specific age contrasts under the fixed-effect model.
#'
#' ## Estimand (prediction contrast; not a coefficient)
#' For tissue `t` and chronological split after decade set Y vs O:
#'   Δ(t) = mean_{d in O} η(t, d, sex=ref, eth=ref, assay=ref)
#'        - mean_{d in Y} η(t, d, sex=ref, eth=ref, assay=ref)
#' on the population-level linear predictor (`re_formula = NA`, common offset 0).
#'
#' One `posterior_linpred()` call covers all tissue × decade profiles; chronological
#' splits reuse those draws (mathematically equivalent to per-split calls).
fit_to_age_monotonic_changes <- function(
    fit,
    sex_ref = NULL,
    ethnicity_ref = NULL,
    assay_ref = NULL,
    robust = TRUE,
    include_reference_decade = TRUE
) {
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
  grid <- tidyr::expand_grid(tissue = tissues, age_decade = decades)
  nd <- dplyr::bind_rows(lapply(seq_len(nrow(grid)), function(i) {
    build_contrast_row(
      template,
      tissue = grid$tissue[[i]],
      age_decade = grid$age_decade[[i]],
      sex = sex_ref,
      ethnicity = ethnicity_ref,
      assay = assay_ref,
      assay_col = assay_col
    )
  }))

  lp <- brms::posterior_linpred(
    fit, newdata = nd, re_formula = NA, allow_new_levels = TRUE
  )
  stopifnot(ncol(lp) == nrow(grid))

  # Index helpers into columns of lp
  col_index <- function(tissue, decade) {
    which(grid$tissue == tissue & grid$age_decade == decade)
  }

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
      n_y <- sum(
        as.character(dat$tissue_groups) == tissue &
          as.character(dat$age_decade) %in% younger
      )
      n_o <- sum(
        as.character(dat$tissue_groups) == tissue &
          as.character(dat$age_decade) %in% older
      )
      support <- if (n_y > 0L && n_o > 0L) "observed_both_sides" else "weak_or_extrapolated"

      iy <- unlist(lapply(younger, function(d) col_index(tissue, d)), use.names = FALSE)
      io <- unlist(lapply(older, function(d) col_index(tissue, d)), use.names = FALSE)
      delta <- rowMeans(lp[, io, drop = FALSE]) - rowMeans(lp[, iy, drop = FALSE])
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
