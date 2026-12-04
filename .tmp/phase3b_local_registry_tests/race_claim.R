
pipeline_root <- "/scratchdata1/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS"
source(file.path(pipeline_root, 'functions', 'task_registry.R'))
args <- commandArgs(trailingOnly=TRUE)
site <- args[[1]]
path <- args[[2]]
bare <- "/scratchdata1/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/phase3b_local_registry_tests/race.git"
Sys.sleep(as.numeric(args[[3]]))
reg <- open_registry(bare, path)
out <- tryCatch({
  cl <- claim_pending_task(reg, 'test', site=site, job_id=site, max_retries=30)
  if (is.null(cl)) {
    cat('NONE\n')
  } else {
    cat('CLAIM', cl$cell_type, cl$claim_id, '\n')
  }
}, error=function(e) cat('ERR', conditionMessage(e), '\n'))

