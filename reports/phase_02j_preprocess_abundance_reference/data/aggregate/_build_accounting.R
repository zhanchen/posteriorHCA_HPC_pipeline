suppressPackageStartupMessages({
  library(dplyr)
  library(readr)
  library(stringr)
  library(purrr)
  library(tidyr)
})

assess <- "/home/a1237163/lab/chen/HPC_posterior/TAR_SCRIPTS/reports/phase_02j_preprocess_abundance_reference"
manifest <- read_csv(file.path(assess, "data/selected_cell_types.csv"), show_col_types = FALSE)

parse_time_v <- function(task_id, job_ids) {
  logs <- file.path(assess, "logs")
  paths <- unlist(lapply(job_ids, function(j) {
    file.path(logs, sprintf("phase2j_%s_%s.err", j, task_id))
  }))
  paths <- paths[file.exists(paths)]
  if (!length(paths)) {
    return(tibble(
      max_rss_kb_timev = NA_real_,
      pct_cpu_timev = NA_real_,
      elapsed_timev = NA_character_
    ))
  }
  path <- paths[[which.max(file.info(paths)$mtime)]]
  txt <- paste(readLines(path, warn = FALSE), collapse = "\n")
  rss <- str_match(txt, "Maximum resident set size \\(kbytes\\):\\s*([0-9]+)")[, 2]
  cpu <- str_match(txt, "Percent of CPU this job got:\\s*([0-9]+)%")[, 2]
  el <- str_match(txt, "Elapsed \\(wall clock\\) time \\(h:mm:ss or m:ss\\):\\s*([^\\n]+)")[, 2]
  tibble(
    max_rss_kb_timev = as.numeric(rss),
    pct_cpu_timev = as.numeric(cpu),
    elapsed_timev = str_trim(el)
  )
}

tasks <- manifest %>%
  transmute(
    task_index,
    cell_type,
    storage_cell_type,
    job_id = if_else(task_index == 10L, "17192662", "17191937")
  )

acct <- tasks %>%
  mutate(
    tv = map2(
      task_index,
      job_id,
      ~ parse_time_v(.x, unique(c(.y, "17191937", "17192662")))
    )
  ) %>%
  unnest(tv) %>%
  mutate(max_rss_gb = round(max_rss_kb_timev / 1024 / 1024, 3))

write_csv(acct, file.path(assess, "data/aggregate/slurm_accounting.csv"))
print(acct)

ok <- TRUE
for (i in seq_len(nrow(manifest))) {
  p <- file.path(assess, "data/by_cell_type", manifest$storage_cell_type[[i]], "result.rds")
  st <- file.path(assess, "data/by_cell_type", manifest$storage_cell_type[[i]], "STATUS.txt")
  if (!file.exists(p) || !file.exists(st) || !any(grepl("^status=ok$", readLines(st)))) {
    message("FAIL ", manifest$cell_type[[i]])
    ok <- FALSE
  }
}
message("ALL_OK=", ok)
