# Load YAML pipeline config and resolve portable paths.
# Used by batch_run.R and dynamic_tar_script.R.

`%||%` <- function(a, b) if (!is.null(a)) a else b

pipeline_script_dir <- function() {
  args <- commandArgs(trailingOnly = FALSE)
  file_arg <- grep("^--file=", args, value = TRUE)
  if (length(file_arg) == 1L) {
    return(dirname(normalizePath(sub("^--file=", "", file_arg), mustWork = FALSE)))
  }
  if (sys.nframe() > 0L) {
    for (i in seq_len(sys.nframe())) {
      f <- sys.frame(i)$ofile
      if (!is.null(f)) {
        return(dirname(normalizePath(f, mustWork = FALSE)))
      }
    }
  }
  normalizePath(".", winslash = "/", mustWork = FALSE)
}

default_pipeline_root <- function() {
  env <- Sys.getenv("POSTERIOR_HCA_PIPELINE_ROOT", unset = "")
  if (nzchar(env)) {
    return(normalizePath(env, winslash = "/", mustWork = FALSE))
  }
  # Prefer repository root (parent of functions/ when this file is sourced).
  here <- pipeline_script_dir()
  if (basename(here) == "functions") {
    return(normalizePath(dirname(here), winslash = "/", mustWork = FALSE))
  }
  if (file.exists(file.path(here, "dynamic_tar_script.R"))) {
    return(normalizePath(here, winslash = "/", mustWork = FALSE))
  }
  normalizePath(".", winslash = "/", mustWork = FALSE)
}

require_yaml <- function() {
  if (!requireNamespace("yaml", quietly = TRUE)) {
    stop(
      "Package 'yaml' is required to load pipeline config. ",
      "Install with install.packages('yaml').",
      call. = FALSE
    )
  }
}

is_placeholder <- function(x) {
  if (is.null(x) || length(x) == 0L) return(TRUE)
  if (!is.character(x)) return(FALSE)
  grepl("^<.*>$", x) || identical(x, "TODO") || !nzchar(x)
}

load_pipeline_config <- function(config_path, validate = TRUE) {
  require_yaml()
  config_path <- normalizePath(config_path, winslash = "/", mustWork = TRUE)
  raw <- yaml::read_yaml(config_path)

  pipeline_root <- raw$pipeline_root %||% default_pipeline_root()
  if (is_placeholder(pipeline_root)) {
    pipeline_root <- default_pipeline_root()
  }
  pipeline_root <- normalizePath(pipeline_root, winslash = "/", mustWork = FALSE)

  fun_dir <- file.path(pipeline_root, "functions")
  resolve_helper <- function(name) {
    p <- file.path(fun_dir, name)
    normalizePath(p, winslash = "/", mustWork = FALSE)
  }

  cfg <- list(
    config_path = config_path,
    site = raw$site %||% NA_character_,
    pipeline_root = pipeline_root,
    input_h5ad = raw$input$h5ad %||% raw$input_h5ad,
    output_root = raw$output$root %||% raw$output_root,
    version_prefix = raw$output$version_prefix %||% "V2A",
    store_name = raw$targets$store_name %||% "_targets",
    tar_cue_mode = raw$targets$cue_mode %||% "never",
    use_crew = isTRUE(raw$targets$use_crew %||% TRUE),
    slurm_account = raw$slurm$account %||% NA_character_,
    slurm_partition = raw$slurm$partition %||% NULL,
    slurm_extra_script_lines = raw$slurm$extra_script_lines %||% character(),
    controllers = raw$controllers %||% list(),
    watchdog = raw$watchdog %||% list(
      idle_minutes = 120,
      poll_seconds = 600,
      max_restarts = 3
    ),
    model = list(
      chains = as.integer(raw$model$chains %||% 2L),
      cores = as.integer(raw$model$cores %||% raw$model$fitting_cores %||% 8L),
      draws_warmup = as.integer(raw$model$draws_warmup %||% 400L),
      draws_sampling = as.integer(raw$model$draws_sampling %||% 500L),
      adapt_delta = raw$model$adapt_delta %||% 0.8,
      max_treedepth = as.integer(raw$model$max_treedepth %||% 10L),
      use_dispersion_prior = isTRUE(raw$model$use_dispersion_prior %||% FALSE),
      coefficient_prior_scale = raw$model$coefficient_prior_scale %||% 1.4,
      coefficient_prior_df = as.integer(raw$model$coefficient_prior_df %||% 3L),
      shape_prior_df = as.integer(raw$model$shape_prior_df %||% 3L),
      # retained alias for older configs
      fitting_cores = as.integer(raw$model$cores %||% raw$model$fitting_cores %||% 8L)
    ),
    pilot = list(
      gene_limit = raw$pilot$gene_limit %||% NULL,
      gene_list = raw$pilot$gene_list %||% NULL,
      cell_type = raw$pilot$cell_type %||% NULL
    ),
    manifest_path = {
      mp <- raw$manifest %||% file.path(pipeline_root, "config", "cell_type_manifest.csv")
      if (!grepl("^/", mp) && !grepl("^[A-Za-z]:", mp)) {
        mp <- file.path(pipeline_root, mp)
      }
      mp
    },
    helpers = list(
      edit_covariates = resolve_helper("edit_covariates.R"),
      remove_unwanted_effect = resolve_helper("remove_unwanted_effect.R"),
      get_adjusted_matrix = resolve_helper("get_adjusted_matrix.R"),
      fit_to_age_monotonic_changes = resolve_helper("fit_to_age_monotonic_changes.R"),
      fit_to_sex_differ_at_decades = resolve_helper("fit_to_sex_differ_at_decades.R"),
      model_spec = resolve_helper("model_spec.R"),
      adjust_expression = resolve_helper("adjust_expression.R"),
      watchdog_tar_make = resolve_helper("watchdog_tar_make.R")
    ),
    r_env = raw$r_env %||% list(),
    notes = raw$notes %||% character(),
    raw = raw
  )

  if (isTRUE(validate)) {
    validate_pipeline_config(cfg, strict_paths = FALSE)
  }
  cfg
}

