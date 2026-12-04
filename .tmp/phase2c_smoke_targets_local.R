# Trivial local targets graph smoke (no crew)
library(targets)
td <- file.path(
  "/scratchdata1/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior",
  "tmp_r46", "smoke_targets_local"
)
unlink(td, recursive = TRUE)
dir.create(td, recursive = TRUE)
setwd(td)
tar_script({
  library(targets)
  list(
    tar_target(x, 1:5),
    tar_target(y, sum(x))
  )
}, ask = FALSE)
tar_make(callr_function = NULL)
stopifnot(identical(tar_read(y), 15L) || identical(tar_read(y), 15))
cat("SMOKE_TARGETS_LOCAL_OK y=", tar_read(y), "\n", sep = "")
