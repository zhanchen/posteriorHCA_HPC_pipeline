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

#' Align external sample_ids to rows of fit$data by identity when possible.
#' Prefers matching on a shared ID column in fit$data; falls back to equal-length
#' positional alignment only when no ID column exists.
align_sample_ids <- function(fit, sample_ids) {
  n <- nrow(fit$data)
  if (is.null(sample_ids)) {
    return(list(ok = FALSE, sample_ids = NULL, message = "sample_ids is NULL", matched_by = NA_character_))
  }
  id_cols <- intersect(
    c(
      "sample_id", "pseudobulk_sample_id", ".sample", "sample",
      "barcode", "cell"
    ),
    names(fit$data)
  )
  if (length(id_cols)) {
    col <- id_cols[[1]]
    fit_ids <- as.character(fit$data[[col]])
    sample_ids <- as.character(sample_ids)
    if (length(unique(fit_ids)) != length(fit_ids)) {
      return(list(
        ok = FALSE, sample_ids = NULL, matched_by = col,
        message = paste0("duplicate identifiers in fit$data$", col)
      ))
    }
    if (!all(fit_ids %in% sample_ids)) {
      missing <- setdiff(fit_ids, sample_ids)
      return(list(
        ok = FALSE, sample_ids = NULL, matched_by = col,
        message = paste0(
          length(missing), " fit$data$", col, " values absent from sample_ids; e.g. ",
          paste(utils::head(missing, 3), collapse = ", ")
        )
      ))
    }
    # Reorder external IDs to fit$data row order
    aligned <- fit_ids
    return(list(
      ok = TRUE, sample_ids = aligned, matched_by = col,
      message = paste0("aligned by ", col)
    ))
  }
  if (length(sample_ids) != n) {
    return(list(
      ok = FALSE,
      sample_ids = NULL,
      matched_by = "position",
      message = paste0(
        "no ID column in fit$data; sample_ids length ", length(sample_ids),
        " != fit$data rows ", n
      )
    ))
  }
  list(
    ok = TRUE,
    sample_ids = as.character(sample_ids),
    matched_by = "position",
    message = "positional alignment (no sample ID column in fit$data)"
  )
}
