#!/bin/bash
#SBATCH -A saigencir003
#SBATCH --job-name=p2c_smoke
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=2
#SBATCH --mem=16G
#SBATCH --time=01:00:00
#SBATCH -p icelake
#SBATCH --export=ALL
#SBATCH -o /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase2c_smoke_%j.out
#SBATCH -e /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase2c_smoke_%j.err

set -euo pipefail
mkdir -p /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs
ROOT=/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS
cd "$ROOT"
source "$ROOT/scripts/env/activate_R46_phoenix.sh"
export R_MAKEVARS_USER=/dev/null
export POSTERIOR_HCA_PIPELINE_ROOT="$ROOT"
export DISEASE_GROUPS_FURTHER_CSV="$ROOT/config/resources/disease_data_grouped_further.csv"

echo "HOST=$(hostname)"
echo "DATE=$(date -Is)"
echo "R=$(which Rscript)"
Rscript --vanilla -e 'cat(R.version.string,"\n"); cat("brmDE", as.character(packageVersion("brmDE")), "\n"); cat("crew", as.character(packageVersion("crew")), "\n"); cat("CMDSTAN", Sys.getenv("CMDSTAN"), "\n"); print(.libPaths())'

Rscript --vanilla "$ROOT/.tmp/phase2c_smoke_cmdstan.R"
Rscript --vanilla "$ROOT/.tmp/phase2c_smoke_targets_local.R"
Rscript --vanilla "$ROOT/.tmp/phase2c_smoke_crew_slurm.R"

echo "PHASE2C_SMOKE_DONE $(date -Is)"
