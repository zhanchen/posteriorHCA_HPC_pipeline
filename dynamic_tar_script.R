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

# Controllers: single source of truth is site YAML (validated in load_pipeline_config)
.ctrl_mini <- .pipeline_cfg$controllers$elastic_mini
.ctrl_multi <- .pipeline_cfg$controllers$elastic_multi_cores
.ctrl_big <- .pipeline_cfg$controllers$elastic_big_mem
if (is.null(.ctrl_mini) || is.null(.ctrl_multi) || is.null(.ctrl_big)) {
  stop(
    "controllers.elastic_mini, elastic_multi_cores, and elastic_big_mem are required",
    call. = FALSE
  )
}

cli::cli_alert_info("targets pipeline cell type: {cur_ct}")
cli::cli_alert_info("pseudobulk h5ad: {.path {(.hdf5_abs)}}")
cli::cli_alert_info("functions_dir: {.path {(functions_dir)}}")
cli::cli_alert_info("crew/slurm: {(.use_crew)}; cue_mode: {(.cue_mode)}")
cli::cli_alert_info("crew listen host: {.val {(.crew_host %||% 'default')}}")
cli::cli_alert_info(
  "elastic_multi_cores cpus_per_task={(.ctrl_multi$cpus_per_task)} (fitting uses parallelly::availableCores())"
)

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

      # YAML is the sole controller source — injected as readable lists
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
      source(file.path(functions_dir, "contrast_utils.R"))
      source(file.path(functions_dir, "fit_to_age_monotonic_changes.R"))
      source(file.path(functions_dir, "fit_to_sex_differ_at_decades.R"))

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

            source(file.path(functions_dir, "edit_covariates.R"), local = FALSE)

            cd <- as.data.frame(SummarizedExperiment::colData(se), optional = TRUE)
            cd$pseudobulk_id <- colnames(se)
            cd$cell_type <- cd$cell_type_unified_ensemble
            cd <- edit_covariates(cd)
            cd <- cd[cd$disease_groups == "Normal", , drop = FALSE]
            if (!nrow(cd)) {
              stop("No healthy (disease_groups == 'Normal') profiles remain", call. = FALSE)
            }

            idx <- match(cd$pseudobulk_id, colnames(se))
            if (anyNA(idx)) {
              stop("Metadata alignment failed: missing pseudobulk_id in SE colnames", call. = FALSE)
            }
            se <- se[, idx, drop = FALSE]
            rownames(cd) <- colnames(se)
            SummarizedExperiment::colData(se) <- S4Vectors::DataFrame(cd, check.names = FALSE)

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

            # Reference selection without materialising the full count matrix
            counts <- SummarizedExperiment::assay(se, "counts")
            n_genes <- nrow(se)
            set.seed(1L)
            gene_idx <- if (n_genes > 2000L) {
              sort(sample.int(n_genes, size = 2000L))
            } else {
              seq_len(n_genes)
            }
            # DelayedArray-compatible; materialise only the gene subset used for selection
            lib_sizes_subset <- as.numeric(colSums(counts[gene_idx, , drop = FALSE]))
            mean_library_size <- mean(lib_sizes_subset)
            reference_index <- which.min(abs(lib_sizes_subset - mean_library_size))
            reference_sample <- colnames(se)[reference_index]
            ref_pctile <- as.numeric(
              rank(lib_sizes_subset, ties.method = "average")[reference_index] /
                length(lib_sizes_subset)
            )

            # Snapshot full gene-universe reference column before abundance filter
            se_ref <- se[, reference_sample, drop = FALSE]
            SummarizedExperiment::assays(se_ref)$counts <-
              as.matrix(SummarizedExperiment::assay(se_ref, "counts"))

            se_for_design <- se |>
              tidybulk::resolve_complete_confounders_of_non_interest(sex, age_decade)
            design <- stats::model.matrix(
              ~ sex___altered + age_decade___altered,
              data = droplevels(as.data.frame(SummarizedExperiment::colData(se_for_design)))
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

            # Authoritative reference SE: subset-based object + final modelling colData
            SummarizedExperiment::colData(se_ref) <-
              SummarizedExperiment::colData(se)[reference_sample, , drop = FALSE]
            SummarizedExperiment::rowData(se_ref)$in_modelling_universe <-
              rownames(se_ref) %in% modelling_genes

            if ("counts_scaled" %in% SummarizedExperiment::assayNames(se)) {
              scaled <- matrix(
                NA_real_,
                nrow = nrow(se_ref),
                ncol = 1L,
                dimnames = list(rownames(se_ref), colnames(se_ref))
              )
              scaled[modelling_genes, 1L] <- as.matrix(
                SummarizedExperiment::assay(se, "counts_scaled")[, reference_sample, drop = FALSE]
              )
              SummarizedExperiment::assays(se_ref) <- c(
                as.list(SummarizedExperiment::assays(se_ref)),
                list(counts_scaled = scaled)
              )
            }

            S4Vectors::metadata(se_ref) <- list(
              cell_type = target_cell_type,
              reference_sample = reference_sample,
              reference_selection = "mean_library_size_2000gene_subset",
              selection_seed = 1L,
              n_genes_selection_subset = length(gene_idx),
              mean_libsize_subset = mean_library_size,
              reference_libsize_subset = lib_sizes_subset[[reference_index]],
              reference_libsize_subset_pctile = ref_pctile,
              raw_library_size_full_genes = sum(
                SummarizedExperiment::assay(se_ref, "counts")
              ),
              normalisation_method = "TMMwsp",
              offset_convention = "log_effective_library_size",
              modelling_gene_ids = modelling_genes,
              atlas_version = campaign_version,
              note_counts_scaled = paste0(
                "counts_scaled is NA outside the modelling universe; ",
                "only modelling genes were TMMwsp-normalised."
              )
            )

            reference_path <- file.path(
              targets::tar_config_get("store"),
              paste0("reference_sample_", make.names(target_cell_type), ".rds")
            )
            saveRDS(se_ref, file = reference_path)

            # Modelling SE keeps path + id only (authoritative object is reference_scale / RDS)
            S4Vectors::metadata(se)$reference_sample <- reference_sample
            S4Vectors::metadata(se)$reference_se_path <- reference_path

            se
          },
          packages = c(
            "tidybulk",
            "HDF5Array",
            "DelayedArray",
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
          colnames(pseudobulk_sample),
          packages = c("SummarizedExperiment", "targets"),
          deployment = "main"
        ),

        tar_target(
          reference_scale,
          {
            path <- S4Vectors::metadata(pseudobulk_sample)$reference_se_path
            if (is.null(path) || !file.exists(path)) {
              stop("reference SE RDS missing; expected metadata(pseudobulk_sample)$reference_se_path", call. = FALSE)
            }
            readRDS(path)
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
          packages = c("SummarizedExperiment", "targets", "tibble", "dplyr"),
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

            # Dynamic CPU budget for the Slurm worker; brmDE sets
            # threads_per_chain = floor(cores / chains) internally.
            n_cores <- parallelly::availableCores()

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
                    cores = n_cores,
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
            "parallelly",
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

        # --- six independent downstream analyses (no cross-dependencies) ---

        tar_target(
          hypothesis_age,
          {
            source(file.path(functions_dir, "fit_to_age_monotonic_changes.R"), local = FALSE)
            source(file.path(functions_dir, "contrast_utils.R"), local = FALSE)
            estimates_chunk |>
              mutate(
                hypothesis_age_monotonic = map(brms_fit, fit_to_age_monotonic_changes)
              ) |>
              select(.feature, hypothesis_age_monotonic)
          },
          pattern = map(estimates_chunk),
          packages = c("brms", "dplyr", "purrr", "tibble", "tidyr", "stringr"),
          resources = tar_resources(crew = tar_resources_crew("elastic_mini")),
          error = "continue"
        ),

        tar_target(
          hypothesis_tissue,
          {
            source(file.path(functions_dir, "contrast_utils.R"), local = FALSE)
            estimates_chunk |>
              mutate(
                summary_tissue = map(brms_fit, hypothesis_tissue_fixed_effects)
              ) |>
              select(.feature, summary_tissue)
          },
          pattern = map(estimates_chunk),
          packages = c("brms", "dplyr", "purrr", "tibble", "stringr"),
          resources = tar_resources(crew = tar_resources_crew("elastic_mini")),
          error = "continue"
        ),

        tar_target(
          hypothesis_sex,
          {
            source(file.path(functions_dir, "fit_to_sex_differ_at_decades.R"), local = FALSE)
            source(file.path(functions_dir, "contrast_utils.R"), local = FALSE)
            estimates_chunk |>
              mutate(
                hypothesis_sex_differ_at_decades = map(
                  brms_fit, fit_to_sex_differ_at_decades
                )
              ) |>
              select(.feature, hypothesis_sex_differ_at_decades)
          },
          pattern = map(estimates_chunk),
          packages = c("brms", "dplyr", "purrr", "tibble", "tidyr", "stringr"),
          resources = tar_resources(crew = tar_resources_crew("elastic_mini")),
          error = "continue"
        ),

        tar_target(
          adjust_tissue,
          {
            source(file.path(functions_dir, "contrast_utils.R"), local = FALSE)

            ref_off <- SummarizedExperiment::colData(reference_scale)$offset
            if (length(ref_off) != 1L || is.na(ref_off)) {
              stop("reference_scale offset is required and must be length 1", call. = FALSE)
            }

            # Preserve tissue structure; nullify age/sex/ethnicity/assay (+ disease if present);
            # drop dataset RE. Response scale at reference effective library size.
            estimates_chunk |>
              mutate(
                brms_fit_adjusted_tissue_estimate = map(
                  brms_fit,
                  ~ {
                    al <- align_sample_ids(.x, pseudobulk_sample_id)
                    if (!isTRUE(al$ok)) {
                      stop("align_sample_ids failed: ", al$message, call. = FALSE)
                    }
                    nullify <- intersect(
                      c(
                        "assay_groups_altered", "ethnicity_groups",
                        "age_decade", "sex", "disease_groups_altered"
                      ),
                      names(.x$data)
                    )
                    out <- brmDE::adjust_gene(
                      .x,
                      nullify = nullify,
                      re_formula = NA,
                      offset_column = "offset",
                      offset_reference = ref_off,
                      robust = TRUE,
                      sample_id = al$sample_ids
                    )
                    dplyr::select(out, adjusted___Estimate, dplyr::any_of("sample_id"))
                  }
                )
              ) |>
              select(.feature, brms_fit_adjusted_tissue_estimate)
          },
          pattern = map(estimates_chunk),
          packages = c(
            "brmDE", "brms", "dplyr", "purrr", "tibble", "SummarizedExperiment"
          ),
          resources = tar_resources(crew = tar_resources_crew("elastic_mini")),
          error = "continue"
        ),

        tar_target(
          adjust_age,
          {
            source(file.path(functions_dir, "contrast_utils.R"), local = FALSE)

            ref_off <- SummarizedExperiment::colData(reference_scale)$offset
            if (length(ref_off) != 1L || is.na(ref_off)) {
              stop("reference_scale offset is required and must be length 1", call. = FALSE)
            }

            # NOT an age-only estimate: retains tissue + age/sex interactions;
            # nullifies assay/ethnicity (+ disease if present); drops dataset RE.
            estimates_chunk |>
              mutate(
                brms_fit_adjusted_age_estimate = map(
                  brms_fit,
                  ~ {
                    al <- align_sample_ids(.x, pseudobulk_sample_id)
                    if (!isTRUE(al$ok)) {
                      stop("align_sample_ids failed: ", al$message, call. = FALSE)
                    }
                    nullify <- intersect(
                      c("assay_groups_altered", "ethnicity_groups", "disease_groups_altered"),
                      names(.x$data)
                    )
                    out <- brmDE::adjust_gene(
                      .x,
                      nullify = nullify,
                      re_formula = NA,
                      offset_column = "offset",
                      offset_reference = ref_off,
                      robust = TRUE,
                      sample_id = al$sample_ids
                    )
                    dplyr::select(out, adjusted___Estimate, dplyr::any_of("sample_id"))
                  }
                )
              ) |>
              select(.feature, brms_fit_adjusted_age_estimate)
          },
          pattern = map(estimates_chunk),
          packages = c(
            "brmDE", "brms", "dplyr", "purrr", "tibble", "SummarizedExperiment"
          ),
          resources = tar_resources(crew = tar_resources_crew("elastic_mini")),
          error = "continue"
        ),

        tar_target(
          model_diagnostics,
          {
            source(file.path(functions_dir, "contrast_utils.R"), local = FALSE)
            estimates_chunk |>
              mutate(
                diagnostics = map(brms_fit, summarise_gene_mcmc_diagnostics)
              ) |>
              tidyr::unnest(diagnostics) |>
              select(-brms_fit)
          },
          pattern = map(estimates_chunk),
          packages = c(
            "brms", "posterior", "dplyr", "purrr", "tibble", "tidyr"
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
