#!/usr/bin/env Rscript
# Environment and connectivity preflight (Phase 1 / Phase 3A / 3B.1).
# Safe static checks by default. Scheduler smoke tests require --scheduler-smoke.
# Registry write verification requires --registry-write-test (real commit+push
# to an isolated test campaign) and is a **control-plane** requirement.
#
# Roles:
#   --role control  (default) login/workflow node with GitHub egress
#   --role compute  offline execution node; GitHub FAIL expected / not required
#
# Exit status: 0 = no FAIL (WARNINGs allowed); 1 = one or more FAIL.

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
scheduler_smoke <- flag("--scheduler-smoke")
registry_write_test <- flag("--registry-write-test")
pipeline_url <- arg_value(
  "--pipeline-url",
  Sys.getenv(
    "POSTERIOR_HCA_PIPELINE_URL",
    unset = "git@github.com:zhanchen/posteriorHCA_HPC_pipeline.git"
  )
)
expect_file <- arg_value(
  "--expect-versions",
  NULL
)

pipeline_root <- {
  fa <- grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE)
  if (length(fa) == 1L) {
    dirname(dirname(normalizePath(sub("^--file=", "", fa))))
  } else {
    normalizePath(".", winslash = "/", mustWork = FALSE)
  }
}
source(file.path(pipeline_root, "functions", "load_registry_config.R"))
reg_cfg <- tryCatch(
  load_registry_config(
    pipeline_root = pipeline_root,
    site_config_path = config_path %||% file.path(pipeline_root, "config", "phoenix.yml"),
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

results <- list()
record <- function(name, status, detail = "") {
  status <- toupper(status)
  stopifnot(status %in% c("PASS", "FAIL", "WARNING"))
  results[[length(results) + 1L]] <<- list(
    check = name, status = status, detail = paste(detail, collapse = " ")
  )
  col <- switch(status, PASS = "green", FAIL = "red", WARNING = "yellow")
  cli_text("{.emph {name}}: {.emph {status}} {detail}")
}

cli_h1("Environment / connectivity check (Phase 3A / 3B.1)")
cat("host:", Sys.info()[["nodename"]], "\n")
cat("user:", Sys.getenv("USER"), "\n")
cat("time:", as.character(Sys.time()), "\n")
cat("SLURM_JOB_ID:", Sys.getenv("SLURM_JOB_ID", unset = "none"), "\n")
cat("pipeline_root:", pipeline_root, "\n")
cat("role:", role, "\n")
if (!is.null(reg_cfg)) {
  cat("registry.url:", reg_cfg$url, "\n")
  cat("registry.campaign:", reg_cfg$campaign, "\n")
}
is_login <- grepl("log", Sys.info()[["nodename"]], ignore.case = TRUE)
if (identical(role, "control")) {
  if (is_login) {
    record("control_node", "PASS", paste("login/workflow host", Sys.info()[["nodename"]]))
  } else {
    record(
      "control_node",
      "WARNING",
      "control role on non-login host — confirm GitHub egress before coordinating"
    )
  }
} else {
  if (is_login) {
    record("compute_node", "WARNING", "compute role on login host (unusual)")
  } else {
    record("compute_node", "PASS", Sys.info()[["nodename"]])
  }
}

# --- R + packages ----------------------------------------------------------
cli_h2("R")
cat(R.version.string, "\n")
cat("libPaths:\n")
writeLines(paste0("  - ", .libPaths()))
rv <- getRversion()
if (rv >= "4.6.0") {
  record("R_version", "PASS", as.character(rv))
} else {
  record("R_version", "FAIL", paste("need >= 4.6.0, have", rv))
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
    record(paste0("pkg_", p), "FAIL", "NOT_INSTALLED")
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
        paste(detail, "(missing brmDE_SOURCE_SHA.txt / RemoteSha)")
      )
      next
    }
    detail <- paste(detail, "sha=", sha)
    ok <- ok && startsWith(sha, pin$sha_prefix)
  }
  record(paste0("pkg_", p), if (ok) "PASS" else "FAIL", detail)
}

