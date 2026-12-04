# Deployment verification artefact helpers (Phase 3B.1).
# Written by scripts/check_environment.R; required by distributed_run.R.

`%||%` <- function(a, b) if (!is.null(a) && length(a)) a else b

load_input_dataset_manifest <- function(path) {
  if (!requireNamespace("yaml", quietly = TRUE)) {
    stop("Package 'yaml' is required", call. = FALSE)
  }
  if (!file.exists(path)) {
    stop("Input dataset manifest missing: ", path, call. = FALSE)
  }
  yaml::read_yaml(path)
}

config_fingerprint <- function(cfg, dataset_manifest, pipeline_commit) {
  payload <- list(
    site = cfg$site,
    scheduler = cfg$scheduler,
    input_h5ad = cfg$input_h5ad,
    output_root = cfg$output_root,
    tmpdir = cfg$tmpdir,
    environment = cfg$environment,
    dataset_id = dataset_manifest$dataset_id %||% NA_character_,
    dataset_version = dataset_manifest$version %||% NA_character_,
    expected_md5 = dataset_manifest$md5 %||% NA_character_,
    pipeline_commit = pipeline_commit %||% NA_character_,
    config_path = cfg$config_path
  )
  digest::digest(payload, algo = "sha256")
}

read_deployment_verification <- function(path) {
  if (!file.exists(path)) return(NULL)
  jsonlite::fromJSON(path, simplifyVector = FALSE)
}

verification_is_valid <- function(ver, cfg, dataset_manifest, pipeline_commit,
                                  max_age_hours = 7 * 24) {
  if (is.null(ver)) {
    return(list(ok = FALSE, reason = "missing verification artefact"))
  }
  fp <- config_fingerprint(cfg, dataset_manifest, pipeline_commit)
  if (!identical(ver$config_fingerprint %||% "", fp)) {
    return(list(ok = FALSE, reason = "configuration fingerprint mismatch (re-run check_environment --full)"))
  }
  if (!identical(toupper(ver$overall_status %||% ""), "PASS")) {
    return(list(ok = FALSE, reason = paste("verification overall_status=", ver$overall_status %||% "NA")))
  }
  if (!identical(as.character(ver$mode %||% ""), "full")) {
    return(list(
      ok = FALSE,
      reason = "verification mode is not 'full' (re-run check_environment.R --full)"
    ))
  }
  ts <- ver$timestamp %||% NA_character_
  t <- tryCatch(as.POSIXct(ts, tz = "UTC"), error = function(e) NA)
  if (is.na(t)) t <- tryCatch(as.POSIXct(ts), error = function(e) NA)
  if (!is.na(t)) {
    age_h <- as.numeric(difftime(Sys.time(), t, units = "hours"))
    if (is.finite(age_h) && age_h > max_age_hours) {
      return(list(
        ok = FALSE,
        reason = sprintf("verification expired (age=%.1fh > %sh)", age_h, max_age_hours)
      ))
    }
  }
  list(ok = TRUE, reason = "ok", fingerprint = fp)
}

require_deployment_verification <- function(cfg, pipeline_root,
                                            skip = FALSE,
                                            max_age_hours = 7 * 24) {
  if (isTRUE(skip)) {
    return(invisible(list(ok = TRUE, skipped = TRUE)))
  }
  if (!requireNamespace("jsonlite", quietly = TRUE)) {
    stop("Package 'jsonlite' is required for deployment verification", call. = FALSE)
  }
  if (!requireNamespace("digest", quietly = TRUE)) {
    stop("Package 'digest' is required for deployment verification", call. = FALSE)
  }
  ds <- load_input_dataset_manifest(cfg$dataset_manifest_path)
  commit <- tryCatch(
    system2("git", c("-C", pipeline_root, "rev-parse", "HEAD"), stdout = TRUE, stderr = FALSE)[1],
    error = function(e) NA_character_
  )
  ver <- read_deployment_verification(cfg$verification_result_path)
  chk <- verification_is_valid(ver, cfg, ds, commit, max_age_hours = max_age_hours)
  if (!isTRUE(chk$ok)) {
    stop(
      "Deployment verification gate failed: ", chk$reason,
      "\nRun: Rscript scripts/check_environment.R --config ", cfg$config_path, " --full",
      call. = FALSE
    )
  }
  invisible(list(ok = TRUE, verification = ver, fingerprint = chk$fingerprint))
}

write_checksum_cache <- function(path, record) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  jsonlite::write_json(record, path, auto_unbox = TRUE, pretty = TRUE)
}

read_checksum_cache <- function(path) {
  if (!file.exists(path)) return(NULL)
  jsonlite::fromJSON(path, simplifyVector = TRUE)
}

checksum_cache_valid <- function(cache, file_path) {
  if (is.null(cache)) return(FALSE)
  if (!identical(as.character(cache$path %||% ""), normalizePath(file_path, mustWork = FALSE))) {
    return(FALSE)
  }
  fi <- file.info(file_path)
  if (is.na(fi$size)) return(FALSE)
  identical(as.numeric(cache$size_bytes %||% -1), as.numeric(fi$size)) &&
    identical(as.character(cache$mtime %||% ""), as.character(fi$mtime))
}
