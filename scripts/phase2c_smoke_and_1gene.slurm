#!/bin/bash
#SBATCH -A saigencir003
#SBATCH --job-name=p2c_pilot1
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=4
#SBATCH --mem=64G
#SBATCH --time=08:00:00
#SBATCH --export=ALL
#SBATCH -o /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase2c_smoke_1gene_%j.out
#SBATCH -e /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase2c_smoke_1gene_%j.err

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

# Smoke: package load + CmdStan + local targets
Rscript --vanilla "$ROOT/.tmp/phase2c_smoke_cmdstan.R"
Rscript --vanilla "$ROOT/.tmp/phase2c_smoke_targets_local.R"

# Smoke: minimal Slurm-backed crew (1 worker) — verify worker env
Rscript --vanilla "$ROOT/.tmp/phase2c_smoke_crew_slurm.R"

# Preflight (graph only)
Rscript --vanilla batch_run.R --config config/phoenix_pilot_1gene.yml --cell-type plasma --preflight

# Full single-gene pilot
Rscript --vanilla batch_run.R --config config/phoenix_pilot_1gene.yml --cell-type plasma

echo "PHASE2C_1GENE_JOB_DONE $(date -Is)"
