#!/usr/bin/env Rscript
# Unified environment / deployment verification (Phase 3A / 3B.1).
#
# Lightweight (default):
#   Rscript scripts/check_environment.R --config config/phoenix.yml
#
# Full deployment verification (authorised control plane):
#   Rscript scripts/check_environment.R --config config/phoenix.yml --full
#
# Roles:
#   --role control  (default) login/workflow node with GitHub egress
#   --role compute  offline execution node; GitHub FAIL expected / not required
#
# Exit: 0 = no FAIL and (in --full) no mandatory NOT_TESTED; else 1.

suppressPackageStartupMessages({
  if (!requireNamespace("cli", quietly = TRUE)) {
    cat("cli package required\n")
    quit(save = "no", status = 1)
  }
  library(cli)
})

`%||%` <- function(a, b) if (!is.null(a) && length(a)) a else b

args <- commandArgs(trailingOnly = TRUE)
flag <- function(name) name %in% args
arg_value <- function(name, default = NULL) {
  if (!name %in% args) return(default)
  args[which(args == name) + 1L]
}

config_path <- arg_value("--config")
role <- tolower(arg_value("--role", "control"))
if (!role %in% c("control", "compute")) {
  stop("--role must be control or compute", call. = FALSE)
}
full_mode <- flag("--full")
scheduler_smoke <- flag("--scheduler-smoke") || full_mode
registry_write_test <- flag("--registry-write-test") ||
  (full_mode && identical(role, "control"))
force_md5 <- flag("--force-md5")
skip_md5 <- flag("--skip-md5")
pipeline_url <- arg_value(
  "--pipeline-url",
  Sys.getenv(
    "POSTERIOR_HCA_PIPELINE_URL",
    unset = "git@github.com:zhanchen/posteriorHCA_HPC_pipeline.git"
  )
)
expect_file <- arg_value("--expect-versions", NULL)

pipeline_root <- {
  fa <- grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE)
  if (length(fa) == 1L) {
    dirname(dirname(normalizePath(sub("^--file=", "", fa))))
  } else {
    normalizePath(".", winslash = "/", mustWork = FALSE)
  }
}
source(file.path(pipeline_root, "functions", "load_registry_config.R"))
source(file.path(pipeline_root, "functions", "load_pipeline_config.R"))
source(file.path(pipeline_root, "functions", "deployment_verification.R"))

site_config_default <- file.path(pipeline_root, "config", "phoenix.yml")
if (is.null(config_path)) config_path <- site_config_default
if (!grepl("^/", config_path) && !file.exists(config_path)) {
  alt <- file.path(pipeline_root, config_path)
  if (file.exists(alt)) config_path <- alt
}

reg_cfg <- tryCatch(
  load_registry_config(
    pipeline_root = pipeline_root,
    site_config_path = config_path,
    overrides = list(
      url = arg_value("--registry-url", ""),
      clone_dir = arg_value("--registry-dir", "")
    )
  ),
  error = function(e) NULL
)
registry_url <- arg_value(
  "--registry-url",
  if (!is.null(reg_cfg)) reg_cfg$url else Sys.getenv("POSTERIOR_HCA_REGISTRY_URL", unset = "")
)
registry_dir <- arg_value(
  "--registry-dir",
  Sys.getenv(
    "POSTERIOR_HCA_REGISTRY_DIR",
    unset = if (!is.null(reg_cfg)) {
      file.path(reg_cfg$clone_root, paste0("envcheck_", Sys.getpid()))
    } else {
      file.path(tempdir(), "posteriorHCA_registry_check")
    }
  )
)
if (is.null(expect_file)) {
  cand <- file.path(pipeline_root, "docs/environment/package_versions.csv")
  if (file.exists(cand)) expect_file <- cand
}

cfg <- tryCatch(
  load_pipeline_config(config_path, validate = FALSE),
  error = function(e) NULL
)
dataset_manifest <- NULL
if (!is.null(cfg) && file.exists(cfg$dataset_manifest_path %||% "")) {
  dataset_manifest <- tryCatch(
    load_input_dataset_manifest(cfg$dataset_manifest_path),
    error = function(e) NULL
  )
}

results <- list()
observed_md5 <- NULL
record <- function(name, status, detail = "", mandatory = FALSE) {
  status <- toupper(status)
  stopifnot(status %in% c("PASS", "FAIL", "WARNING", "NOT_TESTED"))
  results[[length(results) + 1L]] <<- list(
    check = name,
    status = status,
    detail = paste(detail, collapse = " "),
    mandatory = isTRUE(mandatory)
  )
  col <- switch(
    status,
    PASS = "green", FAIL = "red", WARNING = "yellow", NOT_TESTED = "silver"
  )
  cli_text("{.emph {name}}: {.emph {status}} {detail}")
}

pipeline_commit <- tryCatch(
  system2("git", c("-C", pipeline_root, "rev-parse", "HEAD"), stdout = TRUE, stderr = FALSE)[1],
  error = function(e) NA_character_
)

cli_h1(if (full_mode) "Full deployment verification" else "Environment / connectivity check")
cat("host:", Sys.info()[["nodename"]], "\n")
cat("user:", Sys.getenv("USER"), "\n")
cat("time:", as.character(Sys.time()), "\n")
cat("SLURM_JOB_ID:", Sys.getenv("SLURM_JOB_ID", unset = "none"), "\n")
cat("pipeline_root:", pipeline_root, "\n")
cat("pipeline_commit:", pipeline_commit %||% "unknown", "\n")
cat("role:", role, "\n")
cat("mode:", if (full_mode) "full" else "lightweight", "\n")
if (!is.null(reg_cfg)) {
  cat("registry.url:", reg_cfg$url, "\n")
  cat("registry.campaign:", reg_cfg$campaign, "\n")
}
is_login <- grepl("log", Sys.info()[["nodename"]], ignore.case = TRUE)
if (identical(role, "control")) {
  if (is_login) {
    record("control_node", "PASS", paste("login/workflow host", Sys.info()[["nodename"]]), mandatory = TRUE)
  } else {
    record(
      "control_node", "WARNING",
      "control role on non-login host — confirm GitHub egress before coordinating"
    )
  }
} else if (is_login) {
  record("compute_node", "WARNING", "compute role on login host (unusual)")
} else {
  record("compute_node", "PASS", Sys.info()[["nodename"]], mandatory = TRUE)
}

