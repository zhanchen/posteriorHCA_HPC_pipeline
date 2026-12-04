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
    record(
      "environment_identity", "WARNING",
      paste0("expected=", expect_name, " active=UNKNOWN (source activation script)")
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

# Isolation from legacy libs
legacy_hit <- grepl("R_env|local/RLibs$|/users/.*/R/", .libPaths(), ignore.case = TRUE)
r46_hit <- grepl("RLibs_R46_brmDE|R46_brmDE", .libPaths())
if (any(legacy_hit) && !any(r46_hit)) {
  record("r_lib_isolation", "FAIL", paste(.libPaths(), collapse = " | "), mandatory = TRUE)
} else if (any(legacy_hit)) {
  record("r_lib_isolation", "WARNING", paste("legacy path still visible:", paste(.libPaths()[legacy_hit], collapse = "; ")))
} else if (any(r46_hit) || (!is.null(cfg) && any(grepl(cfg$environment$r_libs %||% "NOPE", .libPaths(), fixed = TRUE)))) {
  record("r_lib_isolation", "PASS", paste(.libPaths(), collapse = " | "), mandatory = TRUE)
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
      record(
        paste0("pkg_", p),
        if (ok) "WARNING" else "FAIL",
        paste(detail, "(missing brmDE_SOURCE_SHA.txt / RemoteSha)"),
        mandatory = !ok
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
    for (i in seq_len(nrow(ev))) {
      pkg <- ev$package[[i]]
      expect <- ev$r46_validated[[i]]
      if (!nzchar(expect) || is.na(expect) || expect %in% c("NA", "see_notes")) next
      if (pkg %in% c("R", "CmdStan")) next
      got <- pkg_ver(pkg)
      if (!is.na(got) && !identical(got, as.character(expect))) {
        drift <- c(drift, sprintf("%s have=%s expect=%s", pkg, got, expect))
      }
    }
    if (length(drift)) {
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

  # MD5 against canonical manifest
  expect_md5 <- dataset_manifest$md5 %||% ""
  do_md5 <- full_mode && !skip_md5
  if (!nzchar(expect_md5)) {
    record(
      "input_md5",
      if (full_mode) "FAIL" else "NOT_TESTED",
      "expected md5 empty in config/input_dataset.yml — establish from canonical file on compute",
      mandatory = full_mode
    )
  } else if (!do_md5) {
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
        record(
          "input_md5", "FAIL",
          "refusing large-file MD5 on login node — run --full on compute/data-transfer or populate checksum cache",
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

  # Lightweight H5AD structure (no matrix realisation)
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
  } else {
    record("h5ad_structure", "WARNING", "rhdf5 not available")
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

if (scheduler_smoke) {
  cli_h2("Scheduler smoke (authorised)")
  si <- tryCatch(
    system2("sinfo", c("-h", "-o", "%P %a %c %m"), stdout = TRUE, stderr = TRUE),
    error = function(e) character()
  )
  if (length(si)) {
    record("sinfo_smoke", "PASS", paste(head(si, 3), collapse = " || "), mandatory = full_mode)
  } else {
    record("sinfo_smoke", "FAIL", "sinfo returned empty", mandatory = full_mode)
  }
  if (identical(Sys.getenv("POSTERIOR_HCA_ALLOW_SBATCH_SMOKE"), "1")) {
    record(
      "sbatch_smoke", "WARNING",
      "POSTERIOR_HCA_ALLOW_SBATCH_SMOKE=1 set — interactive submit not automated here"
    )
  } else {
    record(
      "master_worker_env",
      if (full_mode) "NOT_TESTED" else "WARNING",
      "live master/worker/CmdStan/crew smoke requires authorised Slurm jobs (see docs/deployment.md)",
      mandatory = FALSE
    )
  }
} else {
  record("scheduler_smoke", "NOT_TESTED", "pass --scheduler-smoke or --full")
  record("master_worker_env", "NOT_TESTED", "authorised smoke not requested")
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

if (!is.null(cfg) && requireNamespace("jsonlite", quietly = TRUE) &&
    requireNamespace("digest", quietly = TRUE)) {
  fp <- tryCatch(
    config_fingerprint(cfg, dataset_manifest %||% list(), pipeline_commit),
    error = function(e) NA_character_
  )
  ver_obj <- list(
    schema_version = 1L,
    site = cfg$site %||% NA_character_,
    role = role,
    mode = if (full_mode) "full" else "lightweight",
    overall_status = overall,
    timestamp = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z"),
    host = Sys.info()[["nodename"]],
    pipeline_root = pipeline_root,
    pipeline_commit = pipeline_commit %||% NA_character_,
    config_path = cfg$config_path,
    config_fingerprint = fp,
    dataset = list(
      path = cfg$input_h5ad,
      id = dataset_manifest$dataset_id %||% NA_character_,
      version = dataset_manifest$version %||% NA_character_,
      expected_md5 = dataset_manifest$md5 %||% NA_character_
    ),
    environment = cfg$environment,
    software_versions = software_versions,
    registry = list(
      url = reg_cfg$url %||% registry_url,
      branch = reg_cfg$branch %||% NA_character_,
      campaign = reg_cfg$campaign %||% NA_character_
    ),
    checks = lapply(results, function(x) {
      list(check = x$check, status = x$status, detail = x$detail, mandatory = isTRUE(x$mandatory))
    })
  )
  ver_path <- cfg$verification_result_path
  dir.create(dirname(ver_path), recursive = TRUE, showWarnings = FALSE)
  jsonlite::write_json(ver_obj, ver_path, auto_unbox = TRUE, pretty = TRUE)
  cat("Wrote", ver_path, "\n")
}

if (n_fail > 0) {
  cli_alert_danger("Critical failures / unverified mandatory checks — do not start distributed execution")
  quit(save = "no", status = 1)
}
cli_alert_success("No FAIL checks")
quit(save = "no", status = 0)
