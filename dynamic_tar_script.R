library(targets)

`%||%` <- function(a, b) if (!is.null(a)) a else b

if (!exists("cur_ct", envir = .GlobalEnv)) {
  stop("`cur_ct` must be defined in the global environment before sourcing this file")
}

if (!exists(".pipeline_cfg", envir = .GlobalEnv) || is.null(.pipeline_cfg)) {
  stop(
    "`.pipeline_cfg` is required. Run via: Rscript batch_run.R --config <site.yml> ...",
    call. = FALSE
  )
}

if (!exists("slurm_script_lines", mode = "function") ||
    !exists("crew_listen_host", mode = "function")) {
  source(
    file.path(.pipeline_cfg$pipeline_root, "functions", "load_pipeline_config.R"),
    local = FALSE
  )
}

pipeline_root <- .pipeline_cfg$pipeline_root
functions_dir <- file.path(pipeline_root, "functions")

.hdf5_abs <- normalizePath(.pipeline_cfg$input_h5ad, winslash = "/", mustWork = FALSE)

.slurm_lines <- slurm_script_lines(.pipeline_cfg)
.crew_host <- crew_listen_host(site = .pipeline_cfg$site)
.use_crew <- isTRUE(.pipeline_cfg$use_crew %||% TRUE)
.cue_mode <- .pipeline_cfg$tar_cue_mode %||% "never"
.gene_list <- .pipeline_cfg$gene_list
.version_prefix <- .pipeline_cfg$version_prefix %||% "V2A"

.require_controller <- function(name) {
  ctrl <- .pipeline_cfg$controllers[[name]]
  if (is.null(ctrl)) {
    stop("Missing controllers.", name, " in config", call. = FALSE)
  }
  ctrl
}
.fill_controller <- function(ctrl, defaults) {
  out <- defaults
  for (nm in names(ctrl)) {
    if (!is.null(ctrl[[nm]])) out[[nm]] <- ctrl[[nm]]
  }
  out
}
.ctrl_mini <- .fill_controller(
  .require_controller("elastic_mini"),
  list(
    workers = 500L, tasks_max = 200L, seconds_idle = 600, seconds_interval = 10,
    crashes_max = 7L, memory_gigabytes_required = c(20, 40, 80, 160),
    cpus_per_task = 1L, time_minutes = c(240, 240, 240, 240, 1440, 1440)
  )
)
.ctrl_multi <- .fill_controller(
  .require_controller("elastic_multi_cores"),
  list(
    workers = 256L, tasks_max = 25L, seconds_idle = 300, seconds_interval = 10,
    crashes_max = 7L, memory_gigabytes_required = c(20, 40, 80, 160),
    cpus_per_task = 8L, time_minutes = c(240, 240, 240, 240, 1440, 1440)
  )
)
.ctrl_big <- .fill_controller(
  .require_controller("elastic_big_mem"),
  list(
    workers = 4L, tasks_max = 5L, seconds_idle = 30, seconds_interval = 10,
    crashes_max = 5L, memory_gigabytes_required = c(80, 160),
    cpus_per_task = 2L, time_minutes = c(240, 240, 240, 240, 1440, 1440)
  )
)

cli::cli_alert_info("targets pipeline cell type: {cur_ct}")
cli::cli_alert_info("pseudobulk h5ad: {.path {(.hdf5_abs)}}")
cli::cli_alert_info("functions_dir: {.path {(functions_dir)}}")
cli::cli_alert_info("crew/slurm: {(.use_crew)}; cue_mode: {(.cue_mode)}")
cli::cli_alert_info("crew listen host: {.val {(.crew_host %||% 'default')}}")