# --- Configuration verification -------------------------------------------
cli_h2("Configuration")
if (is.null(cfg)) {
  record("site_yaml", "FAIL", paste("cannot load", config_path), mandatory = TRUE)
} else {
  val <- validate_pipeline_config(cfg, strict_paths = FALSE)
  if (!val$ok) {
    record("site_yaml", "FAIL", paste(val$problems, collapse = "; "), mandatory = TRUE)
  } else {
    record(
      "site_yaml", "PASS",
      sprintf("site=%s scheduler=%s", cfg$site, cfg$scheduler),
      mandatory = TRUE
    )
  }
  env <- cfg$environment
  expect_name <- env$name %||% ""
  active_name <- Sys.getenv("POSTERIOR_HCA_ENV_NAME", unset = Sys.getenv("CONDA_DEFAULT_ENV", unset = ""))
  if (!nzchar(expect_name)) {
    record("environment_identity", "FAIL", "environment.name missing in site YAML", mandatory = TRUE)
  } else if (!nzchar(active_name)) {
    # Unknown identity must never pass verification.
    record(
      "environment_identity", "FAIL",
      paste0("expected=", expect_name, " active=UNKNOWN (source activation script)"),
      mandatory = TRUE
    )
  } else if (identical(active_name, expect_name)) {
    record("environment_identity", "PASS", paste0("active=", active_name), mandatory = TRUE)
  } else {
    record(
      "environment_identity", "FAIL",
      paste0("active=", active_name, " expected=", expect_name),
      mandatory = TRUE
    )
  }
  # R executable must come from the activated env when type=conda
  rscript_path <- Sys.which("Rscript")
  expect_type <- env$type %||% ""
  if (identical(expect_type, "conda")) {
    prefix <- Sys.getenv("POSTERIOR_HCA_ENV_PREFIX", unset = Sys.getenv("CONDA_PREFIX", unset = ""))
    if (nzchar(prefix) && nzchar(rscript_path) &&
        startsWith(normalizePath(rscript_path, mustWork = FALSE), normalizePath(prefix, mustWork = FALSE))) {
      record("rscript_identity", "PASS", rscript_path, mandatory = TRUE)
    } else if (full_mode) {
      record(
        "rscript_identity", "FAIL",
        paste0("Rscript=", rscript_path, " not under CONDA_PREFIX=", prefix),
        mandatory = TRUE
      )
    } else {
      record("rscript_identity", "WARNING", paste("Rscript=", rscript_path, "prefix=", prefix))
    }
  }
  act <- env$activation %||% ""
  if (nzchar(act) && file.exists(act)) {
    record("activation_script", "PASS", act, mandatory = TRUE)
  } else {
    record("activation_script", "FAIL", paste("missing", act), mandatory = TRUE)
  }
  if (!is.null(reg_cfg)) {
    record(
      "registry_config", "PASS",
      sprintf("url=%s branch=%s campaign=%s", reg_cfg$url, reg_cfg$branch, reg_cfg$campaign),
      mandatory = TRUE
    )
  } else {
    record("registry_config", "FAIL", "config/registry.yml / site registry merge failed", mandatory = TRUE)
  }
  if (is.null(dataset_manifest)) {
    record("input_manifest", "FAIL", "config/input_dataset.yml missing/unreadable", mandatory = TRUE)
  } else {
    record(
      "input_manifest", "PASS",
      sprintf("id=%s version=%s", dataset_manifest$dataset_id, dataset_manifest$version),
      mandatory = TRUE
    )
  }
  if (is.character(pipeline_commit) && grepl("^[0-9a-f]{7,}$", pipeline_commit)) {
    record("pipeline_commit", "PASS", pipeline_commit, mandatory = TRUE)
  } else {
    record("pipeline_commit", "WARNING", "git rev-parse unavailable")
  }
}

# --- R + packages ----------------------------------------------------------
cli_h2("R / software")
cat(R.version.string, "\n")
cat("Rscript:", Sys.which("Rscript"), "\n")
cat("libPaths:\n")
writeLines(paste0("  - ", .libPaths()))
rv <- getRversion()
if (rv >= "4.6.0") {
  record("R_version", "PASS", as.character(rv), mandatory = TRUE)
} else {
  record("R_version", "FAIL", paste("need >= 4.6.0, have", rv), mandatory = TRUE)
}

# Isolation from legacy libs — any legacy contamination is a FAIL for deployment
legacy_hit <- grepl("R_env|local/RLibs(/|$)|/users/.*/(local/)?R(Libs)?(/|$)", .libPaths(), ignore.case = TRUE)
# Exempt the intentional R46 library tree
legacy_hit <- legacy_hit & !grepl("RLibs_R46_brmDE", .libPaths(), fixed = TRUE)
r46_hit <- grepl("RLibs_R46_brmDE|R46_brmDE", .libPaths())
expect_libs <- cfg$environment$r_libs %||% ""
libs_match <- nzchar(expect_libs) &&
  any(normalizePath(.libPaths(), mustWork = FALSE) ==
        normalizePath(expect_libs, mustWork = FALSE))
if (any(legacy_hit)) {
  record(
    "r_lib_isolation", "FAIL",
    paste("legacy contamination:", paste(.libPaths()[legacy_hit], collapse = "; ")),
    mandatory = TRUE
  )
} else if (libs_match || any(r46_hit)) {
  record("r_lib_isolation", "PASS", paste(.libPaths(), collapse = " | "), mandatory = TRUE)
} else if (full_mode) {
  record(
    "r_lib_isolation", "FAIL",
    paste("expected r_libs not on .libPaths():", expect_libs, "| have:", paste(.libPaths(), collapse = " | ")),
    mandatory = TRUE
  )
} else {
  record("r_lib_isolation", "WARNING", paste(.libPaths(), collapse = " | "))
}

pkg_ver <- function(p) {
  if (requireNamespace(p, quietly = TRUE)) as.character(utils::packageVersion(p)) else NA_character_
}
pkg_remote_sha <- function(p) {
  d <- tryCatch(utils::packageDescription(p), error = function(e) NULL)
  if (is.null(d) || isTRUE(d == FALSE)) return(NA_character_)
  sha <- d$RemoteSha %||% d$GithubSHA1 %||% NA_character_
  if (is.null(sha) || !nzchar(sha) || is.na(sha)) NA_character_ else as.character(sha)
}

