#' Tissue-specific sex differences at age decades (Phase 2A fixed-effect model).
#'
#' Legacy estimand used population `sexmale` / `age_decade:sexmale` coefficients
#' plus tissue-specific random slopes via `scope = "coef", group = "tissue_groups"`.
#'
#' Updated model encodes sex only through `sex:tissue_groups` and
#' `age_decade:sex:tissue_groups`. This helper evaluates prediction contrasts:
#'
#'   Δ(t, d) = η(t, d, sex=male, ...) - η(t, d, sex=female, ...)
#'
#' on the population-level linear predictor (`re_formula = NA`).
#'
#' @param fit A `brmsfit`.
#' @param decades Character/integer decade labels to evaluate (default 5:7).
#' @param male_level,female_level Sex factor levels.
#' @param robust Median summaries.
#' @return Tibble of tissue × decade sex contrasts.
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
  available_decades <- levels(factor(dat$age_decade))
  want <- paste0("age_decade", decades)
  # decades may already be labels like "5"
  decade_labs <- unique(c(as.character(decades), want))
  decade_labs <- intersect(available_decades, unique(c(as.character(decades), available_decades)))
  # Prefer plain decade codes present in data
  decade_labs <- intersect(available_decades, as.character(decades))
  if (!length(decade_labs)) {
    decade_labs <- available_decades
  }

  sex_levels <- levels(factor(dat$sex))
  if (!all(c(male_level, female_level) %in% sex_levels)) {
    warning(
      "Requested sex levels not in fit$data; available: ",
      paste(sex_levels, collapse = ", "),
      call. = FALSE
    )
    return(tibble::tibble())
  }

  ethnicity_ref <- ethnicity_ref %||% {
    if ("ethnicity_groups" %in% names(dat)) levels(factor(dat$ethnicity_groups))[[1]] else NA_character_
  }
  assay_col <- if ("assay_groups_altered" %in% names(dat)) {
    "assay_groups_altered"
  } else {
    NA_character_
  }
  assay_ref <- assay_ref %||% {
    if (!is.na(assay_col)) levels(factor(dat[[assay_col]]))[[1]] else NA_character_
  }

  build_row <- function(tissue, decade, sex) {
    row <- dat[1, , drop = FALSE]
    row$tissue_groups <- tissue
    row$age_decade <- decade
    row$sex <- sex
    if ("ethnicity_groups" %in% names(row) && !is.na(ethnicity_ref)) {
      row$ethnicity_groups <- ethnicity_ref
    }
    if (!is.na(assay_col) && !is.na(assay_ref)) row[[assay_col]] <- assay_ref
    if ("offset" %in% names(row)) row$offset <- 0
    if ("dataset_id_altered" %in% names(row)) row$dataset_id_altered <- NA
    row
  }

  purrr::map_dfr(tissues, function(tissue) {
    purrr::map_dfr(decade_labs, function(decade) {
      nd_m <- build_row(tissue, decade, male_level)
      nd_f <- build_row(tissue, decade, female_level)
      lm <- brms::posterior_linpred(
        fit, newdata = nd_m, re_formula = NA, allow_new_levels = TRUE
      )
      lf <- brms::posterior_linpred(
        fit, newdata = nd_f, re_formula = NA, allow_new_levels = TRUE
      )
      delta <- as.numeric(lm) - as.numeric(lf)
      tibble::tibble(
        component = "fixed",
        tissue = tissue,
        age_decade = paste0("age_decade", decade),
        estimate = if (isTRUE(robust)) stats::median(delta) else mean(delta),
        ci_lower = as.numeric(stats::quantile(delta, 0.025)),
        ci_upper = as.numeric(stats::quantile(delta, 0.975)),
        post_prob = mean(delta > 0)
      )
    })
  })
}

`%||%` <- function(a, b) if (!is.null(a)) a else b
