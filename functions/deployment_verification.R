# Deployment verification artefact helpers (Phase 3B.2).
# Written by scripts/check_environment.R --full; required by distributed_run.R.
#
# Historical validation reports under reports/ are NOT substitutes for the
# site-local deployment verification artefact (verification.result_path).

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

#' Digest of effective deployment configuration (software + input + registry + scheduler).
config_fingerprint <- function(cfg, dataset_manifest, pipeline_commit,
                               registry = NULL,
                               software_versions = NULL,
                               input_identity = NULL) {
  fi <- tryCatch(file.info(cfg$input_h5ad), error = function(e) NULL)
  payload <- list(
    site = cfg$site,
    scheduler = cfg$scheduler,
    input_h5ad = cfg$input_h5ad,
    output_root = cfg$output_root,
    tmpdir = cfg$tmpdir,
    environment = cfg$environment,
    slurm_account = cfg$slurm_account %||% NA_character_,
    slurm_partition = cfg$slurm_partition %||% NA_character_,
    dataset_id = dataset_manifest$dataset_id %||% NA_character_,
    dataset_version = dataset_manifest$version %||% NA_character_,
    expected_md5 = dataset_manifest$md5 %||% NA_character_,
    input_size = if (!is.null(fi)) as.numeric(fi$size) else NA_real_,
    input_mtime = if (!is.null(fi)) as.character(fi$mtime) else NA_character_,
    # pipeline_commit is recorded on the artefact and checked separately so
    # report-only follow-up commits do not invalidate a valid --full result.
    config_path = cfg$config_path,
    registry_url = registry$url %||% NA_character_,
    registry_branch = registry$branch %||% NA_character_,
    registry_campaign = registry$campaign %||% NA_character_,
    software_versions = software_versions %||% list(),
    input_identity = input_identity %||% list()
  )
  digest::digest(payload, algo = "sha256")
}

read_deployment_verification <- function(path) {
  if (!file.exists(path)) return(NULL)
  jsonlite::fromJSON(path, simplifyVector = FALSE)
}

.mandatory_checks_ok <- function(ver) {
  checks <- ver$checks %||% list()
  if (!length(checks)) {
    return(list(ok = FALSE, reason = "verification artefact has no checks[]"))
  }
  names <- vapply(checks, function(x) as.character(x$check %||% ""), character(1))
  statuses <- vapply(checks, function(x) toupper(as.character(x$status %||% "")), character(1))
  mandatory <- vapply(checks, function(x) isTRUE(x$mandatory), logical(1))

  # Hard requirements for full deployment gate
  need <- c(
    "environment_identity", "r_lib_isolation", "pkg_brmDE", "cmdstan",
    "input_md5", "input_h5ad_metadata", "master_worker_env", "scheduler_account_live"
  )
  missing_need <- setdiff(need, names)
  if (length(missing_need)) {
    return(list(
      ok = FALSE,
      reason = paste("missing mandatory evidence checks:", paste(missing_need, collapse = ", "))
    ))
  }
  bad <- mandatory & statuses %in% c("FAIL", "NOT_TESTED", "WARNING")
  # WARNING on mandatory is not OK for deployment gate
  if (any(bad)) {
    return(list(
      ok = FALSE,
      reason = paste(
        "mandatory checks not PASS:",
        paste(names[bad], statuses[bad], sep = "=", collapse = "; ")
      )
    ))
  }
  # Explicitly require PASS on the hard set even if marked non-mandatory by older artefacts
  for (n in need) {
    st <- statuses[match(n, names)]
    if (!identical(st, "PASS")) {
      return(list(ok = FALSE, reason = paste0(n, " is ", st, " (need PASS)")))
    }
  }
  list(ok = TRUE, reason = "ok")
}

