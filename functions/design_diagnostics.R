# Lightweight design-matrix / coverage diagnostics for Phase 2A validation.
# Do not auto-drop terms or tissues. For human review and runtime checks only.

`%||%` <- function(a, b) if (!is.null(a)) a else b

#' Fixed-effect design matrix for the Phase 2A abundance FE skeleton
#' (no random effects; dataset omitted or included as FE for inspection).
abundance_fe_formula <- function(include_dataset_as_fixed = FALSE) {
  if (isTRUE(include_dataset_as_fixed)) {
    ~ 1 +
      assay_groups_altered +
      dataset_id_altered +
      tissue_groups +
      age_decade:tissue_groups +
      sex:tissue_groups +
      age_decade:sex:tissue_groups +
      ethnicity_groups:tissue_groups
  } else {
    ~ 1 +
      assay_groups_altered +
      tissue_groups +
      age_decade:tissue_groups +
      sex:tissue_groups +
      age_decade:sex:tissue_groups +
      ethnicity_groups:tissue_groups
  }
}

#' Build model.matrix and report rank / aliased columns.
summarise_design_matrix <- function(data, formula = abundance_fe_formula(FALSE)) {
  mm <- stats::model.matrix(formula, data = as.data.frame(data))
  qr_mm <- qr(mm)
  # Fit a dummy lm so stats::alias() can report linearly dependent columns
  y <- rep(0, nrow(mm))
  fit <- stats::lm(y ~ mm - 1)
  alias_info <- tryCatch(stats::alias(fit), error = function(e) e$message)
  list(
    n_rows = nrow(mm),
    n_cols = ncol(mm),
    rank = qr_mm$rank,
    deficiency = ncol(mm) - qr_mm$rank,
    column_names = colnames(mm),
    alias = alias_info
  )
}

#' Per-tissue coverage of age × sex × ethnicity combinations.
tissue_covariate_coverage <- function(data,
                                      tissue_col = "tissue_groups",
                                      age_col = "age_decade",
                                      sex_col = "sex",
                                      ethnicity_col = "ethnicity_groups") {
  stopifnot(tissue_col %in% names(data))
  cols <- c(tissue_col, age_col, sex_col, ethnicity_col)
  cols <- cols[cols %in% names(data)]
  df <- as.data.frame(data)[, cols, drop = FALSE]
  dplyr::count(dplyr::as_tibble(df), dplyr::across(dplyr::everything()), name = "n_samples")
}

#' Illustrative tiny design for documentation / unit checks.
#' Returns a data frame of toy samples and the corresponding model.matrix.
illustrative_design_example <- function() {
  dat <- data.frame(
    assay_groups_altered = factor(c("A", "A", "A", "A"), levels = c("A", "B")),
    tissue_groups = factor(c("blood", "blood", "lung", "lung")),
    age_decade = factor(c("5", "7", "5", "7"), levels = c("5", "6", "7")),
    sex = factor(c("female", "male", "female", "male"), levels = c("female", "male")),
    ethnicity_groups = factor(c("European", "European", "Asian", "European"),
                              levels = c("European", "Asian", "Other"))
  )
  form <- ~ 1 +
    assay_groups_altered +
    tissue_groups +
    age_decade:tissue_groups +
    sex:tissue_groups +
    age_decade:sex:tissue_groups +
    ethnicity_groups:tissue_groups
  mm <- stats::model.matrix(form, data = dat)
  list(data = dat, formula = form, model_matrix = mm)
}

#' Contrast string helpers for tissue-specific age slopes (documentation).
#' Under treatment contrasts with tissue reference T0 and age reference A0,
#' the age effect within tissue T is generally a linear combination of
#' interaction coefficients, not a single named parameter.
document_age_contrast_notes <- function() {
  c(
    "Reference coding: Intercept includes reference tissue T0 at reference age/sex/ethnicity/assay.",
    "Coefficient tissue_groupsT is the tissue main-effect shift at reference age/sex/ethnicity.",
    "Coefficient age_decadeA:tissue_groupsT is the additional age-A effect in tissue T relative to the coded baseline.",
    "Sex difference in tissue T at age A combines sex:tissue and age:sex:tissue terms.",
    "Prefer posterior_linpred contrasts on explicit newdata profiles (see fit_to_* helpers)."
  )
}
