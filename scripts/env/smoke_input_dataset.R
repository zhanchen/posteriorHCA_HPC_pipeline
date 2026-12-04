#!/usr/bin/env Rscript
# Compute-node input checks: MD5 (optional), H5AD readability, dims, required obs columns.
# Invoked by run_deployment_smoke.slurm / check_environment --full orchestration.
# No GitHub / no network.

`%||%` <- function(a, b) if (!is.null(a) && length(a)) a else b

args <- commandArgs(trailingOnly = TRUE)
arg_value <- function(name, default = NULL) {
  if (!name %in% args) return(default)
  args[which(args == name) + 1L]
}

h5ad <- arg_value("--h5ad", Sys.getenv("POSTERIOR_HCA_INPUT_H5AD", unset = ""))
manifest_path <- arg_value(
  "--manifest",
  Sys.getenv("POSTERIOR_HCA_INPUT_MANIFEST", unset = "config/input_dataset.yml")
)
cache_path <- arg_value("--checksum-cache", Sys.getenv("POSTERIOR_HCA_CHECKSUM_CACHE", unset = ""))
force_md5 <- "--force-md5" %in% args
skip_md5 <- "--skip-md5" %in% args
out_json <- arg_value("--out", Sys.getenv("POSTERIOR_HCA_INPUT_SMOKE_JSON", unset = ""))

stopifnot(nzchar(h5ad), file.exists(h5ad))
if (!requireNamespace("yaml", quietly = TRUE)) stop("yaml required")
if (!requireNamespace("jsonlite", quietly = TRUE)) stop("jsonlite required")

manifest <- yaml::read_yaml(manifest_path)
info <- file.info(h5ad)
expect_md5 <- tolower(as.character(manifest$md5 %||% ""))
expect_size <- suppressWarnings(as.numeric(manifest$provenance$size_bytes_expected %||% NA))
req_cols <- as.character(unlist(manifest$required_obs_columns %||% list()))

result <- list(
  schema_version = 1L,
  status = "PASS",
  problems = character(),
  path = normalizePath(h5ad),
  size_bytes = as.numeric(info$size),
  mtime = as.character(info$mtime),
  host = Sys.info()[["nodename"]],
  slurm_job_id = Sys.getenv("SLURM_JOB_ID", unset = NA_character_)
)

if (is.finite(expect_size) && abs(as.numeric(info$size) - expect_size) > 1) {
  result$problems <- c(
    result$problems,
    sprintf("size mismatch have=%s expect=%s", info$size, expect_size)
  )
}

# --- MD5 -------------------------------------------------------------------
md5_val <- NA_character_
reused <- FALSE
if (isTRUE(skip_md5)) {
  result$problems <- c(result$problems, "MD5 skipped (--skip-md5) — invalid for full deployment")
} else if (!nzchar(expect_md5)) {
  result$problems <- c(result$problems, "expected md5 empty in input_dataset.yml")
} else {
  if (nzchar(cache_path) && file.exists(cache_path) && !force_md5) {
    cache <- tryCatch(jsonlite::fromJSON(cache_path, simplifyVector = TRUE), error = function(e) NULL)
    if (!is.null(cache) &&
        identical(as.character(cache$path %||% ""), normalizePath(h5ad, mustWork = FALSE)) &&
        identical(as.numeric(cache$size_bytes %||% -1), as.numeric(info$size)) &&
        identical(as.character(cache$mtime %||% ""), as.character(info$mtime)) &&
        nzchar(cache$md5 %||% "")) {
      md5_val <- tolower(as.character(cache$md5))
      reused <- TRUE
    }
  }
  if (is.na(md5_val) || !nzchar(md5_val)) {
    cat("Computing MD5 for ", h5ad, " ...\n", sep = "")
    out <- system2("md5sum", shQuote(h5ad), stdout = TRUE, stderr = TRUE)
    md5_val <- tolower(sub("\\s.*$", "", out[[1L]] %||% ""))
    if (grepl("^[0-9a-f]{32}$", md5_val) && nzchar(cache_path)) {
      dir.create(dirname(cache_path), recursive = TRUE, showWarnings = FALSE)
      jsonlite::write_json(
        list(
          path = normalizePath(h5ad),
          size_bytes = as.numeric(info$size),
          mtime = as.character(info$mtime),
          md5 = md5_val,
          computed_at = as.character(Sys.time()),
          host = Sys.info()[["nodename"]],
          slurm_job_id = Sys.getenv("SLURM_JOB_ID", unset = NA_character_)
        ),
        cache_path,
        auto_unbox = TRUE,
        pretty = TRUE
      )
    }
  }
  result$md5 <- md5_val
  result$md5_reused_cache <- reused
  if (!grepl("^[0-9a-f]{32}$", md5_val %||% "")) {
    result$problems <- c(result$problems, "md5 computation failed")
  } else if (!identical(md5_val, expect_md5)) {
    result$problems <- c(
      result$problems,
      sprintf("md5 mismatch have=%s expect=%s", md5_val, expect_md5)
    )
  }
}

