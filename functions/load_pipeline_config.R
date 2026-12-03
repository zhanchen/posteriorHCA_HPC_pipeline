# Thin YAML config loader. Scientific settings and common controller lifecycle
# knobs live in dynamic_tar_script.R. Site YAML holds paths, script_lines,
# and resource overrides (workers / CPU / memory / time).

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

normalise_gene_list <- function(x) {
  if (is.null(x)) return(NULL)
  x <- as.character(unlist(x, use.names = FALSE))
  x <- x[!is.na(x) & nzchar(x)]
  if (!length(x)) NULL else x
}

#' Normalise YAML multiline script_lines to a single string.
normalise_script_lines <- function(x) {
  if (is.null(x)) return(NULL)
  if (is.character(x) && length(x) == 1L) {
    return(trimws(x, which = "right"))
  }
  paste(as.character(x), collapse = "\n")
}

load_pipeline_config <- function(config_path, validate = TRUE) {
  if (!requireNamespace("yaml", quietly = TRUE)) {
    stop("Package 'yaml' is required.", call. = FALSE)
  }
  config_path <- normalizePath(config_path, winslash = "/", mustWork = TRUE)
  raw <- yaml::read_yaml(config_path)

  pipeline_root <- raw$pipeline_root %||% default_pipeline_root()
  if (is_placeholder(pipeline_root)) pipeline_root <- default_pipeline_root()
  pipeline_root <- normalizePath(pipeline_root, winslash = "/", mustWork = FALSE)

  mp <- raw$manifest %||% file.path(pipeline_root, "config", "cell_type_manifest.csv")
  if (!grepl("^/", mp) && !grepl("^[A-Za-z]:", mp)) {
    mp <- file.path(pipeline_root, mp)
  }

  script_lines <- normalise_script_lines(raw$slurm$script_lines)

  cfg <- list(
    config_path = config_path,
    site = raw$site %||% NA_character_,
    pipeline_root = pipeline_root,
    input_h5ad = raw$input$h5ad,
    output_root = raw$output$root,
    version_prefix = raw$output$version_prefix %||% "V2A",
    store_name = raw$targets$store_name %||% "_targets",
    use_crew = isTRUE(raw$targets$use_crew %||% TRUE),
    slurm_script_lines = script_lines,
    controllers = raw$controllers %||% list(),
    watchdog = raw$watchdog %||% list(
      idle_minutes = 120,
      poll_seconds = 600,
      max_restarts = 3
    ),
    gene_list = normalise_gene_list(raw$pilot$gene_list),
    pilot_cell_type = raw$pilot$cell_type %||% NULL,
    manifest_path = mp
  )

  if (isTRUE(validate)) {
    val <- validate_pipeline_config(cfg, strict_paths = FALSE)
    for (w in val$warnings) warning(w, call. = FALSE)
    if (!val$ok) stop(paste(val$problems, collapse = "\n"), call. = FALSE)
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

  if (is.null(cfg$slurm_script_lines) || !nzchar(cfg$slurm_script_lines)) {
    problems <- c(problems, "slurm.script_lines is required (complete #SBATCH + activation block)")
  } else {
    lines <- strsplit(cfg$slurm_script_lines, "\n", fixed = TRUE)[[1]]
    sbatch_idx <- grep("^\\s*#SBATCH\\b", lines)
    shell_idx <- grep("^\\s*(source |export )", lines)
    if (length(sbatch_idx) && length(shell_idx) && max(sbatch_idx) > min(shell_idx)) {
      problems <- c(problems, "slurm.script_lines: #SBATCH must precede shell commands")
    }
  }

  for (nm in c("elastic_mini", "elastic_multi_cores", "elastic_big_mem")) {
    ctrl <- cfg$controllers[[nm]]
    if (is.null(ctrl) || is.null(ctrl$workers)) {
      problems <- c(problems, paste0("controllers.", nm, ".workers is required"))
    }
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
crew_listen_host <- function(site = NULL) {
  env <- Sys.getenv("POSTERIOR_HCA_CREW_HOST", unset = "")
  if (nzchar(env)) return(env)
  ips <- tryCatch(nanonext::ip_addr(), error = function(e) character())
  if (!length(ips)) return(NULL)
  nm <- names(ips)
  if (!is.null(nm)) {
    ib <- grep("^ib", nm, value = TRUE)
    if (length(ib) && nzchar(ips[[ib[[1L]]]])) return(unname(ips[[ib[[1L]]]]))
  }
  keep <- !grepl("^169\\.254\\.", as.character(ips))
  ips2 <- ips[keep]
  if (!length(ips2)) return(unname(ips[[1L]]))
  if (is.null(site) || identical(site, "phoenix")) {
    for (pat in c("^10\\.34\\.41\\.", "^10\\.34\\.33\\.", "^10\\.34\\.")) {
      hit <- grepl(pat, as.character(ips2))
      if (any(hit)) return(unname(ips2[[which(hit)[[1L]]]]))
    }
  }
  unname(ips2[[1L]])
}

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
