# Minimal gene-level success / failure reporting (Phase 2B).
# Does not redesign the watchdog. Writes readable RDS/CSV summaries.

empty_gene_status <- function() {
  tibble::tibble(
    .feature = character(),
    stage = character(),
    status = character(),
    message = character(),
    dispersion_prior_status = character(),
    n_fit_rows = integer(),
    timestamp = as.POSIXct(character())
  )
}

record_gene_status <- function(
    feature,
    stage,
    status,
    message = "",
    dispersion_prior_status = NA_character_,
    n_fit_rows = NA_integer_
) {
  tibble::tibble(
    .feature = as.character(feature),
    stage = as.character(stage),
    status = as.character(status),
    message = as.character(message),
    dispersion_prior_status = as.character(dispersion_prior_status),
    n_fit_rows = as.integer(n_fit_rows),
    timestamp = Sys.time()
  )
}

#' Wrap a per-gene computation; never swallows the cause.
with_gene_status <- function(feature, stage, expr) {
  tryCatch(
    {
      value <- force(expr)
      list(
        value = value,
        status = record_gene_status(feature, stage, "ok")
      )
    },
    error = function(e) {
      list(
        value = NULL,
        status = record_gene_status(
          feature, stage, "error", message = conditionMessage(e)
        )
      )
    }
  )
}

align_sample_ids <- function(fit, sample_ids) {
  n <- nrow(fit$data)
  if (is.null(sample_ids)) {
    return(list(ok = FALSE, sample_ids = NULL, message = "sample_ids is NULL"))
  }
  if (length(sample_ids) != n) {
    return(list(
      ok = FALSE,
      sample_ids = NULL,
      message = paste0(
        "sample_ids length ", length(sample_ids),
        " != fit$data rows ", n
      )
    ))
  }
  list(ok = TRUE, sample_ids = sample_ids, message = "aligned")
}
