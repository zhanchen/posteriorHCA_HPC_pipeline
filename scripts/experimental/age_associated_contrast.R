#' Estimand B (experimental): within-tissue age linpred contrast vs reference age.
#'
#' Not wired into the production `adjust_age` target. Kept here for dedicated
#' scientific review of age estimands.
#'
#' Returns, per sample:
#'   η(tissue, observed_age, sex, ethnicity) − η(tissue, reference_age, sex, ethnicity)
#' on the linpred scale (dataset RE excluded). This is an age **contrast**,
#' not a residual-based adjusted count matrix.

age_associated_contrast <- function(
    fit,
    reference_age = "5",
    sample_ids = NULL,
    robust = TRUE
) {
  dat <- fit$data
  stopifnot(all(c("tissue_groups", "age_decade") %in% names(dat)))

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
      stop(
        "sample_ids length (", length(sample_ids),
        ") != n rows in fit$data (", nrow(out), ")",
        call. = FALSE
      )
    }
    out$sample_id <- sample_ids
  }
  out
}
