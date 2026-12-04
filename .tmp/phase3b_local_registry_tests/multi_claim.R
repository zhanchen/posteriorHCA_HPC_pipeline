
pipeline_root <- "/scratchdata1/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS"
source(file.path(pipeline_root, 'functions', 'task_registry.R'))
args <- commandArgs(trailingOnly=TRUE)
site <- args[[1]]; path <- args[[2]]; bare <- "/scratchdata1/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/phase3b_local_registry_tests/registry.git"; out_root <- "/scratchdata1/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/phase3b_local_registry_tests/outputs"
reg <- open_registry(bare, path)
cl <- claim_pending_task(reg, 'test', site=site, job_id=site, max_retries=40)
if (is.null(cl)) { cat('NONE\n'); quit(save='no', status=0) }
run_dummy_task(cl$cell_type, out_root, cl$claim_id, site, duration_sec=1)
val <- validate_task_completion(cl$cell_type, out_root, 'dummy')
st <- if (isTRUE(val$ok)) 'done' else 'failed'
upd <- update_task_status(reg, 'test', cl$cell_type, cl$claim_id, st, 'multi')
cat('DONE', cl$cell_type, cl$claim_id, st, upd$ok, '\n')

