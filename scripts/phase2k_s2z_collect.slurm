#!/bin/bash
#SBATCH -A saigencir003
#SBATCH -p icelake
#SBATCH -N 1
#SBATCH -n 1
#SBATCH -c 4
#SBATCH --mem=32G
#SBATCH -t 04:00:00
#SBATCH -J phase2k_collect
#SBATCH --export=ALL
#SBATCH -o /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase2k_collect_%j.out
#SBATCH -e /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase2k_collect_%j.err

set -euo pipefail
ROOT=/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS
mkdir -p "${ROOT}/.tmp/logs"
unset CMDSTAN
source "${ROOT}/scripts/env/activate_R46_phoenix.sh"
cd "${ROOT}"
echo "COLLECT HOST=$(hostname) START=$(date -Is)"
Rscript --vanilla scripts/phase2k/phase2k_collect.R
Rscript --vanilla scripts/phase2k/render_report.R
echo "END=$(date -Is) EXIT=$?"
