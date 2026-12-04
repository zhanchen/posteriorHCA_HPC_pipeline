# Resume Phase 2I store: invalidate+rebuild adjust_tissue/adjust_age only.
suppressPackageStartupMessages({
  library(targets)
  library(cli)
  library(dplyr)
})

repo <- "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS"
ctdir <- "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/NEW_CELL_TYPE_V2A_PILOT_2I/V2A_PILOT_2I_plasma"
store <- file.path(ctdir, "_targets")

source(file.path(repo, "functions/load_pipeline_config.R"))
cfg <- load_pipeline_config(file.path(repo, "config/phoenix_pilot_2i.yml"))
# Disable crew for this lightweight resume (adjust is CPU-light vs Stan)
cfg$use_crew <- FALSE
.pipeline_cfg <<- cfg
cur_ct <- "plasma"
assign("cur_ct", cur_ct, envir = .GlobalEnv)

setwd(ctdir)

# Meta fingerprint of estimates before
meta_before <- tar_meta(store = store)
est_before <- meta_before %>%
  dplyr::filter(grepl("^estimates_chunk", name)) %>%
  dplyr::select(name, time, seconds, bytes, data) %>%
  dplyr::arrange(name)
readr::write_csv(est_before, file.path(ctdir, "phase2j_estimates_meta_before.csv"))
cli_alert_info("estimates_chunk branches before: {nrow(est_before)}")

# Regenerate _targets.R with fixed adjust code
source(file.path(repo, "dynamic_tar_script.R"), local = FALSE)
cli_alert_success("Regenerated _targets.R")

# Confirm script no longer references align_sample_ids
script <- readLines("_targets.R")
stopifnot(!any(grepl("align_sample_ids", script)))
stopifnot(any(grepl("sample_id = pseudobulk_sample_id", script)))

# Invalidate adjust stems (and therefore dynamic branches)
tar_invalidate(c("adjust_tissue", "adjust_age"), store = store)
prog <- tar_progress(store = store)
cli_alert_info("After invalidate:")
print(as.data.frame(table(prog$progress)))

# Make only adjust targets
tar_make(
  names = c("adjust_tissue", "adjust_age"),
  store = store,
  callr_function = NULL
)

meta_after <- tar_meta(store = store)
est_after <- meta_after %>%
  dplyr::filter(grepl("^estimates_chunk", name)) %>%
  dplyr::select(name, time, seconds, bytes, data) %>%
  dplyr::arrange(name)
readr::write_csv(est_after, file.path(ctdir, "phase2j_estimates_meta_after.csv"))

# Verify estimates unchanged
same <- isTRUE(all.equal(est_before, est_after))
cli_alert_info("estimates meta unchanged: {same}")
if (!same) {
  print(est_before)
  print(est_after)
  stop("estimates_chunk metadata changed — unexpected rebuild")
}

# Validate adjust outputs
ids <- as.character(tar_read(pseudobulk_sample_id, store = store))
for (nm in c("adjust_tissue", "adjust_age")) {
  obj <- tar_read_raw(nm, store = store)
  col <- if (nm == "adjust_tissue") "brms_fit_adjusted_tissue_estimate" else "brms_fit_adjusted_age_estimate"
  stopifnot(nrow(obj) == 5L)
  for (i in seq_len(nrow(obj))) {
    x <- obj[[col]][[i]]
    stopifnot(!is.null(x), is.data.frame(x))
    stopifnot(nrow(x) == length(ids))
    stopifnot(identical(as.character(x$sample_id), ids))
    stopifnot("adjusted___Estimate" %in% names(x))
  }
  cli_alert_success("{nm}: 5/5 non-NULL, nrow={length(ids)}, sample_id OK")
}

# hypothesis still present
for (nm in c("hypothesis_age", "hypothesis_tissue", "hypothesis_sex")) {
  obj <- tar_read_raw(nm, store = store)
  stopifnot(is.data.frame(obj), nrow(obj) == 5L)
}
cli_alert_success("hypothesis targets still readable (5/5)")

cli_alert_success("Phase 2J resume OK")
