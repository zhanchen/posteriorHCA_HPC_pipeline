#!/usr/bin/env Rscript
# Local concurrency tests for the Git task registry (Phase 3B).
# Uses an isolated bare Git remote + independent clones (no GitHub required).
#
# Run from pipeline root after activating R46:
#   Rscript --vanilla scripts/test_registry_local_concurrency.R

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

work <- file.path(pipeline_root, ".tmp", "phase3b_local_registry_tests")
unlink(work, recursive = TRUE)
dir.create(work, recursive = TRUE)
bare <- file.path(work, "registry.git")
seed <- file.path(work, "seed")
out_root <- file.path(work, "outputs")
dir.create(out_root, recursive = TRUE)

init_registry_scaffold(
  seed,
  campaign = "test",
  cell_types = sprintf("dummy_%02d", 1:10),
  pipeline_commit = "local-test"
)
# Init git seed (Git 2.27 compatible)
.git(c("init"), dir = seed)
.git(c("config", "user.email", "test@local"), dir = seed)
.git(c("config", "user.name", "local test"), dir = seed)
.git(c("add", "-A"), dir = seed)
.git_commit(seed, "seed registry")
.git(c("branch", "-M", "main"), dir = seed)
.git(c("clone", "--bare", seed, bare))

results <- list()
pass <- function(name, detail = "") {
  results[[length(results) + 1L]] <<- data.frame(
    test = name, status = "PASS", detail = detail, stringsAsFactors = FALSE
  )
  cat("PASS:", name, detail, "\n")
}
fail <- function(name, detail = "") {
  results[[length(results) + 1L]] <<- data.frame(
    test = name, status = "FAIL", detail = detail, stringsAsFactors = FALSE
  )
  cat("FAIL:", name, detail, "\n")
}

clone_n <- function(i) {
  p <- file.path(work, paste0("coord_", i))
  if (dir.exists(p)) unlink(p, recursive = TRUE)
  open_registry(bare, p)
}

# --- 1. Single-coordinator sequential --------------------------------------
reg1 <- clone_n(1)
exec_records <- list()
for (k in 1:3) {
  cl <- claim_pending_task(reg1, "test", site = "local_A", job_id = "seq")
  stopifnot(!is.null(cl))
  run_dummy_task(cl$cell_type, out_root, cl$claim_id, "local_A", duration_sec = 1)
  val <- validate_task_completion(cl$cell_type, out_root, mode = "dummy")
  stopifnot(val$ok)
  upd <- update_task_status(reg1, "test", cl$cell_type, cl$claim_id, "done", "ok")
  stopifnot(upd$ok)
  exec_records[[length(exec_records) + 1L]] <- cl
}
tasks <- remote_tasks_snapshot(reg1, "test")
n_done <- sum(tasks$status == "done")
if (identical(as.integer(n_done), 3L) && length(exec_records) == 3L) {
  pass("single_coordinator_sequential", paste("done=", n_done))
} else {
  fail("single_coordinator_sequential", paste("done=", n_done))
}

# --- 2. Simultaneous claim of same task (two processes) --------------------
# Reset remaining to known state by re-seeding pending for a dedicated cell
# Use a fresh bare with 1 pending only for this race
race_bare <- file.path(work, "race.git")
race_seed <- file.path(work, "race_seed")
unlink(race_seed, recursive = TRUE)
init_registry_scaffold(race_seed, cell_types = "race_cell")
.git(c("init"), dir = race_seed)
.git(c("config", "user.email", "test@local"), dir = race_seed)
.git(c("config", "user.name", "local test"), dir = race_seed)
.git(c("add", "-A"), dir = race_seed)
.git_commit(race_seed, "race seed")
.git(c("branch", "-M", "main"), dir = race_seed)
if (dir.exists(race_bare)) unlink(race_bare, recursive = TRUE)
.git(c("clone", "--bare", race_seed, race_bare))

