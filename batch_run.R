#!/usr/bin/env Rscript
# Batch / single-cell-type driver for the posteriorHCA targets pipeline.
#
# Examples:
#   Rscript batch_run.R --config config/phoenix.yml --cell-type plasma
#   Rscript batch_run.R --config config/phoenix.yml --cell-type nk --dry-run
#   Rscript batch_run.R --config config/phoenix.yml --from-manifest --preflight
#
# Activate the site R environment first, e.g. on Phoenix:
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
# Driver location is authoritative for repository root / helper discovery
cfg$pipeline_root <- pipeline_root

if (!isTRUE(args$dry_run)) {
  val <- validate_pipeline_config(cfg, strict_paths = TRUE)
  if (length(val$warnings)) {
    for (w in val$warnings) cli_alert_warning(w)
  }
  if (!val$ok) {
    stop(paste(val$problems, collapse = "\n"), call. = FALSE)
  }
}

cell_type_list <- select_cell_types(
  cell_types = args$cell_types,
  from_manifest = args$from_manifest,
  manifest_path = cfg$manifest_path
)

pilot_check <- validate_pilot_config(cfg, cell_type_list)
if (isTRUE(pilot_check$is_pilot) && !isTRUE(pilot_check$ok)) {
  stop(paste(pilot_check$problems, collapse = "\n"), call. = FALSE)
}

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
    } else {
      cli_alert_danger("Static script generation FAILED: _targets.R missing")
    }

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

    if (isTRUE(pilot_check$is_pilot)) {
      est <- tryCatch(
        targets::tar_read(estimates_chunk, store = store_path),
        error = function(e) e
      )
      if (inherits(est, "error") || is.null(est) || !nrow(est)) {
        stop("Pilot completion check failed: estimates_chunk missing/empty", call. = FALSE)
      }
      n_ok <- sum(!vapply(est$brms_fit, is.null, logical(1)))
      n_null <- sum(vapply(est$brms_fit, is.null, logical(1)))
      if (n_null > 0L || n_ok < 1L) {
        stop(
          glue("Pilot invalid: ok={n_ok} null_fits={n_null} (rows={nrow(est)})"),
          call. = FALSE
        )
      }
      # Require readable targets AND non-NULL per-gene downstream content.
      expected_features <- as.character(est$.feature)
      sample_ids <- tryCatch(
        as.character(targets::tar_read(pseudobulk_sample_id, store = store_path)),
        error = function(e) character()
      )
      if (!length(sample_ids)) {
        stop("Pilot incomplete: pseudobulk_sample_id missing/empty", call. = FALSE)
      }

      hyp_specs <- list(
        hypothesis_age = "hypothesis_age_monotonic",
        hypothesis_tissue = "summary_tissue",
        hypothesis_sex = "hypothesis_sex_differ_at_decades"
      )
      for (nm in names(hyp_specs)) {
        obj <- tryCatch(
          targets::tar_read_raw(nm, store = store_path),
          error = function(e) e
        )
        if (inherits(obj, "error") || !is.data.frame(obj)) {
          stop(glue("Pilot incomplete: cannot read `{nm}`"), call. = FALSE)
        }
        if (!all(expected_features %in% as.character(obj$.feature))) {
          stop(glue("Pilot incomplete: `{nm}` missing expected genes"), call. = FALSE)
        }
        col <- hyp_specs[[nm]]
        if (!col %in% names(obj)) {
          stop(glue("Pilot incomplete: `{nm}` missing column `{col}`"), call. = FALSE)
        }
        n_null <- sum(vapply(obj[[col]], is.null, logical(1)))
        if (n_null > 0L) {
          stop(glue("Pilot incomplete: `{nm}` has {n_null} NULL gene result(s)"), call. = FALSE)
        }
      }

      adj_specs <- list(
        adjust_tissue = "brms_fit_adjusted_tissue_estimate",
        adjust_age = "brms_fit_adjusted_age_estimate"
      )
      for (nm in names(adj_specs)) {
        obj <- tryCatch(
          targets::tar_read_raw(nm, store = store_path),
          error = function(e) e
        )
        if (inherits(obj, "error") || !is.data.frame(obj)) {
          stop(glue("Pilot incomplete: cannot read `{nm}`"), call. = FALSE)
        }
        if (!all(expected_features %in% as.character(obj$.feature))) {
          stop(glue("Pilot incomplete: `{nm}` missing expected genes"), call. = FALSE)
        }
        col <- adj_specs[[nm]]
        if (!col %in% names(obj)) {
          stop(glue("Pilot incomplete: `{nm}` missing column `{col}`"), call. = FALSE)
        }
        for (i in seq_len(nrow(obj))) {
          x <- obj[[col]][[i]]
          gene <- as.character(obj$.feature[[i]])
          if (is.null(x) || !is.data.frame(x)) {
            stop(glue("Pilot incomplete: `{nm}` NULL/invalid for {gene}"), call. = FALSE)
          }
          if (!all(c("adjusted___Estimate", "sample_id") %in% names(x))) {
            stop(glue("Pilot incomplete: `{nm}` schema for {gene}"), call. = FALSE)
          }
          if (nrow(x) != length(sample_ids)) {
            stop(
              glue("Pilot incomplete: `{nm}` nrow for {gene} is {nrow(x)} != {length(sample_ids)}"),
              call. = FALSE
            )
          }
          if (!identical(as.character(x$sample_id), sample_ids)) {
            stop(glue("Pilot incomplete: `{nm}` sample_id mismatch for {gene}"), call. = FALSE)
          }
        }
      }

      readr::write_csv(
        tibble::tibble(
          .feature = expected_features,
          status = "ok"
        ),
        file.path(cur_path, "pilot_gene_status.csv")
      )
      cli_alert_success(
        "Pilot output validation OK: {n_ok} gene fits + 5 downstream targets (non-NULL, dims/IDs checked)"
      )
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
  quit(save = "no", status = 1)
} else {
  cli_alert_success("All selected cell types finished.")
}