# --- H5AD structure / dims / obs columns ----------------------------------
if (!requireNamespace("rhdf5", quietly = TRUE)) {
  result$problems <- c(result$problems, "rhdf5 not installed")
} else {
  rhdf5::h5closeAll()
  on.exit(try(rhdf5::h5closeAll(), silent = TRUE), add = TRUE)
  ls <- tryCatch(rhdf5::h5ls(h5ad, recursive = FALSE), error = function(e) NULL)
  if (is.null(ls)) {
    result$problems <- c(result$problems, "h5ls failed")
  } else {
    result$h5_top <- ls$name
    has_x <- "X" %in% ls$name || any(ls$group == "/" & ls$name == "X")
    has_obs <- "obs" %in% ls$name
    if (!has_x) result$problems <- c(result$problems, "missing /X")
    if (!has_obs) result$problems <- c(result$problems, "missing /obs")

    # Prefer AnnData encoding for dimensions
    n_obs <- NA_real_
    n_vars <- NA_real_
    attrs <- tryCatch(rhdf5::h5readAttributes(h5ad, "/"), error = function(e) list())
    if (!is.null(attrs$shape) && length(attrs$shape) >= 2L) {
      n_obs <- as.numeric(attrs$shape[[1L]])
      n_vars <- as.numeric(attrs$shape[[2L]])
    }
    if (!is.finite(n_obs)) {
      # Fallback: length of obs index / _index
      idx <- tryCatch({
        if (rhdf5::H5Lexists(rhdf5::H5Fopen(h5ad), "/obs/_index")) {
          length(rhdf5::h5read(h5ad, "/obs/_index"))
        } else if (rhdf5::H5Lexists(rhdf5::H5Fopen(h5ad), "/obs/index")) {
          length(rhdf5::h5read(h5ad, "/obs/index"))
        } else {
          NA_real_
        }
      }, error = function(e) NA_real_)
      n_obs <- idx
    }
    if (!is.finite(n_vars)) {
      n_vars <- tryCatch({
        if (rhdf5::H5Lexists(rhdf5::H5Fopen(h5ad), "/var/_index")) {
          length(rhdf5::h5read(h5ad, "/var/_index"))
        } else if (rhdf5::H5Lexists(rhdf5::H5Fopen(h5ad), "/var/index")) {
          length(rhdf5::h5read(h5ad, "/var/index"))
        } else {
          NA_real_
        }
      }, error = function(e) NA_real_)
    }
    result$n_obs <- n_obs
    result$n_vars <- n_vars
    if (!is.finite(n_obs) || n_obs < 1 || !is.finite(n_vars) || n_vars < 1) {
      result$problems <- c(result$problems, "could not resolve positive H5AD dimensions")
    }

    obs_names <- tryCatch({
      o <- rhdf5::h5ls(h5ad, recursive = TRUE)
      o$name[o$group == "/obs" | startsWith(o$group, "/obs/")]
    }, error = function(e) character())
    # Columnar AnnData stores columns under /obs/<col>
    obs_cols <- unique(obs_names[!obs_names %in% c("_index", "index", "_index_categories")])
    # Also catch encoding-v0 column datasets named in /obs
    obs_direct <- tryCatch({
      o2 <- rhdf5::h5ls(h5ad, recursive = FALSE)
      # deeper
      o3 <- rhdf5::h5ls(h5ad, recursive = TRUE)
      unique(o3$name[o3$group == "/obs"])
    }, error = function(e) character())
    obs_cols <- unique(c(obs_cols, obs_direct))
    result$obs_columns_seen <- obs_cols
    missing_cols <- setdiff(req_cols, obs_cols)
    # Some H5AD store categorical columns as /obs/__categories/<col> + /obs/<col>
    if (length(missing_cols)) {
      # Also accept presence as dataset path under obs
      still <- character()
      for (col in missing_cols) {
        exists_col <- tryCatch({
          fid <- rhdf5::H5Fopen(h5ad)
          on.exit(rhdf5::H5Fclose(fid), add = TRUE)
          rhdf5::H5Lexists(fid, paste0("/obs/", col))
        }, error = function(e) FALSE)
        if (!isTRUE(exists_col)) still <- c(still, col)
      }
      missing_cols <- still
    }
    if (length(missing_cols)) {
      result$problems <- c(
        result$problems,
        paste("missing required obs columns:", paste(missing_cols, collapse = ", "))
      )
    }
  }
}

if (length(result$problems)) result$status <- "FAIL"
cat("SMOKE_INPUT_STATUS=", result$status, "\n", sep = "")
if (length(result$problems)) {
  cat("PROBLEMS:\n")
  writeLines(paste0("  - ", result$problems))
}
if (nzchar(out_json)) {
  dir.create(dirname(out_json), recursive = TRUE, showWarnings = FALSE)
  jsonlite::write_json(result, out_json, auto_unbox = TRUE, pretty = TRUE, null = "null")
  cat("Wrote ", out_json, "\n", sep = "")
}
if (!identical(result$status, "PASS")) quit(save = "no", status = 1)
quit(save = "no", status = 0)