pkgs <- c(
  "targets", "tarchetypes", "crew", "crew.cluster", "callr", "brms",
  "cmdstanr", "yaml", "zellkonverter", "HDF5Array",
  "tidySummarizedExperiment", "tidybulk", "qs2", "cli", "glue",
  "rhdf5", "SummarizedExperiment", "tidytargets", "nanonext", "dplyr"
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
    record("brmDE_exports", "FAIL", paste(missing, collapse = ", "))
  } else {
    record("brmDE_exports", "PASS", paste(want, collapse = ", "))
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
      record("version_pin_drift", "FAIL", paste(drift, collapse = "; "))
    } else {
      record("version_pin_drift", "PASS", basename(expect_file))
    }
  }
}

# --- CmdStan ---------------------------------------------------------------
cli_h2("CmdStan")
if (requireNamespace("cmdstanr", quietly = TRUE)) {
  path <- tryCatch(cmdstanr::cmdstan_path(), error = function(e) NA_character_)
  ver <- tryCatch(as.character(cmdstanr::cmdstan_version()), error = function(e) conditionMessage(e))
  cat("  cmdstan_path:", path, "\n")
  cat("  cmdstan_version:", ver, "\n")
  if (is.character(path) && dir.exists(path) && identical(ver, "2.40.0")) {
    record("cmdstan", "PASS", paste(path, ver))
  } else if (is.character(path) && dir.exists(path)) {
    record("cmdstan", "WARNING", paste("path ok but version", ver, "(expected 2.40.0)"))
  } else {
    record("cmdstan", "FAIL", paste(path, ver))
  }
  # Compiler presence (runtime compatibility)
  cxx <- Sys.getenv("CXX", unset = "")
  cc <- Sys.which("g++")
  if (nzchar(cxx) || nzchar(cc)) {
    record("compiler", "PASS", paste("CXX=", cxx, "g++=", cc))
  } else {
    record("compiler", "WARNING", "no CXX/g++ visible in this shell")
  }
} else {
  record("cmdstan", "FAIL", "cmdstanr not installed")
}

# --- Paths / dataset -------------------------------------------------------
cli_h2("Filesystem / config")
if (!is.null(config_path)) {
  if (!grepl("^/", config_path) && !file.exists(config_path)) {
    alt <- file.path(pipeline_root, config_path)
    if (file.exists(alt)) config_path <- alt
  }
  source(file.path(pipeline_root, "functions", "load_pipeline_config.R"))
  cfg <- load_pipeline_config(config_path, validate = FALSE)
  cat("  config:", cfg$config_path, "\n")
  if (file.exists(cfg$input_h5ad)) {
    info <- file.info(cfg$input_h5ad)
    record(
      "input_dataset",
      "PASS",
      sprintf("%s size=%s mtime=%s", cfg$input_h5ad, info$size, info$mtime)
    )
  } else {
    record("input_dataset", "FAIL", paste("missing", cfg$input_h5ad))
  }
  out_root <- cfg$output_root
  if (dir.exists(out_root)) {
    testfile <- file.path(out_root, paste0(".write_test_", Sys.getpid()))
    ok_write <- tryCatch({
      writeLines("ok", testfile)
      unlink(testfile)
      TRUE
    }, error = function(e) FALSE)
    record("output_writable", if (ok_write) "PASS" else "FAIL", out_root)
  } else {
    # Try create
    ok_mkdir <- tryCatch({
      dir.create(out_root, recursive = TRUE, showWarnings = FALSE)
      dir.exists(out_root)
    }, error = function(e) FALSE)
    record("output_writable", if (ok_mkdir) "PASS" else "FAIL", out_root)
  }
  tmp <- Sys.getenv("TMPDIR", unset = tempdir())
  testfile <- file.path(tmp, paste0(".tmp_write_", Sys.getpid()))
  ok_tmp <- tryCatch({
    writeLines("ok", testfile)
    unlink(testfile)
    TRUE
  }, error = function(e) FALSE)
  record("tmpdir_writable", if (ok_tmp) "PASS" else "FAIL", tmp)

  v1_roots <- c(
    "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/Nectar/V1",
    "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/NEW_CELL_TYPE"
  )
  for (r in v1_roots) {
    same <- identical(
      normalizePath(cfg$output_root, mustWork = FALSE),
      normalizePath(r, mustWork = FALSE)
    )
    if (same) record("v1_isolation", "FAIL", paste("output equals", r))
  }
} else {
  record("config_paths", "WARNING", "pass --config for dataset/output checks")
}

