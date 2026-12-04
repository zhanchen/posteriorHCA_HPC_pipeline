#!/usr/bin/env Rscript
# Aggregate Phase 2K fit metrics, equivalence, downstream, and write report data.

suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(readr)
  library(purrr)
  library(tibble)
  library(stringr)
})

pipeline_root <- Sys.getenv(
  "POSTERIOR_HCA_PIPELINE_ROOT",
  unset = "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS"
)
source(file.path(pipeline_root, "scripts/phase2k/phase2k_common.R"), local = FALSE)

out_data <- file.path(pipeline_root, "reports/phase_02k_data")
dir.create(out_data, recursive = TRUE, showWarnings = FALSE)
summary_dir <- file.path(PHASE2K_ROOT, "summary")
dir.create(summary_dir, recursive = TRUE, showWarnings = FALSE)

fit_root <- file.path(PHASE2K_ROOT, "fits")
metric_files <- list.files(fit_root, pattern = "^metrics\\.csv$", recursive = TRUE, full.names = TRUE)
timing_files <- list.files(fit_root, pattern = "^timing\\.csv$", recursive = TRUE, full.names = TRUE)
down_files <- list.files(fit_root, pattern = "^downstream\\.csv$", recursive = TRUE, full.names = TRUE)
post_files <- list.files(fit_root, pattern = "^posterior_summary\\.csv$", recursive = TRUE, full.names = TRUE)
draws_files <- list.files(fit_root, pattern = "^draws_summary\\.csv$", recursive = TRUE, full.names = TRUE)
prov_files <- list.files(fit_root, pattern = "^brms_provenance\\.csv$", recursive = TRUE, full.names = TRUE)

safe_bind <- function(files) {
  if (!length(files)) return(tibble())
  bind_rows(lapply(files, function(f) {
    tryCatch(read_csv(f, show_col_types = FALSE), error = function(e) {
      message("skip ", f, ": ", conditionMessage(e))
      tibble()
    })
  }))
}

metrics <- safe_bind(metric_files)
timings <- safe_bind(timing_files)
downstream <- safe_bind(down_files)
posteriors <- safe_bind(post_files)
draws <- safe_bind(draws_files)
provenance <- safe_bind(prov_files)

# Attach sacct queue time if available
if (nrow(metrics) && requireNamespace("processx", quietly = TRUE) || TRUE) {
  jids <- unique(na.omit(metrics$slurm_job_id))
  jids <- jids[nzchar(jids)]
  queue_map <- tibble(slurm_job_id = character(), queue_seconds = double())
  if (length(jids)) {
    # Batch sacct
    cmd <- sprintf(
      "sacct -j %s -n -P -o JobID,Reserved 2>/dev/null || true",
      paste(jids, collapse = ",")
    )
    raw <- tryCatch(system(cmd, intern = TRUE), error = function(e) character())
    if (length(raw)) {
      parsed <- strsplit(raw, "|", fixed = TRUE)
      rows <- lapply(parsed, function(p) {
        if (length(p) < 2) return(NULL)
        jid <- sub("\\..*$", "", p[[1]])
        # Reserved is queue time HH:MM:SS or MM:SS
        rs <- p[[2]]
        secs <- NA_real_
        if (grepl("^[0-9]+:[0-9]{2}:[0-9]{2}$", rs)) {
          parts <- as.numeric(strsplit(rs, ":")[[1]])
          secs <- parts[1] * 3600 + parts[2] * 60 + parts[3]
        } else if (grepl("^[0-9]+:[0-9]{2}$", rs)) {
          parts <- as.numeric(strsplit(rs, ":")[[1]])
          secs <- parts[1] * 60 + parts[2]
        }
        tibble(slurm_job_id = jid, queue_seconds = secs)
      })
      queue_map <- bind_rows(rows) %>% distinct(slurm_job_id, .keep_all = TRUE)
    }
  }
  if (nrow(queue_map)) {
    metrics <- metrics %>%
      mutate(slurm_job_id = as.character(slurm_job_id)) %>%
      left_join(queue_map, by = "slurm_job_id", suffix = c("", "_sacct")) %>%
      mutate(queue_seconds = coalesce(queue_seconds_sacct, queue_seconds)) %>%
      select(-any_of("queue_seconds_sacct"))
  }
}

# Paired speedups vs A and B
speedup <- metrics %>%
  filter(status == "ok", mode == "full" | is.na(mode) | mode == "full") %>%
  select(config_id, gene, symbol, total_seconds, sampling_seconds, fit_seconds) %>%
  {
    base_a <- filter(., config_id == "A") %>%
      select(gene, total_A = total_seconds, sampling_A = sampling_seconds)
    base_b <- filter(., config_id == "B") %>%
      select(gene, total_B = total_seconds, sampling_B = sampling_seconds)
    left_join(., base_a, by = "gene") %>%
      left_join(base_b, by = "gene") %>%
      mutate(
        speedup_vs_A = total_A / total_seconds,
        speedup_vs_B = total_B / total_seconds,
        sampling_speedup_vs_A = sampling_A / sampling_seconds,
        sampling_speedup_vs_B = sampling_B / sampling_seconds
      )
  }