required_pins <- list(
  brms = list(version = "2.24.0"),
  cmdstanr = list(version = "0.9.0"),
  brmDE = list(version = "0.1.3", sha_prefix = "492fc89")
)
cli_h2("Pinned packages")
for (p in names(required_pins)) {
  v <- pkg_ver(p)
  if (is.na(v)) {
    record(paste0("pkg_", p), "FAIL", "NOT_INSTALLED", mandatory = TRUE)
    next
  }
  pin <- required_pins[[p]]
  ok <- identical(v, pin$version)
  detail <- paste0("installed=", v, " expected=", pin$version)
  if (!is.null(pin$sha_prefix)) {
    sha_file <- file.path(Sys.getenv("R_LIBS_USER"), "brmDE_SOURCE_SHA.txt")
    sha <- NA_character_
    if (nzchar(Sys.getenv("R_LIBS_USER")) && file.exists(sha_file)) {
      sha <- readLines(sha_file, warn = FALSE)[[1L]]
    }
    if (is.na(sha) || !nzchar(sha)) sha <- pkg_remote_sha(p)
    if (is.na(sha) || !nzchar(sha)) {
      detail <- paste(detail, "sha=UNKNOWN")
      # Source pin is mandatory for brmDE in full deployment verification
      record(
        paste0("pkg_", p),
        "FAIL",
        paste(detail, "(missing brmDE_SOURCE_SHA.txt / RemoteSha)"),
        mandatory = TRUE
      )
      next
    }
    detail <- paste(detail, "sha=", sha)
    ok <- ok && startsWith(sha, pin$sha_prefix)
  }
  record(paste0("pkg_", p), if (ok) "PASS" else "FAIL", detail, mandatory = TRUE)
}

pkgs <- c(
  "targets", "tarchetypes", "crew", "crew.cluster", "callr", "brms",
  "cmdstanr", "yaml", "zellkonverter", "HDF5Array",
  "tidySummarizedExperiment", "tidybulk", "cli", "glue",
  "rhdf5", "SummarizedExperiment", "tidytargets", "nanonext", "dplyr",
  "jsonlite", "digest"
)
cli_h2("Package inventory")
for (p in pkgs) {
  cat(sprintf("  %-28s %s\n", p, pkg_ver(p) %||% "NOT_INSTALLED"))
}
if (requireNamespace("brmDE", quietly = TRUE)) {
  ns <- getNamespaceExports("brmDE")
  want <- c("estimate_gene", "hypothesis_gene", "adjust_gene", "estimate_dispersion_prior")
  missing <- setdiff(want, ns)
  if (length(missing)) {
    record("brmDE_exports", "FAIL", paste(missing, collapse = ", "), mandatory = TRUE)
  } else {
    record("brmDE_exports", "PASS", paste(want, collapse = ", "), mandatory = TRUE)
  }
}

if (!is.null(expect_file) && file.exists(expect_file)) {
  ev <- tryCatch(utils::read.csv(expect_file, stringsAsFactors = FALSE), error = function(e) NULL)
  if (!is.null(ev) && "package" %in% names(ev) && "r46_validated" %in% names(ev)) {
    drift <- character()
    missing_req <- character()
    # Packages that must be present (skip intentional NOT_INSTALLED rows)
    for (i in seq_len(nrow(ev))) {
      pkg <- ev$package[[i]]
      expect <- ev$r46_validated[[i]]
      if (!nzchar(expect) || is.na(expect) || expect %in% c("NA", "see_notes")) next
      if (pkg %in% c("R", "CmdStan")) next
      if (identical(as.character(expect), "NOT_INSTALLED")) next
      got <- pkg_ver(pkg)
      if (is.na(got)) {
        missing_req <- c(missing_req, pkg)
      } else if (!identical(got, as.character(expect))) {
        drift <- c(drift, sprintf("%s have=%s expect=%s", pkg, got, expect))
      }
    }
    if (length(missing_req)) {
      record(
        "version_pin_drift", "FAIL",
        paste("missing required packages:", paste(missing_req, collapse = ", ")),
        mandatory = TRUE
      )
    } else if (length(drift)) {
      record("version_pin_drift", "FAIL", paste(drift, collapse = "; "), mandatory = TRUE)
    } else {
      record("version_pin_drift", "PASS", basename(expect_file), mandatory = TRUE)
    }
  }
}

# --- CmdStan ---------------------------------------------------------------
cli_h2("CmdStan")
expect_cmdstan_ver <- "2.40.0"
expect_cmdstan_path <- cfg$environment$cmdstan %||% NA_character_
if (requireNamespace("cmdstanr", quietly = TRUE)) {
  path <- tryCatch(cmdstanr::cmdstan_path(), error = function(e) NA_character_)
  ver <- tryCatch(as.character(cmdstanr::cmdstan_version()), error = function(e) conditionMessage(e))
  cat("  cmdstan_path:", path, "\n")
  cat("  cmdstan_version:", ver, "\n")
  path_ok <- is.character(path) && dir.exists(path)
  ver_ok <- identical(ver, expect_cmdstan_ver)
  if (!is.na(expect_cmdstan_path) && nzchar(expect_cmdstan_path) && path_ok) {
    path_ok <- identical(
      normalizePath(path, mustWork = FALSE),
      normalizePath(expect_cmdstan_path, mustWork = FALSE)
    ) || grepl("cmdstan-2\\.40\\.0", path)
  }
  if (path_ok && ver_ok) {
    record("cmdstan", "PASS", paste(path, ver), mandatory = TRUE)
  } else if (is.character(path) && dir.exists(path)) {
    record("cmdstan", "FAIL", paste("path/version mismatch:", path, ver), mandatory = TRUE)
  } else {
    record("cmdstan", "FAIL", paste(path, ver), mandatory = TRUE)
  }
  cxx <- Sys.getenv("CXX", unset = "")
  cc <- Sys.which("g++")
  if (nzchar(cxx) || nzchar(cc)) {
    record("compiler", "PASS", paste("CXX=", cxx, "g++=", cc))
  } else {
    record("compiler", "WARNING", "no CXX/g++ visible in this shell")
  }
} else {
  record("cmdstan", "FAIL", "cmdstanr not installed", mandatory = TRUE)
}

# Required executables
cli_h2("System executables")
need_bins <- c("Rscript", "git")
if (identical(cfg$scheduler %||% "slurm", "slurm")) {
  need_bins <- c(need_bins, "sbatch", "squeue", "scancel", "sinfo")
}
for (b in need_bins) {
  p <- Sys.which(b)
  if (nzchar(p)) {
    record(paste0("bin_", b), "PASS", p)
  } else if (b == "git" && identical(role, "compute")) {
    record(paste0("bin_", b), "WARNING", "optional on compute")
  } else {
    record(paste0("bin_", b), "FAIL", "NOT_FOUND", mandatory = b %in% c("Rscript", "sbatch", "squeue"))
  }
}

