# Thin YAML config loader for the posteriorHCA HPC pipeline.
# Scientific model settings live in dynamic_tar_script.R, not here.

`%||%` <- function(a, b) if (!is.null(a)) a else b

default_pipeline_root <- function() {
  env <- Sys.getenv("POSTERIOR_HCA_PIPELINE_ROOT", unset = "")
  if (nzchar(env)) {
    return(normalizePath(env, winslash = "/", mustWork = FALSE))
  }
  args <- commandArgs(trailingOnly = FALSE)
  file_arg <- grep("^--file=", args, value = TRUE)
  if (length(file_arg) == 1L) {
    d <- dirname(normalizePath(sub("^--file=", "", file_arg), mustWork = FALSE))
    if (basename(d) == "functions") {
      return(normalizePath(dirname(d), winslash = "/", mustWork = FALSE))
    }
    return(normalizePath(d, winslash = "/", mustWork = FALSE))
  }
  normalizePath(".", winslash = "/", mustWork = FALSE)
}

is_placeholder <- function(x) {
  if (is.null(x) || length(x) == 0L) return(TRUE)
  if (!is.character(x)) return(FALSE)
  grepl("^<.*>$", x) || identical(x, "TODO") || !nzchar(x)
}

#' Normalise optional pilot gene_list; empty / null → NULL.
normalise_gene_list <- function(x) {
  if (is.null(x)) return(NULL)
  x <- as.character(unlist(x, use.names = FALSE))
  x <- x[!is.na(x) & nzchar(x)]
  if (!length(x)) NULL else x
}

load_pipeline_config <- function(config_path, validate = TRUE) {
  if (!requireNamespace("yaml", quietly = TRUE)) {
    stop("Package 'yaml' is required. Install with install.packages('yaml').", call. = FALSE)
  }
  config_path <- normalizePath(config_path, winslash = "/", mustWork = TRUE)
  raw <- yaml::read_yaml(config_path)

  pipeline_root <- raw$pipeline_root %||% default_pipeline_root()
  if (is_placeholder(pipeline_root)) {
    pipeline_root <- default_pipeline_root()
  }
  pipeline_root <- normalizePath(pipeline_root, winslash = "/", mustWork = FALSE)

  mp <- raw$manifest %||% file.path(pipeline_root, "config", "cell_type_manifest.csv")
  if (!grepl("^/", mp) && !grepl("^[A-Za-z]:", mp)) {
    mp <- file.path(pipeline_root, mp)
  }

  cfg <- list(
    config_path = config_path,
    site = raw$site %||% NA_character_,
    pipeline_root = pipeline_root,
    input_h5ad = raw$input$h5ad,
    output_root = raw$output$root,
    version_prefix = raw$output$version_prefix %||% "V2A",
    store_name = raw$targets$store_name %||% "_targets",
    tar_cue_mode = raw$targets$cue_mode %||% "never",
    use_crew = isTRUE(raw$targets$use_crew %||% TRUE),
    slurm_account = raw$slurm$account,
    slurm_partition = raw$slurm$partition,
    slurm_extra_script_lines = raw$slurm$extra_script_lines %||% character(),
    controllers = raw$controllers %||% list(),
    watchdog = raw$watchdog %||% list(
      idle_minutes = 120,
      poll_seconds = 600,
      max_restarts = 3
    ),
    gene_list = normalise_gene_list(raw$pilot$gene_list),
    pilot_cell_type = raw$pilot$cell_type %||% NULL,
    manifest_path = mp,
    r_env = raw$r_env %||% list(),
    raw = raw
  )

  if (isTRUE(validate)) {
    val <- validate_pipeline_config(cfg, strict_paths = FALSE)
    for (w in val$warnings) warning(w, call. = FALSE)
    if (!val$ok) {
      stop(paste(val$problems, collapse = "\n"), call. = FALSE)
    }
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

  for (nm in c("elastic_mini", "elastic_multi_cores", "elastic_big_mem")) {
    if (is.null(cfg$controllers[[nm]])) {
      problems <- c(problems, paste0("controllers.", nm, " is required"))
    }
  }
  if (!is.null(cfg$controllers$elastic_big_30_cores)) {
    warnings <- c(
      warnings,
      "controllers.elastic_big_30_cores is unused and should be removed from config"
    )
  }

  if (!file.exists(cfg$pipeline_root)) {
    warnings <- c(warnings, paste0("pipeline_root not found: ", cfg$pipeline_root))
  }

  list(ok = length(problems) == 0L, problems = problems, warnings = warnings)
}

cell_type_output_dir <- function(cfg, cell_type) {
  file.path(cfg$output_root, paste0(cfg$version_prefix, "_", make.names(cell_type)))
}

#' Prefer a cluster-reachable IP for crew/mirai listen address.
#' Override with env POSTERIOR_HCA_CREW_HOST when needed.
#'
#' Phoenix compute nodes may expose link-local USB NICs first (169.254.*) and
#' name InfiniBand `ibs1` rather than `ib0`. Never advertise 169.254/16.
crew_listen_host <- function(site = NULL) {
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
  keep <- !grepl("^169\\.254\\.", as.character(ips))
  ips2 <- ips[keep]
  if (!length(ips2)) {
    return(unname(ips[[1L]]))
  }
  # Site-specific fabric preference (Phoenix IB / Ethernet ranges)
  if (is.null(site) || identical(site, "phoenix")) {
    for (pat in c("^10\\.34\\.41\\.", "^10\\.34\\.33\\.", "^10\\.34\\.")) {
      hit <- grepl(pat, as.character(ips2))
      if (any(hit)) {
        return(unname(ips2[[which(hit)[[1L]]]]))
      }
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
  act <- cfg$r_env$activate %||% NULL
  if (!is.null(act) && !is_placeholder(act) && nzchar(act)) {
    lines <- c(
      lines,
      paste0("source ", act),
      "export R_MAKEVARS_USER=/dev/null",
      "export R_PROFILE_USER=/dev/null"
    )
  }
  extra <- cfg$slurm_extra_script_lines %||% character()
  if (length(extra)) {
    lines <- c(lines, as.character(extra))
  }
  if (!length(lines)) {
    stop("slurm script lines are empty; set slurm.account and/or r_env.activate", call. = FALSE)
  }
  paste(lines, collapse = "\n")
}

#' Pilot detection: path/prefix markers or a non-empty gene_list / pilot cell_type.
#' An empty `pilot:` YAML block must NOT mark a production campaign as pilot.
is_pilot_campaign <- function(cfg) {
  grepl("PILOT|pilot", cfg$output_root %||% "") ||
    grepl("PILOT|pilot", cfg$version_prefix %||% "") ||
    !is.null(cfg$gene_list) ||
    (!is.null(cfg$pilot_cell_type) && nzchar(as.character(cfg$pilot_cell_type)[[1]]))
}

validate_pilot_config <- function(cfg, cell_type_list) {
  if (!is_pilot_campaign(cfg)) {
    return(list(ok = TRUE, problems = character(), is_pilot = FALSE))
  }
  problems <- character()
  if (is.null(cfg$gene_list) || !length(cfg$gene_list)) {
    problems <- c(problems, "pilot.gene_list must be a non-empty explicit gene list")
  }
  if (length(cell_type_list) != 1L) {
    problems <- c(problems, "pilot runs must select exactly one cell type")
  }
  pct <- cfg$pilot_cell_type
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
