# Shared helpers for Phase 2B prediction contrasts (age / sex / tissue).
# Chronological age ordering is independent of factor coding in the fitted model.

`%||%` <- function(a, b) if (!is.null(a)) a else b

#' Parse age decade labels to numeric years/decades for chronological sort.
#' Accepts "5", "10", "age_decade5", "age_decade10".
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
#' Does not modify factor coding used by the fitted model.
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
  # Exclude dataset RE: new / missing level + re_formula = NA at predict time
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