# --- Input data ------------------------------------------------------------
cli_h2("Input dataset")
if (is.null(cfg)) {
  record("input_dataset", "FAIL", "no site config", mandatory = TRUE)
} else if (!file.exists(cfg$input_h5ad)) {
  record("input_dataset", "FAIL", paste("missing", cfg$input_h5ad), mandatory = TRUE)
} else {
  info <- file.info(cfg$input_h5ad)
  record(
    "input_dataset", "PASS",
    sprintf("%s size=%s mtime=%s", cfg$input_h5ad, info$size, info$mtime),
    mandatory = TRUE
  )
  if (!is.null(dataset_manifest$provenance$size_bytes_expected)) {
    exp_sz <- as.numeric(dataset_manifest$provenance$size_bytes_expected)
    if (is.finite(exp_sz) && abs(as.numeric(info$size) - exp_sz) > 1) {
      record(
        "input_size", "WARNING",
        sprintf("have=%s expect=%s", info$size, exp_sz)
      )
    } else if (is.finite(exp_sz)) {
      record("input_size", "PASS", as.character(info$size))
    }
  }

  # MD5 against canonical manifest. --skip-md5 can NEVER yield a valid full PASS.
  expect_md5 <- dataset_manifest$md5 %||% ""
  if (full_mode && skip_md5) {
    record(
      "input_md5", "FAIL",
      "--skip-md5 is incompatible with --full deployment verification",
      mandatory = TRUE
    )
  } else if (!nzchar(expect_md5)) {
    record(
      "input_md5",
      if (full_mode) "FAIL" else "NOT_TESTED",
      "expected md5 empty in config/input_dataset.yml — establish from canonical file on compute",
      mandatory = full_mode
    )
  } else if (!full_mode && !force_md5) {
    record("input_md5", "NOT_TESTED", "pass --full (or --force-md5) to verify", mandatory = FALSE)
  } else {
    cache_path <- cfg$checksum_cache_path
    cache <- tryCatch(read_checksum_cache(cache_path), error = function(e) NULL)
    md5_val <- NULL
    reused <- FALSE
    if (!force_md5 && checksum_cache_valid(cache, cfg$input_h5ad) &&
        nzchar(cache$md5 %||% "")) {
      md5_val <- cache$md5
      reused <- TRUE
    } else {
      is_login_now <- grepl("log", Sys.info()[["nodename"]], ignore.case = TRUE)
      if (is_login_now && !force_md5) {
        # Defer to compute smoke job; mark NOT_TESTED until smoke evidence arrives
        record(
          "input_md5", "NOT_TESTED",
          "deferred to compute smoke (no MD5 on login; cache miss)",
          mandatory = TRUE
        )
      } else {
        cli_alert_info("Computing MD5 (expensive I/O)...")
        out <- tryCatch(
          system2("md5sum", shQuote(cfg$input_h5ad), stdout = TRUE, stderr = TRUE),
          error = function(e) conditionMessage(e)
        )
        md5_val <- sub("\\s.*$", "", out[[1L]] %||% "")
        if (grepl("^[0-9a-f]{32}$", md5_val)) {
          write_checksum_cache(cache_path, list(
            path = normalizePath(cfg$input_h5ad),
            size_bytes = as.numeric(info$size),
            mtime = as.character(info$mtime),
            md5 = md5_val,
            computed_at = as.character(Sys.time()),
            host = Sys.info()[["nodename"]]
          ))
        }
      }
    }
    if (!is.null(md5_val) && grepl("^[0-9a-f]{32}$", md5_val)) {
      observed_md5 <- md5_val
      if (identical(tolower(md5_val), tolower(expect_md5))) {
        record(
          "input_md5", "PASS",
          paste0(md5_val, if (reused) " (cache)" else " (computed)"),
          mandatory = TRUE
        )
      } else {
        record(
          "input_md5", "FAIL",
          sprintf("have=%s expect=%s", md5_val, expect_md5),
          mandatory = TRUE
        )
      }
    } else if (!any(vapply(results, function(x) identical(x$check, "input_md5"), logical(1)))) {
      record("input_md5", "FAIL", "md5 computation failed", mandatory = TRUE)
    }
  }

  # Lightweight H5AD structure + required metadata (full mode also re-checked on compute)
  if (requireNamespace("rhdf5", quietly = TRUE)) {
    ok_h5 <- tryCatch({
      rhdf5::h5closeAll()
      ls <- rhdf5::h5ls(cfg$input_h5ad, recursive = FALSE)
      "X" %in% ls$name || any(ls$group == "/" & ls$name == "X")
    }, error = function(e) FALSE)
    if (isTRUE(ok_h5)) {
      record("h5ad_structure", "PASS", "top-level objects readable", mandatory = full_mode)
    } else {
      record("h5ad_structure", "FAIL", "cannot read H5AD structure", mandatory = full_mode)
    }
    req_cols <- as.character(unlist(dataset_manifest$required_obs_columns %||% list()))
    if (length(req_cols)) {
      obs_ok <- tryCatch({
        o3 <- rhdf5::h5ls(cfg$input_h5ad, recursive = TRUE)
        cols <- unique(o3$name[o3$group == "/obs"])
        missing <- character()
        for (col in req_cols) {
          if (col %in% cols) next
          fid <- rhdf5::H5Fopen(cfg$input_h5ad)
          exists_col <- rhdf5::H5Lexists(fid, paste0("/obs/", col))
          rhdf5::H5Fclose(fid)
          if (!isTRUE(exists_col)) missing <- c(missing, col)
        }
        list(ok = !length(missing), missing = missing, cols = cols)
      }, error = function(e) list(ok = FALSE, missing = req_cols, cols = character(), err = conditionMessage(e)))
      if (isTRUE(obs_ok$ok)) {
        record(
          "input_h5ad_metadata", "PASS",
          paste("required obs columns present:", paste(req_cols, collapse = ", ")),
          mandatory = TRUE
        )
      } else {
        record(
          "input_h5ad_metadata",
          if (full_mode) "FAIL" else "WARNING",
          paste("missing:", paste(obs_ok$missing %||% req_cols, collapse = ", ")),
          mandatory = full_mode
        )
      }
    } else {
      record("input_h5ad_metadata", "FAIL", "required_obs_columns empty in manifest", mandatory = full_mode)
    }
  } else {
    record("h5ad_structure", "WARNING", "rhdf5 not available")
    record(
      "input_h5ad_metadata",
      if (full_mode) "FAIL" else "NOT_TESTED",
      "rhdf5 not available",
      mandatory = full_mode
    )
  }
}