tar_script_expr <-
  substitute({
    tar_script({
      if (requireNamespace("tidyverse", quietly = TRUE)) {
        library(tidyverse)
      } else {
        library(dplyr)
        library(tidyr)
        library(purrr)
        library(tibble)
        library(stringr)
        library(readr)
        library(forcats)
        library(ggplot2)
      }
      library(targets)
      library(tarchetypes)
      library(glue)
      if (isTRUE(USE_CREW)) {
        library(crew)
        library(crew.cluster)
      }

      hdf5_path <- HDF5_ABS
      target_cell_type <- CT
      functions_dir <- FUNCTIONS_DIR
      gene_list <- GENE_LIST
      campaign_version <- VERSION_PREFIX

      # Shared between brmDE::estimate_gene(cores=) and elastic_multi_cores
      fitting_cores <- 8L

      # Site overrides resolved before script generation (readable literals below)
      ctrl_mini <- CTRL_MINI
      ctrl_multi <- CTRL_MULTI
      ctrl_big <- CTRL_BIG

      sanitize_se_colnames <- function(se) {
        cd <- SummarizedExperiment::colData(se)
        names(cd) <- gsub("_+", "_", names(cd))
        SummarizedExperiment::colData(se) <- cd
        rd <- SummarizedExperiment::rowData(se)
        if (!is.null(rd) && ncol(rd)) {
          names(rd) <- gsub("_+", "_", names(rd))
          SummarizedExperiment::rowData(se) <- rd
        }
        se
      }

      tar_option_set(
        memory = "transient",
        garbage_collection = 100,
        storage = "worker",
        retrieval = "worker",
        error = "continue",
        cue = tar_cue(mode = CUE_MODE),
        workspace_on_error = TRUE,
        format = "qs",
        controller = if (isTRUE(USE_CREW)) {
          crew_controller_group(
            crew_controller_slurm(
              name = "elastic_mini",
              workers = ctrl_mini$workers,
              host = CREW_HOST,
              tasks_max = ctrl_mini$tasks_max,
              seconds_idle = ctrl_mini$seconds_idle,
              seconds_interval = ctrl_mini$seconds_interval,
              crashes_max = ctrl_mini$crashes_max,
              options_cluster = crew_options_slurm(
                script_lines = SLURM_LINES,
                memory_gigabytes_required = ctrl_mini$memory_gigabytes_required,
                cpus_per_task = ctrl_mini$cpus_per_task,
                time_minutes = ctrl_mini$time_minutes,
                verbose = TRUE
              )
            ),
            crew_controller_slurm(
              name = "elastic_multi_cores",
              workers = ctrl_multi$workers,
              host = CREW_HOST,
              tasks_max = ctrl_multi$tasks_max,
              seconds_idle = ctrl_multi$seconds_idle,
              seconds_interval = ctrl_multi$seconds_interval,
              crashes_max = ctrl_multi$crashes_max,
              options_cluster = crew_options_slurm(
                script_lines = SLURM_LINES,
                memory_gigabytes_required = ctrl_multi$memory_gigabytes_required,
                cpus_per_task = ctrl_multi$cpus_per_task,
                time_minutes = ctrl_multi$time_minutes,
                verbose = TRUE
              )
            ),
            crew_controller_slurm(
              name = "elastic_big_mem",
              workers = ctrl_big$workers,
              host = CREW_HOST,
              tasks_max = ctrl_big$tasks_max,
              seconds_idle = ctrl_big$seconds_idle,
              seconds_interval = ctrl_big$seconds_interval,
              crashes_max = ctrl_big$crashes_max,
              options_cluster = crew_options_slurm(
                script_lines = SLURM_LINES,
                memory_gigabytes_required = ctrl_big$memory_gigabytes_required,
                cpus_per_task = ctrl_big$cpus_per_task,
                time_minutes = ctrl_big$time_minutes,
                verbose = TRUE
              )
            )
          )
        } else NULL
      )

      source(file.path(functions_dir, "edit_covariates.R"))
      source(file.path(functions_dir, "get_adjusted_matrix.R"))
      source(file.path(functions_dir, "contrast_utils.R"))
      source(file.path(functions_dir, "adjust_expression.R"))
      source(file.path(functions_dir, "fit_to_age_monotonic_changes.R"))
      source(file.path(functions_dir, "fit_to_sex_differ_at_decades.R"))
      if (file.exists(file.path(functions_dir, "remove_unwanted_effect.R"))) {
        source(file.path(functions_dir, "remove_unwanted_effect.R"))
      }

      list(
        tar_target(
          pseudobulk_sample,
          {
            se <- zellkonverter::readH5AD(hdf5_path, use_hdf5 = TRUE, reader = "R") %>%
              filter(cell_type_unified_ensemble == target_cell_type)

            rownames(se) <- se %>% rownames() %>% str_remove("_X$")

            if (anyDuplicated(colnames(se))) {
              stop("SummarizedExperiment colnames are not unique", call. = FALSE)
            }

            # Worker-safe: helpers may be missing on crew nodes
            source(file.path(functions_dir, "edit_covariates.R"), local = FALSE)

            cd <- as.data.frame(SummarizedExperiment::colData(se), optional = TRUE)
            cd$pseudobulk_id <- colnames(se)
            tbl <- tibble::as_tibble(cd) %>%
              mutate(cell_type = cell_type_unified_ensemble)
            tbl <- edit_covariates(tbl)

            # Healthy-only modelling population
            tbl <- tbl %>% dplyr::filter(disease_groups == "Normal")
            if (!nrow(tbl)) {
              stop("No healthy (disease_groups == 'Normal') profiles remain", call. = FALSE)
            }

            idx <- match(tbl$pseudobulk_id, colnames(se))
            if (anyNA(idx)) {
              stop("Metadata alignment failed: missing pseudobulk_id in SE colnames", call. = FALSE)
            }
            se <- se[, idx, drop = FALSE]
            cd2 <- as.data.frame(tbl, optional = TRUE)
            rownames(cd2) <- colnames(se)
            SummarizedExperiment::colData(se) <- S4Vectors::DataFrame(cd2, check.names = FALSE)

            samples_ok <-
              (SummarizedExperiment::assay(se) > 0) |>
              colSums() |>
              divide_by(nrow(se)) |>
              dplyr::between(0.1, 1)
            se <- se[, samples_ok]

            se <- se |>
              mutate(
                sex = if_else(sex |> is.na(), "unknown", sex),
                ethnicity_groups = if_else(
                  ethnicity_groups |> is.na(),
                  "Other/Unknown",
                  ethnicity_groups
                )
              ) |>
              filter(sex != "unknown") |>
              filter(!age_bin |> is.na())

            # Reference selection on a fixed gene subset (seed=1), before abundance filter
            counts_mat <- as.matrix(SummarizedExperiment::assay(se, "counts"))
            n_genes <- nrow(counts_mat)
            set.seed(1L)
            gene_idx <- if (n_genes > 2000L) {
              sort(sample.int(n_genes, size = 2000L))
            } else {
              seq_len(n_genes)
            }
            lib_sizes_subset <- colSums(counts_mat[gene_idx, , drop = FALSE])
            mean_library_size <- mean(as.numeric(lib_sizes_subset))
            reference_index <- which.min(abs(lib_sizes_subset - mean_library_size))
            reference_sample <- colnames(se)[reference_index]
            ref_pctile <- as.numeric(
              rank(lib_sizes_subset, ties.method = "average")[reference_index] /
                length(lib_sizes_subset)
            )

            # Full gene-universe materialisation for the reference SE (portable)
            ref_counts_full <- counts_mat[, reference_sample, drop = FALSE]
            ref_rowdata_full <- as.data.frame(
              SummarizedExperiment::rowData(se),
              optional = TRUE
            )
            if (is.null(rownames(ref_rowdata_full)) || !nrow(ref_rowdata_full)) {
              ref_rowdata_full <- data.frame(
                row.names = rownames(ref_counts_full)
              )
            }

            se_for_design <- se |>
              tidybulk::resolve_complete_confounders_of_non_interest(sex, age_decade)
            cd_design <- droplevels(as.data.frame(SummarizedExperiment::colData(se_for_design)))
            design <- stats::model.matrix(
              ~ sex___altered + age_decade___altered,
              data = cd_design
            )
            stopifnot(nrow(design) == ncol(se_for_design))

            se <- se_for_design |>
              keep_abundant(
                design = design,
                minimum_count_per_million = 60,
                minimum_proportion = 0.7
              )

            modelling_genes <- rownames(se)

            se <- se |>
              scale_abundance(method = "TMMwsp", reference_sample = reference_sample) |>
              tidybulk:::resolve_complete_confounders_of_non_interest(assay_groups, dataset_id)

            se <- sanitize_se_colnames(se)

            if (!("effective_library_size" %in% colnames(SummarizedExperiment::colData(se)))) {
              stop(
                "effective_library_size missing after scale_abundance(); cannot set absolute offset",
                call. = FALSE
              )
            }

            se <- se |>
              mutate(offset = log(effective_library_size)) |>
              mutate(
                ethnicity_groups = fct_relevel(ethnicity_groups, "European"),
                assay_groups_altered = fct_relevel(assay_groups_altered, "10x Genomics 3"),
                age_bin = fct_relevel(age_bin, "Senior_50"),
                age_decade = fct_relevel(age_decade, "5")
              )

            cd_ref <- as.data.frame(
              SummarizedExperiment::colData(se)[reference_sample, , drop = FALSE],
              optional = TRUE
            )
            # Document raw full-library size separately from modelling effective size
            cd_ref$raw_library_size_full_genes <- sum(ref_counts_full)
            cd_ref$reference_selection_method <- "mean_library_size_2000gene_subset"
            cd_ref$reference_selection_seed <- 1L
            cd_ref$reference_libsize_subset <- as.numeric(lib_sizes_subset[[reference_index]])
            cd_ref$mean_libsize_subset <- mean_library_size
            cd_ref$reference_libsize_subset_pctile <- ref_pctile
            cd_ref$normalisation_method <- "TMMwsp"
            cd_ref$offset_convention <- "log_effective_library_size"
            cd_ref$atlas_version <- campaign_version

            rd_ref <- ref_rowdata_full
            rd_ref$in_modelling_universe <- rownames(ref_counts_full) %in% modelling_genes

            assays_list <- list(counts = ref_counts_full)
            if ("counts_scaled" %in% SummarizedExperiment::assayNames(se)) {
              scaled <- matrix(
                NA_real_,
                nrow = nrow(ref_counts_full),
                ncol = 1L,
                dimnames = dimnames(ref_counts_full)
              )
              scaled[modelling_genes, 1L] <- as.matrix(
                SummarizedExperiment::assay(se, "counts_scaled")[, reference_sample, drop = FALSE]
              )
              assays_list$counts_scaled <- scaled
            }

            reference_se <- SummarizedExperiment::SummarizedExperiment(
              assays = assays_list,
              rowData = S4Vectors::DataFrame(rd_ref, check.names = FALSE),
              colData = S4Vectors::DataFrame(cd_ref, check.names = FALSE),
              metadata = list(
                cell_type = target_cell_type,
                reference_sample = reference_sample,
                reference_selection = "mean_library_size_2000gene_subset",
                selection_seed = 1L,
                n_genes_selection_subset = length(gene_idx),
                normalisation_method = "TMMwsp",
                offset_convention = "log_effective_library_size",
                modelling_gene_ids = modelling_genes,
                atlas_version = campaign_version,
                note_counts_scaled = paste0(
                  "counts_scaled is NA for genes outside the modelling universe; ",
                  "only modelling genes were TMMwsp-normalised."
                )
              )
            )

            reference_path <- glue::glue(
              "{targets::tar_config_get('store')}/reference_sample_{target_cell_type |> make.names()}.rds"
            )
            saveRDS(reference_se, file = reference_path)

            S4Vectors::metadata(se)$reference_sample <- reference_sample
            S4Vectors::metadata(se)$reference_se <- reference_se
            S4Vectors::metadata(se)$reference_se_path <- reference_path

            se
          },
          packages = c(
            "tidybulk",
            "HDF5Array",
            "tidySummarizedExperiment",
            "SummarizedExperiment",
            "S4Vectors",
            "zellkonverter",
            "magrittr",
            "tibble",
            "tidyr",
            "forcats",
            "readr",
            "stringr",
            "dplyr",
            "purrr",
            "cli"
          ),
          resources = tar_resources(crew = tar_resources_crew("elastic_big_mem")),
          memory = "persistent",
          error = "stop"
        ),

        tar_target(
          pseudobulk_sample_id,
          pseudobulk_sample |> colnames(),
          packages = c("tidySummarizedExperiment", "targets", "purrr", "dplyr"),
          deployment = "main"
        ),

        tar_target(
          reference_scale,
          {
            ref <- S4Vectors::metadata(pseudobulk_sample)$reference_se
            if (is.null(ref)) {
              stop("reference_se missing from pseudobulk_sample metadata", call. = FALSE)
            }
            ref
          },
          packages = c("S4Vectors", "SummarizedExperiment"),
          deployment = "main"
        ),

        tar_target(
          feature_df,
          {
            genes <- rownames(pseudobulk_sample)
            if (!is.null(gene_list)) {
              genes <- intersect(gene_list, genes)
              if (!length(genes)) {
                stop(
                  "No requested pilot genes remain after abundance filtering",
                  call. = FALSE
                )
              }
            }
            tibble::tibble(.feature = genes) |>
              dplyr::group_by(.feature) |>
              targets::tar_group()
          },
          iteration = "group",
          packages = c("tidySummarizedExperiment", "targets", "tibble", "dplyr"),
          deployment = "main"
        ),

        tar_target(
          estimates_chunk,
          {
            warning(
              glue::glue("***** Gene:___{feature_df$.feature}___*****"),
              call. = FALSE
            )

            formula_abundance <- ~ 1 +
              assay_groups_altered +
              (1 | dataset_id_altered) +
              tissue_groups +
              age_decade:tissue_groups +
              sex:tissue_groups +
              age_decade:sex:tissue_groups +
              ethnicity_groups:tissue_groups

            feature_df |>
              mutate(
                se = map(
                  .feature,
                  ~ pseudobulk_sample[.x, , drop = FALSE]
                )
              ) |>
              mutate(
                brms_fit = map(
                  se,
                  ~ brmDE::estimate_gene(
                    data = .x,
                    formula_abundance = formula_abundance,
                    formula_dispersion = ~ 1,
                    offset_column = "offset",
                    abundance = "counts",
                    family = brms::zero_inflated_negbinomial(),
                    coefficient_prior_scale = 1.4,
                    coefficient_prior_df = 3,
                    shape_prior_df = 3,
                    chains = 2,
                    cores = fitting_cores,
                    draws_warmup = 400,
                    draws_sampling = 500,
                    backend = "cmdstanr",
                    control = list(
                      adapt_delta = 0.8,
                      max_treedepth = 10
                    )
                  )
                )
              ) |>
              select(-se)
          },
          pattern = map(feature_df),
          packages = c(
            "brmDE",
            "brms",
            "glue",
            "dplyr",
            "purrr",
            "SummarizedExperiment",
            "tidySummarizedExperiment"
          ),
          resources = tar_resources(
            crew = tar_resources_crew("elastic_multi_cores")
          ),
          error = "continue",
          cue = tar_cue(mode = "never")
        ),

        tar_target(
          hypothesis_age_monotonic_and_adjust_tissue,
          {
            source(file.path(functions_dir, "adjust_expression.R"), local = FALSE)
            source(file.path(functions_dir, "fit_to_age_monotonic_changes.R"), local = FALSE)
            source(file.path(functions_dir, "contrast_utils.R"), local = FALSE)

            ref_off <- SummarizedExperiment::colData(reference_scale)$offset
            if (length(ref_off) != 1L || is.na(ref_off)) {
              stop("reference_scale offset is required and must be length 1", call. = FALSE)
            }

            estimates_chunk |>
              mutate(
                hypothesis_age_monotonic = map(brms_fit, fit_to_age_monotonic_changes),
                summary_tissue = map(brms_fit, hypothesis_tissue_fixed_effects),
                brms_fit_adjusted_tissue_estimate = map(
                  brms_fit,
                  ~ {
                    al <- align_sample_ids(.x, pseudobulk_sample_id)
                    if (!isTRUE(al$ok)) {
                      stop("align_sample_ids failed: ", al$message, call. = FALSE)
                    }
                    out <- adjust_tissue(
                      .x,
                      sample_ids = al$sample_ids,
                      offset_reference = ref_off
                    )
                    dplyr::select(out, adjusted___Estimate, dplyr::any_of("sample_id"))
                  }
                ),
                Rhat_tissue = map_dbl(brms_fit, function(x) {
                  sm <- tryCatch(summary(x), error = function(e) NULL)
                  if (is.null(sm) || is.null(sm$fixed)) return(NA_real_)
                  rn <- rownames(sm$fixed)
                  hit <- grepl("tissue_groups", rn)
                  if (!any(hit)) return(NA_real_)
                  max(sm$fixed[hit, "Rhat"], na.rm = TRUE)
                })
              ) |>
              select(-brms_fit)
          },
          pattern = map(estimates_chunk),
          packages = c(
            "brmDE",
            "brms",
            "glue",
            "dplyr",
            "purrr",
            "tibble",
            "stringr",
            "SummarizedExperiment"
          ),
          resources = tar_resources(crew = tar_resources_crew("elastic_mini")),
          error = "continue"
        ),

        tar_target(
          hypothesis_sex_differ_at_decades,
          {
            source(file.path(functions_dir, "fit_to_sex_differ_at_decades.R"), local = FALSE)
            source(file.path(functions_dir, "contrast_utils.R"), local = FALSE)
            estimates_chunk |>
              mutate(
                hypothesis_sex_differ_at_decades = map(
                  brms_fit, fit_to_sex_differ_at_decades
                )
              ) |>
              select(-brms_fit)
          },
          pattern = map(estimates_chunk),
          packages = c(
            "brms",
            "glue",
            "dplyr",
            "purrr",
            "tibble",
            "stringr"
          ),
          resources = tar_resources(crew = tar_resources_crew("elastic_mini")),
          error = "continue"
        ),

        tar_target(
          adjust_age,
          {
            source(file.path(functions_dir, "adjust_expression.R"), local = FALSE)
            source(file.path(functions_dir, "contrast_utils.R"), local = FALSE)

            ref_off <- SummarizedExperiment::colData(reference_scale)$offset
            if (length(ref_off) != 1L || is.na(ref_off)) {
              stop("reference_scale offset is required and must be length 1", call. = FALSE)
            }

            estimates_chunk |>
              mutate(
                brms_fit_adjusted_age_estimate = map(
                  brms_fit,
                  ~ {
                    al <- align_sample_ids(.x, pseudobulk_sample_id)
                    if (!isTRUE(al$ok)) {
                      stop("align_sample_ids failed: ", al$message, call. = FALSE)
                    }
                    out <- adjust_age_effect(
                      .x,
                      sample_ids = al$sample_ids,
                      offset_reference = ref_off
                    )
                    dplyr::select(out, adjusted___Estimate, dplyr::any_of("sample_id"))
                  }
                )
              ) |>
              select(-brms_fit)
          },
          pattern = map(estimates_chunk),
          packages = c(
            "brmDE",
            "brms",
            "glue",
            "dplyr",
            "purrr",
            "tibble",
            "stringr",
            "SummarizedExperiment"
          ),
          resources = tar_resources(crew = tar_resources_crew("elastic_mini")),
          error = "continue"
        )
      )
    }, ask = FALSE)
  }, list(
    CT = cur_ct,
    HDF5_ABS = .hdf5_abs,
    FUNCTIONS_DIR = functions_dir,
    SLURM_LINES = .slurm_lines,
    CREW_HOST = .crew_host,
    USE_CREW = .use_crew,
    CUE_MODE = .cue_mode,
    CTRL_MINI = .ctrl_mini,
    CTRL_MULTI = .ctrl_multi,
    CTRL_BIG = .ctrl_big,
    GENE_LIST = .gene_list,
    VERSION_PREFIX = .version_prefix
  ))

eval(tar_script_expr)
cli::cli_alert_success("Write tar_script successfully!")
