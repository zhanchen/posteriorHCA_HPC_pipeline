#!/bin/bash
#SBATCH -A saigencir003
#SBATCH -p icelake
#SBATCH --job-name=h5ad_audit
#SBATCH --time=02:00:00
#SBATCH --cpus-per-task=4
#SBATCH --mem=16G
#SBATCH --output=reports/audit_scratch/h5ad_audit_%j.out
#SBATCH --error=reports/audit_scratch/h5ad_audit_%j.err
#
# Submit from the TAR_SCRIPTS repo root on Phoenix:
#   sbatch scripts/audit_input_h5ad.slurm
#
# Computes SHA256 and optional DelayedArray matrix probe off the login node.
# Uses the authoritative R46_brmDE environment (not legacy use_R_env).

set -euo pipefail
ROOT="${SLURM_SUBMIT_DIR:-.}"
cd "${ROOT}"
mkdir -p reports/audit_scratch

PIPELINE_ROOT="${POSTERIOR_HCA_PIPELINE_ROOT:-/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS}"
# shellcheck disable=SC1091
source "${PIPELINE_ROOT}/scripts/env/activate_R46_phoenix.sh"

Rscript --vanilla scripts/audit_input_h5ad.R \
  --config config/phoenix.yml \
  --checksum \
  --matrix-probe