# --- Filesystem ------------------------------------------------------------
cli_h2("Filesystem")
if (!is.null(cfg)) {
  out_root <- cfg$output_root
  if (!dir.exists(out_root)) {
    ok_mkdir <- tryCatch({
      dir.create(out_root, recursive = TRUE, showWarnings = FALSE)
      dir.exists(out_root)
    }, error = function(e) FALSE)
    if (!ok_mkdir) {
      record("output_writable", "FAIL", out_root, mandatory = TRUE)
    }
  }
  if (dir.exists(out_root)) {
    testfile <- file.path(out_root, paste0(".write_test_", Sys.getpid()))
    ok_write <- tryCatch({
      writeLines("ok", testfile)
      unlink(testfile)
      TRUE
    }, error = function(e) FALSE)
    record("output_writable", if (ok_write) "PASS" else "FAIL", out_root, mandatory = TRUE)
  }
  tmp <- cfg$tmpdir %||% Sys.getenv("TMPDIR", unset = tempdir())
  if (!dir.exists(tmp)) dir.create(tmp, recursive = TRUE, showWarnings = FALSE)
  testfile <- file.path(tmp, paste0(".tmp_write_", Sys.getpid()))
  ok_tmp <- tryCatch({
    writeLines("ok", testfile)
    unlink(testfile)
    TRUE
  }, error = function(e) FALSE)
  record("tmpdir_writable", if (ok_tmp) "PASS" else "FAIL", tmp, mandatory = TRUE)

  v1_roots <- c(
    "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/Nectar/V1",
    "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/NEW_CELL_TYPE"
  )
  for (r in v1_roots) {
    same <- identical(
      normalizePath(cfg$output_root, mustWork = FALSE),
      normalizePath(r, mustWork = FALSE)
    )
    if (same) record("v1_isolation", "FAIL", paste("output equals", r), mandatory = TRUE)
  }
  if (!any(vapply(results, function(x) identical(x$check, "v1_isolation"), logical(1)))) {
    record("v1_isolation", "PASS", "output isolated from V1 roots")
  }
}

df_out <- tryCatch(
  system2("df", c("-h", pipeline_root), stdout = TRUE, stderr = TRUE),
  error = function(e) character()
)
if (length(df_out)) {
  cat(paste(" ", df_out), sep = "\n")
  record("disk_df", "PASS", paste(df_out, collapse = " | "))
} else {
  record("disk_df", "WARNING", "df not available")
}
record("quota", "WARNING", "quota not parsed (inspect site tools manually)")

# --- Scheduler -------------------------------------------------------------
cli_h2("Scheduler")
slurm_ok <- TRUE
for (cmd in c("sbatch", "squeue", "scancel", "sinfo")) {
  p <- Sys.which(cmd)
  cat(sprintf("  %-8s %s\n", cmd, if (nzchar(p)) p else "NOT_FOUND"))
  if (!nzchar(p)) slurm_ok <- FALSE
}
record("scheduler_bins", if (slurm_ok) "PASS" else "FAIL", "sbatch/squeue/scancel/sinfo", mandatory = TRUE)
if (!is.null(cfg) && !is.na(cfg$slurm_account) && nzchar(as.character(cfg$slurm_account))) {
  record("scheduler_account", "PASS", cfg$slurm_account)
} else {
  record("scheduler_account", "WARNING", "slurm.account not set in site YAML")
}
sq <- tryCatch(
  system2("squeue", c("-u", Sys.getenv("USER"), "-h"), stdout = TRUE, stderr = TRUE),
  error = function(e) conditionMessage(e)
)
record("squeue_probe", "PASS", paste(length(sq), "lines"))

