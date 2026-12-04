#!/usr/bin/env Rscript
# Offline dummy compute worker (Phase 3B.1).
# Must NOT access GitHub or the registry remote.
#
# Usage:
#   Rscript scripts/phase3b_dummy_compute.R \
#     --cell-type dummy_01 --claim-id <uuid> --site phoenix \
#     --output-root /path --duration-sec 30

resolve_pipeline_root <- function() {
  args <- commandArgs(trailingOnly = FALSE)
  file_arg <- grep("^--file=", args, value = TRUE)
  if (length(file_arg) == 1L) {
    return(dirname(dirname(normalizePath(sub("^--file=", "", file_arg), mustWork = TRUE))))
  }
  normalizePath(".", winslash = "/", mustWork = TRUE)
}

pipeline_root <- resolve_pipeline_root()
source(file.path(pipeline_root, "functions", "task_registry.R"))
`%||%` <- function(a, b) if (!is.null(a) && length(a)) a else b

argv <- commandArgs(trailingOnly = TRUE)
get_arg <- function(name, default = NULL) {
  if (!name %in% argv) return(default)
  argv[[which(argv == name) + 1L]]
}

cell_type <- get_arg("--cell-type")
claim_id <- get_arg("--claim-id")
site <- get_arg("--site", Sys.getenv("POSTERIOR_HCA_SITE", unset = "phoenix"))
campaign <- get_arg("--campaign", Sys.getenv("POSTERIOR_HCA_CAMPAIGN", unset = ""))
output_root <- get_arg("--output-root", Sys.getenv("POSTERIOR_HCA_OUTPUT_ROOT", unset = ""))
duration_sec <- as.numeric(get_arg(
  "--duration-sec",
  Sys.getenv("POSTERIOR_HCA_DURATION_SEC", unset = "30")
))
fail <- "--fail" %in% argv || identical(Sys.getenv("POSTERIOR_HCA_FAIL"), "1")

if (is.null(cell_type) || is.null(claim_id) || !nzchar(output_root %||% "")) {
  stop("--cell-type, --claim-id, and --output-root are required", call. = FALSE)
}

# Refuse accidental registry env leakage into compute
if (nzchar(Sys.getenv("POSTERIOR_HCA_REGISTRY_URL", unset = ""))) {
  warning("Clearing POSTERIOR_HCA_REGISTRY_URL on compute worker")
  Sys.unsetenv("POSTERIOR_HCA_REGISTRY_URL")
}

cat("dummy_compute start host=", Sys.info()[["nodename"]],
    " cell=", cell_type, " claim=", claim_id,
    " campaign=", campaign,
    " slurm=", Sys.getenv("SLURM_JOB_ID", unset = "none"), "\n", sep = "")

run_dummy_task(
  cell_type = cell_type,
  output_root = output_root,
  claim_id = claim_id,
  site = site,
  duration_sec = duration_sec,
  fail = fail,
  campaign = campaign
)
val <- validate_task_completion(
  cell_type, output_root, mode = "dummy",
  claim_id = claim_id, campaign = campaign, site = site
)
if (!isTRUE(val$ok)) {
  stop("Local completion validation failed: ", paste(val$problems, collapse = "; "),
       call. = FALSE)
}
cat("dummy_compute PASS ", cell_type, "\n", sep = "")
