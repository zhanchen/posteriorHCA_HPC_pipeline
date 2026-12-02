#!/bin/bash
#SBATCH -A saigencir003
#SBATCH --job-name=p2c_dupdiag
#SBATCH -p icelake
#SBATCH --cpus-per-task=2
#SBATCH --mem=64G
#SBATCH --time=01:00:00
#SBATCH -o /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase2c_dupdiag_%j.out
#SBATCH -e /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase2c_dupdiag_%j.err
set -euo pipefail
ROOT=/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS
cd "$ROOT"
source "$ROOT/scripts/env/activate_R46_phoenix.sh"
export R_MAKEVARS_USER=/dev/null
export R_PROFILE_USER=/dev/null
export POSTERIOR_HCA_PIPELINE_ROOT="$ROOT"
Rscript --vanilla .tmp/phase2c_join_dup_diag.R
