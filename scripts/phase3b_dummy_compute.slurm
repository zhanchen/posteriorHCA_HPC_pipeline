#!/bin/bash
#SBATCH -A saigencir003
#SBATCH --job-name=p3b_dummy
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=1
#SBATCH --mem=2G
#SBATCH --time=00:30:00
#SBATCH -p icelake
#SBATCH --export=ALL
#SBATCH -o /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase3b_dummy_%j.out
#SBATCH -e /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase3b_dummy_%j.err

# Offline dummy compute — NO GitHub / registry access.
# Required env:
#   POSTERIOR_HCA_CELL_TYPE
#   POSTERIOR_HCA_CLAIM_ID
#   POSTERIOR_HCA_SITE
#   POSTERIOR_HCA_OUTPUT_ROOT
# Optional:
#   POSTERIOR_HCA_DURATION_SEC (default 30)
#   POSTERIOR_HCA_FAIL=1

set -euo pipefail
ROOT=/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS
mkdir -p "$ROOT/.tmp/logs"
cd "$ROOT"
source "$ROOT/scripts/env/activate_R46_phoenix.sh"
export R_MAKEVARS_USER=/dev/null
export R_PROFILE_USER=/dev/null

# Ensure compute never inherits registry remotes
unset POSTERIOR_HCA_REGISTRY_URL || true
unset POSTERIOR_HCA_REGISTRY_DIR || true

: "${POSTERIOR_HCA_CELL_TYPE:?}"
: "${POSTERIOR_HCA_CLAIM_ID:?}"
: "${POSTERIOR_HCA_SITE:?}"
: "${POSTERIOR_HCA_OUTPUT_ROOT:?}"
DURATION="${POSTERIOR_HCA_DURATION_SEC:-30}"

echo "HOST=$(hostname) SLURM_JOB_ID=${SLURM_JOB_ID:-none}"
echo "CELL=$POSTERIOR_HCA_CELL_TYPE CLAIM=$POSTERIOR_HCA_CLAIM_ID SITE=$POSTERIOR_HCA_SITE"
echo "OFFLINE_COMPUTE=1 (no GitHub)"

FAIL_ARGS=()
if [[ "${POSTERIOR_HCA_FAIL:-0}" == "1" ]]; then
  FAIL_ARGS=(--fail)
fi

Rscript --vanilla "$ROOT/scripts/phase3b_dummy_compute.R" \
  --cell-type "$POSTERIOR_HCA_CELL_TYPE" \
  --claim-id "$POSTERIOR_HCA_CLAIM_ID" \
  --site "$POSTERIOR_HCA_SITE" \
  --output-root "$POSTERIOR_HCA_OUTPUT_ROOT" \
  --duration-sec "$DURATION" \
  "${FAIL_ARGS[@]+"${FAIL_ARGS[@]}"}"

echo "PHASE3B_DUMMY_COMPUTE_DONE $(date -Is)"