race_script <- file.path(work, "race_claim.R")
writeLines(sprintf("
pipeline_root <- %s
source(file.path(pipeline_root, 'functions', 'task_registry.R'))
args <- commandArgs(trailingOnly=TRUE)
site <- args[[1]]
path <- args[[2]]
bare <- %s
Sys.sleep(as.numeric(args[[3]]))
reg <- open_registry(bare, path)
out <- tryCatch({
  cl <- claim_pending_task(reg, 'test', site=site, job_id=site, max_retries=30)
  if (is.null(cl)) {
    cat('NONE\\n')
  } else {
    cat('CLAIM', cl$cell_type, cl$claim_id, '\\n')
  }
}, error=function(e) cat('ERR', conditionMessage(e), '\\n'))
",
  deparse(pipeline_root), deparse(race_bare)
), race_script)

pA <- file.path(work, "race_A")
pB <- file.path(work, "race_B")
unlink(c(pA, pB), recursive = TRUE)
# Launch nearly simultaneously
cmdA <- sprintf(
  "Rscript --vanilla %s local_race_A %s 0 > %s 2>&1",
  shQuote(race_script), shQuote(pA), shQuote(file.path(work, "race_A.out"))
)
cmdB <- sprintf(
  "Rscript --vanilla %s local_race_B %s 0 > %s 2>&1",
  shQuote(race_script), shQuote(pB), shQuote(file.path(work, "race_B.out"))
)
system(paste(cmdA, "&", cmdB, "& wait"))
outA <- paste(readLines(file.path(work, "race_A.out"), warn = FALSE), collapse = " ")
outB <- paste(readLines(file.path(work, "race_B.out"), warn = FALSE), collapse = " ")
claims <- c(
  grepl("CLAIM race_cell", outA),
  grepl("CLAIM race_cell", outB)
)
nones <- c(grepl("\\bNONE\\b", outA), grepl("\\bNONE\\b", outB))
reg_chk <- open_registry(race_bare, file.path(work, "race_check"))
t_race <- remote_tasks_snapshot(reg_chk, "test")
n_running <- sum(t_race$status == "running" & t_race$cell_type == "race_cell")
# Exactly one winner
if (identical(sum(claims), 1L) && identical(as.integer(n_running), 1L)) {
  pass("simultaneous_same_task", paste("A=", outA, "| B=", outB))
} else {
  fail("simultaneous_same_task", paste("claims=", sum(claims), "running=", n_running, outA, outB))
}

# --- 3. Multiple coordinators claiming different tasks ---------------------
multi_bare <- bare
# Ensure at least 4 pending remain on main bare
reg_m <- open_registry(multi_bare, file.path(work, "multi_prep"))
tasks_m <- remote_tasks_snapshot(reg_m, "test")
# Continue with whatever pending remain from sequential (7 left ideally)
pending_before <- sum(tasks_m$status == "pending")
multi_script <- file.path(work, "multi_claim.R")
writeLines(sprintf("
pipeline_root <- %s
source(file.path(pipeline_root, 'functions', 'task_registry.R'))
args <- commandArgs(trailingOnly=TRUE)
site <- args[[1]]; path <- args[[2]]; bare <- %s; out_root <- %s
reg <- open_registry(bare, path)
cl <- claim_pending_task(reg, 'test', site=site, job_id=site, max_retries=40)
if (is.null(cl)) { cat('NONE\\n'); quit(save='no', status=0) }
run_dummy_task(cl$cell_type, out_root, cl$claim_id, site, duration_sec=1)
val <- validate_task_completion(cl$cell_type, out_root, 'dummy')
st <- if (isTRUE(val$ok)) 'done' else 'failed'
upd <- update_task_status(reg, 'test', cl$cell_type, cl$claim_id, st, 'multi')
cat('DONE', cl$cell_type, cl$claim_id, st, upd$ok, '\\n')
",
  deparse(pipeline_root), deparse(multi_bare), deparse(out_root)
), multi_script)

outs <- character()
cmds <- character()
for (i in 1:3) {
  outs[i] <- file.path(work, paste0("multi_", i, ".out"))
  cmds[i] <- sprintf(
    "Rscript --vanilla %s local_M%d %s > %s 2>&1",
    shQuote(multi_script), i,
    shQuote(file.path(work, paste0("multi_coord_", i))),
    shQuote(outs[i])
  )
}
# Single shell: background all three, then wait (avoid R system(wait=FALSE) adding extra &)
system(paste(paste(cmds, collapse = " & "), "& wait"), wait = TRUE)
lines <- unlist(lapply(outs, function(f) if (file.exists(f)) readLines(f, warn = FALSE) else "missing"))
done_lines <- grep("^DONE ", lines, value = TRUE)
cells <- vapply(strsplit(done_lines, "\\s+"), function(x) x[[2]], character(1))
if (length(cells) == 3L && length(unique(cells)) == 3L) {
  pass("multi_coordinator_different_tasks", paste(cells, collapse = ","))
} else {
  fail("multi_coordinator_different_tasks", paste(lines, collapse = " || "))
}

