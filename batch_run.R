#!/usr/bin/env Rscript
# Batch / single-cell-type driver for the posteriorHCA targets pipeline.
#
# Examples:
#   Rscript batch_run.R --config config/phoenix.yml --cell-type plasma
#   Rscript batch_run.R --config config/phoenix.yml --cell-type nk --dry-run
#   Rscript batch_run.R --config config/phoenix.yml --from-manifest --preflight
#
# Activate the Phoenix R environment first:
#   bash -lc 'use_R_env && Rscript batch_run.R --config config/phoenix.yml --cell-type plasma'

library(targets)
# Avoid tidyverse metapackage (textshaping/harfbuzz) — load components used here
suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(readr)
  library(purrr)
  library(tibble)
  library(stringr)
})
library(cli)
library(glue)

resolve_pipeline_root <- function() {
  args <- commandArgs(trailingOnly = FALSE)
  file_arg <- grep("^--file=", args, value = TRUE)
  if (length(file_arg) == 1L) {
    return(dirname(normalizePath(sub("^--file=", "", file_arg), mustWork = TRUE)))
  }
  normalizePath(".", winslash = "/", mustWork = TRUE)
}

pipeline_root <- resolve_pipeline_root()
source(file.path(pipeline_root, "functions", "load_pipeline_config.R"))
source(file.path(pipeline_root, "functions", "select_cell_types.R"))
source(file.path(pipeline_root, "functions", "watchdog_tar_make.R"))

args <- parse_batch_args(commandArgs(trailingOnly = TRUE))
if (isTRUE(args$help) || (is.null(args$config) && !length(args$cell_types) && !args$from_manifest)) {
  print_batch_help()
  if (isTRUE(args$help)) quit(save = "no", status = 0)
}

if (is.null(args$config)) {
  stop("`--config` is required (e.g. config/phoenix.yml).", call. = FALSE)
}

config_path <- args$config
if (!grepl("^/", config_path) && !file.exists(config_path)) {
  alt <- file.path(pipeline_root, config_path)
  if (file.exists(alt)) config_path <- alt
}

cfg <- load_pipeline_config(config_path, validate = TRUE)
cfg$pipeline_root <- pipeline_root
# Re-resolve helpers against the actual script location
cfg$helpers <- list(
  edit_covariates = file.path(pipeline_root, "functions", "edit_covariates.R"),
  remove_unwanted_effect = file.path(pipeline_root, "functions", "remove_unwanted_effect.R"),
  get_adjusted_matrix = file.path(pipeline_root, "functions", "get_adjusted_matrix.R"),
  fit_to_age_monotonic_changes = file.path(pipeline_root, "functions", "fit_to_age_monotonic_changes.R"),
  fit_to_sex_differ_at_decades = file.path(pipeline_root, "functions", "fit_to_sex_differ_at_decades.R"),
  watchdog_tar_make = file.path(pipeline_root, "functions", "watchdog_tar_make.R")
)

val <- validate_pipeline_config(cfg, strict_paths = !isTRUE(args$dry_run))
if (length(val$warnings)) {
  for (w in val$warnings) cli_alert_warning(w)
}
if (!val$ok) {
  stop(paste(val$problems, collapse = "\n"), call. = FALSE)
}

cell_type_list <- select_cell_types(
  cell_types = args$cell_types,
  from_manifest = args$from_manifest,
  manifest_path = cfg$manifest_path
)

# Pilot fail-closed guards (before any fitting branches)
pilot_check <- validate_pilot_config(cfg, cell_type_list)
if (isTRUE(pilot_check$is_pilot) && !isTRUE(pilot_check$ok)) {
  stop(paste(pilot_check$problems, collapse = "\n"), call. = FALSE)
}
# Refuse falling back to v1 H5AD
if (grepl("_v1\\.h5ad$|pseudobulk_se\\.h5ad$", cfg$input_h5ad) &&
    grepl("V2A|PILOT", cfg$version_prefix)) {
  stop(
    "Refusing v1/legacy H5AD for V2A/pilot campaign: ", cfg$input_h5ad,
    call. = FALSE
  )
}

