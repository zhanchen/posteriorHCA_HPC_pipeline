if (!requireNamespace("rmarkdown", quietly = TRUE)) {
  install.packages("rmarkdown", repos = "https://cloud.r-project.org")
}
qmd <- "reports/phase_03ab_environment_and_registry_validation.qmd"
rmd <- "reports/phase_03ab_environment_and_registry_validation_render.Rmd"
txt <- readLines(qmd, warn = FALSE)
writeLines(txt, rmd)
ok <- rmarkdown::render(
  rmd,
  output_file = "phase_03ab_environment_and_registry_validation.html",
  output_dir = "reports",
  quiet = FALSE
)
cat("Rendered:", ok, "\n")