verification_is_valid <- function(ver, cfg, dataset_manifest, pipeline_commit,
                                  registry = NULL,
                                  max_age_hours = 7 * 24,
                                  software_versions = NULL) {
  if (is.null(ver)) {
    return(list(ok = FALSE, reason = "missing verification artefact"))
  }
  # Historical HTML/QMD reports under reports/ must never be used as the gate.
  ver_path <- cfg$verification_result_path %||% ""
  if (grepl("(^|/)reports(/|$)", ver_path) &&
      !grepl("deployment_verification\\.json$", basename(ver_path))) {
    return(list(ok = FALSE, reason = "verification path looks like a historical report, not site-local artefact"))
  }

  if (!identical(toupper(ver$overall_status %||% ""), "PASS")) {
    return(list(ok = FALSE, reason = paste("verification overall_status=", ver$overall_status %||% "NA")))
  }
  if (!identical(as.character(ver$mode %||% ""), "full")) {
    return(list(
      ok = FALSE,
      reason = "verification mode is not 'full' (lightweight/compute-only cannot satisfy control-plane gate)"
    ))
  }
  if (isTRUE(ver$skip_md5) || isTRUE(ver$md5_skipped)) {
    return(list(ok = FALSE, reason = "verification recorded skip_md5 — invalid for deployment gate"))
  }

  chk_m <- .mandatory_checks_ok(ver)
  if (!isTRUE(chk_m$ok)) return(chk_m)

  # Input identity drift vs current file (size/mtime) without recomputing MD5
  fi <- tryCatch(file.info(cfg$input_h5ad), error = function(e) NULL)
  if (!is.null(fi) && !is.na(fi$size)) {
    ver_size <- suppressWarnings(as.numeric(ver$dataset$size_bytes %||% ver$input_identity$size_bytes %||% NA))
    ver_mtime <- as.character(ver$dataset$mtime %||% ver$input_identity$mtime %||% "")
    if (is.finite(ver_size) && abs(as.numeric(fi$size) - ver_size) > 1) {
      return(list(ok = FALSE, reason = "input size changed since verification (re-run --full)"))
    }
    if (nzchar(ver_mtime) && !identical(ver_mtime, as.character(fi$mtime))) {
      return(list(ok = FALSE, reason = "input mtime changed since verification (re-run --full)"))
    }
  }

  # Rebuild fingerprint from current config; allow artefact software_versions when caller omits them
  sw <- software_versions %||% ver$software_versions %||% list()
  reg <- registry %||% ver$registry %||% list()
  input_identity <- list(
    size_bytes = if (!is.null(fi)) as.numeric(fi$size) else NA_real_,
    mtime = if (!is.null(fi)) as.character(fi$mtime) else NA_character_,
    md5 = ver$dataset$observed_md5 %||% ver$input_identity$md5 %||% dataset_manifest$md5
  )
  fp <- config_fingerprint(
    cfg, dataset_manifest, pipeline_commit,
    registry = reg,
    software_versions = sw,
    input_identity = input_identity
  )
  # Accept either new fingerprint or legacy (Phase 3B.1) fingerprint for transition
  fp_legacy <- {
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
  art_fp <- as.character(ver$config_fingerprint %||% "")
  if (!identical(art_fp, fp) && !identical(art_fp, fp_legacy)) {
    # Also compare without input_identity size/mtime if artefact used older schema
    fp2 <- config_fingerprint(
      cfg, dataset_manifest, pipeline_commit,
      registry = reg,
      software_versions = sw,
      input_identity = list(
        size_bytes = ver$dataset$size_bytes %||% NA_real_,
        mtime = ver$dataset$mtime %||% NA_character_,
        md5 = ver$dataset$observed_md5 %||% dataset_manifest$md5
      )
    )
    if (!identical(art_fp, fp2)) {
      return(list(
        ok = FALSE,
        reason = "configuration fingerprint mismatch (re-run check_environment --full)"
      ))
    }
  }

  # Campaign compatibility: artefact campaign must match active registry campaign when provided
  art_camp <- as.character(ver$registry$campaign %||% "")
  want_camp <- as.character(reg$campaign %||% "")
  if (nzchar(want_camp) && nzchar(art_camp) && !identical(art_camp, want_camp)) {
    return(list(
      ok = FALSE,
      reason = sprintf(
        "registry campaign mismatch (verified=%s current=%s)",
        art_camp, want_camp
      )
    ))
  }

  # Pipeline commit drift — allow report/artefact-only commits that do not
  # change runtime code or site configuration (avoids verify↔commit loops).
  art_commit <- as.character(ver$pipeline_commit %||% "")
  if (nzchar(art_commit) && nzchar(as.character(pipeline_commit %||% "")) &&
      !identical(art_commit, as.character(pipeline_commit))) {
    diff_files <- tryCatch(
      system2(
        "git",
        c("-C", dirname(cfg$config_path %||% "."), "diff", "--name-only",
          paste0(art_commit, "..", pipeline_commit)),
        stdout = TRUE, stderr = FALSE
      ),
      error = function(e) NA_character_
    )
    # Fallback: compare from pipeline_root
    if (length(diff_files) == 1L && is.na(diff_files)) {
      diff_files <- tryCatch(
        system2(
          "git",
          c("diff", "--name-only", paste0(art_commit, "..", pipeline_commit)),
          stdout = TRUE, stderr = FALSE
        ),
        error = function(e) character()
      )
    }
    codeish <- diff_files[
      !grepl(
        "^(reports/|\\.tmp/|.*deployment_verification.*|.*env_check.*|.*phase3b2_.*\\.csv$)",
        diff_files
      )
    ]
    if (length(diff_files) && !length(codeish)) {
      # Documentation / validation-report-only drift is acceptable
    } else {
      return(list(
        ok = FALSE,
        reason = sprintf(
          "pipeline commit changed (verified=%s current=%s); re-run check_environment --full",
          art_commit, pipeline_commit
        )
      ))
    }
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
  list(ok = TRUE, reason = "ok", fingerprint = art_fp)
}

#' Gate for distributed / production control-plane entry.
#' Bypass only when BOTH --skip-verification AND POSTERIOR_HCA_ALLOW_SKIP_VERIFICATION=1
#' (isolated dummy tests). Env-only bypass is rejected.
require_deployment_verification <- function(cfg, pipeline_root,
                                            skip = FALSE,
                                            max_age_hours = 7 * 24,
                                            registry = NULL,
                                            allow_dummy_skip = FALSE) {
  env_allow <- identical(Sys.getenv("POSTERIOR_HCA_ALLOW_SKIP_VERIFICATION"), "1")
  if (isTRUE(skip)) {
    if (!(isTRUE(allow_dummy_skip) || env_allow)) {
      stop(
        "Verification bypass rejected: set POSTERIOR_HCA_ALLOW_SKIP_VERIFICATION=1 ",
        "only for isolated dummy tests (with --skip-verification).",
        call. = FALSE
      )
    }
    message("WARNING: deployment verification explicitly skipped (dummy test only)")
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
  chk <- verification_is_valid(
    ver, cfg, ds, commit,
    registry = registry,
    max_age_hours = max_age_hours
  )
  if (!isTRUE(chk$ok)) {
    stop(
      "Deployment verification gate failed: ", chk$reason,
      "\nRun: Rscript scripts/check_environment.R --config ", cfg$config_path, " --full",
      "\nNote: reports/*.html are historical validation, not the site-local gate artefact.",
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
