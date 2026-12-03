#!/bin/bash
#SBATCH -A saigencir003
#SBATCH -p icelake
#SBATCH -N 1
#SBATCH -n 1
#SBATCH -c 2
#SBATCH --mem=16G
#SBATCH -t 12:00:00
#SBATCH -J phase2i_plasma_pilot
#SBATCH --export=ALL
#SBATCH -o /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase2i_pilot_%j.out
#SBATCH -e /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase2i_pilot_%j.err

set -euo pipefail
ROOT=/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS
mkdir -p "${ROOT}/.tmp/logs"
unset CMDSTAN
source "${ROOT}/scripts/env/activate_R46_phoenix.sh"
cd "${ROOT}"
echo "HOST=$(hostname) CMDSTAN=${CMDSTAN} START=$(date -Is)"
Rscript --vanilla -e 'cat(R.version.string,"\n"); cat("cmdstan",as.character(cmdstanr::cmdstan_version()),"\n"); cat("brmDE",as.character(packageVersion("brmDE")),"\n")'
Rscript batch_run.R --config config/phoenix_pilot_2i.yml --cell-type plasma
echo "END=$(date -Is) EXIT=$?"
