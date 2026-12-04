library(targets)
store <- "/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/NEW_CELL_TYPE_V2A_PILOT_1GENE/V2A_PILOT_1GENE_plasma/_targets"
err <- tar_meta(fields = c("name", "error", "warnings", "seconds"), store = store)
print(err)
cat("\n===== ERROR =====\n")
for (e in err$error) {
  if (!is.na(e)) cat(e, "\n")
}
cat("\n===== WARNINGS =====\n")
for (w in err$warnings) {
  if (!is.na(w)) cat(w, "\n")
}
ws <- list.files(file.path(store, "workspaces"), full.names = TRUE)
cat("\nworkspaces:\n")
print(ws)
