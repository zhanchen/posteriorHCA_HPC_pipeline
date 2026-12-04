#!/usr/bin/env Rscript
# Single–cell-type driver for the posteriorHCA targets pipeline.
#
#   source scripts/env/activate_R46_phoenix.sh
#   Rscript batch_run.R --config config/phoenix.yml --cell-type plasma

library(targets)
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
Sys.setenv(POSTERIOR_HCA_PIPELINE_ROOT = pipeline_root)

source(file.path(pipeline_root, "functions", "load_pipeline_config.R"))
source(file.path(pipeline_root, "functions", "select_cell_types.R"))
source(file.path(pipeline_root, "functions", "watchdog_tar_make.R"))

args <- parse_batch_args(commandArgs(trailingOnly = TRUE))
if (isTRUE(args$help) || is.null(args$config) || !length(args$cell_types)) {
  print_batch_help()
  if (isTRUE(args$help)) quit(save = "no", status = 0)
  stop("`--config` and `--cell-type` are required.", call. = FALSE)
}

config_path <- args$config
if (!grepl("^/", config_path) && !file.exists(config_path)) {
  alt <- file.path(pipeline_root, config_path)
  if (file.exists(alt)) config_path <- alt
}

cfg <- load_pipeline_config(config_path, validate = TRUE)
cfg$pipeline_root <- pipeline_root

val <- validate_pipeline_config(cfg, strict_paths = TRUE)
for (w in val$warnings) cli_alert_warning(w)
if (!val$ok) stop(paste(val$problems, collapse = "\n"), call. = FALSE)

cell_type_list <- select_cell_types(
  cell_types = args$cell_types,
  manifest_path = cfg$manifest_path
)

if (grepl("_v1\\.h5ad$|pseudobulk_se\\.h5ad$", cfg$input_h5ad) &&
    grepl("V2A", cfg$version_prefix)) {
  stop("Refusing v1/legacy H5AD for V2A campaign: ", cfg$input_h5ad, call. = FALSE)
}
if (grepl("NEW_CELL_TYPE$", cfg$output_root) &&
    !grepl("NEW_CELL_TYPE_V2", cfg$output_root)) {
  stop(
    "Refusing to write to legacy output root without _V2 / _V2A suffix: ",
    cfg$output_root,
    call. = FALSE
  )
}

cli_h1("posteriorHCA batch_run")
cli_alert_info("config: {.path {cfg$config_path}}")
cli_alert_info("output_root: {.path {cfg$output_root}}")
cli_alert_info("cell types ({length(cell_type_list)}): {paste(cell_type_list, collapse = ', ')}")

dir.create(cfg$output_root, recursive = TRUE, showWarnings = FALSE)
script_path <- file.path(pipeline_root, "dynamic_tar_script.R")
error_list <- list()

for (cur_ct in cell_type_list) {
  tryCatch({
    cli_alert_info(glue("Working on {cur_ct}..."))
    cur_path <- cell_type_output_dir(cfg, cur_ct)
    dir.create(cur_path, recursive = TRUE, showWarnings = FALSE)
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
    cli_alert_success(glue("{cur_ct} done"))
  }, error = function(e) {
    cli_alert_danger(glue("Error in {cur_ct}: {e$message}"))
    error_list[[cur_ct]] <<- e$message
  })
}

if (length(error_list)) {
  cli_alert_warning("Finished with errors in: {paste(names(error_list), collapse = ', ')}")
  quit(save = "no", status = 1)
}
cli_alert_success("All selected cell types finished.")
