# Shared helpers for prediction contrasts and sample alignment.
# Chronological age ordering is independent of factor coding in the fitted model.

`%||%` <- function(a, b) if (!is.null(a)) a else b

#' Parse age decade labels to numeric years/decades for chronological sort.
age_decade_numeric <- function(labels) {
  raw <- as.character(labels)
  cleaned <- sub("^age_decade", "", raw, ignore.case = TRUE)
  num <- suppressWarnings(as.numeric(cleaned))
  if (anyNA(num)) {
    bad <- unique(raw[is.na(num)])
    stop(
      "Cannot chronologically order age_decade labels: ",
      paste(bad, collapse = ", "),
      call. = FALSE
    )
  }
  num
}

#' Chronologically ordered unique age labels observed in data.
chronological_age_labels <- function(age_decade) {
  labs <- unique(as.character(age_decade[!is.na(age_decade)]))
  if (!length(labs)) {
    return(character())
  }
  labs[order(age_decade_numeric(labs))]
}

#' Coverage of tissue × covariate combinations in fit$data.
tissue_profile_coverage <- function(
    dat,
    tissue,
    age = NULL,
    sex = NULL,
    ethnicity = NULL,
    assay = NULL,
    assay_col = "assay_groups_altered",
    donor_col = "donor_id"
) {
  sub <- dat[as.character(dat$tissue_groups) == as.character(tissue), , drop = FALSE]
  n_samples <- nrow(sub)
  n_donors <- if (donor_col %in% names(sub)) {
    length(unique(sub[[donor_col]][!is.na(sub[[donor_col]])]))
  } else {
    NA_integer_
  }
  mask <- rep(TRUE, nrow(sub))
  if (!is.null(age) && "age_decade" %in% names(sub)) {
    mask <- mask & as.character(sub$age_decade) == as.character(age)
  }
  if (!is.null(sex) && "sex" %in% names(sub)) {
    mask <- mask & as.character(sub$sex) == as.character(sex)
  }
  if (!is.null(ethnicity) && "ethnicity_groups" %in% names(sub)) {
    mask <- mask & as.character(sub$ethnicity_groups) == as.character(ethnicity)
  }
  if (!is.null(assay) && assay_col %in% names(sub) && !is.na(assay_col)) {
    mask <- mask & as.character(sub[[assay_col]]) == as.character(assay)
  }
  n_profile <- sum(mask)
  list(
    n_samples_tissue = n_samples,
    n_donors_tissue = n_donors,
    n_samples_profile = n_profile,
    support = if (n_profile > 0L) "observed" else "extrapolated"
  )
}

assay_column_name <- function(dat) {
  if ("assay_groups_altered" %in% names(dat)) {
    "assay_groups_altered"
  } else if ("assay_groups" %in% names(dat)) {
    "assay_groups"
  } else {
    NA_character_
  }
}

default_ref_level <- function(x) {
  if (is.null(x) || all(is.na(x))) {
    return(NA_character_)
  }
  if (is.factor(x)) {
    return(as.character(levels(x)[[1]]))
  }
  as.character(stats::na.omit(unique(as.character(x))))[[1]]
}

#' Build one newdata row for population-level linpred (dataset RE excluded).
build_contrast_row <- function(
    template_row,
    tissue,
    age_decade = NULL,
    sex = NULL,
    ethnicity = NULL,
    assay = NULL,
    assay_col = NA_character_,
    offset_value = 0
) {
  row <- template_row
  row$tissue_groups <- tissue
  if (!is.null(age_decade) && "age_decade" %in% names(row)) {
    row$age_decade <- age_decade
  }
  if (!is.null(sex) && "sex" %in% names(row)) {
    row$sex <- sex
  }
  if (!is.null(ethnicity) && "ethnicity_groups" %in% names(row)) {
    row$ethnicity_groups <- ethnicity
  }
  if (!is.na(assay_col) && !is.null(assay) && assay_col %in% names(row)) {
    row[[assay_col]] <- assay
  }
  if ("offset" %in% names(row)) {
    row$offset <- offset_value
  }
  for (nm in c("dataset_id_altered", "dataset_id")) {
    if (nm %in% names(row)) {
      row[[nm]] <- NA
    }
  }
  row
}

summarise_delta_draws <- function(delta, robust = TRUE) {
  list(
    estimate = if (isTRUE(robust)) stats::median(delta) else mean(delta),
    ci_lower = as.numeric(stats::quantile(delta, 0.025)),
    ci_upper = as.numeric(stats::quantile(delta, 0.975)),
    post_prob = mean(delta > 0),
    scale = "log_mu_linpred",
    schema_version = "phase2b_v1"
  )
}

#' Align modelling sample IDs to rows of fit$data via `pseudobulk_id`.
#'
#' Returns the character vector of IDs in `fit$data` row order, or `NULL` when
#' identity cannot be established (missing column, duplicates, or values absent
#' from the expected campaign sample set). No positional fallback.
#'
#' Runtime assumption (pilot): brmDE preserves `pseudobulk_id` in `fit$data`.
align_sample_ids <- function(fit, sample_ids) {
  if (is.null(fit) || is.null(sample_ids) || !"pseudobulk_id" %in% names(fit$data)) {
    return(NULL)
  }
  fit_ids <- as.character(fit$data$pseudobulk_id)
  sample_ids <- as.character(sample_ids)
  if (!length(fit_ids) || anyNA(fit_ids) || anyDuplicated(fit_ids)) {
    return(NULL)
  }
  if (!all(fit_ids %in% sample_ids)) {
    return(NULL)
  }
  fit_ids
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
