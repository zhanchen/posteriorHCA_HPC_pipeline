#!/bin/bash
#SBATCH -A saigencir003
#SBATCH -p icelake
#SBATCH -N 1
#SBATCH -n 1
#SBATCH -c 8
#SBATCH --mem=40G
#SBATCH -t 06:00:00
#SBATCH -J phase2k_s2z
#SBATCH --export=ALL
#SBATCH --array=1-25%1
#SBATCH -o /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase2k_%A_%a.out
#SBATCH -e /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase2k_%A_%a.err

# Array concurrency %1 keeps fits from sharing a node and distorting timings.
# Tasks 1-5 = MZB1 across A-E (also usable as smoke precursors if needed).

set -euo pipefail
ROOT=/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS
MAP="${ROOT}/scripts/phase2k/phase2k_task_map.csv"
mkdir -p "${ROOT}/.tmp/logs"
unset CMDSTAN
source "${ROOT}/scripts/env/activate_R46_phoenix.sh"
cd "${ROOT}"

TASK=${SLURM_ARRAY_TASK_ID}
# CSV: task_id,config_id,ensembl,symbol — skip header
LINE=$(awk -F, -v t="${TASK}" 'NR>1 && $1==t {print; exit}' "${MAP}")
if [[ -z "${LINE}" ]]; then
  echo "No map entry for task ${TASK}" >&2
  exit 1
fi
CONFIG=$(echo "${LINE}" | cut -d, -f2)
GENE=$(echo "${LINE}" | cut -d, -f3)
SYMBOL=$(echo "${LINE}" | cut -d, -f4)

echo "HOST=$(hostname) JOB=${SLURM_JOB_ID} TASK=${TASK} CONFIG=${CONFIG} GENE=${GENE} (${SYMBOL}) START=$(date -Is)"
echo "CMDSTAN=${CMDSTAN} CPUS=${SLURM_CPUS_PER_TASK}"

Rscript --vanilla "${ROOT}/scripts/phase2k/phase2k_fit_one.R" \
  --config="${CONFIG}" \
  --gene="${GENE}" \
  --mode=full

echo "END=$(date -Is) EXIT=$?"
