library(targets)
store <- "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/NEW_CELL_TYPE_V2A_PILOT_1GENE/V2A_PILOT_1GENE_plasma/_targets"
tar_workspace(pseudobulk_sample, store = store)
# After loading workspace, inspect key objects if present
objs <- ls()
cat("objects:", paste(objs, collapse=", "), "\n")
if (exists("se")) {
  cat("se class:", paste(class(se), collapse=", "), "\n")
  cat("se dim try:\n")
  print(tryCatch(dim(se), error=function(e) e$message))
}
if (exists("tbl")) {
  cat("tbl class:", paste(class(tbl), collapse=", "), " nrow=", nrow(tbl), "\n")
}
# traceback if saved
if (exists(".Traceback")) print(.Traceback)