# Quota / capacity where available
cli_h2("Quota / capacity")
quota_out <- tryCatch(
  system2("quota", stdout = TRUE, stderr = TRUE),
  error = function(e) character()
)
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
if (length(quota_out) && !any(grepl("command not found|No such", quota_out))) {
  record("quota", "WARNING", "quota output present — inspect manually (not parsed)")
} else {
  record("quota", "WARNING", "quota command unavailable or empty")
}

# --- Scheduler (static vs smoke) -------------------------------------------
cli_h2("Scheduler (static)")
slurm_ok <- TRUE
for (cmd in c("sbatch", "squeue", "scancel", "sinfo")) {
  p <- Sys.which(cmd)
  cat(sprintf("  %-8s %s\n", cmd, if (nzchar(p)) p else "NOT_FOUND"))
  if (!nzchar(p)) slurm_ok <- FALSE
}
record("scheduler_bins", if (slurm_ok) "PASS" else "FAIL", "sbatch/squeue/scancel/sinfo")
sq <- tryCatch(
  system2("squeue", c("-u", Sys.getenv("USER"), "-h"), stdout = TRUE, stderr = TRUE),
  error = function(e) conditionMessage(e)
)
cat("  squeue probe:", paste(head(sq, 3), collapse = " | "), "\n")
record("squeue_probe", "PASS", paste(length(sq), "lines"))

if (scheduler_smoke) {
  cli_h2("Scheduler smoke (authorised)")
  # Lightweight allocation probe: sinfo partition visibility only (no job submit
  # unless POSTERIOR_HCA_ALLOW_SBATCH_SMOKE=1)
  si <- tryCatch(system2("sinfo", c("-h", "-o", "%P %a %c %m"), stdout = TRUE, stderr = TRUE),
                 error = function(e) character())
  if (length(si)) {
    record("sinfo_smoke", "PASS", paste(head(si, 3), collapse = " || "))
  } else {
    record("sinfo_smoke", "FAIL", "sinfo returned empty")
  }
  if (identical(Sys.getenv("POSTERIOR_HCA_ALLOW_SBATCH_SMOKE"), "1")) {
    record("sbatch_smoke", "WARNING", "POSTERIOR_HCA_ALLOW_SBATCH_SMOKE=1 set but interactive submit not automated here")
  } else {
    record("sbatch_smoke", "WARNING", "skipped (set POSTERIOR_HCA_ALLOW_SBATCH_SMOKE=1 to enable submit tests)")
  }
} else {
  record("scheduler_smoke", "WARNING", "skipped (pass --scheduler-smoke to enable)")
}

# --- Master/worker consistency notes ---------------------------------------
cli_h2("Master / worker consistency")
act <- file.path(pipeline_root, "scripts/env/activate_R46_phoenix.sh")
if (file.exists(act)) {
  record("activate_script", "PASS", act)
} else {
  record("activate_script", "FAIL", "activate_R46_phoenix.sh missing")
}
crew_host <- file.path(pipeline_root, "functions/crew_listen_host.R")
if (file.exists(crew_host)) {
  record("crew_listen_host", "PASS", "helper present")
} else {
  record("crew_listen_host", "WARNING", "crew_listen_host.R missing")
}
# Crew connectivity cannot be fully validated without submitting workers;
# record environment parity signals only.
record(
  "crew_connectivity",
  "WARNING",
  "static check only; use authorised crew smoke for live connectivity"
)

