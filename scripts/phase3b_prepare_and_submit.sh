#!/usr/bin/env bash
# Phase 3B.1 — reset GitHub test campaign and launch control-plane coordinators
# on a network-enabled login/workflow node. Compute work is submitted as offline
# Slurm jobs by each coordinator (no GitHub on compute).
#
# Usage (from pipeline root, after activate_R46_phoenix.sh):
#   bash scripts/phase3b_prepare_and_submit.sh
#
# Env overrides:
#   POSTERIOR_HCA_N_COORD=2
#   POSTERIOR_HCA_DURATION_SEC=20
#   POSTERIOR_HCA_MAX_TASKS=  (optional per coordinator)

set -euo pipefail
ROOT=/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS
cd "$ROOT"
source "$ROOT/scripts/env/activate_R46_phoenix.sh"
export R_MAKEVARS_USER=/dev/null
set +u
# Prefer shared config/registry.yml unless the caller intentionally exports overrides.
# Clear stale bare-remote leftovers from earlier Phase 3B fallback tests.
if [[ "${POSTERIOR_HCA_KEEP_REGISTRY_ENV:-0}" != "1" ]]; then
  unset POSTERIOR_HCA_REGISTRY_URL POSTERIOR_HCA_REGISTRY_DIR || true
fi

GIT_BIN="${POSTERIOR_HCA_GIT:-}"
if [[ -z "${GIT_BIN}" ]]; then
  if command -v git >/dev/null 2>&1; then GIT_BIN=$(command -v git)
  elif [[ -x "${CONDA_PREFIX:-}/bin/git" ]]; then GIT_BIN="${CONDA_PREFIX}/bin/git"
  else GIT_BIN=/usr/bin/git
  fi
fi
export POSTERIOR_HCA_GIT="$GIT_BIN"

N_COORD="${POSTERIOR_HCA_N_COORD:-2}"
DURATION="${POSTERIOR_HCA_DURATION_SEC:-20}"
READY="$ROOT/.tmp/phase3b1_ready.barrier"
CLONE_ROOT="/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/registry_remotes/clones"
STATE_ROOT="/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/registry_remotes/coordinator_state"
OUT_ROOT="$ROOT/.tmp/phase3b_dummy"
SITE_CONFIG="$ROOT/config/phoenix.yml"

mkdir -p "$ROOT/.tmp/logs" "$CLONE_ROOT" "$STATE_ROOT" "$OUT_ROOT"
rm -f "$READY"

# Control-plane GitHub must be reachable here (login/workflow)
if ! "$GIT_BIN" ls-remote git@github.com:zhanchen/posteriorHCA_registry.git HEAD >/dev/null 2>&1; then
  echo "ERROR: GitHub registry unreachable from this host — run on a control node" >&2
  exit 2
fi

# Deployment gate (unless explicitly skipped for isolated dummy tests)
if [[ "${POSTERIOR_HCA_SKIP_VERIFICATION:-0}" == "1" ]]; then
  if [[ "${POSTERIOR_HCA_ALLOW_SKIP_VERIFICATION:-0}" != "1" ]]; then
    echo "ERROR: POSTERIOR_HCA_SKIP_VERIFICATION=1 also requires POSTERIOR_HCA_ALLOW_SKIP_VERIFICATION=1" >&2
    exit 3
  fi
  echo "WARNING: deployment verification explicitly skipped (dummy test only)"
else
  echo "Checking deployment verification artefact..."
  Rscript --vanilla -e '
    source("functions/load_pipeline_config.R")
    source("functions/load_registry_config.R")
    source("functions/deployment_verification.R")
    cfg <- load_pipeline_config("config/phoenix.yml", validate = FALSE)
    reg <- load_registry_config(site_config_path = "config/phoenix.yml")
    require_deployment_verification(
      cfg, normalizePath("."), skip = FALSE,
      registry = list(url = reg$url, branch = reg$branch, campaign = reg$campaign)
    )
    cat("deployment verification OK\n")
  ' || {
    echo "ERROR: run: Rscript scripts/check_environment.R --config config/phoenix.yml --full" >&2
    exit 3
  }
fi

# Campaign reset is separated from coordinator startup and requires explicit authorisation.
# Prefer unique test campaign IDs (POSTERIOR_HCA_CAMPAIGN=test_<id>) over resetting shared "test".
if [[ "${POSTERIOR_HCA_AUTHORISE_CAMPAIGN_RESET:-0}" != "1" ]]; then
  echo "ERROR: refusing automatic campaign reset." >&2
  echo "  Set POSTERIOR_HCA_AUTHORISE_CAMPAIGN_RESET=1 after verifying no coordinators/jobs remain," >&2
  echo "  or set POSTERIOR_HCA_SKIP_CAMPAIGN_RESET=1 to reuse the current campaign state," >&2
  echo "  or use a unique campaign: export POSTERIOR_HCA_CAMPAIGN=test_$(date +%Y%m%d%H%M%S)" >&2
  exit 4
fi
if [[ "${POSTERIOR_HCA_SKIP_CAMPAIGN_RESET:-0}" == "1" ]]; then
  echo "Skipping campaign reset (POSTERIOR_HCA_SKIP_CAMPAIGN_RESET=1)"
else
  echo "Authorised campaign reset (POSTERIOR_HCA_AUTHORISE_CAMPAIGN_RESET=1)"
  cat > "$ROOT/.tmp/reset_test_campaign.R" <<'RS'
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
# confirm_no_running_jobs must be asserted by the operator via the env flag above
print(reset_registry_campaign(
  reg, cfg$campaign,
  pipeline_commit = sha,
  authorise = TRUE,
  confirm_no_running_jobs = TRUE
))
tasks <- read_tasks(reg$path, cfg$campaign)
cat("pending=", sum(tasks$status == "pending"), "\n")
RS
  Rscript --vanilla "$ROOT/.tmp/reset_test_campaign.R"
fi

echo "github" > "$ROOT/.tmp/phase3b_remote_kind.txt"
echo "git@github.com:zhanchen/posteriorHCA_registry.git" > "$ROOT/.tmp/phase3b_remote_url.txt"

# Launch coordinators in background on this control node (not via sbatch)
PIDS=()
for i in $(seq 1 "$N_COORD"); do
  SITE="phoenix_c${i}"
  CLONE="$CLONE_ROOT/${SITE}_control_$$"
  LOG="$ROOT/.tmp/logs/phase3b1_control_${SITE}.log"
  rm -rf "$CLONE"
  (
    Rscript --vanilla "$ROOT/distributed_run.R" \
      --site-config "$SITE_CONFIG" \
      --site "$SITE" \
      --registry-dir "$CLONE" \
      --state-root "$STATE_ROOT" \
      --output-root "$OUT_ROOT" \
      --duration-sec "$DURATION" \
      --poll-seconds 8 \
      --ready-file "$READY" \
      ${POSTERIOR_HCA_MAX_TASKS:+--max-tasks "$POSTERIOR_HCA_MAX_TASKS"}
  ) >"$LOG" 2>&1 &
  PIDS+=("$!")
  echo "Started control coordinator $SITE pid=$! log=$LOG clone=$CLONE"
done

printf '%s\n' "${PIDS[@]}" > "$ROOT/.tmp/phase3b1_coord_pids.txt"
sleep 5
touch "$READY"
echo "Ready barrier touched: $READY"
echo "Waiting for coordinators: ${PIDS[*]}"
fail=0
for pid in "${PIDS[@]}"; do
  if ! wait "$pid"; then
    echo "Coordinator pid $pid exited non-zero" >&2
    fail=1
  fi
done
exit "$fail"
