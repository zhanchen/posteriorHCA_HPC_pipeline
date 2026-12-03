library(targets)

`%||%` <- function(a, b) if (!is.null(a)) a else b

# pick up the current cell type from driver script
if (!exists("cur_ct", envir = .GlobalEnv)) {
  stop("`cur_ct` must be defined in the global environment before sourcing this file")
}

# Portable config (set by batch_run.R as `.pipeline_cfg`). Legacy absolute
# Phoenix paths remain as fallback only when no config is supplied.
if (!exists(".pipeline_cfg", envir = .GlobalEnv)) {
  .pipeline_cfg <- NULL
}
if (is.null(.pipeline_cfg)) {
  warning(
    "No `.pipeline_cfg` found; using legacy Phoenix absolute paths. ",
    "Prefer: Rscript batch_run.R --config config/phoenix.yml --cell-type ...",
    call. = FALSE
  )
  .pipeline_root_fallback <-
    "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS"
  .pipeline_cfg <- list(
    input_h5ad = "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/Mangiola_ImmuneAtlas/zenodo/pseudobulk_se.h5ad",
    pipeline_root = .pipeline_root_fallback,
    tar_cue_mode = "never",
    use_crew = TRUE,
    slurm_account = "saigencir003",
    slurm_partition = NULL,
    slurm_extra_script_lines = character(),
    controllers = list(),
    helpers = list(
      edit_covariates = file.path(.pipeline_root_fallback, "functions/edit_covariates.R"),
      remove_unwanted_effect = file.path(.pipeline_root_fallback, "functions/remove_unwanted_effect.R"),
      get_adjusted_matrix = file.path(.pipeline_root_fallback, "functions/get_adjusted_matrix.R"),
      fit_to_age_monotonic_changes = file.path(.pipeline_root_fallback, "functions/fit_to_age_monotonic_changes.R"),
      fit_to_sex_differ_at_decades = file.path(.pipeline_root_fallback, "functions/fit_to_sex_differ_at_decades.R")
    )
  )
}

if (!exists("slurm_script_lines", mode = "function") ||
    !exists("merge_controller", mode = "function") ||
    !exists("crew_listen_host", mode = "function")) {
  source(
    file.path(
      .pipeline_cfg$pipeline_root %||% dirname(normalizePath(".")),
      "functions",
      "load_pipeline_config.R"
    ),
    local = FALSE
  )
}

.hdf5_abs <- normalizePath(.pipeline_cfg$input_h5ad, winslash = "/", mustWork = FALSE)
.edit_cov_abs <- normalizePath(.pipeline_cfg$helpers$edit_covariates, winslash = "/", mustWork = FALSE)
.rm_unwanted_abs <- normalizePath(.pipeline_cfg$helpers$remove_unwanted_effect, winslash = "/", mustWork = FALSE)
.get_adj_abs <- normalizePath(.pipeline_cfg$helpers$get_adjusted_matrix, winslash = "/", mustWork = FALSE)
.fit_age_abs <- normalizePath(.pipeline_cfg$helpers$fit_to_age_monotonic_changes, winslash = "/", mustWork = FALSE)
.fit_sex_abs <- normalizePath(.pipeline_cfg$helpers$fit_to_sex_differ_at_decades, winslash = "/", mustWork = FALSE)
.model_spec_abs <- normalizePath(
  file.path(.pipeline_cfg$pipeline_root, "functions", "model_spec.R"),
  winslash = "/", mustWork = FALSE
)
.adjust_expr_abs <- normalizePath(
  file.path(.pipeline_cfg$pipeline_root, "functions", "adjust_expression.R"),
  winslash = "/", mustWork = FALSE
)
.contrast_utils_abs <- normalizePath(
  file.path(.pipeline_cfg$pipeline_root, "functions", "contrast_utils.R"),
  winslash = "/", mustWork = FALSE
)

