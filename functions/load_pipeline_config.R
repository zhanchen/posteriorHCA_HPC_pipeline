# Thin YAML config loader. Production controller defaults live once in
# dynamic_tar_script.R. Site YAML holds paths, script_lines, and optional
# resource overrides (workers / CPU / memory / time).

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

  ds_manifest <- raw$input$dataset_manifest %||% "config/input_dataset.yml"
  if (!grepl("^/", ds_manifest) && !grepl("^[A-Za-z]:", ds_manifest)) {
    ds_manifest <- file.path(pipeline_root, ds_manifest)
  }

  # Merge shared site environment defaults (avoids duplicating blocks in pilots).
  env_raw <- raw$environment %||% list()
  site_name <- raw$site %||% NA_character_
  if (identical(as.character(site_name), "phoenix")) {
    def_path <- file.path(pipeline_root, "config", "environment_phoenix.yml")
    if (file.exists(def_path)) {
      def <- yaml::read_yaml(def_path)
      for (nm in names(def)) {
        if (is.null(env_raw[[nm]]) ||
            (is.character(env_raw[[nm]]) && !nzchar(env_raw[[nm]]))) {
          env_raw[[nm]] <- def[[nm]]
        }
      }
    }
  }

  act <- env_raw$activation %||% NA_character_
  if (!is.na(act) && !grepl("^/", act) && !grepl("^[A-Za-z]:", act)) {
    act <- file.path(pipeline_root, act)
  }
  renviron <- env_raw$renviron %||% NA_character_
  if (!is.na(renviron) && !grepl("^/", renviron) && !grepl("^[A-Za-z]:", renviron)) {
    renviron <- file.path(pipeline_root, renviron)
  }
  ver_path <- raw$verification$result_path %||%
    file.path(pipeline_root, ".tmp", "deployment_verification.json")
  checksum_cache <- raw$verification$checksum_cache %||%
    file.path(pipeline_root, ".tmp", "input_checksum_cache.json")

  cfg <- list(
    config_path = config_path,
    site = raw$site %||% NA_character_,
    scheduler = raw$scheduler %||% "slurm",
    pipeline_root = pipeline_root,
    input_h5ad = raw$input$h5ad,
    dataset_manifest_path = ds_manifest,
    output_root = raw$output$root,
    version_prefix = raw$output$version_prefix %||% "V2A",
    tmpdir = raw$tmpdir %||% Sys.getenv("TMPDIR", unset = tempdir()),
    store_name = raw$targets$store_name %||% "_targets",
    use_crew = isTRUE(raw$targets$use_crew %||% TRUE),
    environment = list(
      type = env_raw$type %||% NA_character_,
      name = env_raw$name %||% NA_character_,
      activation = act,
      inheritance = env_raw$inheritance %||% "export_all",
      renviron = renviron,
      r_libs = env_raw$r_libs %||% NA_character_,
      cmdstan = env_raw$cmdstan %||% NA_character_
    ),
    slurm_account = {
      a <- raw$slurm$account
      if (is.null(a) || (length(a) == 1L && is.na(a))) {
        sl <- script_lines %||% ""
        m <- regmatches(sl, regexpr("(?m)^\\s*#SBATCH\\s+(-A|--account=)\\s*(\\S+)", sl, perl = TRUE))
        if (length(m) && nzchar(m)) sub(".*\\s", "", m) else NA_character_
      } else as.character(a)
    },
    slurm_partition = {
      p <- raw$slurm$partition
      if (is.null(p) || (length(p) == 1L && is.na(p))) {
        sl <- script_lines %||% ""
        m <- regmatches(sl, regexpr("(?m)^\\s*#SBATCH\\s+(-p|--partition=)\\s*(\\S+)", sl, perl = TRUE))
        if (length(m) && nzchar(m)) sub(".*\\s", "", m) else NA_character_
      } else as.character(p)
    },
    slurm_script_lines = script_lines,
    verification_result_path = ver_path,
    checksum_cache_path = checksum_cache,
    # Optional resource overrides only; absent section => R production defaults
    controllers = raw$controllers %||% list(),
    watchdog = raw$watchdog %||% list(
      idle_minutes = 120,
      poll_seconds = 600,
      max_restarts = 3
    ),
    gene_list = normalise_gene_list(raw$pilot$gene_list),
    pilot_cell_type = raw$pilot$cell_type %||% NULL,
    manifest_path = mp,
    raw = raw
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

  env <- cfg$environment %||% list()
  if (is_placeholder(env$type) || is_placeholder(env$name) || is_placeholder(env$activation)) {
    problems <- c(
      problems,
      "environment.type / environment.name / environment.activation are required"
    )
  } else if (!file.exists(env$activation) && !is_placeholder(env$activation)) {
    msg <- paste0("environment.activation not found: ", env$activation)
    if (strict_paths) problems <- c(problems, msg) else warnings <- c(warnings, msg)
  }

  if (!file.exists(cfg$pipeline_root)) {
    warnings <- c(warnings, paste0("pipeline_root not found: ", cfg$pipeline_root))
  }

  list(ok = length(problems) == 0L, problems = problems, warnings = warnings)
}

cell_type_output_dir <- function(cfg, cell_type) {
  file.path(cfg$output_root, paste0(cfg$version_prefix, "_", make.names(cell_type)))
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
  # Effective workers: absent YAML override uses production default (256) in
  # dynamic_tar_script.R — require an explicit pilot cap so that case cannot slip through.
  workers <- cfg$controllers$elastic_multi_cores$workers
  if (is.null(workers) || as.numeric(workers) > 4) {
    problems <- c(
      problems,
      "pilot must set controllers.elastic_multi_cores.workers <= 4 (absent override uses production default)"
    )
  }
  list(ok = !length(problems), problems = problems, is_pilot = TRUE)
}
