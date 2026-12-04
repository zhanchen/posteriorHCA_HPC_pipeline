#!/bin/bash
#SBATCH -A saigencir003
#SBATCH -p icelake
#SBATCH -N 1
#SBATCH -n 1
#SBATCH -c 8
#SBATCH --mem=40G
#SBATCH -t 04:00:00
#SBATCH -J phase2k_smoke
#SBATCH --export=ALL
#SBATCH --array=1-5%1
#SBATCH -o /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase2k_smoke_%A_%a.out
#SBATCH -e /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase2k_smoke_%A_%a.err

# One-gene (MZB1) smoke across configs A-E with short MCMC (50/50).

set -euo pipefail
ROOT=/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS
MAP="${ROOT}/scripts/phase2k/phase2k_task_map.csv"
SMOKE_ROOT=/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/PHASE2K_S2Z_BENCHMARK/smoke
mkdir -p "${ROOT}/.tmp/logs" "${SMOKE_ROOT}"
unset CMDSTAN
source "${ROOT}/scripts/env/activate_R46_phoenix.sh"
cd "${ROOT}"

TASK=${SLURM_ARRAY_TASK_ID}
LINE=$(awk -F, -v t="${TASK}" 'NR>1 && $1==t {print; exit}' "${MAP}")
CONFIG=$(echo "${LINE}" | cut -d, -f2)
GENE=$(echo "${LINE}" | cut -d, -f3)

echo "SMOKE HOST=$(hostname) TASK=${TASK} CONFIG=${CONFIG} GENE=${GENE} START=$(date -Is)"
Rscript --vanilla "${ROOT}/scripts/phase2k/phase2k_fit_one.R" \
  --config="${CONFIG}" \
  --gene="${GENE}" \
  --mode=smoke \
  --force=true \
  --out-root="${SMOKE_ROOT}"
echo "END=$(date -Is) EXIT=$?"