.raw_model <- .pipeline_cfg$raw$model %||% .pipeline_cfg$model %||% list()
.chains <- as.integer(.raw_model$chains %||% 2L)
.cores <- as.integer(.raw_model$cores %||% .raw_model$fitting_cores %||% 8L)
.draws_warmup <- as.integer(.raw_model$draws_warmup %||% 400L)
.draws_sampling <- as.integer(.raw_model$draws_sampling %||% 500L)
.adapt_delta <- .raw_model$adapt_delta %||% 0.8
.max_treedepth <- as.integer(.raw_model$max_treedepth %||% 10L)
.coef_prior_scale <- .raw_model$coefficient_prior_scale %||% 1.4
.coef_prior_df <- as.integer(.raw_model$coefficient_prior_df %||% 3L)
.shape_prior_df <- as.integer(.raw_model$shape_prior_df %||% 3L)
.use_disp_prior <- isTRUE(.raw_model$use_dispersion_prior %||% FALSE)
.gene_limit <- .pipeline_cfg$raw$pilot$gene_limit %||% .pipeline_cfg$pilot$gene_limit %||% NULL
.gene_list <- .pipeline_cfg$raw$pilot$gene_list %||% .pipeline_cfg$pilot$gene_list %||% NULL
.slurm_lines <- slurm_script_lines(.pipeline_cfg)
.crew_host <- crew_listen_host()
.use_crew <- isTRUE(.pipeline_cfg$use_crew %||% TRUE)
.cue_mode <- .pipeline_cfg$tar_cue_mode %||% "never"
.ctrl_mini <- merge_controller("elastic_mini", .pipeline_cfg$controllers$elastic_mini)
.ctrl_multi <- merge_controller("elastic_multi_cores", .pipeline_cfg$controllers$elastic_multi_cores)
.ctrl_big <- merge_controller("elastic_big_mem", .pipeline_cfg$controllers$elastic_big_mem)
.ctrl_30 <- merge_controller("elastic_big_30_cores", .pipeline_cfg$controllers$elastic_big_30_cores)