# --- Git / GitHub authentication (control vs compute) ----------------------
cli_h2("Git / GitHub authentication")
git_cands <- c(
  Sys.getenv("POSTERIOR_HCA_GIT", unset = ""),
  Sys.which("git"),
  file.path(Sys.getenv("CONDA_PREFIX", unset = ""), "bin", "git"),
  "/usr/bin/git"
)
git <- unique(git_cands[nzchar(git_cands) & file.exists(git_cands)])
git <- if (length(git)) git[[1L]] else ""
if (!nzchar(git)) {
  if (identical(role, "control")) {
    record("git_install", "FAIL", "git required on control plane")
  } else {
    record("git_install", "WARNING", "git optional on compute (offline)")
  }
} else {
  gv <- tryCatch(system2(git, "--version", stdout = TRUE), error = function(e) NA_character_)
  record("git_install", "PASS", paste(gv, collapse = " "))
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
  } else if (ssh_blocked) {
    record("github_ssh_auth", "PASS", "GitHub unreachable on compute (expected; offline OK)")
  } else {
    record("github_ssh_auth", "PASS", "no GitHub auth on compute (offline OK)")
  }
  record("pipeline_read", "WARNING", "skipped on compute role")
  record("registry_read", "WARNING", "skipped on compute role (control plane only)")
  record("registry_write", "WARNING", "skipped on compute role")
} else {
  if (ssh_ok) {
    record("github_ssh_auth", "PASS", "SSH auth ok (credentials not printed)")
  } else if (ssh_blocked) {
    record("github_ssh_auth", "FAIL", substr(ssh_txt, 1, 200))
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
      record("pipeline_read", "PASS", substr(pipe_ls[[1L]], 1, 80))
    } else {
      record("pipeline_read", "FAIL", paste(pipe_ls, collapse = " "))
    }
  }

  if (!nzchar(registry_url)) {
    record("registry_url", "FAIL", "registry URL missing (config/registry.yml)")
  } else if (nzchar(git)) {
    reg_ls <- tryCatch(
      system2(git, c("ls-remote", registry_url, "HEAD"), stdout = TRUE, stderr = TRUE),
      error = function(e) conditionMessage(e)
    )
    reg_status <- attr(reg_ls, "status") %||% 0L
    if (identical(as.integer(reg_status), 0L) && length(reg_ls)) {
      record("registry_read", "PASS", substr(paste(reg_ls[[1L]], collapse = " "), 1, 80))
    } else {
      record("registry_read", "FAIL", paste(reg_ls, collapse = " "))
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
        record("registry_write", "FAIL", conditionMessage(e))
        FALSE
      })
      if (isTRUE(ok_write)) {
        record("registry_write", "PASS", "commit+push to campaigns/test/env_write_probes.txt")
      }
    } else {
      record("registry_write", "WARNING", "skipped (pass --registry-write-test)")
    }
  }
}

# --- Summary ---------------------------------------------------------------
cli_h2("Summary")
df <- do.call(rbind, lapply(results, as.data.frame, stringsAsFactors = FALSE))
n_pass <- sum(df$status == "PASS")
n_fail <- sum(df$status == "FAIL")
n_warn <- sum(df$status == "WARNING")
cli_alert_info("PASS={n_pass}  FAIL={n_fail}  WARNING={n_warn}")
out_csv <- file.path(pipeline_root, ".tmp", "phase3a_env_check.csv")
dir.create(dirname(out_csv), recursive = TRUE, showWarnings = FALSE)
utils::write.csv(df, out_csv, row.names = FALSE)
cat("Wrote", out_csv, "\n")

if (n_fail > 0) {
  cli_alert_danger("Critical failures present — do not start distributed execution")
  quit(save = "no", status = 1)
}
cli_alert_success("No FAIL checks")
quit(save = "no", status = 0)