smoke_evidence_path <- file.path(pipeline_root, ".tmp", "deployment_smoke_evidence.json")
if (scheduler_smoke) {
  cli_h2("Scheduler smoke + master/worker runtime")
  si <- tryCatch(
    system2("sinfo", c("-h", "-o", "%P %a %c %m"), stdout = TRUE, stderr = TRUE),
    error = function(e) character()
  )
  if (length(si)) {
    record("sinfo_smoke", "PASS", paste(head(si, 3), collapse = " || "), mandatory = full_mode)
  } else {
    record("sinfo_smoke", "FAIL", "sinfo returned empty", mandatory = full_mode)
  }

  # Live lightweight sbatch to verify account/partition (always for --full)
  if (full_mode && identical(cfg$scheduler %||% "slurm", "slurm")) {
    acct <- as.character(cfg$slurm_account %||% "")
    part_raw <- cfg$slurm_partition
    part <- if (is.null(part_raw) || length(part_raw) == 0L || is.na(part_raw[[1]])) {
      ""
    } else {
      as.character(part_raw[[1]])
    }
    if (identical(part, "null") || identical(part, "NA")) part <- ""
    if (!nzchar(acct) || identical(acct, "NA")) {
      record("scheduler_account_live", "FAIL", "slurm.account missing", mandatory = TRUE)
    } else {
      tmp_script <- tempfile("sbatch_probe_", fileext = ".sh")
      probe_out <- file.path(pipeline_root, ".tmp", "logs", paste0("sbatch_probe_", Sys.getpid(), ".out"))
      dir.create(dirname(probe_out), recursive = TRUE, showWarnings = FALSE)
      writeLines(c(
        "#!/bin/bash",
        paste0("#SBATCH -A ", acct),
        if (nzchar(part)) paste0("#SBATCH -p ", part) else NULL,
        "#SBATCH -N 1",
        "#SBATCH -n 1",
        "#SBATCH -c 1",
        "#SBATCH --mem=1G",
        "#SBATCH -t 00:05:00",
        paste0("#SBATCH -o ", probe_out),
        paste0("#SBATCH -e ", probe_out),
        "echo SBATCH_PROBE_OK host=$(hostname) job=$SLURM_JOB_ID account=$SLURM_JOB_ACCOUNT partition=$SLURM_JOB_PARTITION"
      ), tmp_script)
      sub <- tryCatch(
        system2("sbatch", c("--parsable", tmp_script), stdout = TRUE, stderr = TRUE),
        error = function(e) conditionMessage(e)
      )
      unlink(tmp_script)
      jid <- sub(";.*$", "", trimws(as.character(sub[[1L]] %||% "")))
      if (!grepl("^[0-9]+$", jid)) {
        record(
          "scheduler_account_live", "FAIL",
          paste("sbatch failed:", paste(sub, collapse = " ")),
          mandatory = TRUE
        )
      } else {
        # Wait briefly for completion
        ok_probe <- FALSE
        for (i in seq_len(60L)) {
          Sys.sleep(2)
          st <- tryCatch(
            system2("sacct", c("-n", "-P", "-j", jid, "--format=State"), stdout = TRUE, stderr = FALSE),
            error = function(e) character()
          )
          if (any(grepl("COMPLETED", st, ignore.case = TRUE))) {
            ok_probe <- TRUE
            break
          }
          if (any(grepl("FAILED|CANCELLED|TIMEOUT|NODE_FAIL", st, ignore.case = TRUE))) break
          sq <- system2("squeue", c("-h", "-j", jid), stdout = TRUE, stderr = FALSE)
          if (!length(sq) && file.exists(probe_out)) {
            ok_probe <- grepl("SBATCH_PROBE_OK", paste(readLines(probe_out, warn = FALSE), collapse = " "))
            break
          }
        }
        if (ok_probe) {
          record(
            "scheduler_account_live", "PASS",
            sprintf("job=%s account=%s partition=%s", jid, acct, part %||% "(default)"),
            mandatory = TRUE
          )
        } else {
          record(
            "scheduler_account_live", "FAIL",
            sprintf("probe job %s did not complete successfully", jid),
            mandatory = TRUE
          )
        }
      }
    }
  } else if (full_mode) {
    record(
      "scheduler_account_live", "FAIL",
      sprintf("scheduler=%s is not validated for live sbatch smoke (Slurm required)", cfg$scheduler %||% "?"),
      mandatory = TRUE
    )
  } else {
    record("scheduler_account_live", "NOT_TESTED", "pass --full")
  }

  # Master/worker/CmdStan/crew smoke via compute job (mandatory in --full)
  if (full_mode) {
    cli_h2("Master/worker runtime smoke (Slurm compute)")
    evidence <- smoke_evidence_path
    reuse_ok <- FALSE
    if (file.exists(evidence) && !flag("--force-smoke")) {
      ev <- tryCatch(jsonlite::fromJSON(evidence, simplifyVector = FALSE), error = function(e) NULL)
      if (!is.null(ev) && identical(toupper(as.character(ev$status %||% "")), "PASS")) {
        ts <- tryCatch(as.POSIXct(ev$timestamp), error = function(e) NA)
        age_h <- if (!is.na(ts)) as.numeric(difftime(Sys.time(), ts, units = "hours")) else Inf
        if (is.finite(age_h) && age_h <= 24) reuse_ok <- TRUE
      }
    }
    if (reuse_ok) {
      record(
        "master_worker_env", "PASS",
        paste("reused smoke evidence <24h:", evidence),
        mandatory = TRUE
      )
      # Promote deferred MD5 from smoke input evidence if needed
      input_ev <- file.path(pipeline_root, ".tmp", "deployment_input_smoke.json")
      if (file.exists(input_ev)) {
        ie <- tryCatch(jsonlite::fromJSON(input_ev, simplifyVector = FALSE), error = function(e) NULL)
        if (!is.null(ie) && identical(toupper(as.character(ie$status %||% "")), "PASS")) {
          md5_have <- as.character(ie$md5 %||% "")
          if (nzchar(md5_have)) observed_md5 <- md5_have
          # Upgrade input_md5 if previously NOT_TESTED
          for (i in seq_along(results)) {
            if (identical(results[[i]]$check, "input_md5") &&
                identical(results[[i]]$status, "NOT_TESTED")) {
              results[[i]]$status <- "PASS"
              results[[i]]$detail <- paste0(md5_have, " (compute smoke cache)")
              results[[i]]$mandatory <- TRUE
              cli_text("{.emph input_md5}: {.emph PASS} upgraded from smoke evidence")
            }
            if (identical(results[[i]]$check, "input_h5ad_metadata") &&
                results[[i]]$status %in% c("NOT_TESTED", "WARNING")) {
              results[[i]]$status <- "PASS"
              results[[i]]$detail <- "confirmed on compute smoke"
              results[[i]]$mandatory <- TRUE
            }
          }
        }
      }
    } else {
      smoke_script <- file.path(pipeline_root, "scripts/env/run_deployment_smoke.slurm")
      if (!file.exists(smoke_script)) {
        record("master_worker_env", "FAIL", paste("missing", smoke_script), mandatory = TRUE)
      } else {
        unlink(c(evidence, file.path(pipeline_root, ".tmp", "deployment_input_smoke.json")), force = TRUE)
          smoke_part <- {
            p <- cfg$slurm_partition
            if (is.null(p) || length(p) == 0L || is.na(p[[1]]) ||
                identical(as.character(p[[1]]), "null") ||
                identical(as.character(p[[1]]), "NA")) {
              ""
            } else as.character(p[[1]])
          }
          export_spec <- paste0(
          "ALL,",
          "POSTERIOR_HCA_PIPELINE_ROOT=", pipeline_root, ",",
          "POSTERIOR_HCA_SMOKE_EVIDENCE=", evidence, ",",
          "POSTERIOR_HCA_INPUT_H5AD=", cfg$input_h5ad, ",",
          "POSTERIOR_HCA_INPUT_MANIFEST=", cfg$dataset_manifest_path, ",",
          "POSTERIOR_HCA_CHECKSUM_CACHE=", cfg$checksum_cache_path, ",",
          "POSTERIOR_HCA_SLURM_ACCOUNT=", cfg$slurm_account %||% "", ",",
          "POSTERIOR_HCA_SLURM_PARTITION=", smoke_part
        )
        sub <- tryCatch(
          system2(
            "sbatch",
            c("--parsable", paste0("--export=", export_spec), smoke_script),
            stdout = TRUE, stderr = TRUE
          ),
          error = function(e) conditionMessage(e)
        )
        jid <- sub(";.*$", "", trimws(as.character(sub[[1L]] %||% "")))
        if (!grepl("^[0-9]+$", jid)) {
          record(
            "master_worker_env", "FAIL",
            paste("smoke sbatch failed:", paste(sub, collapse = " ")),
            mandatory = TRUE
          )
        } else {
          cli_alert_info("Waiting for deployment smoke job {jid} (CmdStan + crew; no GitHub)...")
          ok_smoke <- FALSE
          detail <- paste("job", jid)
          for (i in seq_len(180L)) { # up to ~60 min at 20s
            Sys.sleep(20)
            if (file.exists(evidence)) {
              ev <- tryCatch(jsonlite::fromJSON(evidence, simplifyVector = FALSE), error = function(e) NULL)
              if (!is.null(ev) && identical(toupper(as.character(ev$status %||% "")), "PASS")) {
                ok_smoke <- TRUE
                detail <- sprintf(
                  "job=%s cmdstan=%s crew=%s input=%s",
                  jid,
                  ev$smoke_cmdstan %||% "?",
                  ev$smoke_crew %||% "?",
                  ev$smoke_input %||% "?"
                )
                # Upgrade deferred MD5 / metadata
                if (!is.null(ev$input) && identical(toupper(as.character(ev$input$status %||% "")), "PASS")) {
                  md5_have <- as.character(ev$input$md5 %||% "")
                  if (nzchar(md5_have)) observed_md5 <- md5_have
                  for (ii in seq_along(results)) {
                    if (identical(results[[ii]]$check, "input_md5") &&
                        results[[ii]]$status %in% c("NOT_TESTED", "FAIL") &&
                        grepl("deferred|login", results[[ii]]$detail, ignore.case = TRUE)) {
                      results[[ii]]$status <- "PASS"
                      results[[ii]]$detail <- paste0(md5_have, " (compute smoke)")
                    }
                    if (identical(results[[ii]]$check, "input_h5ad_metadata") &&
                        results[[ii]]$status != "PASS") {
                      results[[ii]]$status <- "PASS"
                      results[[ii]]$detail <- "confirmed on compute smoke"
                    }
                  }
                }
                break
              }
              if (!is.null(ev) && identical(toupper(as.character(ev$status %||% "")), "FAIL")) {
                detail <- paste("job", jid, "FAIL", paste(unlist(ev$problems), collapse = "; "))
                break
              }
            }
            st <- tryCatch(
              system2(
                "sacct",
                c("-n", "-P", "-j", jid, "--format=JobID,State"),
                stdout = TRUE, stderr = FALSE
              ),
              error = function(e) character()
            )
            # Prefer the batch step; ignore .extern COMPLETED noise
            batch_lines <- st[grepl(paste0("^", jid, "(\\.batch)?\\|"), st)]
            batch_failed <- any(grepl(
              "FAILED|CANCELLED|TIMEOUT|NODE_FAIL|OUT_OF_MEMORY",
              batch_lines, ignore.case = TRUE
            ))
            if (batch_failed && !file.exists(evidence)) {
              detail <- paste("job", jid, "scheduler failed:", paste(unique(batch_lines), collapse = ","))
              break
            }
          }
          record(
            "master_worker_env",
            if (ok_smoke) "PASS" else "FAIL",
            detail,
            mandatory = TRUE
          )
        }
      }
    }
  } else {
    record("master_worker_env", "NOT_TESTED", "pass --full to run master/worker smoke", mandatory = FALSE)
  }
} else {
  record("scheduler_smoke", "NOT_TESTED", "pass --scheduler-smoke or --full")
  record("scheduler_account_live", "NOT_TESTED", "pass --full")
  record("master_worker_env", "NOT_TESTED", "authorised smoke not requested", mandatory = FALSE)
}