cli_h1("posteriorHCA batch_run")
cli_alert_info("site: {cfg$site}")
cli_alert_info("config: {.path {cfg$config_path}}")
cli_alert_info("pipeline_root: {.path {cfg$pipeline_root}}")
cli_alert_info("input_h5ad: {.path {cfg$input_h5ad}}")
cli_alert_info("output_root: {.path {cfg$output_root}}")
cli_alert_info("version_prefix: {cfg$version_prefix}")
cli_alert_info("cell types ({length(cell_type_list)}): {paste(cell_type_list, collapse = ', ')}")

if (isTRUE(args$dry_run) || isTRUE(args$preflight)) {
  cli_h2("Dry-run / preflight")
  for (cur_ct in cell_type_list) {
    cur_path <- cell_type_output_dir(cfg, cur_ct)
    store <- file.path(cur_path, cfg$store_name)
    cli_alert_info(
      "{cur_ct} -> dir={.path {cur_path}} store={.path {store}} storage_name={make.names(cur_ct)}"
    )
  }

  if (isTRUE(args$preflight)) {
    # Write targets graph for the first cell type only (lightweight inspection).
    # Disable crew controllers here so login/workflow nodes can inspect the
    # graph without loading crew.cluster / nanonext (often GLIBC-sensitive).
    cur_ct <- cell_type_list[[1]]
    cur_path <- cell_type_output_dir(cfg, cur_ct)
    dir.create(cur_path, recursive = TRUE, showWarnings = FALSE)
    setwd(cur_path)
    cfg_pre <- cfg
    cfg_pre$use_crew <- FALSE
    .pipeline_cfg <<- cfg_pre
    assign("cur_ct", cur_ct, envir = .GlobalEnv)
    source(file.path(pipeline_root, "dynamic_tar_script.R"), local = FALSE)

    script_file <- "_targets.R"
    script_ok <- file.exists(script_file)
    if (script_ok) {
      txt <- readLines(script_file, warn = FALSE)
      cli_alert_success(
        "Static script generation OK: {.path {file.path(cur_path, script_file)}} ({length(txt)} lines)"
      )
      # Isolation: ensure H5AD path and helpers are not the legacy zenodo path
      # unless config intentionally points there.
      if (any(grepl("NEW_CELL_TYPE_V2|hca2024_2025_pseudobulk|V2A", txt))) {
        cli_alert_success("Script references V2/V2A / merged HCA input paths")
      }
      if (any(grepl("cue_mode|tar_cue\\(mode", txt)) || any(grepl('mode = "never"|mode = \'never\'', txt))) {
        cli_alert_info("tar_cue mode present in generated script (store isolation relies on V2A output root)")
      }
    } else {
      cli_alert_danger("Static script generation FAILED: _targets.R missing")
    }

    # Runtime graph validation is separate from static script generation.
    g <- tryCatch(tar_network(targets_only = TRUE), error = function(e) e)
    graph_ok <- !inherits(g, "error")
    if (!graph_ok) {
      cli_alert_warning(
        "Runtime graph validation failed (static script may still be OK): {g$message}"
      )
      if (script_ok) {
        blob <- paste(txt, collapse = "\n")
        m <- gregexpr("tar_target\\(\\s*([A-Za-z0-9_]+)", blob, perl = TRUE)
        hits <- regmatches(blob, m)[[1]]
        extracted <- unique(sub("tar_target\\(\\s*", "", hits))
        cli_alert_info(
          "Parsed tar_target names: {paste(extracted, collapse = ', ')}"
        )
      }
    } else {
      cli_alert_success(
        "Runtime graph validation OK for '{cur_ct}': {nrow(g$vertices)} vertices / {nrow(g$edges)} edges"
      )
      print(g$vertices$name)
    }
    cli_alert_info(
      "Preflight does not launch tar_make / crew sampling. static_ok={script_ok}; graph_ok={graph_ok}"
    )
    if (!isTRUE(script_ok) || !isTRUE(graph_ok)) {
      cli_alert_danger("Preflight FAILED")
      quit(save = "no", status = 1)
    }
  }

  cli_alert_success("Dry-run complete (no production sampling).")
  quit(save = "no", status = 0)
}

