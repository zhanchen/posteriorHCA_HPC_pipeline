# Mapping-level tissue comparison: HPC edit_covariates vs composition @ bf27f3c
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

find_tissue_grouped_start <- function(txt) {
  i <- grep("tissue_grouped\\s*(<-|=)\\s*list\\(", txt)
  if (!length(i)) stop("tissue_grouped list not found")
  i[[1]]
}

# Composition: initial list (+ later unique(c(...)) extensions in same file)
# For composition @ bf27f3c the HCA2025 additions are inline after the list via
# tissue_grouped[["x"]] <- unique(c(...)). Re-evaluate those assignments.
extract_composition_effective <- function(path) {
  txt <- readLines(path, warn = FALSE)
  start <- find_tissue_grouped_start(txt)
  end_candidates <- grep(
    "^\\s*ethnicity_grouped\\s*(<-|=)|^\\s*assay_grouped\\s*(<-|=)|^\\s*# Ethnicity",
    txt
  )
  end_candidates <- end_candidates[end_candidates > start]
  end <- if (length(end_candidates)) end_candidates[[1]] - 1L else length(txt)
  env <- new.env(parent = baseenv())
  depth <- 0L
  list_end <- start
  for (j in start:length(txt)) {
    line <- txt[[j]]
    depth <- depth + nchar(gsub("[^(]", "", line)) - nchar(gsub("[^)]", "", line))
    if (j > start && depth <= 0) {
      list_end <- j
      break
    }
  }
  # Normalise `tissue_grouped = list(` to assignment for eval in env
  list_block <- paste(txt[start:list_end], collapse = "\n")
  list_block <- sub("tissue_grouped\\s*=", "tissue_grouped <-", list_block)
  eval(parse(text = list_block), envir = env)
  asg_idx <- grep("^\\s*tissue_grouped\\[\\[", txt)
  asg_idx <- asg_idx[asg_idx > list_end & asg_idx < end]
  for (k in asg_idx) {
    d <- 0L
    e <- k
    for (j in k:end) {
      line <- txt[[j]]
      d <- d + nchar(gsub("[^(]", "", line)) - nchar(gsub("[^)]", "", line))
      if (j > k && d <= 0) {
        e <- j
        break
      }
      if (j == k && d <= 0 && grepl("\\)\\s*$", line)) {
        e <- j
        break
      }
    }
    tryCatch(
      eval(parse(text = paste(txt[k:e], collapse = "\n")), envir = env),
      error = function(err) message("skip asg L", k, ": ", err$message)
    )
  }
  tg <- env$tissue_grouped
  tibble(
    tissue = unlist(tg, use.names = FALSE),
    tissue_groups = rep(names(tg), times = lengths(tg))
  ) |>
    distinct()
}

# HPC: source edit_covariates and probe with synthetic labels from both maps' tissues
source(hpc_path, local = TRUE)

comp_map <- extract_composition_effective(comp_path)
cat("composition tissues: ", nrow(comp_map), "\n", sep = "")

# Build HPC map by applying edit_covariates to composition tissues + HPC-only candidates
hpc_strings <- unique(c(
  comp_map$tissue,
  unlist(regmatches(
    paste(readLines(hpc_path, warn = FALSE), collapse = "\n"),
    gregexpr('"[^"]+"', paste(readLines(hpc_path, warn = FALSE), collapse = "\n"))
  ))
))
hpc_strings <- gsub('^"|"$', "", hpc_strings)
hpc_strings <- unique(hpc_strings[nzchar(hpc_strings) & nchar(hpc_strings) < 100])

probe <- tibble(
  tissue = unique(c(comp_map$tissue, hpc_strings[grepl(" |tissue|cortex|artery|lung|brain|Brodmann|neocortex|diaphragm|pulp|fluid|sac|epithel", hpc_strings, ignore.case = TRUE)])),
  assay = "10x 3' v3",
  sex = "female",
  age_days = as.integer(40 * 365),
  self_reported_ethnicity = "European",
  dataset_id = "ds1",
  donor_id = "d1",
  sample_id = paste0("s", seq_along(unique(c(comp_map$tissue)))),
  disease = "normal",
  cell_type = "plasma",
  cell_type_unified_ensemble = "plasma"
)
# Fix sample_id length
probe$sample_id <- paste0("s", seq_len(nrow(probe)))
probe$donor_id <- paste0("d", seq_len(nrow(probe)))

hpc_out <- edit_covariates(probe)
hpc_map <- distinct(as_tibble(hpc_out), tissue, tissue_groups)
cat("hpc mapped tissues: ", nrow(hpc_map), "\n", sep = "")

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

must <- c(
  "alveolar sac", "lung epithelium", "femoral artery", "dental pulp",
  "neocortex", "cerebrospinal fluid", "diaphragm", "Brodmann (1909) area 46"
)
cat("Must-have in HPC map:\n")
for (m in must) {
  cat(sprintf("  %-40s %s\n", m, if (m %in% hpc_map$tissue) "PRESENT" else "ABSENT"))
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
  cat("No tissue category conflicts.\n")
}
cat("only_comp: ", paste(head(only_comp, 30), collapse = " | "), "\n", sep = "")
cat("DONE\n")
