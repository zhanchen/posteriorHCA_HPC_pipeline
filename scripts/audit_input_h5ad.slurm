#!/bin/bash
#SBATCH -A saigencir003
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

set -euo pipefail
cd "${SLURM_SUBMIT_DIR:-.}"
mkdir -p reports/audit_scratch

# shellcheck disable=SC1090
source ~/.bashrc
use_R_env

Rscript scripts/audit_input_h5ad.R \
  --config config/phoenix.yml \
  --checksum \
  --matrix-probe