# Guard: never write into known V1 production roots accidentally
if (grepl("NEW_CELL_TYPE$", cfg$output_root) &&
    !grepl("NEW_CELL_TYPE_V2", cfg$output_root)) {
  stop(
    "Refusing to write to legacy output root without _V2 / _V2A suffix: ",
    cfg$output_root,
    call. = FALSE
  )
}

dir.create(cfg$output_root, recursive = TRUE, showWarnings = FALSE)

done_list <- list()
error_list <- list()
script_path <- file.path(pipeline_root, "dynamic_tar_script.R")

cli_progress_bar("Processing cell types", total = length(cell_type_list))

for (cur_ct in cell_type_list) {
  tryCatch({
    cli_alert_info(glue("Working on {cur_ct}..."))
    cur_path <- cell_type_output_dir(cfg, cur_ct)
    if (!dir.exists(cur_path)) dir.create(cur_path, recursive = TRUE)
    if (dir.exists(cur_path)) {
      cli_alert_success(glue("{cur_ct} directory ready: {cur_path}"))
    }

    setwd(cur_path)
    .pipeline_cfg <<- cfg
    assign("cur_ct", cur_ct, envir = .GlobalEnv)
    source(script_path, local = FALSE)
    tar_option_set(debug = character(0))

    store_path <- file.path(cur_path, cfg$store_name)
    tar_make_with_crew_watchdog(
      store = store_path,
      idle_minutes = cfg$watchdog$idle_minutes %||% 120,
      poll_seconds = cfg$watchdog$poll_seconds %||% 600,
      max_restarts = cfg$watchdog$max_restarts %||% 3,
      callr_function = NULL
    )

    # Pilot completion requires valid gene outputs, not merely tar_make exit
    if (isTRUE(pilot_check$is_pilot)) {
      est <- tryCatch(
        targets::tar_read(estimates_chunk, store = store_path),
        error = function(e) e
      )
      if (inherits(est, "error") || is.null(est) || !nrow(est)) {
        stop("Pilot completion check failed: estimates_chunk missing/empty", call. = FALSE)
      }
      n_ok <- 0L
      n_err <- 0L
      if ("gene_status" %in% names(est)) {
        sts <- dplyr::bind_rows(est$gene_status)
        n_ok <- sum(sts$status == "ok", na.rm = TRUE)
        n_err <- sum(sts$status == "error", na.rm = TRUE)
        readr::write_csv(
          sts,
          file.path(cur_path, "pilot_gene_status.csv")
        )
      } else {
        n_ok <- sum(!vapply(est$brms_fit, is.null, logical(1)))
        n_err <- sum(vapply(est$brms_fit, is.null, logical(1)))
      }
      want_n <- length(unique(as.character(cfg$pilot$gene_list %||% character())))
      if (want_n > 0L && n_ok != want_n) {
        stop(
          glue(
            "Pilot invalid: expected {want_n} successful gene fits, got ok={n_ok} error={n_err}"
          ),
          call. = FALSE
        )
      }
      if (n_err > 0L) {
        stop(glue("Pilot has {n_err} failed gene fit(s)"), call. = FALSE)
      }
      cli_alert_success("Pilot output validation OK: {n_ok} gene fits")
    }

    cli_alert_success(glue("{cur_ct} ALL done!"))
    done_list <- append(done_list, cur_ct)
  }, error = function(e) {
    cli_alert_danger(glue("Error in {cur_ct}: {e$message}"))
    error_list[[cur_ct]] <<- e$message
  })

  cli_progress_update()
}

cli_progress_done()
if (length(error_list)) {
  cli_alert_warning("Finished with errors in: {paste(names(error_list), collapse = ', ')}")
  # Non-zero exit so orchestrators / CI can detect cell-type failures
  quit(save = "no", status = 1)
} else {
  cli_alert_success("All selected cell types finished.")
}
