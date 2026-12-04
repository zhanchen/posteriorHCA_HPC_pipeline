# Load shared registry.yml and optional site YAML registry: paths.
# Precedence (highest last): registry.yml → site YAML → env → CLI overrides.

`%||%` <- function(a, b) {
  if (is.null(a) || (length(a) == 1L && is.character(a) && !nzchar(a))) b else a
}

default_pipeline_root_reg <- function() {
  env <- Sys.getenv("POSTERIOR_HCA_PIPELINE_ROOT", unset = "")
  if (nzchar(env)) return(normalizePath(env, winslash = "/", mustWork = FALSE))
  normalizePath(".", winslash = "/", mustWork = FALSE)
}

#' @param pipeline_root Repository root.
#' @param site_config_path Optional site YAML (e.g. config/phoenix.yml).
#' @param overrides Named list from CLI/env (url, branch, queue, clone_dir, …).
load_registry_config <- function(pipeline_root = NULL,
                                 site_config_path = NULL,
                                 overrides = list()) {
  if (!requireNamespace("yaml", quietly = TRUE)) {
    stop("Package 'yaml' is required.", call. = FALSE)
  }
  pipeline_root <- pipeline_root %||% default_pipeline_root_reg()
  pipeline_root <- normalizePath(pipeline_root, winslash = "/", mustWork = FALSE)
  shared_path <- file.path(pipeline_root, "config", "registry.yml")
  if (!file.exists(shared_path)) {
    stop("Missing shared registry config: ", shared_path, call. = FALSE)
  }
  shared <- yaml::read_yaml(shared_path)

  site_reg <- list()
  site <- NA_character_
  if (!is.null(site_config_path) && nzchar(site_config_path)) {
    if (!grepl("^/", site_config_path) && !file.exists(site_config_path)) {
      alt <- file.path(pipeline_root, site_config_path)
      if (file.exists(alt)) site_config_path <- alt
    }
    site_config_path <- normalizePath(site_config_path, winslash = "/", mustWork = TRUE)
    site_raw <- yaml::read_yaml(site_config_path)
    site <- site_raw$site %||% NA_character_
    site_reg <- site_raw$registry %||% list()
  }

  env_url <- Sys.getenv("POSTERIOR_HCA_REGISTRY_URL", unset = "")
  env_dir <- Sys.getenv("POSTERIOR_HCA_REGISTRY_DIR", unset = "")
  env_queue <- Sys.getenv("POSTERIOR_HCA_QUEUE", unset = "")
  env_site <- Sys.getenv("POSTERIOR_HCA_SITE", unset = "")
  env_state <- Sys.getenv("POSTERIOR_HCA_STATE_ROOT", unset = "")
  env_out <- Sys.getenv("POSTERIOR_HCA_OUTPUT_ROOT", unset = "")

  default_clone_root <- file.path(
    dirname(pipeline_root), "registry_remotes", "clones"
  )
  default_state_root <- file.path(
    dirname(pipeline_root), "registry_remotes", "coordinator_state"
  )
  default_output_root <- file.path(
    dirname(pipeline_root), "NEW_CELL_TYPE_V2A"
  )

  queue <- shared$queue %||% "production"
  # Accept legacy campaign key only as a fallback for older site YAML.
  if (identical(queue, "production") && !is.null(shared$campaign) &&
      identical(as.character(shared$campaign), "testing")) {
    queue <- "testing"
  }

  cfg <- list(
    pipeline_root = pipeline_root,
    shared_config_path = shared_path,
    site_config_path = site_config_path,
    url = shared$url,
    branch = shared$branch %||% "main",
    queue = queue,
    site = site,
    clone_root = site_reg$clone_root %||% default_clone_root,
    clone_dir = site_reg$clone_dir %||% NULL,
    state_root = site_reg$state_root %||% default_state_root,
    output_root = site_reg$output_root %||% default_output_root,
    compute_slurm = site_reg$compute_slurm %||%
      file.path(pipeline_root, "scripts", "scientific_compute.slurm")
  )

  if (nzchar(env_url)) cfg$url <- env_url
  if (nzchar(env_queue)) cfg$queue <- env_queue
  if (nzchar(env_site)) cfg$site <- env_site
  if (nzchar(env_state)) cfg$state_root <- env_state
  if (nzchar(env_out)) cfg$output_root <- env_out
  if (nzchar(env_dir)) cfg$clone_dir <- env_dir

  for (nm in names(overrides)) {
    val <- overrides[[nm]]
    if (!is.null(val) && !(is.character(val) && length(val) == 1L && !nzchar(val))) {
      cfg[[nm]] <- val
    }
  }

  cfg$queue <- tolower(as.character(cfg$queue %||% "production"))
  if (!cfg$queue %in% c("production", "testing")) {
    stop("registry queue must be production or testing, got: ", cfg$queue, call. = FALSE)
  }

  if (is.null(cfg$clone_dir) || !nzchar(as.character(cfg$clone_dir))) {
    site_lab <- cfg$site %||% "site"
    cfg$clone_dir <- file.path(
      cfg$clone_root,
      sprintf("%s_%s_%s", site_lab, Sys.info()[["nodename"]], Sys.getpid())
    )
  }

  cfg$url <- as.character(cfg$url)
  cfg$branch <- as.character(cfg$branch)
  cfg$site <- as.character(cfg$site %||% "unknown")
  cfg$clone_root <- normalizePath(cfg$clone_root, winslash = "/", mustWork = FALSE)
  cfg$clone_dir <- normalizePath(cfg$clone_dir, winslash = "/", mustWork = FALSE)
  cfg$state_root <- normalizePath(cfg$state_root, winslash = "/", mustWork = FALSE)
  cfg$output_root <- normalizePath(cfg$output_root, winslash = "/", mustWork = FALSE)
  cfg
}
