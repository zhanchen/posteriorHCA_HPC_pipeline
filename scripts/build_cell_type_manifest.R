#!/usr/bin/env Rscript
# Build config/cell_type_manifest.csv by cross-referencing:
#   1) Nectar published catalog (live snapshot preferred)
#   2) Historical HPC batch lists / NEW_CELL_TYPE_ops status
#   3) Available labels in the merged H5AD obs
#
# Does not silently drop previously published types.

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
  library(stringr)
  library(readr)
  library(cli)
})

pipeline_root <- {
  fa <- grep("^--file=", commandArgs(trailingOnly = FALSE), value = TRUE)
  if (length(fa) == 1L) {
    dirname(dirname(normalizePath(sub("^--file=", "", fa))))
  } else {
    normalizePath(".", winslash = "/", mustWork = FALSE)
  }
}

snap_dir <- file.path(pipeline_root, "reports", "catalog_snapshots")
audit_dir <- file.path(pipeline_root, "reports", "audit_scratch")
out_csv <- file.path(pipeline_root, "config", "cell_type_manifest.csv")

# --- Published catalog (verified via object-store download) ---
latest_live <- file.path(snap_dir, "nectar_latest_live_2026-12-01.csv")
latest_local <- file.path(snap_dir, "nectar_latest_local_2026-12-01.csv")
catalog_path <- if (file.exists(latest_live)) latest_live else latest_local
if (!file.exists(catalog_path)) {
  # last resort: group Nectar meta
  catalog_path <- "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/Nectar/meta/latest.csv"
}
catalog <- read_csv(catalog_path, show_col_types = FALSE)
cli_alert_info("Catalog: {.path {catalog_path}} ({nrow(catalog)} rows)")

# Map storage names back to raw labels used in modelling / H5AD.
# make.names is not always invertible when '/' or spaces collide — maintain explicit map.
storage_to_raw <- c(
  "b.memory" = "b memory",
  "b.naive" = "b naive",
  "cd14.mono" = "cd14 mono",
  "cd16.mono" = "cd16 mono",
  "cd4.fh.em" = "cd4 fh em",
  "cd4.naive" = "cd4 naive",
  "cd4.tcm" = "cd4 tcm",
  "cd4.th1.em" = "cd4 th1 em",
  "cd4.th1.th17.em" = "cd4 th1/th17 em",
  "cd4.th17.em" = "cd4 th17 em",
  "cd4.th2.em" = "cd4 th2 em",
  "cd8.naive" = "cd8 naive",
  "cd8.tcm" = "cd8 tcm",
  "cd8.tem" = "cd8 tem",
  "cdc" = "cdc",
  "cytotoxic" = "cytotoxic",
  "endothelial" = "endothelial",
  "epithelial" = "epithelial",
  "granulocyte" = "granulocyte",
  "ilc" = "ilc",
  "macrophage" = "macrophage",
  "mait" = "mait",
  "mast" = "mast",
  "monocytic" = "monocytic",
  "muscle" = "muscle",
  "nk" = "nk",
  "nkt" = "nkt",
  "pdc" = "pdc",
  "pericyte" = "pericyte",
  "plasma" = "plasma",
  "secretory" = "secretory",
  "stromal" = "stromal",
  "tgd" = "tgd",
  "treg" = "treg"
)

# Verify make.names consistency
bad_map <- names(storage_to_raw)[make.names(unname(storage_to_raw)) != names(storage_to_raw)]
if (length(bad_map)) {
  cli_alert_danger("storage_to_raw inconsistent with make.names for: {paste(bad_map, collapse=', ')}")
}

published <- catalog %>%
  mutate(
    storage_cell_type = ct_name,
    cell_type = unname(storage_to_raw[ct_name]),
    published_version = paste0(container, "/ver_no=", ver_no),
    published_n_genes = as.integer(n_genes),
    previously_published = TRUE
  )

# Catch catalog entries missing from explicit map
missing_map <- published$storage_cell_type[is.na(published$cell_type)]
if (length(missing_map)) {
  cli_alert_warning("No raw map for catalog storage names: {paste(missing_map, collapse=', ')}; using make.names inverse fallback")
  published <- published %>%
    mutate(cell_type = if_else(is.na(cell_type), storage_cell_type, cell_type))
}

