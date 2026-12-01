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
    !exists("merge_controller", mode = "function")) {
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
.mcmc_profile <- .pipeline_cfg$raw$model$mcmc_profile %||% .pipeline_cfg$model$mcmc_profile %||% "pilot"
.use_disp_prior <- isTRUE(.pipeline_cfg$raw$model$use_dispersion_prior %||% .pipeline_cfg$model$use_dispersion_prior %||% FALSE)
.offset_convention <- .pipeline_cfg$raw$model$offset_convention %||% .pipeline_cfg$model$offset_convention %||% "legacy_reciprocal_multiplier"
.coef_prior_scale <- .pipeline_cfg$raw$model$coefficient_prior_scale %||% .pipeline_cfg$model$coefficient_prior_scale %||% 1.4
.slurm_lines <- slurm_script_lines(.pipeline_cfg)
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

# cell type:
# [1] "b naive"         "cd14 mono"       "cd16 mono"       "cd4 naive"
# [5] "cd4 tcm"         "cd4 th17 em"     "cd8 naive"       "cd8 tcm"
# [9] "cd8 tem"         "t cd4"           "t cd8"           "tgd"
# [13] "treg"            "monocytic"       "b memory"        "cd4 th1/th17 em"
# [17] "cytotoxic"       "cd4 th2 em"      "progenitor"      "mait"
# [21] "nk"              "t"               "macrophage"      "cd4 fh em"
# [25] "cd4 tem"         "cd4 th1 em"      "cdc"             "b"
# [29] "dc"              "plasma"          "granulocyte"     "erythrocyte"
# [33] "pdc"             "ilc"             "neuron"          "glial"
# [37] "pericyte"        "endothelial"     "immune"          "blood"
# [41] "muscle"          "stromal"         "mesothelial"     "epithelial"
# [45] "liver"           "mast"            "nkt"             "renal"
# [49] "endocrine"       "reproductive"    "secretory"       "fat"
# [53] "pneumocyte"      "myoepithelial"   "sensory"         "lens"
# [57] "epidermal"       "cartilage"       "bone"

tar_script_expr <-
  substitute({
    tar_script({
      library(tidyverse)
      library(targets)
      library(tarchetypes)
      library(glue)
      # library(qs)
      if (isTRUE(USE_CREW)) {
        library(crew)
        library(crew.cluster)
      }
      
      ## Input paths (injected absolute paths at script-write time) -----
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
        
        # debug = "estimates_chunk",  # forces estimates_chunk to cue=always (full re-fit). Comment out for production runs.
        
        controller = if (isTRUE(USE_CREW)) crew_controller_group(
          crew_controller_slurm(
            name = "elastic_mini",
            workers = CTRL_MINI$workers,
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
        ) else NULL
      )
      
      
      #-----------------------#
      # Functions -----
      #-----------------------#
      source(EDIT_COV_ABS)
      source(GET_ADJ_ABS)
      source(MODEL_SPEC_ABS)
      source(ADJUST_EXPR_ABS)
      source(FIT_AGE_ABS)
      source(FIT_SEX_ABS)
      # Optional legacy helper (kept for reference; adjust_* uses brmDE)
      if (file.exists(RM_UNWANTED_ABS)) source(RM_UNWANTED_ABS)
      
      #-----------------------#
      # Pipeline --------
      #-----------------------#
      
      list(
        # This target loads and processes the pseudobulk sample data. It imports a HDF5 SummarizedExperiment,
        # applies filters to retain shared genes, immune cells, and samples marked for analysis, integrates age metadata,
        # filters for common genes and samples with an appropriate number of detected genes, computes the mean library size,
        # selects a reference sample, and performs normalisation and scaling.
        # pseudobulk_sample ------
        tar_target(
          pseudobulk_sample,
          {
            cli::cli_alert_info("\n Loading data...\n")
            
            se = zellkonverter::readH5AD(hdf5_path, use_hdf5 = TRUE, reader = "R") %>% filter(cell_type_unified_ensemble == target_cell_type)
            
            # Clean row names early to avoid indexing issues
            rownames(se) = se %>% rownames() %>% str_remove('_X$')
            
            tbl = se %>% colData() %>% as_tibble() %>%
              mutate(cell_type = cell_type_unified_ensemble) %>%
              edit_covariates()
            
            cli::cli_alert_info("\n Edit metadata...\n")
            
            se <- se %>%
              select(-(
                intersect(se %>% colData() %>% colnames(), tbl %>% colnames()) %>%
                  setdiff('sample_id')
              )) %>%
              inner_join(tbl, copy = T)
            
            cli::cli_alert_info(
              se %>% colData() %>% as_tibble() %>% is.na() %>% colSums() %>% {
                .[. > 0]
              } %>% names() %>% paste0(collapse  = ' ; ') %>% paste0('\nNA columns: ', .)
            )
            
            cli::cli_alert_info("\n Filter samples that have enough genes > 0 but not too many ...\n")
            # Filter common genes
            # se = se[((assay(se, "gene_presence") > 0) |> rowSums() > (ncol(se) * 0.95)),,drop=FALSE ]
            
            # Filter samples that have enough genes > 0 but not too many
            samples_with_right_number_of_detected_genes =
              (se |> assay() > 0) |>
              colSums() |>
              divide_by(nrow(se)) |>
              dplyr::between(0.1, 1)
            
            se = se[, samples_with_right_number_of_detected_genes]
            
            cli::cli_alert_info("\nCalculating reference sample for scaling gene counts...\n")
            
            # Compute mean library size
            mean_library_size <- se |>
              assay("counts") |>
              _[nrow(se) |> seq_len() |> sample(size = 2000), ] |>
              colSums() |>
              mean()
            
            # Optional: retrieve the sample name (column name in the SummarizedExperiment)
            reference_index <-
              se |>
              assay("counts") |>
              colSums() |>
              {
                \(x) abs(x - mean_library_size)
              }() |>                          # Calculate absolute difference from the mean
              which.min()                     # Identify the smallest difference
            reference_sample <- colnames(se)[reference_index]
            
            reference_path = glue::glue(
              "{targets::tar_config_get('store')}/reference_sample_{target_cell_type |> make.names()}.rds"
            )
            saveRDS(reference_sample, file = reference_path)
            cli::cli_alert_info("\nReference sample saved: {file.exists(reference_path)}")
            
            design =
              se |>
              
              # Discretise the age for the following operation
              # mutate(is_old_individual = age_days > 50 * 365) |>
              
              # This is to resolve some confounders to preserve the genes.
              # In this case we care about data variability, not the actual meaning of the variables
              resolve_complete_confounders_of_non_interest(sex, age_decade) |>
              colData() |>
              droplevels() |>
              model.matrix( ~ sex___altered + age_decade___altered, data = _)
            
            h <- hat(design)
            MinSampleSize <- 1 / max(h)
            
            counts_matrix <- assay(se, "counts")
            lib.size <- colSums(counts_matrix)
            CPM <- edgeR::cpm(counts_matrix, lib.size = lib.size)
            
            quantile_cpm = CPM %>%
              apply(
                1, quantile, 
                probs =  1 - MinSampleSize %>%
                  ceiling() %>%
                  {. / ncol(se)}
              )
            
            mini_cpm_threshold = quantile_cpm %>% quantile(0.5) %>% unname()
            cli::cli_alert_info("\nMini_cpm_threshold = {mini_cpm_threshold}")
            
            se =
              se |>
              keep_abundant(
                design = design,
                minimum_count_per_million = mini_cpm_threshold
              ) |>
              
              # Get scaling factor
              scale_abundance(method = "TMMwsp", reference_sample = reference_sample) |>
              # offset_calcuation(method = "TMMwsp", reference_sample = reference_sample) |>
              
              # Drop sex unknown as causes problem during fit
              mutate(
                sex = if_else(sex |> is.na(), "unknown", sex),
                ethnicity_groups = if_else(
                  ethnicity_groups |> is.na(),
                  "Other/Unknown",
                  ethnicity_groups
                )
              ) |>
              filter(sex != "unknown") |>
              filter(!age_bin |> is.na()) |>
              
              # Eliminate complete confounders
              tidybulk:::resolve_complete_confounders_of_non_interest(assay_groups, dataset_id, disease_groups) |>
              
              # Offset: legacy reciprocal multiplier (configurable; see model_spec.R)
              mutate(offset = log(1 / multiplier)) |>
              
              # Set intercept
              mutate(
                ethnicity_groups = fct_relevel(ethnicity_groups, "European"),
                assay_groups___altered = fct_relevel(assay_groups___altered, "10x Genomics 3"),
                disease_groups___altered = fct_relevel(disease_groups___altered, "Normal"),
                # age_bin = fct_relevel(age_bin, "Adolescence")
                age_bin = fct_relevel(age_bin, "Senior_50"),
                age_decade = fct_relevel(age_decade, "5")
              )
            
            if (identical(OFFSET_CONVENTION, "log_effective_library_size")) {
              se <- add_library_offsets(se, convention = "log_effective_library_size")
            }
            
            # Optional empirical dispersion prior (config model.use_dispersion_prior)
            if (isTRUE(USE_DISP_PRIOR)) {
              cli::cli_alert_info("Estimating dispersion prior via brmDE::estimate_dispersion_prior()")
              se <- brmDE::estimate_dispersion_prior(
                se,
                formula_abundance = formula_dispersion_design,
                offset_column = "offset",
                abundance = "counts"
              )
            }
            
            # # Add dispersion
            # rowData(se)  =
            #   rowData(se) |>
            #   as_tibble(rownames = ".feature") |>
            #   left_join(glmGamPoi_overdispersions |> enframe(name = ".feature", value = "dispersion")) |>
            #   data.frame(row.names = ".feature") |> DataFrame()
            
            cli::cli_alert_info("\n se dimensions: {nrow(se)} x {ncol(se)}")
            
            se
            
            # load process data to save time when testing
            # loadHDF5SummarizedExperiment('/hpcfs/groups/phoenix-hpc-mangiola_laboratory/Mangiola_ImmuneAtlas/taskforce_shared_folder/pseduobulk_sample_tar_load_altered/')
          },
          packages = c(
            "tidybulk",
            "HDF5Array",
            "tidySummarizedExperiment",
            "magrittr",
            "tibble",
            "forcats",
            "readr",
            "stringr",
            "dplyr",
            "brmDE",
            "cli"
          ),
          resources = tar_resources(crew = tar_resources_crew("elastic_big_mem")),
          memory = "persistent",
          error = "stop"
        ),
        
        # sample_id ------
        # This target extracts unique sample ids from the pseudobulk sample
        tar_target(
          pseudobulk_sample_id,
          pseudobulk_sample |> colnames(),
          packages = c("tidySummarizedExperiment", "targets", "purrr", "dplyr"),
          # resources = tar_resources(crew = tar_resources_crew("elastic"))
          deployment = "main"
        ),
        
        # feature_df ------
        # This target extracts unique features from the pseudobulk sample and groups them into
        # chunks for parallel processing.
        tar_target(
          feature_df,
          pseudobulk_sample |>
            distinct(.feature) |>
            # testing genes that ran for long time
            # filter(.feature %in% readRDS('/hpcfs/groups/phoenix-hpc-mangiola_laboratory/Mangiola_ImmuneAtlas/ning_data/ethnicity_umap_selected_genes.rds')) |>
            # slice_sample(n=10) %>%
            group_by(.feature) |>
            tar_group(),
          iteration = "group",
          packages = c("tidySummarizedExperiment", "targets", "purrr", "dplyr"),
          # resources = tar_resources(crew = tar_resources_crew("elastic_mini")),
          deployment = "main"
        ),
        
        # se_df 
        # This target creates a list-column of SummarizedExperiment objects,
        # with each object corresponding to a distinct feature.
        # tar_target(
        #   se_df,
        #   feature_df |> mutate(se = map(.feature, ~
        #                                   pseudobulk_sample[.x, , drop = FALSE]))  ,
        #   pattern = map(feature_df),
        #   packages = c("brms", "glue"),
        #   # resources = tar_resources(crew = tar_resources_crew("elastic_mini"))
        #   deployment = "main"
        # ),
        
        # estimates_chunk ------
        # Per-gene ZINB fits via brmDE::estimate_gene() using the Phase 2A formulas.
        tar_target(
          estimates_chunk,
          {
            feature_df |>
              mutate(se = map(.feature, ~ pseudobulk_sample[.x, , drop = FALSE])) |>
              mutate(brms_fit = map(se, ~ {
                n_na <- sum(is.na(SummarizedExperiment::assay(.x, "counts")))
                if (n_na > 0) {
                  warning(glue::glue("You have {n_na} NAs in counts for {rownames(.x)[1]}; estimate_gene will error if they remain"))
                }
                fit_gene_brmde(
                  .x,
                  prior_cfg = default_model_priors(
                    coefficient_prior_scale = COEF_PRIOR_SCALE,
                    use_brmde_defaults = TRUE
                  ),
                  mcmc = mcmc_settings(MCMC_PROFILE),
                  use_dispersion_prior = USE_DISP_PRIOR
                )
              })) |>
              select(-se)
          },
          pattern = map(feature_df),
          packages = c(
            "brmDE",
            "brms",
            "glue",
            "stringr",
            "dplyr",
            "purrr",
            "SummarizedExperiment",
            "tidySummarizedExperiment"
          ),
          resources = tar_resources(crew = tar_resources_crew("elastic_multi_cores")),
          cue = tar_cue(mode = "never")
        ),
        
        # Age monotonic contrasts + tissue adjustment (fixed-effect tissue model)
        tar_target(
          hypothesis_age_monotonic_and_adjust_tissue,
          estimates_chunk |>
            mutate(
              hypothesis_age_monotonic = map(brms_fit, fit_to_age_monotonic_changes)
            ) |>
            mutate(
              summary_tissue = map(brms_fit, function(x) {
                # Fixed-effect tissue contrasts (replaces legacy r_tissue leave-one-out)
                hypothesis_tissue_fixed_effects(x, test_above_log2FC = 0)
              })
            ) |>
            mutate(
              Rhat_tissue = map_dbl(brms_fit, function(x) {
                # No tissue RE; report max Rhat over tissue-related fixed effects if present
                sm <- tryCatch(summary(x), error = function(e) NULL)
                if (is.null(sm) || is.null(sm$fixed)) return(NA_real_)
                rn <- rownames(sm$fixed)
                hit <- grepl("tissue_groups", rn)
                if (!any(hit)) return(NA_real_)
                max(sm$fixed[hit, "Rhat"], na.rm = TRUE)
              })
            ) |>
            mutate(
              brms_fit_adjusted_tissue_estimate = map(brms_fit, function(x) {
                df <- tryCatch(
                  adjust_tissue(x, sample_ids = pseudobulk_sample_id, offset_reference = 0),
                  error = function(e) NULL
                )
                if (is.null(df)) return(NULL)
                if (nrow(df) == length(pseudobulk_sample_id)) {
                  df |>
                    dplyr::select(adjusted___Estimate, dplyr::any_of("sample_id"))
                } else {
                  NULL
                }
              })
            ) |>
            select(-brms_fit),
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
          error = "null"
        ),
        
        tar_target(
          hypothesis_sex_differ_at_decades,
          estimates_chunk |>
            mutate(
              hypothesis_sex_differ_at_decades = map(brms_fit, fit_to_sex_differ_at_decades)
            ) |>
            select(-brms_fit),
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
          error = "null"
        ),
        
        # adjust_age -----
        # NOTE: semantics changed under FE tissue model; see adjust_expression.R
        tar_target(
          adjust_age,
          estimates_chunk |>
            mutate(
              brms_fit_adjusted_age_estimate = map(brms_fit, function(x) {
                df <- tryCatch(
                  adjust_age_effect(x, sample_ids = pseudobulk_sample_id, offset_reference = 0),
                  error = function(e) NULL
                )
                if (is.null(df)) return(NULL)
                if (nrow(df) == length(pseudobulk_sample_id)) {
                  df |>
                    dplyr::select(adjusted___Estimate, dplyr::any_of("sample_id"))
                } else {
                  NULL
                }
              })
            ) |>
            select(-brms_fit),
          pattern = map(estimates_chunk),
          packages = c(
            "brmDE",
            "brms",
            "glue",
            "dplyr",
            "purrr",
            "stringr"
          ),
          resources = tar_resources(crew = tar_resources_crew("elastic_mini")),
          error = "null"
        )
  
        
      ) # end ) of all target list
      
    }, ask = FALSE) # end of tar_script
    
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
    SLURM_LINES = .slurm_lines,
    USE_CREW = .use_crew,
    CUE_MODE = .cue_mode,
    CTRL_MINI = .ctrl_mini,
    CTRL_MULTI = .ctrl_multi,
    CTRL_BIG = .ctrl_big,
    CTRL_30 = .ctrl_30,
    MCMC_PROFILE = .mcmc_profile,
    USE_DISP_PRIOR = .use_disp_prior,
    OFFSET_CONVENTION = .offset_convention,
    COEF_PRIOR_SCALE = .coef_prior_scale
  )) # cur_ct is the cell type; paths/controllers/model settings injected from config

eval(tar_script_expr)
cli::cli_alert_success("Write tar_script successfully!")
