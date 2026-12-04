#!/usr/bin/env Rscript
# Render Phase 2K QMD to self-contained HTML (rmarkdown fallback if quarto deno missing).

pipeline_root <- Sys.getenv(
  "POSTERIOR_HCA_PIPELINE_ROOT",
  unset = "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS"
)
qmd <- file.path(pipeline_root, "reports/phase_02k_brmDE_s2z_benchmark.qmd")
html <- file.path(pipeline_root, "reports/phase_02k_brmDE_s2z_benchmark.html")
work <- file.path(pipeline_root, "reports")

setwd(work)

# Prefer quarto if usable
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
rmd <- file.path(work, "phase_02k_brmDE_s2z_benchmark_render.Rmd")
file.copy(qmd, rmd, overwrite = TRUE)
# Ensure params default works when knitted as Rmd from reports/
txt <- readLines(rmd)
txt <- sub('data_dir: "phase_02k_data"', 'data_dir: "phase_02k_data"', txt, fixed = TRUE)
writeLines(txt, rmd)

rmarkdown::render(
  rmd,
  output_file = basename(html),
  output_dir = work,
  envir = new.env(parent = globalenv())
)
message("Wrote ", html)