# --- Historical candidates (batch_run comments; not all published) ---
hist_immune <- c(
  "plasma", "nk", "cd4 naive", "cd8 naive", "cd4 th1/th17 em", "cd4 th17 em",
  "mait", "tgd", "cd4 fh em", "cd4 th2 em", "cd8 tem", "cd4 tcm", "b memory",
  "b naive", "macrophage", "cd8 tcm", "treg", "monocytic", "cd4 th1 em",
  "granulocyte", "nkt", "cdc", "pdc", "cd14 mono", "cd16 mono", "ilc", "mast",
  "cytotoxic"
)
hist_nonimmune <- c(
  "epithelial", "stromal", "muscle", "secretory", "pericyte", "endothelial"
)
historical <- tibble(
  cell_type = c(hist_immune, hist_nonimmune),
  previously_attempted_hist = TRUE,
  hist_is_immune = cell_type %in% hist_immune
)

# --- Ops status (local HPC attempts) ---
ops_path <- "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/NEW_CELL_TYPE_ops/status/new_cell_type_pipeline_status_wide.csv"
ops <- if (file.exists(ops_path)) {
  read_csv(ops_path, show_col_types = FALSE) %>%
    mutate(
      storage_cell_type = str_remove(cell_type, "^V\\d+_"),
      previously_attempted_ops = TRUE
    ) %>%
    select(storage_cell_type, previously_attempted_ops, script_era, last_meta_time)
} else {
  tibble(storage_cell_type = character(), previously_attempted_ops = logical())
}

# --- Coverage from H5AD audit ---
cov_path <- file.path(audit_dir, "celltype_coverage.csv")
if (!file.exists(cov_path)) {
  stop("Missing ", cov_path, " — run scripts/audit_input_h5ad.R or tmp probe first.")
}
cov <- read_csv(cov_path, show_col_types = FALSE) %>%
  rename(cell_type = cell_type_unified_ensemble)

# Immune tree leaves (L3 candidates)
tree_path <- "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/HCA_2024_2025/data/immune_tree.csv"
tree_leaves <- character()
if (file.exists(tree_path)) {
  tree <- read.csv(tree_path, check.names = FALSE)
  nodes <- tree[[1]]
  mat <- as.matrix(tree[, -1, drop = FALSE])
  storage.mode(mat) <- "numeric"
  tree_leaves <- nodes[rowSums(mat, na.rm = TRUE) == 0]
}

nonimmune_known <- c(
  "epithelial", "stromal", "muscle", "secretory", "pericyte", "endothelial",
  "neuron", "glial", "mesothelial", "endocrine", "fat", "blood", "renal",
  "liver", "epidermal", "sensory", "pneumocyte", "myoepithelial", "cartilage",
  "bone", "reproductive", "lens", "other", "progenitor"
)

# Universe: published + historical + all data labels (for eligibility review)
universe <- sort(unique(c(
  published$cell_type,
  historical$cell_type,
  cov$cell_type
)))

