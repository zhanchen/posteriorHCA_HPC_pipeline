# Shared helpers for prediction contrasts, sample alignment, and MCMC diagnostics.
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
#' No positional fallback. Failure is explicit when identifiers are missing,
#' duplicated, or mismatched.
align_sample_ids <- function(fit, sample_ids) {
  if (is.null(sample_ids)) {
    return(list(
      ok = FALSE, sample_ids = NULL, message = "sample_ids is NULL",
      matched_by = NA_character_
    ))
  }
  if (!"pseudobulk_id" %in% names(fit$data)) {
    return(list(
      ok = FALSE,
      sample_ids = NULL,
      matched_by = NA_character_,
      message = "fit$data$pseudobulk_id missing"
    ))
  }
  fit_ids <- as.character(fit$data$pseudobulk_id)
  sample_ids <- as.character(sample_ids)
  if (length(unique(fit_ids)) != length(fit_ids)) {
    return(list(
      ok = FALSE, sample_ids = NULL, matched_by = "pseudobulk_id",
      message = "duplicate identifiers in fit$data$pseudobulk_id"
    ))
  }
  if (!all(fit_ids %in% sample_ids)) {
    missing <- setdiff(fit_ids, sample_ids)
    return(list(
      ok = FALSE, sample_ids = NULL, matched_by = "pseudobulk_id",
      message = paste0(
        length(missing), " fit$data$pseudobulk_id values absent from sample_ids; e.g. ",
        paste(utils::head(missing, 3), collapse = ", ")
      )
    ))
  }
  list(
    ok = TRUE,
    sample_ids = fit_ids,
    matched_by = "pseudobulk_id",
    message = "aligned by pseudobulk_id"
  )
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

#' Compact gene-level MCMC diagnostics from original sampler draws.
#'
#' Distinguishes unavailable diagnostics (NA + flags) from successful checks.
#' Retains `Rhat_tissue` for backward compatibility with prior campaign outputs.
summarise_gene_mcmc_diagnostics <- function(fit) {
  unavailable <- function(reason) {
    tibble::tibble(
      Rhat_tissue = NA_real_,
      rhat_max = NA_real_,
      ess_bulk_min = NA_real_,
      ess_tail_min = NA_real_,
      n_divergent = NA_integer_,
      n_transitions = NA_integer_,
      prop_divergent = NA_real_,
      n_max_treedepth = NA_integer_,
      prop_max_treedepth = NA_real_,
      diagnostics_available = FALSE,
      diagnostics_note = reason
    )
  }

  if (is.null(fit) || !inherits(fit, "brmsfit")) {
    return(unavailable("fit is NULL or not a brmsfit"))
  }

  sm <- tryCatch(summary(fit), error = function(e) e)
  if (inherits(sm, "error") || is.null(sm$fixed)) {
    return(unavailable("summary(fit)$fixed unavailable"))
  }

  rn <- rownames(sm$fixed)
  hit_tissue <- grepl("tissue_groups", rn)
  rhat_tissue <- if (any(hit_tissue)) {
    max(sm$fixed[hit_tissue, "Rhat"], na.rm = TRUE)
  } else {
    NA_real_
  }

  draws <- tryCatch(posterior::as_draws_array(fit), error = function(e) NULL)
  if (is.null(draws)) {
    out <- unavailable("posterior draws unavailable")
    out$Rhat_tissue <- rhat_tissue
    return(out)
  }

  rhat_all <- tryCatch(posterior::rhat(draws), error = function(e) NULL)
  ess_b <- tryCatch(posterior::ess_bulk(draws), error = function(e) NULL)
  ess_t <- tryCatch(posterior::ess_tail(draws), error = function(e) NULL)

  np <- tryCatch(brms::nuts_params(fit), error = function(e) NULL)
  n_div <- NA_integer_
  n_trans <- NA_integer_
  n_max_td <- NA_integer_
  if (!is.null(np) && nrow(np)) {
    div <- np[np$Parameter == "divergent__", , drop = FALSE]
    td <- np[np$Parameter == "treedepth__", , drop = FALSE]
    n_trans <- nrow(div)
    n_div <- as.integer(sum(div$Value, na.rm = TRUE))
    # treedepth__ equals control max_treedepth when the limit is hit
    max_td <- tryCatch(fit$fit@sim$args$max_treedepth, error = function(e) 10)
    if (is.null(max_td) || !is.finite(max_td)) max_td <- 10
    n_max_td <- as.integer(sum(td$Value >= max_td, na.rm = TRUE))
  }

  tibble::tibble(
    Rhat_tissue = if (is.finite(rhat_tissue)) rhat_tissue else NA_real_,
    rhat_max = if (!is.null(rhat_all)) max(as.numeric(rhat_all), na.rm = TRUE) else NA_real_,
    ess_bulk_min = if (!is.null(ess_b)) min(as.numeric(ess_b), na.rm = TRUE) else NA_real_,
    ess_tail_min = if (!is.null(ess_t)) min(as.numeric(ess_t), na.rm = TRUE) else NA_real_,
    n_divergent = n_div,
    n_transitions = n_trans,
    prop_divergent = if (!is.na(n_div) && !is.na(n_trans) && n_trans > 0) {
      n_div / n_trans
    } else {
      NA_real_
    },
    n_max_treedepth = n_max_td,
    prop_max_treedepth = if (!is.na(n_max_td) && !is.na(n_trans) && n_trans > 0) {
      n_max_td / n_trans
    } else {
      NA_real_
    },
    diagnostics_available = TRUE,
    diagnostics_note = NA_character_
  )
}
