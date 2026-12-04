# Mapping-level tissue comparison (robust composition parse)
suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(tibble)
  library(purrr)
  library(readr)
  library(stringr)
})

comp_path <- "/home/a1237163/lab/chen/HPC_posterior/TAR_SCRIPTS/.tmp/ref/composition_sccomp_pipeline.R"
hpc_path <- "/home/a1237163/lab/chen/HPC_posterior/TAR_SCRIPTS/functions/edit_covariates.R"
out_dir <- "/home/a1237163/lab/chen/HPC_posterior/TAR_SCRIPTS/.tmp/mapping_compare"
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

find_start <- function(txt) {
  i <- grep("tissue_grouped\\s*(<-|=)\\s*list\\(", txt)
  if (!length(i)) stop("tissue_grouped list not found")
  i[[1]]
}

balance_end <- function(txt, start, end_max) {
  depth <- 0L
  for (j in start:end_max) {
    line <- txt[[j]]
    depth <- depth + nchar(gsub("[^(]", "", line)) - nchar(gsub("[^)]", "", line))
    if (j > start && depth <= 0) return(j)
  }
  end_max
}

extract_composition_effective <- function(path) {
  txt <- readLines(path, warn = FALSE)
  start <- find_start(txt)
  end_candidates <- grep(
    "ethnicity_grouped\\s*(<-|=)|assay_grouped\\s*(<-|=)|disease_data_grouped",
    txt
  )
  end_candidates <- end_candidates[end_candidates > start]
  end <- if (length(end_candidates)) end_candidates[[1]] - 1L else length(txt)
  env <- new.env(parent = baseenv())
  list_end <- balance_end(txt, start, end)
  list_block <- paste(txt[start:list_end], collapse = "\n")
  list_block <- sub("tissue_grouped\\s*=", "tissue_grouped <-", list_block)
  eval(parse(text = list_block), envir = env)

  # Multi-line assignments: tissue_grouped[["x"]] <- unique(c(
  asg_starts <- grep("^\\s*tissue_grouped\\[\\[.*\\]\\]\\s*<-", txt)
  asg_starts <- asg_starts[asg_starts > list_end & asg_starts <= end]
  for (k in asg_starts) {
    e <- balance_end(txt, k, end)
    tryCatch(
      eval(parse(text = paste(txt[k:e], collapse = "\n")), envir = env),
      error = function(err) message("skip L", k, "-", e, ": ", err$message)
    )
  }
  tg <- env$tissue_grouped
  tibble(
    tissue = unlist(tg, use.names = FALSE),
    tissue_groups = rep(names(tg), times = lengths(tg))
  ) |>
    distinct()
}

source(hpc_path, local = TRUE)
comp_map <- extract_composition_effective(comp_path)
cat("composition tissues: ", nrow(comp_map), " groups: ",
    n_distinct(comp_map$tissue_groups), "\n", sep = "")

# Probe all composition tissues + must-have labels through HPC edit_covariates
must <- c(
  "alveolar sac", "lung epithelium", "femoral artery", "dental pulp",
  "neocortex", "cerebrospinal fluid", "diaphragm", "Brodmann (1909) area 46"
)
tissues <- unique(c(comp_map$tissue, must))
probe <- tibble(
  tissue = tissues,
  assay = "10x 3' v3",
  sex = "female",
  age_days = as.integer(40 * 365),
  self_reported_ethnicity = "European",
  dataset_id = "ds1",
  donor_id = paste0("d", seq_along(tissues)),
  sample_id = paste0("s", seq_along(tissues)),
  disease = "normal",
  cell_type = "plasma",
  cell_type_unified_ensemble = "plasma"
)
hpc_out <- edit_covariates(probe)
hpc_map <- distinct(as_tibble(hpc_out), tissue, tissue_groups)
# Unmapped: tissue_groups NA or equal to raw tissue with no grouping applied
# edit_covariates typically leaves unmatched as original or NA — inspect
cat("hpc mapped rows: ", nrow(hpc_map), "\n", sep = "")

only_comp <- setdiff(comp_map$tissue, hpc_map$tissue)
only_hpc <- setdiff(hpc_map$tissue, comp_map$tissue)
joined <- full_join(
  rename(comp_map, tissue_groups_comp = tissue_groups),
  rename(hpc_map, tissue_groups_hpc = tissue_groups),
  by = "tissue"
)
conflicts <- joined |>
  filter(
    !is.na(tissue_groups_comp), !is.na(tissue_groups_hpc),
    tissue_groups_comp != tissue_groups_hpc
  )
dup_comp <- comp_map$tissue[duplicated(comp_map$tissue) | duplicated(comp_map$tissue, fromLast = TRUE)]
dup_hpc <- hpc_map$tissue[duplicated(hpc_map$tissue) | duplicated(hpc_map$tissue, fromLast = TRUE)]

cat("Must-have in HPC map:\n")
for (m in must) {
  hit <- hpc_map$tissue_groups[hpc_map$tissue == m]
  cat(sprintf("  %-40s %s\n", m, if (length(hit)) paste(hit, collapse = ",") else "ABSENT"))
}

cat(
  "n_comp=", nrow(comp_map),
  " n_hpc=", nrow(hpc_map),
  " only_comp=", length(only_comp),
  " only_hpc=", length(only_hpc),
  " conflicts=", nrow(conflicts),
  " dup_comp=", length(unique(dup_comp)),
  " dup_hpc=", length(unique(dup_hpc)),
  "\n",
  sep = ""
)
write_csv(tibble(tissue = only_comp), file.path(out_dir, "tissue_only_composition.csv"))
write_csv(tibble(tissue = only_hpc), file.path(out_dir, "tissue_only_hpc.csv"))
write_csv(conflicts, file.path(out_dir, "tissue_conflicts.csv"))
write_csv(joined, file.path(out_dir, "tissue_full_join.csv"))
if (nrow(conflicts)) {
  cat("CONFLICTS:\n")
  print(as.data.frame(conflicts), row.names = FALSE)
} else {
  cat("No tissue category conflicts between effective maps.\n")
}
cat("only_comp head: ", paste(head(only_comp, 40), collapse = " | "), "\n", sep = "")
cat("DONE\n")
