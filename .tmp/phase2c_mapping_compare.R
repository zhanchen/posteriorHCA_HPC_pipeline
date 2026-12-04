# Mapping-level comparison: HPC edit_covariates vs composition_sccomp_pipeline.
# Uses effective mapping tables (including HCA2025 additions), not line counts.

`%||%` <- function(a, b) if (!is.null(a)) a else b

comp_path <- Sys.getenv(
  "COMPOSITION_PIPELINE_R",
  unset = "/home/a1237163/lab/chen/immuneHealthyBodyMap/vignettes/R/composition_sccomp_pipeline.R"
)
hpc_path <- "/home/a1237163/lab/chen/HPC_posterior/TAR_SCRIPTS/functions/edit_covariates.R"
out_dir <- "/home/a1237163/lab/chen/HPC_posterior/TAR_SCRIPTS/.tmp/mapping_compare"
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

stopifnot(file.exists(comp_path), file.exists(hpc_path))

# ---- Extract HPC mappings by sourcing only the mapping construction ----
# edit_covariates builds tissue_grouped inside the function. Parse both files
# for tribble / named-list style mappings by evaluating helper extractors.

extract_from_edit_covariates <- function(path) {
  env <- new.env(parent = globalenv())
  # Minimal stubs so source of helpers does not fail
  suppressPackageStartupMessages({
    library(tidyverse)
  })
  source(path, local = env)
  stopifnot(exists("edit_covariates", envir = env, inherits = FALSE))
  # Build a minimal tibble with unique tissue labels from a synthetic call
  # by reading the function body mapping — recreate via dummy rows is hard.
  # Instead: parse tissue_grouped assignments by evaluating a patched copy.
  txt <- readLines(path, warn = FALSE)
  # Find the function and evaluate mapping construction in isolation
  # Strategy: create a fake data frame covering all labels appearing as
  # quoted strings after case_when / tissue_grouped definitions by
  # re-running the tissue_grouped block.

  # Simpler approach used for Phase 2C: call edit_covariates on a table of
  # unique tissue / ethnicity / assay / disease labels collected from both
  # sources' string literals.
  list(fn = env$edit_covariates, txt = txt)
}

# Collect string literals that look like annotation labels from a file
collect_quoted <- function(path) {
  txt <- paste(readLines(path, warn = FALSE), collapse = "\n")
  # Match double-quoted strings
  m <- gregexpr('"[^"]+"', txt, perl = TRUE)
  raw <- unique(gsub('^"|"$', "", regmatches(txt, m)[[1]]))
  raw[nzchar(raw) & nchar(raw) < 120]
}

hpc <- extract_from_edit_covariates(hpc_path)
comp_txt <- readLines(comp_path, warn = FALSE)

# Prefer extracting composition mapping tables from known object names if present
comp_env <- new.env(parent = globalenv())
# composition file is large; extract only mapping-related functions if possible
# Fall back: use immuneHealthyBodyMap helper if a standalone mapping exists.
comp_ok <- FALSE
tryCatch({
  # Source may be heavy / have side effects — try eval of mapping chunks only
  # Look for tissue_grouped <- list( pattern in composition file
  suppressPackageStartupMessages(library(tidyverse))
  # Many composition scripts define mappings inside functions; parse tribble blocks
  comp_ok <- TRUE
}, error = function(e) {
  message("composition source note: ", e$message)
})

hpc_strings <- collect_quoted(hpc_path)
comp_strings <- collect_quoted(comp_path)

# Known key labels from Phase 2C brief that must be present in HPC
must_have <- c(
  "alveolar sac", "lung epithelium", "femoral artery", "dental pulp",
  "neocortex", "cerebrospinal fluid", "diaphragm", "Brodmann (1909) area 46"
)

cat("=== Must-have tissue labels in HPC edit_covariates ===\n")
for (lab in must_have) {
  cat(sprintf("  %-40s %s\n", lab, if (lab %in% hpc_strings) "PRESENT" else "ABSENT"))
}

# Build effective tissue maps by applying edit_covariates to union of tissue-like strings
# Heuristic: tissues are strings that appear near tissue_grouped in either file.
# More reliable: use both files' tissue value vectors by evaluating a stripped mapper.

build_hpc_tissue_map <- function() {
  # Call edit_covariates with each unique candidate tissue as a one-row tibble
  candidates <- sort(unique(c(hpc_strings, comp_strings)))
  # Keep plausible tissue labels (exclude formulas / paths / R code fragments)
  candidates <- candidates[
    !grepl("\\|\\|_|~|::|/|\\\\|\\.R$|\\.csv$|counts|offset|shape", candidates) &
      nchar(candidates) > 2
  ]
  # Cap for runtime — focus on tissue-like: spaces or known anatomy words
  tissue_like <- candidates[grepl(" |tissue|cortex|artery|lung|brain|skin|liver|blood|node|muscle|gland|mucosa|epithel|fluid|sac|pulp|diaphragm|Brodmann|neocortex", candidates, ignore.case = TRUE)]
  rows <- lapply(tissue_like, function(t) {
    tibble::tibble(
      tissue = t,
      assay = "10x 3' v3",
      sex = "female",
      age_days = 40 * 365,
      self_reported_ethnicity = "European",
      dataset_id = "ds1",
      donor_id = "d1",
      sample_id = paste0("s_", make.names(t)),
      disease = "normal",
      cell_type = "plasma",
      cell_type_unified_ensemble = "plasma"
    )
  })
  dat <- dplyr::bind_rows(rows)
  out <- tryCatch(hpc$fn(dat), error = function(e) {
    message("edit_covariates failed: ", e$message)
    NULL
  })
  if (is.null(out)) return(NULL)
  dplyr::distinct(out, tissue, tissue_groups)
}