manifest <- tibble(cell_type = universe) %>%
  mutate(storage_cell_type = make.names(cell_type)) %>%
  left_join(
    published %>%
      select(cell_type, storage_cell_type_pub = storage_cell_type, previously_published,
             published_version, published_n_genes),
    by = "cell_type"
  ) %>%
  left_join(historical, by = "cell_type") %>%
  left_join(ops, by = c("storage_cell_type" = "storage_cell_type")) %>%
  left_join(cov, by = "cell_type") %>%
  mutate(
    previously_published = coalesce(previously_published, FALSE),
    previously_attempted = coalesce(previously_attempted_hist, FALSE) |
      coalesce(previously_attempted_ops, FALSE) |
      previously_published,
    available_in_new_data = cell_type %in% cov$cell_type,
    n_pseudobulk_profiles = coalesce(n_pseudobulk_profiles, 0L),
    n_donors = coalesce(n_donors, 0L),
    n_datasets = coalesce(n_datasets, 0L),
    n_tissues = coalesce(n_tissues, 0L),
    annotation_level = case_when(
      cell_type %in% tree_leaves ~ "L3_leaf",
      cell_type %in% c("t", "t cd4", "t cd8", "cd4 tem", "b", "dc", "monocytic", "cytotoxic", "immune", "non immune") ~ "parent_or_aggregate",
      cell_type %in% nonimmune_known ~ "nonimmune_label",
      TRUE ~ "other"
    ),
    is_immune_mode_chr = as.character(is_immune_mode),
    is_immune = case_when(
      !is.na(hist_is_immune) ~ hist_is_immune,
      cell_type %in% nonimmune_known ~ FALSE,
      cell_type %in% tree_leaves ~ TRUE,
      coalesce(is_immune_mode_chr, "") %in% c("TRUE", "True", "true", "1") ~ TRUE,
      coalesce(is_immune_mode_chr, "") %in% c("FALSE", "False", "false", "0") ~ FALSE,
      TRUE ~ NA
    ),
    # Naming consistency check
    storage_name_collision_note = if_else(
      !is.na(storage_cell_type_pub) & storage_cell_type_pub != storage_cell_type,
      paste0("catalog storage '", storage_cell_type_pub, "' != make.names '", storage_cell_type, "'"),
      NA_character_
    ),
    eligible = available_in_new_data & n_pseudobulk_profiles > 0,
    # Include all previously published by default for v2 campaign
    include_in_v2 = previously_published,
    inclusion_reason = case_when(
      previously_published & available_in_new_data ~
        "previously published in Nectar catalog; present in merged H5AD",
      previously_published & !available_in_new_data ~
        "REVIEW: previously published but missing from new data",
      !previously_published & annotation_level == "L3_leaf" & isTRUE(is_immune) & eligible ~
        "eligible L3 immune leaf in new data (not previously published); not auto-included",
      TRUE ~ "not selected for v2 auto-include"
    ),
    notes = case_when(
      cell_type == "cd4 th1/th17 em" ~
        "make.names -> cd4.th1.th17.em (slash becomes .); confirmed 1:1 with catalog",
      cell_type == "cytotoxic" ~
        "Published in Nectar; later batch_run comments mark as drop — retained for review/include_in_v2=TRUE because published",
      cell_type %in% c("immune", "non immune", "Unknown") ~
        "is_immune flag inconsistent with label semantics in H5AD obs; scientific review required",
      cell_type %in% c("endothelial", "epithelial", "muscle", "secretory", "stromal", "pericyte") &
        previously_published ~
        "Non-immune previously published model; include_in_v2=TRUE",
      !is.na(storage_name_collision_note) ~ storage_name_collision_note,
      TRUE ~ NA_character_
    )
  ) %>%
  select(
    cell_type, storage_cell_type, annotation_level, is_immune,
    previously_published, previously_attempted, published_version, published_n_genes,
    available_in_new_data, n_pseudobulk_profiles, n_donors, n_datasets, n_tissues,
    eligible, include_in_v2, inclusion_reason, notes
  ) %>%
  arrange(desc(previously_published), desc(include_in_v2), cell_type)

# Safety: every published type must appear
pub_missing <- setdiff(na.omit(published$cell_type), manifest$cell_type)
if (length(pub_missing)) {
  stop("Published types missing from manifest: ", paste(pub_missing, collapse = ", "))
}

write_csv(manifest, out_csv)
cli_alert_success("Wrote {.path {out_csv}} ({nrow(manifest)} rows)")
cli_alert_info("include_in_v2 TRUE: {sum(manifest$include_in_v2)} (should equal published {sum(published$previously_published)})")
cli_alert_info("published missing in data: {sum(manifest$previously_published & !manifest$available_in_new_data)}")

# Side table: eligible L3 immune not previously published
extra <- manifest %>%
  filter(annotation_level == "L3_leaf", is_immune, eligible, !previously_published)
write_csv(extra, file.path(audit_dir, "eligible_l3_immune_not_published.csv"))
cli_alert_info("Additional eligible L3 immune leaves (not auto-included): {nrow(extra)}")
