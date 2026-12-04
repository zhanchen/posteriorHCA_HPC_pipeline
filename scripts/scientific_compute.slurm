#!/bin/bash
#SBATCH -A saigencir003
#SBATCH --job-name=phca_batch
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=8
#SBATCH --mem=32G
#SBATCH --time=48:00:00
#SBATCH --export=ALL
#SBATCH -o /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/scientific_%j.out
#SBATCH -e /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/scientific_%j.err
#
# Offline scientific compute — no GitHub / registry access.
# Required exports from distributed_run.R:
#   POSTERIOR_HCA_CELL_TYPE
#   POSTERIOR_HCA_SITE_CONFIG
#   POSTERIOR_HCA_PIPELINE_ROOT (optional; defaults below)

set -euo pipefail
ROOT="${POSTERIOR_HCA_PIPELINE_ROOT:-/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS}"
mkdir -p "$ROOT/.tmp/logs"
cd "$ROOT"
# shellcheck disable=SC1091
source "$ROOT/scripts/env/activate_R46_phoenix.sh"
export R_MAKEVARS_USER=/dev/null
export R_PROFILE_USER=/dev/null
unset POSTERIOR_HCA_REGISTRY_URL || true
unset POSTERIOR_HCA_REGISTRY_DIR || true

: "${POSTERIOR_HCA_CELL_TYPE:?}"
: "${POSTERIOR_HCA_SITE_CONFIG:?}"

echo "HOST=$(hostname) SLURM_JOB_ID=${SLURM_JOB_ID:-none}"
echo "CELL=$POSTERIOR_HCA_CELL_TYPE CONFIG=$POSTERIOR_HCA_SITE_CONFIG"
echo "OFFLINE_SCIENTIFIC=1 (no GitHub)"

Rscript --vanilla "$ROOT/batch_run.R" \
  --config "$POSTERIOR_HCA_SITE_CONFIG" \
  --cell-type "$POSTERIOR_HCA_CELL_TYPE"

echo "SCIENTIFIC_COMPUTE_DONE $(date -Is)"