# Equivalence: compare posterior means vs A using MCSE.
# summarise_draws may omit mcse_mean; approximate as sd / sqrt(ess_bulk).
equiv <- tibble()
if (nrow(posteriors)) {
  posteriors <- posteriors %>%
    mutate(
      mcse_mean = if ("mcse_mean" %in% names(.)) {
        mcse_mean
      } else {
        sd / sqrt(pmax(ess_bulk, 1))
      }
    )
  ref <- posteriors %>% filter(config_id == "A") %>%
    select(gene, variable, mean_A = mean, median_A = median, sd_A = sd,
           q5_A = q5, q95_A = q95, mcse_A = mcse_mean)
  equiv <- posteriors %>%
    left_join(ref, by = c("gene", "variable")) %>%
    mutate(
      diff_mean = mean - mean_A,
      abs_diff = abs(diff_mean),
      within_2mcse = abs_diff <= 2 * (mcse_mean + mcse_A),
      within_3mcse = abs_diff <= 3 * (mcse_mean + mcse_A)
    )
}

# epred agreement vs A
epred_files <- list.files(fit_root, pattern = "^epred_re_na_mean\\.rds$", recursive = TRUE, full.names = TRUE)
epred_cmp <- tibble()
if (length(epred_files)) {
  parse_epred_path <- function(p) {
    # .../fits/A_label/ENSG.../epred_re_na_mean.rds
    parts <- strsplit(p, "/", fixed = TRUE)[[1]]
    gene <- parts[length(parts) - 1]
    cfgdir <- parts[length(parts) - 2]
    config_id <- substr(cfgdir, 1, 1)
    list(path = p, gene = gene, config_id = config_id)
  }
  meta <- lapply(epred_files, parse_epred_path)
  by_gene <- split(meta, vapply(meta, `[[`, "", "gene"))
  epred_cmp <- bind_rows(lapply(names(by_gene), function(g) {
    items <- by_gene[[g]]
    a <- items[vapply(items, function(x) x$config_id == "A", logical(1))]
    if (!length(a)) return(NULL)
    ref <- readRDS(a[[1]]$path)
    bind_rows(lapply(items, function(x) {
      v <- readRDS(x$path)
      # Raw Pearson can be wrecked by a few extreme ZINB predictive means;
      # log1p / relative metrics are the primary agreement measures.
      tibble(
        gene = g,
        config_id = x$config_id,
        cor = suppressWarnings(cor(ref, v, use = "complete.obs")),
        cor_log1p = suppressWarnings(cor(log1p(ref), log1p(v), use = "complete.obs")),
        cor_spearman = suppressWarnings(cor(ref, v, method = "spearman", use = "complete.obs")),
        median_abs_rel = stats::median(abs(ref - v) / pmax(ref, 1), na.rm = TRUE),
        mean_abs_diff = mean(abs(ref - v), na.rm = TRUE),
        max_abs_diff = max(abs(ref - v), na.rm = TRUE),
        rmse = sqrt(mean((ref - v)^2, na.rm = TRUE))
      )
    }))
  }))
}

# Downstream pass rates
down_summary <- if (nrow(downstream)) {
  downstream %>%
    group_by(config_id, gene, symbol) %>%
    summarise(
      n_targets = n(),
      n_ok = sum(ok, na.rm = TRUE),
      all_ok = all(ok, na.rm = TRUE),
      .groups = "drop"
    )
} else tibble()

# Fresh-session reload test for one successful fit per config (callr subprocess)
reload_results <- tibble()
probe_files <- list.files(fit_root, pattern = "^reload_probe\\.rds$", recursive = TRUE, full.names = TRUE)
if (length(probe_files) && requireNamespace("callr", quietly = TRUE)) {
  for (cfg in unique(CONFIG_TABLE$config_id)) {
    hits <- probe_files[grepl(paste0("/", cfg, "_"), probe_files)]
    if (!length(hits)) next
    flavour <- CONFIG_TABLE$brms_flavour[CONFIG_TABLE$config_id == cfg][[1]]
    probe_path <- hits[[1]]
    res <- tryCatch({
      callr::r(
        function(probe_path, flavour, pipeline_root) {
          source(file.path(pipeline_root, "scripts/phase2k/phase2k_common.R"), local = FALSE)
          setup_brms_libpaths(flavour)
          suppressPackageStartupMessages({
            library(brms)
            library(brmDE)
          })
          probe <- readRDS(probe_path)
          fit <- readRDS(probe$fit_path)
          pl <- brms::posterior_linpred(fit, ndraws = 5, re_formula = NA)
          list(ok = TRUE, detail = paste0("linpred_dim=", paste(dim(pl), collapse = "x")))
        },
        args = list(
          probe_path = probe_path,
          flavour = flavour,
          pipeline_root = pipeline_root
        ),
        timeout = 600
      )
    }, error = function(e) list(ok = FALSE, detail = conditionMessage(e)))
    reload_results <- bind_rows(
      reload_results,
      tibble(config_id = cfg, ok = isTRUE(res$ok), detail = res$detail %||% NA_character_, probe = probe_path)
    )
  }
}

