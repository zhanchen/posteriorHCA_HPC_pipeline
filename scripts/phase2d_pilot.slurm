#!/bin/bash
#SBATCH -A saigencir003
#SBATCH -p icelake
#SBATCH -N 1
#SBATCH -n 1
#SBATCH -c 2
#SBATCH --mem=16G
#SBATCH -t 12:00:00
#SBATCH -J phase2d_plasma_pilot
#SBATCH --export=ALL
#
# Phase 2D plasma pilot — DO NOT submit until human review approval.
# Independent store: NEW_CELL_TYPE_V2A_PILOT_2D (does not overwrite Phase 2C).
#
# After approval:
#   sbatch scripts/phase2d_pilot.slurm

set -euo pipefail
ROOT=/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS
source "${ROOT}/scripts/env/activate_R46_phoenix.sh"
cd "${ROOT}"
Rscript batch_run.R --config config/phoenix_pilot_2d.yml --cell-type plasma
