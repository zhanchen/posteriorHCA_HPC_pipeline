suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(tibble)
  library(stringr)
  library(readr)
  library(purrr)
})

comp_path <- "/home/a1237163/lab/chen/HPC_posterior/TAR_SCRIPTS/.tmp/ref/composition_sccomp_pipeline.R"
hpc_path <- "/home/a1237163/lab/chen/HPC_posterior/TAR_SCRIPTS/functions/edit_covariates.R"
out_dir <- "/home/a1237163/lab/chen/HPC_posterior/TAR_SCRIPTS/.tmp/mapping_compare"
tag <- commandArgs(trailingOnly = TRUE)
tag <- if (length(tag)) tag[[1]] else "before"

balance_end <- function(txt, start, end_max) {
  depth <- 0L
  for (j in start:end_max) {
    line <- txt[[j]]
    depth <- depth + nchar(gsub("[^(]", "", line)) - nchar(gsub("[^)]", "", line))
    if (j > start && depth <= 0) return(j)
  }
  end_max
}

extract_fn_body <- function(path) {
  txt <- readLines(path, warn = FALSE)
  start <- grep("edit_covariates\\s*=\\s*function", txt)[[1]]
  # Find matching closing brace of function: track braces from start
  depth <- 0L
  end <- NA_integer_
  for (j in start:length(txt)) {
    line <- txt[[j]]
    # strip comments
    line_nc <- sub("#.*$", "", line)
    depth <- depth + nchar(gsub("[^{]", "", line_nc)) - nchar(gsub("[^}]", "", line_nc))
    if (j > start && depth <= 0) { end <- j; break }
  }
  if (is.na(end)) stop("Could not find end of edit_covariates in ", path)
  list(txt = txt, start = start, end = end, body = txt[start:end])
}