validate_pipeline_config <- function(cfg, strict_paths = FALSE) {
  problems <- character()
  warnings <- character()

  if (is_placeholder(cfg$input_h5ad)) {
    problems <- c(problems, "input.h5ad is a placeholder or missing")
  } else if (!file.exists(cfg$input_h5ad)) {
    msg <- paste0("input.h5ad not found: ", cfg$input_h5ad)
    if (strict_paths) problems <- c(problems, msg) else warnings <- c(warnings, msg)
  }

  if (is_placeholder(cfg$output_root)) {
    problems <- c(problems, "output.root is a placeholder or missing")
  }

  if (isTRUE(cfg$use_crew) && is_placeholder(cfg$slurm_account)) {
    problems <- c(problems, "slurm.account is required when targets.use_crew is true")
  }

  for (nm in names(cfg$helpers)) {
    if (!file.exists(cfg$helpers[[nm]])) {
      warnings <- c(warnings, paste0("helper missing: ", cfg$helpers[[nm]]))
    }
  }

  if (!file.exists(cfg$pipeline_root)) {
    warnings <- c(warnings, paste0("pipeline_root not found: ", cfg$pipeline_root))
  }

  list(ok = length(problems) == 0L, problems = problems, warnings = warnings)
}

cell_type_output_dir <- function(cfg, cell_type) {
  storage <- make.names(cell_type)
  file.path(
    cfg$output_root,
    paste0(cfg$version_prefix, "_", storage)
  )
}

#' Prefer a cluster-reachable IP for crew/mirai listen address on Phoenix.
#' Override with env POSTERIOR_HCA_CREW_HOST when needed.
#'
#' Compute nodes may expose link-local USB NICs first (169.254.*) and name
#' InfiniBand `ibs1` rather than `ib0`. Never advertise 169.254/16.
crew_listen_host <- function() {
  env <- Sys.getenv("POSTERIOR_HCA_CREW_HOST", unset = "")
  if (nzchar(env)) {
    return(env)
  }
  ips <- tryCatch(nanonext::ip_addr(), error = function(e) character())
  if (!length(ips)) {
    return(NULL)
  }
  nm <- names(ips)
  if (!is.null(nm)) {
    ib <- grep("^ib", nm, value = TRUE)
    if (length(ib) && nzchar(ips[[ib[[1L]]]])) {
      return(unname(ips[[ib[[1L]]]]))
    }
  }
  # Drop link-local / APIPA
  keep <- !grepl("^169\\.254\\.", as.character(ips))
  ips2 <- ips[keep]
  if (!length(ips2)) {
    return(unname(ips[[1L]]))
  }
  # Prefer Phoenix IB fabric then Ethernet fabric
  for (pat in c("^10\\.34\\.41\\.", "^10\\.34\\.33\\.", "^10\\.34\\.")) {
    hit <- grepl(pat, as.character(ips2))
    if (any(hit)) {
      return(unname(ips2[[which(hit)[[1L]]]]))
    }
  }
  unname(ips2[[1L]])
}

