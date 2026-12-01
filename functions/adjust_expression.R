#' Project-specific expression adjustment using brmDE::adjust_gene().
#'
#' Under the Phase 2A model there is no tissue random effect. Legacy calls that
#' used `re_formula = ~(1 | tissue_groups)` are replaced by retaining the
#' tissue **fixed** effect (and optionally its interactions) while nullifying
#' nuisance covariates.
#'
#' ## Proposed estimands (require human approval)
#'
#' ### Tissue-adjusted (`adjust_tissue`)
#' Keep tissue-level baseline; remove assay, ethnicity, age, sex contributions
#' and dataset random intercept. Equivalent spirit to legacy
#' `remove_unwanted_effect(..., re_formula = ~(1|tissue))` with demographics
#' nullified.
#'
#' ### Age-structure retained (`adjust_age`) — CHANGED SEMANTICS
#' Legacy removed tissue and kept global age. The new model has no global age;
#' age exists only via tissue interactions. Proposed interim behaviour:
#' nullify assay + ethnicity; drop dataset RE; **retain** tissue + age/sex
#' interactions. Downstream age-UMAP users must review whether they instead
#' want tissue-marginalised age contrasts (see phase_02a report).
#'
#' @param fit A `brmsfit`.
#' @param sample_ids Character vector aligned to `fit$data` rows (usually
#'   `pseudobulk_sample_id`).
#' @param offset_reference Passed to brmDE::adjust_gene (default 0 to match
#'   legacy `offset = 0` newdata).
adjust_tissue <- function(fit, sample_ids = NULL, offset_reference = 0, robust = TRUE) {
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
  # Downstream contract: adjusted___Estimate + sample_id
  dplyr::select(out, dplyr::starts_with("adjusted___"), dplyr::any_of("sample_id"))
}

adjust_age_effect <- function(fit, sample_ids = NULL, offset_reference = 0, robust = TRUE) {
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

#' Optional tissue hypothesis contrasts via brmDE::hypothesis_gene on FE names.
#'
#' Builds leave-one-out tissue main-effect contrasts when coefficient names
#' matching `tissue_groups*` are present. Returns NULL if not identifiable.
hypothesis_tissue_fixed_effects <- function(fit, test_above_log2FC = 0) {
  vars <- brms::variables(fit)
  tissue_coefs <- vars[grepl("^b_tissue_groups", vars)]
  tissue_coefs <- sub("^b_", "", tissue_coefs)
  if (length(tissue_coefs) < 2L) {
    return(NULL)
  }
  # leave-one-out vs mean of others
  hyps <- vapply(seq_along(tissue_coefs), function(i) {
    this <- tissue_coefs[[i]]
    others <- tissue_coefs[-i]
    paste0(
      "`", this, "` - (", paste0("`", others, "`", collapse = " + "), ")/",
      length(others)
    )
  }, character(1))
  names(hyps) <- tissue_coefs
  brmDE::hypothesis_gene(
    fit,
    hypothesis = hyps,
    test_above_log2FC = test_above_log2FC,
    robust = TRUE
  )
}