# Software stamp
sha_file <- file.path(S2Z_LIB, "brms_S2Z_SOURCE.csv")
s2z_stamp <- if (file.exists(sha_file)) read_csv(sha_file, show_col_types = FALSE) else tibble()

# Compact report artefacts (repo). Large per-draw tables stay under PHASE2K summary only.
write_csv(metrics, file.path(out_data, "metrics_all.csv"))
write_csv(timings, file.path(out_data, "timings_all.csv"))
write_csv(speedup, file.path(out_data, "speedup_paired.csv"))
write_csv(downstream, file.path(out_data, "downstream_all.csv"))
write_csv(down_summary, file.path(out_data, "downstream_summary.csv"))
if (nrow(epred_cmp)) write_csv(epred_cmp, file.path(out_data, "epred_agreement.csv"))
if (nrow(provenance)) write_csv(provenance, file.path(out_data, "brms_provenance_all.csv"))
if (nrow(reload_results)) write_csv(reload_results, file.path(out_data, "reload_tests.csv"))
if (nrow(s2z_stamp)) write_csv(s2z_stamp, file.path(out_data, "s2z_brms_install.csv"))

if (nrow(equiv)) {
  equiv_sum <- equiv %>%
    filter(config_id %in% c("B", "C", "D", "E")) %>%
    group_by(config_id, param_group) %>%
    summarise(
      n = n(),
      pct_within_2mcse = mean(within_2mcse, na.rm = TRUE) * 100,
      pct_within_3mcse = mean(within_3mcse, na.rm = TRUE) * 100,
      median_abs_diff = median(abs_diff, na.rm = TRUE),
      .groups = "drop"
    )
  write_csv(equiv_sum, file.path(out_data, "equivalence_summary.csv"))
}

if (nrow(draws)) {
  draws_sum <- draws %>%
    filter(param_group %in% c(
      "population_fixed", "dataset_re", "dataset_sd", "nb_shape", "zero_inflation"
    )) %>%
    left_join(
      metrics %>%
        filter(status == "ok") %>%
        select(config_id, gene, sampling_seconds, total_seconds),
      by = c("config_id", "gene")
    ) %>%
    mutate(
      ess_bulk_per_sec_sampling = ess_bulk / sampling_seconds,
      ess_bulk_per_sec_total = ess_bulk / total_seconds
    ) %>%
    group_by(config_id, param_group) %>%
    summarise(
      median_rhat = median(rhat, na.rm = TRUE),
      median_ess_bulk = median(ess_bulk, na.rm = TRUE),
      median_ess_tail = median(ess_tail, na.rm = TRUE),
      median_bulk_ESS_per_sec_sampling = median(ess_bulk_per_sec_sampling, na.rm = TRUE),
      median_bulk_ESS_per_sec_total = median(ess_bulk_per_sec_total, na.rm = TRUE),
      .groups = "drop"
    )
  write_csv(draws_sum, file.path(out_data, "draws_diagnostics_summary.csv"))
}

# Full tables only on benchmark filesystem (not committed)
write_csv(posteriors, file.path(summary_dir, "posterior_summary_all.csv"))
if (nrow(equiv)) write_csv(equiv, file.path(summary_dir, "equivalence_vs_A.csv"))
if (nrow(draws)) write_csv(draws, file.path(summary_dir, "draws_summary_all.csv"))
file.copy(
  list.files(out_data, full.names = TRUE),
  summary_dir,
  overwrite = TRUE
)

# Aggregate executive numbers
exec <- list(
  n_metrics = nrow(metrics),
  n_ok = sum(metrics$status == "ok", na.rm = TRUE),
  configs_ok = paste(unique(metrics$config_id[metrics$status == "ok"]), collapse = ","),
  mean_speedup_C_vs_A = if (nrow(speedup)) {
    mean(speedup$speedup_vs_A[speedup$config_id == "C"], na.rm = TRUE)
  } else NA_real_,
  mean_speedup_C_vs_B = if (nrow(speedup)) {
    mean(speedup$speedup_vs_B[speedup$config_id == "C"], na.rm = TRUE)
  } else NA_real_
)
write.csv(
  as.data.frame(exec, stringsAsFactors = FALSE),
  file.path(out_data, "executive_numbers.csv"),
  row.names = FALSE
)

message("Wrote report data to ", out_data)
message("OK fits: ", exec$n_ok, "/", exec$n_metrics)