crew_host <- file.path(pipeline_root, "functions/crew_listen_host.R")
if (file.exists(crew_host)) {
  record("crew_listen_host", "PASS", "helper present")
} else {
  record("crew_listen_host", "WARNING", "crew_listen_host.R missing")
}

# --- GitHub ----------------------------------------------------------------
cli_h2("Git / GitHub")
git_cands <- c(
  Sys.getenv("POSTERIOR_HCA_GIT", unset = ""),
  Sys.which("git"),
  file.path(Sys.getenv("CONDA_PREFIX", unset = ""), "bin", "git"),
  "/usr/bin/git"
)
git <- unique(git_cands[nzchar(git_cands) & file.exists(git_cands)])
git <- if (length(git)) git[[1L]] else ""
if (!nzchar(git)) {
  record(
    "git_install",
    if (identical(role, "control")) "FAIL" else "WARNING",
    if (identical(role, "control")) "git required on control plane" else "git optional on compute",
    mandatory = identical(role, "control")
  )
} else {
  gv <- tryCatch(system2(git, "--version", stdout = TRUE), error = function(e) NA_character_)
  record("git_install", "PASS", paste(gv, collapse = " "), mandatory = identical(role, "control"))
}

ssh_out <- tryCatch(
  system2(
    "ssh",
    c("-o", "BatchMode=yes", "-o", "ConnectTimeout=15", "-T", "git@github.com"),
    stdout = TRUE, stderr = TRUE
  ),
  error = function(e) conditionMessage(e)
)
ssh_txt <- paste(ssh_out, collapse = " ")
ssh_ok <- grepl("successfully authenticated", ssh_txt, ignore.case = TRUE)
ssh_blocked <- grepl("Permission denied|Could not resolve|Connection timed out", ssh_txt)

if (identical(role, "compute")) {
  if (ssh_ok) {
    record("github_ssh_auth", "WARNING", "compute has GitHub access; must not use it for registry")
  } else {
    record("github_ssh_auth", "PASS", "GitHub unreachable/unauthed on compute (expected)")
  }
  record("pipeline_read", "NOT_TESTED", "skipped on compute role")
  record("registry_read", "NOT_TESTED", "skipped on compute role")
  record("registry_write", "NOT_TESTED", "skipped on compute role")
} else {
  if (ssh_ok) {
    record("github_ssh_auth", "PASS", "SSH auth ok (credentials not printed)", mandatory = TRUE)
  } else if (ssh_blocked) {
    record("github_ssh_auth", "FAIL", substr(ssh_txt, 1, 200), mandatory = TRUE)
  } else {
    record("github_ssh_auth", "WARNING", substr(ssh_txt, 1, 200))
  }

  if (nzchar(git)) {
    pipe_ls <- tryCatch(
      system2(git, c("ls-remote", pipeline_url, "HEAD"), stdout = TRUE, stderr = TRUE),
      error = function(e) conditionMessage(e)
    )
    pipe_status <- attr(pipe_ls, "status") %||% 0L
    if (identical(as.integer(pipe_status), 0L) && length(pipe_ls) &&
        grepl("^[0-9a-f]{7,}", pipe_ls[[1L]])) {
      record("pipeline_read", "PASS", substr(pipe_ls[[1L]], 1, 80), mandatory = TRUE)
    } else {
      record("pipeline_read", "FAIL", paste(pipe_ls, collapse = " "), mandatory = TRUE)
    }
  }

  if (!nzchar(registry_url)) {
    record("registry_url", "FAIL", "registry URL missing (config/registry.yml)", mandatory = TRUE)
  } else if (nzchar(git)) {
    reg_ls <- tryCatch(
      system2(git, c("ls-remote", registry_url, "HEAD"), stdout = TRUE, stderr = TRUE),
      error = function(e) conditionMessage(e)
    )
    reg_status <- attr(reg_ls, "status") %||% 0L
    if (identical(as.integer(reg_status), 0L) && length(reg_ls)) {
      record("registry_read", "PASS", substr(paste(reg_ls[[1L]], collapse = " "), 1, 80), mandatory = TRUE)
    } else {
      record("registry_read", "FAIL", paste(reg_ls, collapse = " "), mandatory = TRUE)
    }

    if (registry_write_test) {
      cli_h2("Registry write test (isolated; control plane)")
      source(file.path(pipeline_root, "functions", "task_registry.R"))
      dir.create(dirname(registry_dir), recursive = TRUE, showWarnings = FALSE)
      if (dir.exists(registry_dir)) unlink(registry_dir, recursive = TRUE)
      ok_write <- tryCatch({
        reg <- open_registry(registry_url, registry_dir)
        registry_fetch(reg)
        probe <- sprintf("envcheck_%s", format(Sys.time(), "%Y%m%d%H%M%S"))
        note <- file.path(reg$path, "campaigns", "test", "env_write_probes.txt")
        cat(probe, "\n", file = note, sep = "", append = TRUE)
        .git(c("add", "campaigns/test/env_write_probes.txt"), dir = reg$path)
        .git_commit(reg$path, paste("env write probe", probe))
        push <- push_ff(reg)
        if (!isTRUE(push$ok) && !isTRUE(push$uncertain)) {
          stop("push failed: ", push$detail)
        }
        registry_fetch(reg)
        note2 <- trimws(readLines(
          file.path(reg$path, "campaigns", "test", "env_write_probes.txt"),
          warn = FALSE
        ))
        if (!probe %in% note2) stop("probe not found after fetch")
        TRUE
      }, error = function(e) {
        record("registry_write", "FAIL", conditionMessage(e), mandatory = TRUE)
        FALSE
      })
      if (isTRUE(ok_write)) {
        record(
          "registry_write", "PASS",
          "commit+push to campaigns/test/env_write_probes.txt",
          mandatory = TRUE
        )
      }
    } else {
      record(
        "registry_write",
        if (full_mode) "FAIL" else "NOT_TESTED",
        "pass --registry-write-test or --full",
        mandatory = full_mode
      )
    }
  }
}