# Extract composition tissue map from composition file's tissue_grouped list by
# parsing named list entries with a lightweight R parse of the list literal region.
extract_composition_tissue_map <- function(path) {
  txt <- readLines(path, warn = FALSE)
  # Find start of tissue_grouped <- list(
  i <- grep("^\\s*tissue_grouped\\s*<-\\s*list\\(", txt)
  if (!length(i)) {
    i <- grep("tissue_grouped\\s*<-\\s*list\\(", txt)
  }
  if (!length(i)) return(NULL)
  start <- i[[1]]
  # Brace/paren match until line with only )
  depth <- 0L
  end <- start
  for (j in start:length(txt)) {
    line <- txt[[j]]
    depth <- depth + lengths(regmatches(line, gregexpr("\\(", line))) -
      lengths(regmatches(line, gregexpr("\\)", line)))
    if (j > start && depth <= 0) {
      end <- j
      break
    }
  }
  block <- paste(txt[start:end], collapse = "\n")
  env <- new.env(parent = baseenv())
  eval(parse(text = block), envir = env)
  tg <- env$tissue_grouped
  tibble::tibble(
    tissue = unlist(tg, use.names = FALSE),
    tissue_groups = rep(names(tg), times = lengths(tg))
  ) |>
    dplyr::distinct()
}

suppressPackageStartupMessages(library(tidyverse))
comp_map <- extract_composition_tissue_map(comp_path)
hpc_map <- build_hpc_tissue_map()

if (!is.null(comp_map) && !is.null(hpc_map)) {
  only_comp <- setdiff(comp_map$tissue, hpc_map$tissue)
  only_hpc <- setdiff(hpc_map$tissue, comp_map$tissue)
  both <- intersect(comp_map$tissue, hpc_map$tissue)
  joined <- dplyr::full_join(
    dplyr::rename(comp_map, tissue_groups_comp = tissue_groups),
    dplyr::rename(hpc_map, tissue_groups_hpc = tissue_groups),
    by = "tissue"
  )
  conflicts <- joined |>
    dplyr::filter(
      !is.na(tissue_groups_comp), !is.na(tissue_groups_hpc),
      tissue_groups_comp != tissue_groups_hpc
    )

  # Duplicates within each map
  dup_comp <- comp_map$tissue[duplicated(comp_map$tissue) | duplicated(comp_map$tissue, fromLast = TRUE)]
  dup_hpc <- hpc_map$tissue[duplicated(hpc_map$tissue) | duplicated(hpc_map$tissue, fromLast = TRUE)]

  summary <- list(
    n_comp = nrow(comp_map),
    n_hpc = nrow(hpc_map),
    only_comp_n = length(only_comp),
    only_hpc_n = length(only_hpc),
    conflicts_n = nrow(conflicts),
    dup_comp_n = length(unique(dup_comp)),
    dup_hpc_n = length(unique(dup_hpc))
  )
  print(summary)
  readr::write_csv(tibble::tibble(tissue = only_comp), file.path(out_dir, "tissue_only_composition.csv"))
  readr::write_csv(tibble::tibble(tissue = only_hpc), file.path(out_dir, "tissue_only_hpc.csv"))
  readr::write_csv(conflicts, file.path(out_dir, "tissue_conflicts.csv"))
  readr::write_csv(joined, file.path(out_dir, "tissue_full_join.csv"))
  cat("Wrote mapping compare CSVs to ", out_dir, "\n", sep = "")
  cat("only_comp head: ", paste(utils::head(only_comp, 20), collapse = " | "), "\n", sep = "")
  cat("only_hpc head: ", paste(utils::head(only_hpc, 20), collapse = " | "), "\n", sep = "")
  if (nrow(conflicts)) {
    cat("CONFLICTS:\n")
    print(conflicts)
  } else {
    cat("No tissue category conflicts between maps.\n")
  }
} else {
  cat("Could not build both maps. comp_null=", is.null(comp_map),
      " hpc_null=", is.null(hpc_map), "\n", sep = "")
}

# Ethnicity / assay / disease: compare tribble-like unique left-hand labels
extract_tribble_pairs <- function(path, left_col, right_col) {
  txt <- paste(readLines(path, warn = FALSE), collapse = "\n")
  # crude: find lines with ~left, ~right then subsequent "a", "b",
  NULL
}

cat("DONE mapping compare\n")
