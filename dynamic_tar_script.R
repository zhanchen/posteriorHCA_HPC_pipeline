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
.gene_status_abs <- normalizePath(
  file.path(.pipeline_cfg$pipeline_root, "functions", "gene_status.R"),
  winslash = "/", mustWork = FALSE
)
.mcmc_profile <- .pipeline_cfg$raw$model$mcmc_profile %||% .pipeline_cfg$model$mcmc_profile %||% "pilot"
.use_disp_prior <- isTRUE(.pipeline_cfg$raw$model$use_dispersion_prior %||% .pipeline_cfg$model$use_dispersion_prior %||% FALSE)
.offset_convention <- .pipeline_cfg$raw$model$offset_convention %||% .pipeline_cfg$model$offset_convention %||% "legacy_reciprocal_multiplier"
.coef_prior_scale <- .pipeline_cfg$raw$model$coefficient_prior_scale %||% .pipeline_cfg$model$coefficient_prior_scale %||% 1.4
.fitting_cores <- .pipeline_cfg$raw$model$fitting_cores %||% .pipeline_cfg$model$fitting_cores %||% 2L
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
      # Prefer component packages; tidyverse meta is optional (harfbuzz-sensitive)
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
      
      
      #-----------------------#
      # Functions -----
      #-----------------------#
      source(EDIT_COV_ABS)
      source(GET_ADJ_ABS)
      source(MODEL_SPEC_ABS)
      source(CONTRAST_UTILS_ABS)
      source(GENE_STATUS_ABS)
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

            # Sample-level QC: report and collapse duplicate sample_id in the
            # delivered v2 input (do not modify the source H5AD). Keep first hit.
            sid0 <- as.character(SummarizedExperiment::colData(se)$sample_id)
            if (anyNA(sid0) || any(!nzchar(sid0))) {
              stop("Missing/empty sample_id in pseudobulk colData", call. = FALSE)
            }
            if (anyDuplicated(sid0)) {
              dups0 <- unique(sid0[duplicated(sid0)])
              cli::cli_alert_warning(
                "Input has {length(dups0)} duplicated sample_id value(s) for {target_cell_type}; e.g. {paste(utils::head(dups0, 5), collapse = ', ')}. Keeping first column per sample_id."
              )
              keep0 <- !duplicated(sid0)
              se <- se[, keep0, drop = FALSE]
            }
            
            # Ensure helpers are present on crew workers even if global export misses them.
            source(EDIT_COV_ABS, local = FALSE)
            source(MODEL_SPEC_ABS, local = FALSE)
            # Call edit_covariates by name (not only via %>% ) so targets
            # global-dependency detection serialises it to crew workers.
            tbl = SummarizedExperiment::colData(se) %>% as_tibble() %>%
              mutate(cell_type = cell_type_unified_ensemble)
            tbl <- edit_covariates(tbl)
            
            cli::cli_alert_info("\n Edit metadata...\n")
            
            # Explicit colData join — do not use dplyr::inner_join on SE
            # (can dispatch to tibble and strip SummarizedExperiment).
            n_before_join <- ncol(se)
            cd <- as.data.frame(SummarizedExperiment::colData(se), optional = TRUE)
            if (!("sample_id" %in% names(cd))) {
              stop("pseudobulk colData lacks sample_id", call. = FALSE)
            }
            cd$sample_id <- as.character(cd$sample_id)
            tbl$sample_id <- as.character(tbl$sample_id)
            drop_cols <- setdiff(intersect(names(cd), names(tbl)), "sample_id")
            if (length(drop_cols)) {
              cd <- cd[, setdiff(names(cd), drop_cols), drop = FALSE]
            }
            cd2 <- dplyr::inner_join(cd, tbl, by = "sample_id")
            if (anyDuplicated(cd2$sample_id)) {
              dups <- unique(cd2$sample_id[duplicated(cd2$sample_id)])
              stop(
                "Metadata join multiplied samples: duplicated sample_id e.g. ",
                paste(utils::head(dups, 5), collapse = ", "),
                call. = FALSE
              )
            }
            # Keep assay column order; drop samples missing from edited metadata
            ord <- match(as.character(SummarizedExperiment::colData(se)$sample_id), cd2$sample_id)
            keep <- which(!is.na(ord))
            if (!length(keep)) {
              stop("Metadata join retained zero samples", call. = FALSE)
            }
            if (length(keep) < n_before_join) {
              cli::cli_alert_warning(
                "Metadata join dropped samples: before={n_before_join} after={length(keep)}"
              )
            }
            se <- se[, keep, drop = FALSE]
            cd2 <- cd2[ord[keep], , drop = FALSE]
            rownames(cd2) <- colnames(se)
            SummarizedExperiment::colData(se) <- S4Vectors::DataFrame(cd2, check.names = FALSE)
            n_after_join <- ncol(se)
            if (as.integer(n_after_join) > as.integer(n_before_join)) {
              stop(
                "Metadata join multiplied samples: before=", n_before_join,
                " after=", n_after_join, call. = FALSE
              )
            }
            if (!inherits(se, "SummarizedExperiment")) {
              stop("SE class lost during metadata join", call. = FALSE)
            }
            
            cd_se <- as.data.frame(SummarizedExperiment::colData(se))
            na_cols <- names(which(colSums(is.na(cd_se)) > 0))
            cli::cli_alert_info("\nNA columns: {paste(na_cols, collapse = ' ; ')}")
            
            cli::cli_alert_info("\n Filter samples that have enough genes > 0 but not too many ...\n")
            # Filter common genes
            # se = se[((assay(se, "gene_presence") > 0) |> rowSums() > (ncol(se) * 0.95)),,drop=FALSE ]
            
            # Filter samples that have enough genes > 0 but not too many
            samples_with_right_number_of_detected_genes =
              (SummarizedExperiment::assay(se) > 0) |>
              colSums() |>
              divide_by(nrow(se)) |>
              dplyr::between(0.1, 1)
            
            se = se[, samples_with_right_number_of_detected_genes]
            
            cli::cli_alert_info("\nCalculating reference sample for scaling gene counts...\n")
            
            # Use ONE gene universe for mean library size and per-sample library
            # sizes (Phase 2B review: previously mean used ~2000 random genes
            # while candidates used all genes — not comparable).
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
            
            reference_path = glue::glue(
              "{targets::tar_config_get('store')}/reference_sample_{target_cell_type |> make.names()}.rds"
            )
            saveRDS(reference_sample, file = reference_path)
            cli::cli_alert_info("\nReference sample saved: {file.exists(reference_path)}")
            
            # Explicit SE methods: avoid piping tibbles into S4 colData()
            # (worker failure: colData on tbl_df after resolve_complete_confounders).
            # Keep NSE via pipe into the namespaced tidybulk verb.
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
            
            h <- hat(design)
            MinSampleSize <- 1 / max(h)
            
            counts_matrix <- SummarizedExperiment::assay(se, "counts")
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
              
              # Eliminate complete confounders (creates *___altered columns)
              tidybulk:::resolve_complete_confounders_of_non_interest(assay_groups, dataset_id, disease_groups)
            
            # Single naming convention for dispersion + abundance formulas
            se <- sanitize_se_colnames(se)
            
            se <- se |>
              # Offset: legacy reciprocal multiplier (configurable; see model_spec.R)
              mutate(offset = log(1 / multiplier)) |>
              
              # Set intercept (sanitised names: ___ → _)
              mutate(
                ethnicity_groups = fct_relevel(ethnicity_groups, "European"),
                assay_groups_altered = fct_relevel(assay_groups_altered, "10x Genomics 3"),
                disease_groups_altered = fct_relevel(disease_groups_altered, "Normal"),
                age_bin = fct_relevel(age_bin, "Senior_50"),
                age_decade = fct_relevel(age_decade, "5")
              )
            
            if (identical(OFFSET_CONVENTION, "log_effective_library_size")) {
              se <- add_library_offsets(se, convention = "log_effective_library_size")
            }
            
            # Optional empirical dispersion prior (config model.use_dispersion_prior)
            # CANDIDATE design only — dataset as FE ≠ (1|dataset); default OFF.
            if (isTRUE(USE_DISP_PRIOR)) {
              cli::cli_alert_info("Estimating dispersion prior via brmDE::estimate_dispersion_prior()")
              se <- brmDE::estimate_dispersion_prior(
                se,
                formula_abundance = formula_dispersion_design,
                offset_column = "offset",
                abundance = "counts"
              )
              rd <- as.data.frame(SummarizedExperiment::rowData(se))
              n_ok <- if (all(c("dispersion_prior_log_mean", "dispersion_prior_log_sd") %in% names(rd))) {
                sum(is.finite(rd$dispersion_prior_log_mean) & rd$dispersion_prior_log_mean > 0 &
                      is.finite(rd$dispersion_prior_log_sd) & rd$dispersion_prior_log_sd > 0)
              } else {
                0L
              }
              cli::cli_alert_info(
                "Dispersion prior finite/positive for {n_ok} / {nrow(se)} genes"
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
            "SummarizedExperiment",
            "S4Vectors",
            "zellkonverter",
            "edgeR",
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
          {
            feats <- pseudobulk_sample |>
              distinct(.feature)
            # Bounded pilot: explicit gene list AFTER preprocessing (never expand silently)
            # Bind substituted constants to locals (cli glue cannot see symbols inside strings).
            gene_list <- GENE_LIST
            gene_limit <- GENE_LIMIT
            if (!is.null(gene_list) && length(gene_list) > 0) {
              want <- unique(as.character(gene_list))
              have <- as.character(feats$.feature)
              missing <- setdiff(want, have)
              if (length(missing)) {
                stop(
                  "Pilot gene_list contains ", length(missing),
                  " gene(s) absent after preprocessing: ",
                  paste(utils::head(missing, 10), collapse = ", "),
                  call. = FALSE
                )
              }
              feats <- feats |> filter(.feature %in% want)
              # Preserve requested order
              feats <- feats[match(want, feats$.feature), , drop = FALSE]
              cli::cli_alert_info("Pilot gene_list: {nrow(feats)} / {length(want)} matched")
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
            source(MODEL_SPEC_ABS, local = FALSE)
            source(GENE_STATUS_ABS, local = FALSE)
            feature_df |>
              mutate(se = map(.feature, ~ pseudobulk_sample[.x, , drop = FALSE])) |>
              mutate(
                fit_bundle = map2(.feature, se, function(feat, .x) {
                  n_na <- sum(is.na(SummarizedExperiment::assay(.x, "counts")))
                  if (n_na > 0) {
                    return(list(
                      brms_fit = NULL,
                      gene_status = record_gene_status(
                        feat, "estimates_chunk", "error",
                        message = paste0(n_na, " NA counts; brmDE rejects NAs (no silent drop/zero-fill)")
                      )
                    ))
                  }
                  off <- SummarizedExperiment::colData(.x)$offset
                  if (any(!is.finite(off))) {
                    return(list(
                      brms_fit = NULL,
                      gene_status = record_gene_status(
                        feat, "estimates_chunk", "error",
                        message = "non-finite offset values"
                      )
                    ))
                  }
                  res <- with_gene_status(feat, "estimates_chunk", {
                    fit_gene_brmde(
                      .x,
                      prior_cfg = default_model_priors(
                        coefficient_prior_scale = COEF_PRIOR_SCALE,
                        use_brmde_defaults = TRUE
                      ),
                      mcmc = mcmc_settings(MCMC_PROFILE, fitting_cores = FITTING_CORES),
                      use_dispersion_prior = USE_DISP_PRIOR
                    )
                  })
                  st <- res$status
                  if (!is.null(res$value)) {
                    st$dispersion_prior_status <- attr(res$value, "dispersion_prior_status") %||% NA_character_
                    st$n_fit_rows <- nrow(res$value$data)
                  }
                  list(brms_fit = res$value, gene_status = st)
                })
              ) |>
              mutate(
                brms_fit = map(fit_bundle, "brms_fit"),
                gene_status = map(fit_bundle, "gene_status")
              ) |>
              select(-se, -fit_bundle)
          },
          pattern = map(feature_df),
          packages = c(
            "brmDE",
            "brms",
            "glue",
            "stringr",
            "dplyr",
            "purrr",
            "tibble",
            "SummarizedExperiment",
            "tidySummarizedExperiment"
          ),
          resources = tar_resources(crew = tar_resources_crew("elastic_multi_cores")),
          cue = tar_cue(mode = "never")
        ),
        
        # Age monotonic contrasts + tissue adjustment (fixed-effect tissue model)
        tar_target(
          hypothesis_age_monotonic_and_adjust_tissue,
          {
          source(GENE_STATUS_ABS, local = FALSE)
          source(ADJUST_EXPR_ABS, local = FALSE)
          source(FIT_AGE_ABS, local = FALSE)
          source(CONTRAST_UTILS_ABS, local = FALSE)
          estimates_chunk |>
            mutate(
              age_bundle = map2(.feature, brms_fit, function(feat, x) {
                if (is.null(x)) {
                  return(list(
                    value = NULL,
                    status = record_gene_status(feat, "hypothesis_age", "skipped", "no brms_fit")
                  ))
                }
                with_gene_status(feat, "hypothesis_age", fit_to_age_monotonic_changes(x))
              }),
              tissue_bundle = map2(.feature, brms_fit, function(feat, x) {
                if (is.null(x)) {
                  return(list(
                    value = NULL,
                    status = record_gene_status(feat, "hypothesis_tissue", "skipped", "no brms_fit")
                  ))
                }
                with_gene_status(feat, "hypothesis_tissue", hypothesis_tissue_fixed_effects(x))
              }),
              adjust_tissue_bundle = map2(.feature, brms_fit, function(feat, x) {
                if (is.null(x)) {
                  return(list(
                    value = NULL,
                    status = record_gene_status(feat, "adjust_tissue", "skipped", "no brms_fit")
                  ))
                }
                al <- align_sample_ids(x, pseudobulk_sample_id)
                if (!isTRUE(al$ok)) {
                  return(list(
                    value = NULL,
                    status = record_gene_status(feat, "adjust_tissue", "error", al$message)
                  ))
                }
                res <- with_gene_status(feat, "adjust_tissue", {
                  adjust_tissue(x, sample_ids = al$sample_ids, offset_reference = 0)
                })
                if (!is.null(res$value)) {
                  res$value <- dplyr::select(
                    res$value, adjusted___Estimate, dplyr::any_of("sample_id")
                  )
                }
                res
              }),
              hypothesis_age_status = map(age_bundle, "status"),
              hypothesis_age_monotonic = map(age_bundle, "value"),
              hypothesis_tissue_status = map(tissue_bundle, "status"),
              summary_tissue = map(tissue_bundle, "value"),
              adjust_tissue_status = map(adjust_tissue_bundle, "status"),
              brms_fit_adjusted_tissue_estimate = map(adjust_tissue_bundle, "value"),
              Rhat_tissue = map_dbl(brms_fit, function(x) {
                if (is.null(x)) return(NA_real_)
                sm <- tryCatch(summary(x), error = function(e) NULL)
                if (is.null(sm) || is.null(sm$fixed)) return(NA_real_)
                rn <- rownames(sm$fixed)
                hit <- grepl("tissue_groups", rn)
                if (!any(hit)) return(NA_real_)
                max(sm$fixed[hit, "Rhat"], na.rm = TRUE)
              })
            ) |>
            select(
              -brms_fit, -age_bundle, -tissue_bundle, -adjust_tissue_bundle
            )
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
          source(GENE_STATUS_ABS, local = FALSE)
          source(FIT_SEX_ABS, local = FALSE)
          source(CONTRAST_UTILS_ABS, local = FALSE)
          estimates_chunk |>
            mutate(
              sex_bundle = map2(.feature, brms_fit, function(feat, x) {
                if (is.null(x)) {
                  return(list(
                    value = NULL,
                    status = record_gene_status(feat, "hypothesis_sex", "skipped", "no brms_fit")
                  ))
                }
                with_gene_status(feat, "hypothesis_sex", fit_to_sex_differ_at_decades(x))
              }),
              hypothesis_sex_status = map(sex_bundle, "status"),
              hypothesis_sex_differ_at_decades = map(sex_bundle, "value")
            ) |>
            select(-brms_fit, -sex_bundle)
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
        
        # adjust_age -----
        # Estimand A (age/sex structure retained). Estimand B is age_associated_contrast().
        tar_target(
          adjust_age,
          {
          source(GENE_STATUS_ABS, local = FALSE)
          source(ADJUST_EXPR_ABS, local = FALSE)
          estimates_chunk |>
            mutate(
              adjust_bundle = map2(.feature, brms_fit, function(feat, x) {
                if (is.null(x)) {
                  return(list(
                    value = NULL,
                    status = record_gene_status(feat, "adjust_age", "skipped", "no brms_fit")
                  ))
                }
                al <- align_sample_ids(x, pseudobulk_sample_id)
                if (!isTRUE(al$ok)) {
                  return(list(
                    value = NULL,
                    status = record_gene_status(feat, "adjust_age", "error", al$message)
                  ))
                }
                res <- with_gene_status(feat, "adjust_age", {
                  adjust_age_effect(x, sample_ids = al$sample_ids, offset_reference = 0)
                })
                if (!is.null(res$value)) {
                  res$value <- dplyr::select(
                    res$value, adjusted___Estimate, dplyr::any_of("sample_id")
                  )
                }
                res
              }),
              adjust_age_status = map(adjust_bundle, "status"),
              brms_fit_adjusted_age_estimate = map(adjust_bundle, "value")
            ) |>
            select(-brms_fit, -adjust_bundle)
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
    CONTRAST_UTILS_ABS = .contrast_utils_abs,
    GENE_STATUS_ABS = .gene_status_abs,
    SLURM_LINES = .slurm_lines,
    CREW_HOST = .crew_host,
    USE_CREW = .use_crew,
    CUE_MODE = .cue_mode,
    CTRL_MINI = .ctrl_mini,
    CTRL_MULTI = .ctrl_multi,
    CTRL_BIG = .ctrl_big,
    CTRL_30 = .ctrl_30,
    MCMC_PROFILE = .mcmc_profile,
    USE_DISP_PRIOR = .use_disp_prior,
    OFFSET_CONVENTION = .offset_convention,
    COEF_PRIOR_SCALE = .coef_prior_scale,
    FITTING_CORES = as.integer(.fitting_cores),
    GENE_LIMIT = .gene_limit,
    GENE_LIST = .gene_list
  )) # cur_ct is the cell type; paths/controllers/model settings injected from config

eval(tar_script_expr)
cli::cli_alert_success("Write tar_script successfully!")