# --- 4. Non-fast-forward conflict handling ---------------------------------
# Two clones: both commit different claims from same base; second push retries
cff_bare <- file.path(work, "nff.git")
cff_seed <- file.path(work, "nff_seed")
unlink(cff_seed, recursive = TRUE)
init_registry_scaffold(cff_seed, cell_types = c("nff_a", "nff_b"))
.git(c("init"), dir = cff_seed)
.git(c("config", "user.email", "test@local"), dir = cff_seed)
.git(c("config", "user.name", "local test"), dir = cff_seed)
.git(c("add", "-A"), dir = cff_seed)
.git_commit(cff_seed, "nff seed")
.git(c("branch", "-M", "main"), dir = cff_seed)
if (dir.exists(cff_bare)) unlink(cff_bare, recursive = TRUE)
.git(c("clone", "--bare", cff_seed, cff_bare))

c1 <- open_registry(cff_bare, file.path(work, "nff1"))
c2 <- open_registry(cff_bare, file.path(work, "nff2"))
registry_fetch(c1); registry_fetch(c2)
# Manual divergent commits
t1 <- read_tasks(c1$path, "test")
t1$status[t1$cell_type == "nff_a"] <- "running"
t1$claim_id[t1$cell_type == "nff_a"] <- "claim-from-1"
t1$site[t1$cell_type == "nff_a"] <- "S1"
write_tasks(c1$path, "test", t1)
.git(c("add", "-A"), dir = c1$path)
.git_commit(c1$path, "c1 claim nff_a")
push1 <- push_ff(c1)

t2 <- read_tasks(c2$path, "test")
t2$status[t2$cell_type == "nff_b"] <- "running"
t2$claim_id[t2$cell_type == "nff_b"] <- "claim-from-2"
t2$site[t2$cell_type == "nff_b"] <- "S2"
write_tasks(c2$path, "test", t2)
.git(c("add", "-A"), dir = c2$path)
.git_commit(c2$path, "c2 claim nff_b")
push2 <- push_ff(c2)
# push2 should conflict; claim_pending_task style recovery:
recovered <- FALSE
if (isTRUE(push2$conflict) || !isTRUE(push2$ok)) {
  cl2 <- claim_pending_task(c2, "test", site = "S2", job_id = "recover", prefer_cell_type = "nff_b")
  recovered <- !is.null(cl2) && identical(cl2$cell_type, "nff_b")
}
final <- remote_tasks_snapshot(c1, "test")
a_ok <- final$status[final$cell_type == "nff_a"] == "running"
b_ok <- final$status[final$cell_type == "nff_b"] == "running"
if (isTRUE(push1$ok) && isTRUE(recovered) && isTRUE(a_ok) && isTRUE(b_ok)) {
  pass("non_ff_conflict_recovery", "both cells running with distinct claims")
} else {
  fail("non_ff_conflict_recovery", paste("push1", push1$ok, "rec", recovered, "a", a_ok, "b", b_ok))
}

# --- 5. Uncertain push / verify before compute -----------------------------
# Simulate: claim succeeds; before execute, another owner cannot overwrite with stale id
stale <- open_registry(cff_bare, file.path(work, "stale"))
registry_fetch(stale)
row <- remote_tasks_snapshot(stale, "test")
row <- row[row$cell_type == "nff_a", ]
stale_upd <- update_task_status(
  stale, "test", "nff_a", claim_id = "STALE-TOKEN", status = "done", message = "evil"
)
if (identical(stale_upd$reason, "stale_claim") && !isTRUE(stale_upd$ok)) {
  pass("reject_stale_ownership_update", paste(stale_upd, collapse = ","))
} else {
  fail("reject_stale_ownership_update", paste(stale_upd, collapse = ","))
}

