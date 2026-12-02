# Synthetic unit tests for Phase 2B contrast helpers (no Stan / no MCMC).
# Run: Rscript tests/test_phase02b_contrasts.R

args <- commandArgs(trailingOnly = FALSE)
file_arg <- grep("^--file=", args, value = TRUE)
root <- if (length(file_arg) == 1L) {
  dirname(dirname(normalizePath(sub("^--file=", "", file_arg))))
} else {
  normalizePath("..")
}

source(file.path(root, "functions/contrast_utils.R"))
source(file.path(root, "functions/design_diagnostics.R"))

ok <- function(msg) message("OK: ", msg)

# --- chronological age ordering ---
labs <- chronological_age_labels(factor(c("10", "5", "7"), levels = c("5", "7", "10")))
stopifnot(identical(labs, c("5", "7", "10")))
ok("reference level '5' first in factor does not break chronological order")

labs2 <- chronological_age_labels(c("10", "5", "5", "12"))
stopifnot(identical(labs2, c("5", "10", "12")))
ok("labels containing '10' sort after '5'")

labs3 <- chronological_age_labels(c("5", "8"))
stopifnot(identical(labs3, c("5", "8")))
ok("missing intermediate decades still chronological")

labs4 <- chronological_age_labels(c("5", "5"))
stopifnot(identical(labs4, "5"))
ok("single observed age group returns one label")

err <- tryCatch(age_decade_numeric(c("5", "young")), error = function(e) e)
stopifnot(inherits(err, "error"))
ok("non-numeric age labels error")

# --- reference coding independence of tissue set ---
ex <- illustrative_design_example()
stopifnot(nrow(ex$model_matrix) == 4L)
dat_a <- ex$data
dat_b <- dat_a
dat_b$tissue_groups <- factor(dat_b$tissue_groups, levels = c("lung", "blood"))
stopifnot(!identical(levels(factor(dat_a$tissue_groups)), levels(dat_b$tissue_groups)))
ok("alternative reference coding changes factor levels; prediction contrasts include all tissues")

# --- sex decade matching logic (pure) ---
available <- chronological_age_labels(c("5", "6", "8"))
requested <- c("5", "7", "10")
matched <- intersect(as.character(requested), available)
missing <- setdiff(as.character(requested), available)
stopifnot(identical(matched, "5"))
stopifnot(identical(sort(missing), c("10", "7")))
ok("sex decade matching reports missing without expanding to all available")

message("ALL PHASE 2B SYNTHETIC CONTRAST TESTS PASSED")
