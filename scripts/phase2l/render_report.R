#!/usr/bin/env Rscript
# Render Phase 2L QMD to self-contained HTML (rmarkdown fallback if quarto deno missing).

pipeline_root <- Sys.getenv(
  "POSTERIOR_HCA_PIPELINE_ROOT",
  unset = "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS"
)
qmd <- file.path(pipeline_root, "reports/phase_02l_adjusted_expression_offset_benchmark.qmd")
html <- file.path(pipeline_root, "reports/phase_02l_adjusted_expression_offset_benchmark.html")
work <- file.path(pipeline_root, "reports")

setwd(work)

quarto_ok <- FALSE
if (nzchar(Sys.which("quarto"))) {
  st <- system2("quarto", c("check", "knitr"), stdout = TRUE, stderr = TRUE)
  quarto_ok <- isTRUE(attr(st, "status") %in% c(0, NULL)) || any(grepl("OK", st))
}

if (quarto_ok) {
  message("Rendering with quarto...")
  status <- system2("quarto", c("render", basename(qmd), "--to", "html"))
  quit(save = "no", status = status)
}

message("Rendering with rmarkdown (quarto unavailable/broken)...")
rmd <- file.path(work, "phase_02l_adjusted_expression_offset_benchmark_render.Rmd")
txt <- readLines(qmd, warn = FALSE)

# Convert Quarto YAML to rmarkdown html_document for reliable knitting.
yaml_end <- which(txt == "---")
if (length(yaml_end) >= 2) {
  body <- txt[(yaml_end[2] + 1):length(txt)]
  header <- c(
    "---",
    "title: \"Phase 2L — Adjusted Expression Offset Sensitivity Benchmark\"",
    "subtitle: \"Plasma · 5 genes · adjust_tissue only · brmDE 0.1.3 absolute-offset convention\"",
    "author: \"posteriorHCA HPC pipeline\"",
    "date: \"2026-12-04\"",
    "params:",
    "  data_dir: \"phase_02l_data\"",
    "  store: \"/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/NEW_CELL_TYPE_V2A_PILOT_2I/V2A_PILOT_2I_plasma/_targets\"",
    "  pipeline_root: \"/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS\"",
    "  force_recompute: false",
    "  random_seed: 1",
    "output:",
    "  html_document:",
    "    theme: flatly",
    "    toc: true",
    "    toc_float: true",
    "    code_folding: hide",
    "    self_contained: true",
    "---",
    ""
  )
  writeLines(c(header, body), rmd)
} else {
  file.copy(qmd, rmd, overwrite = TRUE)
}

rmarkdown::render(
  rmd,
  output_file = basename(html),
  output_dir = work,
  envir = new.env(parent = globalenv())
)
message("Wrote ", html)