cli::cli_alert_info("targets pipeline cell type: {cur_ct}")
cli::cli_alert_info("pseudobulk h5ad: {.path {(.hdf5_abs)}}")
cli::cli_alert_info("edit_covariates: {.path {(.edit_cov_abs)}}")
cli::cli_alert_info("crew/slurm: {(.use_crew)}; cue_mode: {(.cue_mode)}")
cli::cli_alert_info("crew listen host: {.val {(.crew_host %||% 'default')}}")
cli::cli_alert_info(
  "MCMC: chains={(.chains)} cores={(.cores)} warmup={(.draws_warmup)} sampling={(.draws_sampling)}"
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

      hdf5_path = HDF5_ABS
      target_cell_type = CT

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
              workers = CTRL_MINI$workers,
              host = CREW_HOST,
              tasks_max = CTRL_MINI$tasks_max,
              seconds_idle = CTRL_MINI$seconds_idle,
              seconds_interval = CTRL_MINI$seconds_interval,
              crashes_max = CTRL_MINI$crashes_max,
              options_cluster = crew_options_slurm(
                script_lines = SLURM_LINES,
                memory_gigabytes_required = CTRL_MINI$memory_gigabytes_required,
                cpus_per_task = CTRL_MINI$cpus_per_task,
                time_minutes = CTRL_MINI$time_minutes,
                verbose = T
              )
            ),
            crew_controller_slurm(
              name = "elastic_multi_cores",
              workers = CTRL_MULTI$workers,
              host = CREW_HOST,
              tasks_max = CTRL_MULTI$tasks_max,
              seconds_idle = CTRL_MULTI$seconds_idle,
              crashes_max = CTRL_MULTI$crashes_max,
              options_cluster = crew_options_slurm(
                script_lines = SLURM_LINES,
                memory_gigabytes_required = CTRL_MULTI$memory_gigabytes_required,
                cpus_per_task = CTRL_MULTI$cpus_per_task,
                time_minutes = CTRL_MULTI$time_minutes,
                verbose = T
              )
            ),
            crew_controller_slurm(
              name = "elastic_big_mem",
              workers = CTRL_BIG$workers,
              host = CREW_HOST,
              tasks_max = CTRL_BIG$tasks_max,
              seconds_idle = CTRL_BIG$seconds_idle,
              crashes_max = CTRL_BIG$crashes_max,
              options_cluster = crew_options_slurm(
                script_lines = SLURM_LINES,
                memory_gigabytes_required = CTRL_BIG$memory_gigabytes_required,
                cpus_per_task = CTRL_BIG$cpus_per_task,
                time_minutes = CTRL_BIG$time_minutes,
                verbose = T
              )
            ),
            crew_controller_slurm(
              name = "elastic_big_30_cores",
              workers = CTRL_30$workers,
              host = CREW_HOST,
              tasks_max = CTRL_30$tasks_max,
              seconds_idle = CTRL_30$seconds_idle,
              crashes_max = CTRL_30$crashes_max,
              options_cluster = crew_options_slurm(
                script_lines = SLURM_LINES,
                memory_gigabytes_required = CTRL_30$memory_gigabytes_required,
                cpus_per_task = CTRL_30$cpus_per_task,
                time_minutes = CTRL_30$time_minutes,
                verbose = T
              )
            )
          )
        } else NULL
      )

      source(EDIT_COV_ABS)
      source(GET_ADJ_ABS)
      source(MODEL_SPEC_ABS)
      source(CONTRAST_UTILS_ABS)
      source(ADJUST_EXPR_ABS)
      source(FIT_AGE_ABS)
      source(FIT_SEX_ABS)
      if (file.exists(RM_UNWANTED_ABS)) source(RM_UNWANTED_ABS)

      list(
        # pseudobulk_sample ------
        tar_target(
          pseudobulk_sample,
          {
            cli::cli_alert_info("\n Loading data...\n")

            se = zellkonverter::readH5AD(hdf5_path, use_hdf5 = TRUE, reader = "R") %>%
              filter(cell_type_unified_ensemble == target_cell_type)

            rownames(se) = se %>% rownames() %>% str_remove('_X$')

            # Unique modelling keys are SummarizedExperiment colnames (pseudobulk
            # profile IDs). Biological sample_id remains metadata only.
            if (anyDuplicated(colnames(se))) {
              stop("SummarizedExperiment colnames are not unique", call. = FALSE)
            }

            source(EDIT_COV_ABS, local = FALSE)
            source(MODEL_SPEC_ABS, local = FALSE)

            cd <- as.data.frame(SummarizedExperiment::colData(se), optional = TRUE)
            cd$pseudobulk_id <- colnames(se)
            tbl <- tibble::as_tibble(cd) %>%
              mutate(cell_type = cell_type_unified_ensemble)
            tbl <- edit_covariates(tbl)

            cli::cli_alert_info("\n Edit metadata / healthy-only filter...\n")

            # Population counts after covariate harmonisation (incl. age_days > 365)
            n_prof <- nrow(tbl)
            n_healthy <- sum(tbl$disease_groups == "Normal", na.rm = TRUE)
            n_other <- n_prof - n_healthy
            donors_all <- dplyr::n_distinct(tbl$donor_id)
            datasets_all <- dplyr::n_distinct(tbl$dataset_id)
            tissues_all <- dplyr::n_distinct(tbl$tissue_groups)
            donors_h <- dplyr::n_distinct(tbl$donor_id[tbl$disease_groups == "Normal"])
            datasets_h <- dplyr::n_distinct(tbl$dataset_id[tbl$disease_groups == "Normal"])
            tissues_h <- dplyr::n_distinct(tbl$tissue_groups[tbl$disease_groups == "Normal"])
            cli::cli_alert_info(
              paste0(
                "After edit_covariates: profiles=", n_prof,
                " (healthy=", n_healthy, ", non-healthy=", n_other, ")",
                "; donors=", donors_all, " datasets=", datasets_all,
                " tissues=", tissues_all
              )
            )
            cli::cli_alert_info(
              paste0(
                "Healthy subset: donors=", donors_h,
                " datasets=", datasets_h, " tissues=", tissues_h
              )
            )

            # Modelling population: harmonised Normal only (retain disease_* for provenance)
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
            if (!inherits(se, "SummarizedExperiment")) {
              stop("SE class lost during metadata alignment", call. = FALSE)
            }

            cli::cli_alert_info("\n Filter samples that have enough genes > 0 but not too many ...\n")
            samples_with_right_number_of_detected_genes =
              (SummarizedExperiment::assay(se) > 0) |>
              colSums() |>
              divide_by(nrow(se)) |>
              dplyr::between(0.1, 1)
            se = se[, samples_with_right_number_of_detected_genes]

            # Sex / age exclusions before design matrix and normalisation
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

            cli::cli_alert_info("\nCalculating reference sample for scaling gene counts...\n")
            counts_mat <- SummarizedExperiment::assay(se, "counts")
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
            cli::cli_alert_info(
              "Reference sample from {length(gene_idx)}-gene subset (seed=1); mean_lib={round(mean_library_size, 1)}"
            )

            # Design-aware abundance filter (fixed CPM = 60, proportion = 0.7)
            se_for_design <- se |>
              tidybulk::resolve_complete_confounders_of_non_interest(sex, age_decade)
            if (!inherits(se_for_design, "SummarizedExperiment")) {
              stop(
                "resolve_complete_confounders_of_non_interest did not return a SummarizedExperiment; got ",
                paste(class(se_for_design), collapse = "/"),
                call. = FALSE
              )
            }
            cd_design <- droplevels(as.data.frame(SummarizedExperiment::colData(se_for_design)))
            design <- stats::model.matrix(
              ~ sex___altered + age_decade___altered,
              data = cd_design
            )
            stopifnot(nrow(design) == ncol(se_for_design))

            n_genes_before <- nrow(se_for_design)
            mini_cpm_threshold <- 60
            se <-
              se_for_design |>
              keep_abundant(
                design = design,
                minimum_count_per_million = mini_cpm_threshold,
                minimum_proportion = 0.7
              )
            # keep_abundant annotates .abundant; retain abundant genes only
            if (".abundant" %in% colnames(SummarizedExperiment::rowData(se))) {
              se <- se[SummarizedExperiment::rowData(se)$.abundant %in% TRUE, , drop = FALSE]
            }
            cli::cli_alert_info(
              "Abundance filter CPM>={mini_cpm_threshold}, prop>=0.7: genes {n_genes_before} -> {nrow(se)}"
            )

            se <- se |>
              scale_abundance(method = "TMMwsp", reference_sample = reference_sample) |>
              # Assay / dataset confounders only (healthy-only; disease not a model covariate)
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

            reference_offset <- as.numeric(
              SummarizedExperiment::colData(se)[reference_sample, "offset"]
            )
            reference_path = glue::glue(
              "{targets::tar_config_get('store')}/reference_sample_{target_cell_type |> make.names()}.rds"
            )
            saveRDS(
              list(
                sample = reference_sample,
                offset = reference_offset,
                offset_convention = "log_effective_library_size"
              ),
              file = reference_path
            )
            # Also stash on SE metadata for adjust_* within this campaign
            S4Vectors::metadata(se)$reference_sample <- reference_sample
            S4Vectors::metadata(se)$reference_offset <- reference_offset

            # Optional empirical dispersion prior (OFF by default; no silent fallback)
            if (isTRUE(USE_DISP_PRIOR)) {
              cli::cli_alert_info("Estimating dispersion prior via brmDE::estimate_dispersion_prior()")
              se <- brmDE::estimate_dispersion_prior(
                se,
                formula_abundance = formula_abundance_onesided,
                offset_column = "offset",
                abundance = "counts"
              )
            }

            offs <- SummarizedExperiment::colData(se)$offset
            cli::cli_alert_info(
              paste0(
                "se dimensions: ", nrow(se), " x ", ncol(se),
                "; offset median=", round(stats::median(offs, na.rm = TRUE), 3),
                " IQR=[", round(stats::quantile(offs, 0.25, na.rm = TRUE), 3), ", ",
                round(stats::quantile(offs, 0.75, na.rm = TRUE), 3), "]",
                "; design rank=", qr(design)$rank, "/", ncol(design)
              )
            )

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
            "brmDE",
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
            md <- S4Vectors::metadata(pseudobulk_sample)
            list(
              sample = md$reference_sample,
              offset = md$reference_offset,
              offset_convention = "log_effective_library_size"
            )
          },
          packages = c("S4Vectors", "SummarizedExperiment"),
          deployment = "main"
        ),

        tar_target(
          feature_df,
          {
            feats <- pseudobulk_sample |>
              distinct(.feature)
            gene_list <- GENE_LIST
            gene_limit <- GENE_LIMIT
            if (!is.null(gene_list) && length(gene_list) > 0) {
              want <- unique(as.character(gene_list))
              have <- as.character(feats$.feature)
              missing <- setdiff(want, have)
              if (length(missing)) {
                cli::cli_alert_warning(
                  "Pilot gene_list ineligible after preprocessing ({length(missing)}): {paste(missing, collapse = ', ')}"
                )
              }
              keep <- intersect(want, have)
              feats <- feats |> filter(.feature %in% keep)
              feats <- feats[match(keep, feats$.feature), , drop = FALSE]
              cli::cli_alert_info(
                "Pilot gene_list: {nrow(feats)} eligible / {length(want)} requested"
              )
            }
            if (!is.null(gene_limit) && is.finite(gene_limit) && gene_limit > 0) {
              if (nrow(feats) > as.integer(gene_limit)) {
                feats <- feats |> dplyr::slice_head(n = as.integer(gene_limit))
              }
              cli::cli_alert_info("Pilot gene_limit={gene_limit}: {nrow(feats)} genes")
            }
            if (!nrow(feats)) {
              stop("No genes left after pilot filters", call. = FALSE)
            }
            feats |>
              group_by(.feature) |>
              tar_group()
          },
          iteration = "group",
          packages = c("tidySummarizedExperiment", "targets", "purrr", "dplyr", "cli"),
          deployment = "main"
        ),

        # estimates_chunk ------
        tar_target(
          estimates_chunk,
          {
            warning(
              glue::glue("***** Gene:___{feature_df$.feature}___*****"),
              call. = FALSE
            )

            source(MODEL_SPEC_ABS, local = FALSE)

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
                    formula_abundance = formula_abundance_onesided,
                    formula_dispersion = formula_dispersion_onesided,
                    offset_column = "offset",
                    abundance = "counts",
                    family = brms::zero_inflated_negbinomial(),
                    coefficient_prior_scale = COEF_PRIOR_SCALE,
                    coefficient_prior_df = COEF_PRIOR_DF,
                    shape_prior_df = SHAPE_PRIOR_DF,
                    dispersion_prior_log_mean = NULL,
                    dispersion_prior_log_sd = NULL,
                    chains = CHAINS,
                    cores = CORES,
                    draws_warmup = DRAWS_WARMUP,
                    draws_sampling = DRAWS_SAMPLING,
                    backend = "cmdstanr",
                    control = list(
                      adapt_delta = ADAPT_DELTA,
                      max_treedepth = MAX_TREEDEPTH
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
            source(ADJUST_EXPR_ABS, local = FALSE)
            source(FIT_AGE_ABS, local = FALSE)
            source(CONTRAST_UTILS_ABS, local = FALSE)
            ref_off <- reference_scale$offset %||% 0
            estimates_chunk |>
              mutate(
                hypothesis_age_monotonic = map(brms_fit, fit_to_age_monotonic_changes),
                summary_tissue = map(brms_fit, hypothesis_tissue_fixed_effects),
                brms_fit_adjusted_tissue_estimate = map(
                  brms_fit,
                  ~ {
                    al <- align_sample_ids(.x, pseudobulk_sample_id)
                    out <- adjust_tissue(
                      .x,
                      sample_ids = if (isTRUE(al$ok)) al$sample_ids else NULL,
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
            "stringr"
          ),
          resources = tar_resources(crew = tar_resources_crew("elastic_mini")),
          error = "continue"
        ),

        tar_target(
          hypothesis_sex_differ_at_decades,
          {
            source(FIT_SEX_ABS, local = FALSE)
            source(CONTRAST_UTILS_ABS, local = FALSE)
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
            source(ADJUST_EXPR_ABS, local = FALSE)
            source(CONTRAST_UTILS_ABS, local = FALSE)
            ref_off <- reference_scale$offset %||% 0
            estimates_chunk |>
              mutate(
                brms_fit_adjusted_age_estimate = map(
                  brms_fit,
                  ~ {
                    al <- align_sample_ids(.x, pseudobulk_sample_id)
                    out <- adjust_age_effect(
                      .x,
                      sample_ids = if (isTRUE(al$ok)) al$sample_ids else NULL,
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
            "stringr"
          ),
          resources = tar_resources(crew = tar_resources_crew("elastic_mini")),
          error = "continue"
        )
      )
    }, ask = FALSE)
  }, list(
    CT = cur_ct,
    HDF5_ABS = .hdf5_abs,
    EDIT_COV_ABS = .edit_cov_abs,
    RM_UNWANTED_ABS = .rm_unwanted_abs,
    GET_ADJ_ABS = .get_adj_abs,
    FIT_AGE_ABS = .fit_age_abs,
    FIT_SEX_ABS = .fit_sex_abs,
    MODEL_SPEC_ABS = .model_spec_abs,
    ADJUST_EXPR_ABS = .adjust_expr_abs,
    CONTRAST_UTILS_ABS = .contrast_utils_abs,
    SLURM_LINES = .slurm_lines,
    CREW_HOST = .crew_host,
    USE_CREW = .use_crew,
    CUE_MODE = .cue_mode,
    CTRL_MINI = .ctrl_mini,
    CTRL_MULTI = .ctrl_multi,
    CTRL_BIG = .ctrl_big,
    CTRL_30 = .ctrl_30,
    USE_DISP_PRIOR = .use_disp_prior,
    COEF_PRIOR_SCALE = .coef_prior_scale,
    COEF_PRIOR_DF = .coef_prior_df,
    SHAPE_PRIOR_DF = .shape_prior_df,
    CHAINS = .chains,
    CORES = .cores,
    DRAWS_WARMUP = .draws_warmup,
    DRAWS_SAMPLING = .draws_sampling,
    ADAPT_DELTA = .adapt_delta,
    MAX_TREEDEPTH = .max_treedepth,
    GENE_LIMIT = .gene_limit,
    GENE_LIST = .gene_list
  ))

eval(tar_script_expr)
cli::cli_alert_success("Write tar_script successfully!")
