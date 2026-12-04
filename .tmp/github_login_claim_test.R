source("functions/task_registry.R")
url <- "git@github.com:zhanchen/posteriorHCA_registry.git"
dir <- ".tmp/github_login_clone"
if (dir.exists(dir)) unlink(dir, recursive=TRUE)
reg <- open_registry(url, dir)
registry_fetch(reg)
# Ensure a dedicated login-probe cell exists
tasks <- read_tasks(reg$path, "test")
if (!"login_probe" %in% tasks$cell_type) {
  tasks <- rbind(tasks, data.frame(
    cell_type="login_probe", status="pending", site="", job_id="", claim_id="",
    attempt=0L, updated_at="", message="", stringsAsFactors=FALSE))
  write_tasks(reg$path, "test", tasks)
  .git(c("add","campaigns/test/tasks.csv"), dir=reg$path)
  .git_commit(reg$path, "add login_probe cell")
  stopifnot(isTRUE(push_ff(reg)$ok) || isTRUE(push_ff(reg)$uncertain))
}
cl <- claim_pending_task(reg, "test", site="phoenix_login", job_id="login", prefer_cell_type="login_probe")
print(cl)
if (!is.null(cl) && identical(cl$cell_type, "login_probe")) {
  run_dummy_task(cl$cell_type, ".tmp/phase3b_dummy", cl$claim_id, "phoenix_login", duration_sec=1)
  val <- validate_task_completion(cl$cell_type, ".tmp/phase3b_dummy", "dummy")
  print(val)
  print(update_task_status(reg, "test", cl$cell_type, cl$claim_id, if (val$ok) "done" else "failed", "login github probe"))
}