# Evaluate mapping tables by executing body up to tbl |> pipeline
# We capture objects by evaluating a modified function that returns maps
build_maps_from_body <- function(path, label) {
  info <- extract_fn_body(path)
  body <- info$body
  # Find "tbl |>" or "tbl %>%" start of return pipeline
  pipe_i <- grep("^\\s*tbl\\s*(\\||%>%)", body)
  if (!length(pipe_i)) stop("tbl pipeline not found in ", label)
  pipe_i <- pipe_i[[1]]
  preamble <- body[2:(pipe_i - 1)] # skip function(tbl){

  # Neutralize disease CSV rclone / stop for composition by injecting local CSV
  preamble <- gsub(
    "system\\(glue\\(\"~/bin/rclone copy box_adelaide:/minh_immune_map_disease/disease_data_grouped_further.csv \\{temp_path\\}/\"\\)\\)",
    "# rclone stubbed",
    preamble
  )
  preamble <- gsub(
    "read_csv\\(glue\\(\"\\{temp_path\\}/disease_data_grouped_further.csv\"\\)\\)",
    "readr::read_csv('/home/a1237163/lab/chen/HPC_posterior/TAR_SCRIPTS/config/resources/disease_data_grouped_further.csv', show_col_types = FALSE)",
    preamble
  )
  # Also handle HPC disease_csv variable path — force known local
  # Replace the whole disease_csv discovery with fixed path assignment when present
  # Simpler: set env var
  Sys.setenv(DISEASE_GROUPS_FURTHER_CSV = "/home/a1237163/lab/chen/HPC_posterior/TAR_SCRIPTS/config/resources/disease_data_grouped_further.csv")

  env <- new.env(parent = globalenv())
  # Provide glue if needed
  if (!requireNamespace("glue", quietly = TRUE)) {
    env$glue <- function(..., .envir = parent.frame()) paste0(...)
  } else {
    env$glue <- glue::glue
  }
  code <- paste(c("{", preamble, "
    list(
      tissue = if (is.data.frame(tissue_grouped)) tissue_grouped else {
        tissue_grouped |> enframe(name='tissue_groups') |> unnest(value) |> rename(tissue=value) |> distinct()
      },
      ethnicity = ethnicity_grouped |> distinct(),
      assay = assay_data_grouped |> distinct(),
      disease = disease_data_grouped |> distinct()
    )
  }"), collapse = "\n")
  eval(parse(text = code), envir = env)
}

comp <- build_maps_from_body(comp_path, "composition")
hpc <- build_maps_from_body(hpc_path, "hpc")

# Ensure tissue is tibble with tissue, tissue_groups
norm_tissue <- function(df) {
  df <- as_tibble(df)
  if (!"tissue" %in% names(df)) stop("tissue col missing")
  # drop accidental dupes preferring first
  df |> distinct(tissue, .keep_all = TRUE) |> select(tissue, tissue_groups)
}
norm_eth <- function(df) {
  as_tibble(df) |> distinct(self_reported_ethnicity, .keep_all = TRUE) |>
    select(self_reported_ethnicity, ethnicity_groups)
}
norm_assay <- function(df) {
  as_tibble(df) |> distinct(assay, .keep_all = TRUE) |> select(assay, assay_groups)
}
norm_dis <- function(df) {
  as_tibble(df) |> distinct(disease, .keep_all = TRUE) |> select(disease, disease_groups)
}

comp$tissue <- norm_tissue(comp$tissue)
hpc$tissue <- norm_tissue(hpc$tissue)
comp$ethnicity <- norm_eth(comp$ethnicity)
hpc$ethnicity <- norm_eth(hpc$ethnicity)
comp$assay <- norm_assay(comp$assay)
hpc$assay <- norm_assay(hpc$assay)
comp$disease <- norm_dis(comp$disease)
hpc$disease <- norm_dis(hpc$disease)

compare_maps <- function(comp_df, hpc_df, key, val) {
  j <- full_join(
    rename(comp_df, !!paste0(val, "_comp") := !!sym(val)),
    rename(hpc_df, !!paste0(val, "_hpc") := !!sym(val)),
    by = key
  )
  only_comp <- j |> filter(is.na(.data[[paste0(val, "_hpc")]]))
  only_hpc <- j |> filter(is.na(.data[[paste0(val, "_comp")]]))
  conflict <- j |>
    filter(!is.na(.data[[paste0(val, "_comp")]]), !is.na(.data[[paste0(val, "_hpc")]])) |>
    filter(.data[[paste0(val, "_comp")]] != .data[[paste0(val, "_hpc")]])
  list(joined = j, only_comp = only_comp, only_hpc = only_hpc, conflict = conflict)
}

summarise_cmp <- function(name, cmp) {
  cat("\n=== ", name, " (", tag, ") ===\n", sep = "")
  cat("composition rows:", nrow(cmp$joined) - nrow(cmp$only_hpc),
      " hpc rows:", nrow(cmp$joined) - nrow(cmp$only_comp), "\n")
  cat("only composition:", nrow(cmp$only_comp),
      " only hpc:", nrow(cmp$only_hpc),
      " conflicts:", nrow(cmp$conflict), "\n")
  if (nrow(cmp$only_comp)) {
    cat("-- missing from HPC --\n")
    print(as.data.frame(cmp$only_comp), row.names = FALSE)
  }
  if (nrow(cmp$conflict)) {
    cat("-- conflicts --\n")
    print(as.data.frame(cmp$conflict), row.names = FALSE)
  }
  if (nrow(cmp$only_hpc) && nrow(cmp$only_hpc) <= 40) {
    cat("-- only in HPC (superset) --\n")
    print(as.data.frame(cmp$only_hpc), row.names = FALSE)
  } else if (nrow(cmp$only_hpc)) {
    cat("-- only in HPC (superset):", nrow(cmp$only_hpc), "rows (truncated) --\n")
    print(as.data.frame(head(cmp$only_hpc, 20)), row.names = FALSE)
  }
  invisible(cmp)
}

t_cmp <- summarise_cmp("TISSUE", compare_maps(comp$tissue, hpc$tissue, "tissue", "tissue_groups"))
e_cmp <- summarise_cmp("ETHNICITY", compare_maps(comp$ethnicity, hpc$ethnicity, "self_reported_ethnicity", "ethnicity_groups"))
a_cmp <- summarise_cmp("ASSAY", compare_maps(comp$assay, hpc$assay, "assay", "assay_groups"))
d_cmp <- summarise_cmp("DISEASE", compare_maps(comp$disease, hpc$disease, "disease", "disease_groups"))

# Known discrepancy checklist
known_eth <- tribble(
  ~self_reported_ethnicity, ~expected,
  "Australian", "Other/Unknown",
  "Canadian", "Other/Unknown",
  "Southeast Asian", "East Asian",
  "Brazilian", "Hispanic/Latin American",
  "Hispanic or Latin || Native American", "Hispanic/Latin American",
  "Thai", "East Asian"
)
known_assay <- tribble(
  ~assay, ~expected,
  "mCT-seq", "Other Technologies",
  "SORT-seq", "Plate based Technologies",
  "Parse Evercode Whole Transcriptome v2", "Other Technologies",
  "particle-templated instant partition sequencing", "Drop based Technologies",
  "Asteria scRNA-seq kit", "Other Technologies",
  "HIVE CLX Single-Cell RNAseq Solution", "Microwell Technologies",
  "10x gene expression flex", "10x Genomics 3",
  "Smart-seq", "Smart seq",
  "sci-RNA-seq3", "Other Technologies"
)

cat("\n=== KNOWN ETHNICITY CHECK (", tag, ") ===\n", sep = "")
eth_check <- known_eth |>
  left_join(hpc$ethnicity, by = "self_reported_ethnicity") |>
  mutate(ok = !is.na(ethnicity_groups) & ethnicity_groups == expected)
print(as.data.frame(eth_check), row.names = FALSE)
cat("all ok:", all(eth_check$ok), "\n")

cat("\n=== KNOWN ASSAY CHECK (", tag, ") ===\n", sep = "")
assay_check <- known_assay |>
  left_join(hpc$assay, by = "assay") |>
  mutate(ok = !is.na(assay_groups) & assay_groups == expected)
print(as.data.frame(assay_check), row.names = FALSE)
cat("all ok:", all(assay_check$ok), "\n")

# Write CSVs
write_csv(t_cmp$only_comp, file.path(out_dir, paste0("tissue_only_comp_", tag, ".csv")))
write_csv(t_cmp$only_hpc, file.path(out_dir, paste0("tissue_only_hpc_", tag, ".csv")))
write_csv(t_cmp$conflict, file.path(out_dir, paste0("tissue_conflict_", tag, ".csv")))
write_csv(e_cmp$only_comp, file.path(out_dir, paste0("ethnicity_only_comp_", tag, ".csv")))
write_csv(e_cmp$only_hpc, file.path(out_dir, paste0("ethnicity_only_hpc_", tag, ".csv")))
write_csv(e_cmp$conflict, file.path(out_dir, paste0("ethnicity_conflict_", tag, ".csv")))
write_csv(a_cmp$only_comp, file.path(out_dir, paste0("assay_only_comp_", tag, ".csv")))
write_csv(a_cmp$only_hpc, file.path(out_dir, paste0("assay_only_hpc_", tag, ".csv")))
write_csv(a_cmp$conflict, file.path(out_dir, paste0("assay_conflict_", tag, ".csv")))
write_csv(d_cmp$only_comp, file.path(out_dir, paste0("disease_only_comp_", tag, ".csv")))
write_csv(d_cmp$only_hpc, file.path(out_dir, paste0("disease_only_hpc_", tag, ".csv")))
write_csv(d_cmp$conflict, file.path(out_dir, paste0("disease_conflict_", tag, ".csv")))

saveRDS(list(comp = comp, hpc = hpc, t = t_cmp, e = e_cmp, a = a_cmp, d = d_cmp,
             eth_check = eth_check, assay_check = assay_check),
        file.path(out_dir, paste0("compare_", tag, ".rds")))
cat("\nWrote artifacts to ", out_dir, " tag=", tag, "\n", sep = "")
