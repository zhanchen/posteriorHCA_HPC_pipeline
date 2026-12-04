#!/bin/bash
# Generic offline scientific compute wrapper.
# Account, partition, and log paths are supplied by sbatch CLI from site YAML.
# Required: POSTERIOR_HCA_CLAIM_ENV (shell-sourceable env file from distributed_run.R)
#
#SBATCH --job-name=phca_batch
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=8
#SBATCH --mem=32G
#SBATCH --time=48:00:00
#SBATCH --export=ALL

set -euo pipefail

: "${POSTERIOR_HCA_CLAIM_ENV:?POSTERIOR_HCA_CLAIM_ENV must point to the claim env file}"
# shellcheck disable=SC1090
set -a
# shellcheck source=/dev/null
source "$POSTERIOR_HCA_CLAIM_ENV"
set +a

: "${POSTERIOR_HCA_PIPELINE_ROOT:?}"
: "${POSTERIOR_HCA_SITE_CONFIG:?}"
: "${POSTERIOR_HCA_CELL_TYPE:?}"
: "${POSTERIOR_HCA_ACTIVATION:?}"

cd "$POSTERIOR_HCA_PIPELINE_ROOT"
# shellcheck disable=SC1090
source "$POSTERIOR_HCA_ACTIVATION"
export R_MAKEVARS_USER=/dev/null
export R_PROFILE_USER=/dev/null
unset POSTERIOR_HCA_REGISTRY_URL || true
unset POSTERIOR_HCA_REGISTRY_DIR || true

echo "HOST=$(hostname) SLURM_JOB_ID=${SLURM_JOB_ID:-none}"
echo "CELL=$POSTERIOR_HCA_CELL_TYPE CONFIG=$POSTERIOR_HCA_SITE_CONFIG"
echo "OFFLINE_SCIENTIFIC=1 (no GitHub)"

Rscript --vanilla "$POSTERIOR_HCA_PIPELINE_ROOT/batch_run.R" \
  --config "$POSTERIOR_HCA_SITE_CONFIG" \
  --cell-type "$POSTERIOR_HCA_CELL_TYPE"

echo "SCIENTIFIC_COMPUTE_DONE $(date -u +%Y-%m-%dT%H:%M:%SZ)"
