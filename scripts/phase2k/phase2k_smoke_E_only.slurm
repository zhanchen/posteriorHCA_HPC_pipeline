#!/bin/bash
#SBATCH -A saigencir003
#SBATCH -p icelake
#SBATCH -N 1
#SBATCH -n 1
#SBATCH -c 8
#SBATCH --mem=40G
#SBATCH -t 04:00:00
#SBATCH -J phase2k_smokeE
#SBATCH --export=ALL
#SBATCH -o /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase2k_smokeE_%j.out
#SBATCH -e /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase2k_smokeE_%j.err

# Re-smoke config E after documenting gene-init incompatibility (random inits).

set -euo pipefail
ROOT=/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS
SMOKE_ROOT=/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/PHASE2K_S2Z_BENCHMARK/smoke
mkdir -p "${ROOT}/.tmp/logs"
unset CMDSTAN
source "${ROOT}/scripts/env/activate_R46_phoenix.sh"
cd "${ROOT}"
echo "SMOKE E HOST=$(hostname) START=$(date -Is)"
Rscript --vanilla "${ROOT}/scripts/phase2k/phase2k_fit_one.R" \
  --config=E \
  --gene=ENSG00000170476 \
  --mode=smoke \
  --force=true \
  --out-root="${SMOKE_ROOT}"
echo "END=$(date -Is) EXIT=$?"