# Verify remote claim helper
ok_ver <- verify_remote_claim(stale, "test", "nff_a", row$claim_id[[1]])
bad_ver <- verify_remote_claim(stale, "test", "nff_a", "STALE-TOKEN")
if (isTRUE(ok_ver) && !isTRUE(bad_ver)) {
  pass("uncertain_push_verify_claim", "verify_remote_claim discriminates")
} else {
  fail("uncertain_push_verify_claim", paste(ok_ver, bad_ver))
}

# --- 6. Dummy computation failure ------------------------------------------
fail_bare <- file.path(work, "fail.git")
fail_seed <- file.path(work, "fail_seed")
unlink(fail_seed, recursive = TRUE)
init_registry_scaffold(fail_seed, cell_types = "fail_cell")
.git(c("init"), dir = fail_seed)
.git(c("config", "user.email", "test@local"), dir = fail_seed)
.git(c("config", "user.name", "local test"), dir = fail_seed)
.git(c("add", "-A"), dir = fail_seed)
.git_commit(fail_seed, "fail seed")
.git(c("branch", "-M", "main"), dir = fail_seed)
if (dir.exists(fail_bare)) unlink(fail_bare, recursive = TRUE)
.git(c("clone", "--bare", fail_seed, fail_bare))
regf <- open_registry(fail_bare, file.path(work, "fail_coord"))
clf <- claim_pending_task(regf, "test", site = "local_fail", job_id = "f1")
ok_fail <- tryCatch({
  run_dummy_task(clf$cell_type, out_root, clf$claim_id, "local_fail", duration_sec = 0, fail = TRUE)
  FALSE
}, error = function(e) TRUE)
upd_f <- update_task_status(regf, "test", clf$cell_type, clf$claim_id, "failed", "intentional")
tf <- remote_tasks_snapshot(regf, "test")
if (ok_fail && isTRUE(upd_f$ok) && identical(tf$status[tf$cell_type == "fail_cell"], "failed")) {
  pass("dummy_computation_failure", "marked failed")
} else {
  fail("dummy_computation_failure", paste(ok_fail, upd_f$ok, tf$status[1]))
}

# --- 7. Interruption + authorised recovery ---------------------------------
int_bare <- file.path(work, "int.git")
int_seed <- file.path(work, "int_seed")
unlink(int_seed, recursive = TRUE)
init_registry_scaffold(int_seed, cell_types = "int_cell")
.git(c("init"), dir = int_seed)
.git(c("config", "user.email", "test@local"), dir = int_seed)
.git(c("config", "user.name", "local test"), dir = int_seed)
.git(c("add", "-A"), dir = int_seed)
.git_commit(int_seed, "int seed")
.git(c("branch", "-M", "main"), dir = int_seed)
if (dir.exists(int_bare)) unlink(int_bare, recursive = TRUE)
.git(c("clone", "--bare", int_seed, int_bare))
regi <- open_registry(int_bare, file.path(work, "int_coord"))
cli <- claim_pending_task(regi, "test", site = "local_int", job_id = "99")
# Simulate interruption: leave as running; unauthorised release must fail
bad_rel <- tryCatch({
  authorised_release_running(
    regi, "test", cli$cell_type, cli$claim_id,
    termination_verified = FALSE
  )
  "no_error"
}, error = function(e) "blocked")
good_rel <- authorised_release_running(
  regi, "test", cli$cell_type, cli$claim_id,
  termination_verified = TRUE,
  message = "verified termination"
)
# Restart: reclaim and finish
cli2 <- claim_pending_task(regi, "test", site = "local_int", job_id = "100")
run_dummy_task(cli2$cell_type, out_root, cli2$claim_id, "local_int", duration_sec = 1)
upd_i <- update_task_status(regi, "test", cli2$cell_type, cli2$claim_id, "done", "recovered")
ti <- remote_tasks_snapshot(regi, "test")
if (identical(bad_rel, "blocked") && isTRUE(good_rel$ok) &&
    identical(ti$status[ti$cell_type == "int_cell"], "done") &&
    !identical(cli$claim_id, cli2$claim_id)) {
  pass("interruption_authorised_recovery", paste("old", cli$claim_id, "new", cli2$claim_id))
} else {
  fail("interruption_authorised_recovery", paste(bad_rel, good_rel$ok, ti$status[1]))
}

