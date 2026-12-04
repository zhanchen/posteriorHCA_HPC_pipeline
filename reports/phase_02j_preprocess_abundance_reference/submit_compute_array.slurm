#!/bin/bash
#SBATCH -A saigencir003
#SBATCH -p icelake
#SBATCH -N 1
#SBATCH -n 1
#SBATCH -c 4
#SBATCH --mem=80G
#SBATCH -t 4:00:00
#SBATCH -J phase2j_preproc
#SBATCH --array=1-10
#SBATCH --export=ALL
#SBATCH -o /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/reports/phase_02j_preprocess_abundance_reference/logs/phase2j_%A_%a.out
#SBATCH -e /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/reports/phase_02j_preprocess_abundance_reference/logs/phase2j_%A_%a.err
#
# Phase 2J — abundance sensitivity + reference library-size assessment.
# One array task per selected cell type. No crew, no model fitting.
#
# Submit from this assessment directory:
#   cd reports/phase_02j_preprocess_abundance_reference
#   mkdir -p logs data/by_cell_type
#   sbatch submit_compute_array.slurm
#
# After all tasks succeed, render the consolidated report (login or compute):
#   source "$PIPELINE_ROOT/scripts/env/activate_R46_phoenix.sh"
#   export QUARTO_R="$(command -v R)"
#   export PATH="${HOME}/.local/quarto/bin:${PATH}"
#   quarto render phase_02j_preprocess_abundance_reference.qmd -P mode:report

set -euo pipefail

# Slurm may copy the batch script to a spool dir; do not resolve paths from BASH_SOURCE.
ASSESS_DIR="${SLURM_SUBMIT_DIR:-/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/reports/phase_02j_preprocess_abundance_reference}"
PIPELINE_ROOT="${POSTERIOR_HCA_PIPELINE_ROOT:-/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS}"
H5AD="${POSTERIOR_HCA_INPUT_H5AD:-/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/HCA_2024_2025/hca2024_2025_pseudobulk_se_v2.h5ad}"
QUARTO_BIN="${QUARTO_BIN:-${HOME}/.local/quarto/bin/quarto}"

cd "${ASSESS_DIR}"
mkdir -p "${ASSESS_DIR}/logs" "${ASSESS_DIR}/data/by_cell_type"

# shellcheck disable=SC1091
source "${PIPELINE_ROOT}/scripts/env/activate_R46_phoenix.sh"

if [[ ! -x "${QUARTO_BIN}" ]]; then
  echo "ERROR: quarto not found at ${QUARTO_BIN}" >&2
  exit 1
fi

export QUARTO_R="$(command -v R)"
export PATH="$(dirname "${QUARTO_BIN}"):${PATH}"

TASK_ID="${SLURM_ARRAY_TASK_ID:?SLURM_ARRAY_TASK_ID not set}"
MANIFEST="${ASSESS_DIR}/data/selected_cell_types.csv"
if [[ ! -f "${MANIFEST}" ]]; then
  echo "ERROR: missing manifest ${MANIFEST}" >&2
  exit 1
fi

CELL_TYPE="$(awk -F',' -v tid="${TASK_ID}" 'NR>1 && $1==tid {print $2; exit}' "${MANIFEST}")"
STORAGE_CT="$(awk -F',' -v tid="${TASK_ID}" 'NR>1 && $1==tid {print $3; exit}' "${MANIFEST}")"
if [[ -z "${CELL_TYPE}" || -z "${STORAGE_CT}" ]]; then
  echo "ERROR: no manifest row for task_index=${TASK_ID}" >&2
  exit 1
fi

TASK_OUT="${ASSESS_DIR}/data/by_cell_type/${STORAGE_CT}"
mkdir -p "${TASK_OUT}/tmp" "${TASK_OUT}/quarto_out"
export TMPDIR="${TASK_OUT}/tmp"
export TMP="${TMPDIR}"
export TEMP="${TMPDIR}"

echo "=== Phase 2J compute task ${TASK_ID} ==="
echo "host=$(hostname) job=${SLURM_JOB_ID:-NA} array=${TASK_ID}"
echo "cell_type=${CELL_TYPE} storage=${STORAGE_CT}"
echo "pipeline_root=${PIPELINE_ROOT}"
echo "h5ad=${H5AD}"
echo "quarto=$(command -v quarto) QUARTO_R=${QUARTO_R}"
date -Is

# /usr/bin/time -v captures elapsed, CPU% and MaxRSS into the Slurm log.
# Render from ASSESS_DIR (not --output-dir as cwd) so post-knit Quarto steps
# can still resolve the .qmd. Compute writes result.rds before knit_exit();
# accept STATUS=ok even if Quarto's HTML wrap-up returns non-zero.
set +e
/usr/bin/time -v quarto render "${ASSESS_DIR}/phase_02j_preprocess_abundance_reference.qmd" \
  -P mode:compute \
  -P cell_type_index:"${TASK_ID}" \
  -P pipeline_root:"${PIPELINE_ROOT}" \
  -P h5ad:"${H5AD}" \
  -P assessment_dir:"${ASSESS_DIR}" \
  --output-dir "${TASK_OUT}/quarto_out" \
  -o "compute_task_${TASK_ID}.html"
quarto_rc=$?
set -e

STATUS_FILE="${TASK_OUT}/STATUS.txt"
if [[ -f "${STATUS_FILE}" ]] && grep -q '^status=ok$' "${STATUS_FILE}"; then
  echo "=== Task ${TASK_ID} finished OK (quarto_rc=${quarto_rc}) ==="
  date -Is
  cat "${STATUS_FILE}"
  exit 0
fi

echo "ERROR: compute did not write status=ok (quarto_rc=${quarto_rc})" >&2
if [[ -f "${STATUS_FILE}" ]]; then
  cat "${STATUS_FILE}" >&2
fi
exit 1
