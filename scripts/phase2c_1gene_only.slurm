#!/bin/bash
#SBATCH -A saigencir003
#SBATCH --job-name=p2c_1gene
#SBATCH --nodes=1
#SBATCH --ntasks=1
#SBATCH --cpus-per-task=4
#SBATCH --mem=64G
#SBATCH --time=08:00:00
#SBATCH -p icelake
#SBATCH --export=ALL
#SBATCH -o /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase2c_1gene_%j.out
#SBATCH -e /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase2c_1gene_%j.err
set -euo pipefail
ROOT=/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS
cd "$ROOT"
source "$ROOT/scripts/env/activate_R46_phoenix.sh"
export R_MAKEVARS_USER=/dev/null
export POSTERIOR_HCA_PIPELINE_ROOT="$ROOT"
export DISEASE_GROUPS_FURTHER_CSV="$ROOT/config/resources/disease_data_grouped_further.csv"
echo "HOST=$(hostname) DATE=$(date -Is)"
Rscript --vanilla batch_run.R --config config/phoenix_pilot_1gene.yml --cell-type plasma --preflight
Rscript --vanilla batch_run.R --config config/phoenix_pilot_1gene.yml --cell-type plasma
echo "PHASE2C_1GENE_DONE $(date -Is)"
