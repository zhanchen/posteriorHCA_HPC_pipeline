#!/bin/bash
#SBATCH -A saigencir003
#SBATCH --job-name=p3b_coord
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem=2G
#SBATCH --time=00:45:00
#SBATCH -p icelake
#SBATCH --export=ALL
#SBATCH -o /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase3b_coord_%j.out
#SBATCH -e /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase3b_coord_%j.err

# Phase 3B dummy coordinator. Does NOT fit models or read the HCA dataset.
# Required env (set by submit wrapper or sbatch --export):
#   POSTERIOR_HCA_REGISTRY_URL  Git remote (SSH or bare path)
#   POSTERIOR_HCA_REGISTRY_DIR  Unique clone path for this job
#   POSTERIOR_HCA_SITE          Site label (default phoenix)
# Optional:
#   POSTERIOR_HCA_CAMPAIGN      default test
#   POSTERIOR_HCA_READY_FILE    barrier file; wait until present
#   POSTERIOR_HCA_DURATION_SEC  dummy sleep seconds (default 40)

set -euo pipefail
ROOT=/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS
mkdir -p "$ROOT/.tmp/logs"
cd "$ROOT"
source "$ROOT/scripts/env/activate_R46_phoenix.sh"
export R_MAKEVARS_USER=/dev/null
export R_PROFILE_USER=/dev/null

: "${POSTERIOR_HCA_REGISTRY_URL:?POSTERIOR_HCA_REGISTRY_URL is required}"
: "${POSTERIOR_HCA_REGISTRY_DIR:?POSTERIOR_HCA_REGISTRY_DIR is required}"
SITE="${POSTERIOR_HCA_SITE:-phoenix}"
CAMPAIGN="${POSTERIOR_HCA_CAMPAIGN:-test}"
DURATION="${POSTERIOR_HCA_DURATION_SEC:-40}"
OUTPUT_ROOT="${POSTERIOR_HCA_OUTPUT_ROOT:-$ROOT/.tmp/phase3b_dummy}"

echo "HOST=$(hostname)"
echo "DATE=$(date -Is)"
echo "SLURM_JOB_ID=${SLURM_JOB_ID:-none}"
echo "REGISTRY_URL=$POSTERIOR_HCA_REGISTRY_URL"
echo "REGISTRY_DIR=$POSTERIOR_HCA_REGISTRY_DIR"
echo "SITE=$SITE CAMPAIGN=$CAMPAIGN"

# Readiness barrier for concurrent claim tests (touch file after all jobs are PENDING)
if [[ -n "${POSTERIOR_HCA_READY_FILE:-}" ]]; then
  echo "Waiting for ready file: $POSTERIOR_HCA_READY_FILE"
  for i in $(seq 1 120); do
    if [[ -f "$POSTERIOR_HCA_READY_FILE" ]]; then
      echo "Ready barrier observed at $(date -Is)"
      break
    fi
    sleep 5
  done
  if [[ ! -f "$POSTERIOR_HCA_READY_FILE" ]]; then
    echo "ERROR: ready file not seen within timeout" >&2
    exit 2
  fi
fi

# Verify git + SSH to GitHub from the *compute* node (no credentials printed).
# Prefer conda git — /usr/bin/git is absent on some Phoenix CPU nodes.
GIT_BIN="${POSTERIOR_HCA_GIT:-}"
if [[ -z "$GIT_BIN" ]]; then
  if command -v git >/dev/null 2>&1; then GIT_BIN=$(command -v git)
  elif [[ -x "${CONDA_PREFIX:-}/bin/git" ]]; then GIT_BIN="${CONDA_PREFIX}/bin/git"
  else echo "ERROR: git not found on compute node" >&2; exit 127
  fi
fi
export POSTERIOR_HCA_GIT="$GIT_BIN"
"$GIT_BIN" --version
ssh -o BatchMode=yes -o ConnectTimeout=10 -T git@github.com 2>&1 | head -3 || true

Rscript --vanilla "$ROOT/distributed_run.R" \
  --registry-url "$POSTERIOR_HCA_REGISTRY_URL" \
  --registry-dir "$POSTERIOR_HCA_REGISTRY_DIR" \
  --campaign "$CAMPAIGN" \
  --site "$SITE" \
  --mode dummy \
  --output-root "$OUTPUT_ROOT" \
  --duration-sec "$DURATION"

echo "PHASE3B_COORD_DONE $(date -Is)"