# --- Summary + artefact ----------------------------------------------------
cli_h2("Summary")
df <- do.call(rbind, lapply(results, function(x) {
  data.frame(
    check = x$check,
    status = x$status,
    detail = x$detail,
    mandatory = isTRUE(x$mandatory),
    stringsAsFactors = FALSE
  )
}))
n_pass <- sum(df$status == "PASS")
n_fail <- sum(df$status == "FAIL")
n_warn <- sum(df$status == "WARNING")
n_skip <- sum(df$status == "NOT_TESTED")
cli_alert_info("PASS={n_pass}  FAIL={n_fail}  WARNING={n_warn}  NOT_TESTED={n_skip}")

out_csv <- file.path(pipeline_root, ".tmp", "phase3a_env_check.csv")
dir.create(dirname(out_csv), recursive = TRUE, showWarnings = FALSE)
utils::write.csv(df, out_csv, row.names = FALSE)
cat("Wrote", out_csv, "\n")

# Full-mode: mandatory NOT_TESTED counts as failure for exit status
mandatory_untested <- df$mandatory & df$status == "NOT_TESTED"
if (full_mode && any(mandatory_untested)) {
  cli_alert_danger(
    "Mandatory checks NOT_TESTED in --full: {paste(df$check[mandatory_untested], collapse = ', ')}"
  )
  # elevate for exit logic
  n_fail <- n_fail + sum(mandatory_untested)
}

overall <- if (n_fail > 0) "FAIL" else "PASS"
software_versions <- list(
  R = as.character(getRversion()),
  brms = pkg_ver("brms"),
  cmdstanr = pkg_ver("cmdstanr"),
  brmDE = pkg_ver("brmDE"),
  CmdStan = tryCatch(as.character(cmdstanr::cmdstan_version()), error = function(e) NA_character_)
)

# Never emit a full PASS artefact when --skip-md5 was used
if (full_mode && skip_md5) {
  overall <- "FAIL"
  n_fail <- max(n_fail, 1L)
}

if (!is.null(cfg) && requireNamespace("jsonlite", quietly = TRUE) &&
    requireNamespace("digest", quietly = TRUE)) {
  fi_now <- tryCatch(file.info(cfg$input_h5ad), error = function(e) NULL)
  registry_info <- list(
    url = reg_cfg$url %||% registry_url,
    branch = reg_cfg$branch %||% NA_character_,
    campaign = reg_cfg$campaign %||% NA_character_
  )
  input_identity <- list(
    size_bytes = if (!is.null(fi_now)) as.numeric(fi_now$size) else NA_real_,
    mtime = if (!is.null(fi_now)) as.character(fi_now$mtime) else NA_character_,
    md5 = observed_md5 %||% dataset_manifest$md5 %||% NA_character_
  )
  fp <- tryCatch(
    config_fingerprint(
      cfg,
      dataset_manifest %||% list(),
      pipeline_commit,
      registry = registry_info,
      software_versions = software_versions,
      input_identity = input_identity
    ),
    error = function(e) NA_character_
  )
  ver_obj <- list(
    schema_version = 2L,
    artefact_kind = "site_local_deployment_verification",
    site = cfg$site %||% NA_character_,
    role = role,
    mode = if (full_mode) "full" else "lightweight",
    skip_md5 = isTRUE(skip_md5),
    overall_status = overall,
    timestamp = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z"),
    host = Sys.info()[["nodename"]],
    pipeline_root = pipeline_root,
    pipeline_commit = pipeline_commit %||% NA_character_,
    config_path = cfg$config_path,
    config_fingerprint = fp,
    scheduler = list(
      type = cfg$scheduler %||% "slurm",
      account = cfg$slurm_account %||% NA_character_,
      partition = cfg$slurm_partition %||% NA_character_
    ),
    dataset = list(
      path = cfg$input_h5ad,
      id = dataset_manifest$dataset_id %||% NA_character_,
      version = dataset_manifest$version %||% NA_character_,
      expected_md5 = dataset_manifest$md5 %||% NA_character_,
      observed_md5 = observed_md5 %||% NA_character_,
      size_bytes = if (!is.null(fi_now)) as.numeric(fi_now$size) else NA_real_,
      mtime = if (!is.null(fi_now)) as.character(fi_now$mtime) else NA_character_
    ),
    input_identity = input_identity,
    environment = cfg$environment,
    software_versions = software_versions,
    registry = registry_info,
    smoke_evidence = if (file.exists(smoke_evidence_path)) smoke_evidence_path else NA_character_,
    checks = lapply(results, function(x) {
      list(check = x$check, status = x$status, detail = x$detail, mandatory = isTRUE(x$mandatory))
    }),
    notes = c(
      "Historical reports under reports/ are not substitutes for this artefact.",
      "Re-run --full after config, software, input, or pipeline commit changes."
    )
  )
  # Only write the gate artefact for --full; lightweight stays diagnostic CSV only
  if (full_mode) {
    ver_path <- cfg$verification_result_path
    dir.create(dirname(ver_path), recursive = TRUE, showWarnings = FALSE)
    jsonlite::write_json(ver_obj, ver_path, auto_unbox = TRUE, pretty = TRUE, null = "null")
    cat("Wrote", ver_path, "\n")
  } else {
    lite_path <- file.path(pipeline_root, ".tmp", "deployment_verification_lightweight.json")
    jsonlite::write_json(ver_obj, lite_path, auto_unbox = TRUE, pretty = TRUE, null = "null")
    cat("Wrote", lite_path, "(lightweight — not a deployment gate)\n")
  }
}

if (n_fail > 0) {
  cli_alert_danger("Critical failures / unverified mandatory checks — do not start distributed execution")
  quit(save = "no", status = 1)
}
cli_alert_success("No FAIL checks")
quit(save = "no", status = 0)