slurm_script_lines <- function(cfg) {
  lines <- character()
  if (!is_placeholder(cfg$slurm_account)) {
    lines <- c(lines, paste0("#SBATCH -A ", cfg$slurm_account))
  }
  if (!is.null(cfg$slurm_partition) && !is_placeholder(cfg$slurm_partition)) {
    lines <- c(lines, paste0("#SBATCH -p ", cfg$slurm_partition))
  }
  lines <- c(lines, "#SBATCH --export=ALL")
  # Ensure crew workers activate the same isolated R env as the master
  act <- cfg$r_env$activate %||% cfg$raw$r_env$activate %||% NULL
  if (!is.null(act) && !is_placeholder(act) && nzchar(act)) {
    lines <- c(
      lines,
      paste0("source ", act),
      "export R_MAKEVARS_USER=/dev/null",
      # Ignore user ~/.Rprofile on workers (can alter libPaths / delay dial)
      "export R_PROFILE_USER=/dev/null"
    )
  }
  extra <- cfg$slurm_extra_script_lines %||% character()
  if (length(extra)) {
    lines <- c(lines, as.character(extra))
  }
  if (!length(lines)) {
    lines <- "#SBATCH -A <ACCOUNT>"
  }
  paste(lines, collapse = "\n")
}

#' Fail-closed pilot configuration checks (Phase 2C).
validate_pilot_config <- function(cfg, cell_type_list) {
  problems <- character()
  is_pilot <- grepl("PILOT|pilot", cfg$output_root %||% "") ||
    grepl("PILOT|pilot", cfg$version_prefix %||% "") ||
    !is.null(cfg$raw$pilot)
  if (!isTRUE(is_pilot)) {
    return(list(ok = TRUE, problems = character(), is_pilot = FALSE))
  }
  gl <- cfg$pilot$gene_list %||% cfg$raw$pilot$gene_list
  lim <- cfg$pilot$gene_limit %||% cfg$raw$pilot$gene_limit
  pct <- cfg$pilot$cell_type %||% cfg$raw$pilot$cell_type
  if (is.null(gl) || !length(gl) || all(!nzchar(as.character(gl)))) {
    problems <- c(problems, "pilot.gene_list must be a non-empty explicit gene list")
  }
  if (is.null(lim) || !is.finite(as.numeric(lim)) || as.numeric(lim) <= 0) {
    problems <- c(problems, "pilot.gene_limit must be a positive number")
  }
  if (length(cell_type_list) != 1L) {
    problems <- c(problems, "pilot runs must select exactly one cell type")
  }
  if (!is.null(pct) && nzchar(as.character(pct)[[1]]) &&
      length(cell_type_list) == 1L &&
      !identical(as.character(cell_type_list[[1]]), as.character(pct))) {
    problems <- c(
      problems,
      paste0(
        "requested cell type '", cell_type_list[[1]],
        "' != pilot.cell_type '", pct, "'"
      )
    )
  }
  workers <- cfg$controllers$elastic_multi_cores$workers %||% Inf
  if (is.finite(as.numeric(workers)) && as.numeric(workers) > 4) {
    problems <- c(problems, "pilot elastic_multi_cores.workers must be <= 4")
  }
  list(ok = !length(problems), problems = problems, is_pilot = TRUE)
}

controller_defaults <- function() {
  list(
    elastic_mini = list(
      workers = 500L, tasks_max = 200L, seconds_idle = 600, seconds_interval = 10,
      crashes_max = 7L, memory_gigabytes_required = c(20, 40, 80, 160),
      cpus_per_task = 1L, time_minutes = c(240, 240, 240, 240, 1440, 1440)
    ),
    elastic_multi_cores = list(
      workers = 256L, tasks_max = 25L, seconds_idle = 300, seconds_interval = 10,
      crashes_max = 7L, memory_gigabytes_required = c(20, 40, 80, 160),
      # Match model.cores = 8 (2 chains × 4 threads)
      cpus_per_task = 8L, time_minutes = c(240, 240, 240, 240, 1440, 1440)
    ),
    elastic_big_mem = list(
      workers = 150L, tasks_max = 20L, seconds_idle = 30, seconds_interval = 10,
      crashes_max = 5L, memory_gigabytes_required = c(80, 160),
      cpus_per_task = 2L, time_minutes = c(240, 240, 240, 240, 1440, 1440)
    ),
    elastic_big_30_cores = list(
      workers = 150L, tasks_max = 20L, seconds_idle = 30, seconds_interval = 10,
      crashes_max = 5L, memory_gigabytes_required = c(160, 200, 400),
      cpus_per_task = 30L, time_minutes = c(240, 240, 240, 240, 1440, 1440)
    )
  )
}

merge_controller <- function(name, override = NULL) {
  base <- controller_defaults()[[name]]
  if (is.null(base)) stop("Unknown controller: ", name, call. = FALSE)
  if (is.null(override)) return(base)
  for (nm in names(override)) {
    base[[nm]] <- override[[nm]]
  }
  base
}