# --- 8. Completion before remote status sync -------------------------------
# Finish dummy locally, then stale claim on update → status_sync scenario
sync_bare <- file.path(work, "sync.git")
sync_seed <- file.path(work, "sync_seed")
unlink(sync_seed, recursive = TRUE)
init_registry_scaffold(sync_seed, cell_types = "sync_cell")
.git(c("init"), dir = sync_seed)
.git(c("config", "user.email", "test@local"), dir = sync_seed)
.git(c("config", "user.name", "local test"), dir = sync_seed)
.git(c("add", "-A"), dir = sync_seed)
.git_commit(sync_seed, "sync seed")
.git(c("branch", "-M", "main"), dir = sync_seed)
if (dir.exists(sync_bare)) unlink(sync_bare, recursive = TRUE)
.git(c("clone", "--bare", sync_seed, sync_bare))
regs <- open_registry(sync_bare, file.path(work, "sync_coord"))
cls <- claim_pending_task(regs, "test", site = "local_sync", job_id = "s1")
run_dummy_task(cls$cell_type, out_root, cls$claim_id, "local_sync", duration_sec = 0)
val_s <- validate_task_completion(cls$cell_type, out_root, "dummy")
# Steal claim on remote via authorised path then try stale done update
# (simulate another coordinator taking over after verified recovery — here we
# manually overwrite via a second clone with the real claim then release+reclaim)
regs2 <- open_registry(sync_bare, file.path(work, "sync_coord2"))
authorised_release_running(
  regs2, "test", cls$cell_type, cls$claim_id,
  termination_verified = TRUE
)
cls2 <- claim_pending_task(regs2, "test", site = "other", job_id = "s2")
stale_done <- update_task_status(
  regs, "test", cls$cell_type, cls$claim_id, "done", "late sync"
)
if (isTRUE(val_s$ok) && identical(stale_done$reason, "stale_claim") &&
    identical(cls2$cell_type, "sync_cell")) {
  pass("completion_before_remote_sync", "local complete + stale status rejected")
} else {
  fail("completion_before_remote_sync", paste(val_s$ok, stale_done$reason))
}

# --- 9. Clean termination when no pending remain ---------------------------
empty_bare <- file.path(work, "empty.git")
empty_seed <- file.path(work, "empty_seed")
unlink(empty_seed, recursive = TRUE)
init_registry_scaffold(empty_seed, cell_types = "only_one")
.git(c("init"), dir = empty_seed)
.git(c("config", "user.email", "test@local"), dir = empty_seed)
.git(c("config", "user.name", "local test"), dir = empty_seed)
.git(c("add", "-A"), dir = empty_seed)
.git_commit(empty_seed, "empty seed")
.git(c("branch", "-M", "main"), dir = empty_seed)
if (dir.exists(empty_bare)) unlink(empty_bare, recursive = TRUE)
.git(c("clone", "--bare", empty_seed, empty_bare))
rege <- open_registry(empty_bare, file.path(work, "empty_coord"))
cle <- claim_pending_task(rege, "test", site = "E", job_id = "1")
update_task_status(rege, "test", cle$cell_type, cle$claim_id, "done", "ok")
none <- claim_pending_task(rege, "test", site = "E", job_id = "2")
if (is.null(none)) {
  pass("clean_exit_no_pending", "NULL claim")
} else {
  fail("clean_exit_no_pending", "unexpected claim")
}

# --- Summarise -------------------------------------------------------------
df <- do.call(rbind, results)
out_csv <- file.path(pipeline_root, "reports", "phase_03ab_data", "local_concurrency_results.csv")
dir.create(dirname(out_csv), recursive = TRUE, showWarnings = FALSE)
utils::write.csv(df, out_csv, row.names = FALSE)
# Execution evidence
exec_csv <- file.path(dirname(out_csv), "local_execution_records.csv")
utils::write.csv(
  data.frame(
    cell_type = vapply(exec_records, `[[`, "", "cell_type"),
    claim_id = vapply(exec_records, `[[`, "", "claim_id"),
    site = vapply(exec_records, `[[`, "", "site"),
    stringsAsFactors = FALSE
  ),
  exec_csv,
  row.names = FALSE
)
cat("\nWrote", out_csv, "\n")
print(df)
n_fail <- sum(df$status == "FAIL")
quit(save = "no", status = if (n_fail) 1 else 0)
