# Shared helpers used by scripts/check_environment.R.
# The former commit-fingerprint deployment gate has been removed.

`%||%` <- function(a, b) if (!is.null(a) && length(a)) a else b

load_input_dataset_manifest <- function(path) {
  if (!requireNamespace("yaml", quietly = TRUE)) {
    stop("Package 'yaml' is required", call. = FALSE)
  }
  if (!file.exists(path)) {
    stop("Input dataset manifest missing: ", path, call. = FALSE)
  }
  yaml::read_yaml(path)
}
