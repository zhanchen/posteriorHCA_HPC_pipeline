source("functions/task_registry.R")
source("functions/load_registry_config.R")
cfg <- load_registry_config(site_config_path = "config/phoenix.yml")
dir <- file.path(cfg$clone_root, paste0("reset_", Sys.getpid()))
if (dir.exists(dir)) unlink(dir, recursive = TRUE)
reg <- open_registry(cfg$url, dir, branch = cfg$branch)
registry_fetch(reg)
sha <- tryCatch(
  system2(Sys.getenv("POSTERIOR_HCA_GIT"), c("-C", getwd(), "rev-parse", "--short", "HEAD"), stdout = TRUE)[1],
  error = function(e) "unknown"
)
init_registry_scaffold(reg$path, campaign = cfg$campaign, pipeline_commit = sha)
.git(c("add", "campaigns/test"), dir = reg$path)
.git_commit(reg$path, "reset test campaign for phase3b.1 control-plane run", check = FALSE)
print(push_ff(reg))
tasks <- read_tasks(reg$path, cfg$campaign)
cat("pending=", sum(tasks$status == "pending"), "\n")
