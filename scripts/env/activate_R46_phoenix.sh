#!/usr/bin/env bash
# Activate the Phase 2B isolated R>=4.6 environment on Phoenix.
# Do NOT use module load R. Do NOT modify shared production libraries.
#
# Usage:
#   source .../scripts/env/activate_R46_phoenix.sh

set -euo pipefail

ENV_NAME="${POSTERIOR_HCA_R46_ENV:-R46_brmDE}"
CONDA_ROOT="${POSTERIOR_HCA_CONDA_ROOT:-${HOME}/miniconda3}"
ENV_PREFIX="${POSTERIOR_HCA_R46_PREFIX:-${CONDA_ROOT}/envs/${ENV_NAME}}"
PIPELINE_ROOT="${POSTERIOR_HCA_PIPELINE_ROOT:-/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS}"
R46_LIBS="${POSTERIOR_HCA_R46_LIBS:-/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/RLibs_R46_brmDE}"
# Default CmdStan for R46_brmDE. Rollback: …/cmdstan-2.39.0 (left installed).
CMDSTAN_DEFAULT="/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/cmdstan-2.40.0"
RENVIRON_CAMPAIGN="${PIPELINE_ROOT}/scripts/env/Renviron.R46_phoenix"

if [[ ! -d "${ENV_PREFIX}" ]]; then
  echo "ERROR: conda env not found at ${ENV_PREFIX}" >&2
  echo "Create it with: bash scripts/env/setup_R46_phoenix.sh" >&2
  return 1 2>/dev/null || exit 1
fi

# shellcheck disable=SC1091
source "${CONDA_ROOT}/etc/profile.d/conda.sh"
conda activate "${ENV_PREFIX}"

mkdir -p "${R46_LIBS}"

# Critical: ignore ~/.Renviron / production R_LIBS_USER by pointing R_ENVIRON_USER
# at the campaign Renviron. Use R --vanilla in install scripts.
# Clear inherited legacy library / CmdStan / compiler settings before applying R46.
unset R_LIBS_SITE R_LIBS_USER R_LIBS CMDSTAN
unset CFLAGS CXXFLAGS FCFLAGS FFLAGS LDFLAGS PKG_CONFIG_PATH
# Drop accidental legacy use_R_env OpenCL / lib overrides when re-entering this shell.
unset OCL_ICD_VENDORS

export R_ENVIRON_USER="${RENVIRON_CAMPAIGN}"
# Ignore ~/.Rprofile on workers/masters unless caller overrides.
export R_PROFILE_USER="${R_PROFILE_USER:-/dev/null}"
export R_LIBS_USER="${R46_LIBS}"
export R_LIBS="${R46_LIBS}"
# Always pin CmdStan to the R46 default unless POSTERIOR_HCA_CMDSTAN is set explicitly.
export CMDSTAN="${POSTERIOR_HCA_CMDSTAN:-${CMDSTAN_DEFAULT}}"
export POSTERIOR_HCA_PIPELINE_ROOT="${PIPELINE_ROOT}"
export POSTERIOR_HCA_ENV_NAME="${ENV_NAME}"
export POSTERIOR_HCA_ENV_PREFIX="${ENV_PREFIX}"
export DISEASE_GROUPS_FURTHER_CSV="${DISEASE_GROUPS_FURTHER_CSV:-${PIPELINE_ROOT}/config/resources/disease_data_grouped_further.csv}"

export PATH="${ENV_PREFIX}/bin:${PATH}"
# libnsl required to link/load nanonext on Phoenix GLIBC 2.28 hosts
export LIBRARY_PATH="${ENV_PREFIX}/lib${LIBRARY_PATH:+:${LIBRARY_PATH}}"
export LD_LIBRARY_PATH="${ENV_PREFIX}/lib${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"
TMPDIR_DEFAULT="/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/tmp_r46"
mkdir -p "${TMPDIR_DEFAULT}"
export TMPDIR="${POSTERIOR_HCA_TMPDIR:-${TMPDIR_DEFAULT}}"
export TMP="${TMP:-$TMPDIR}"
export TEMP="${TEMP:-$TMPDIR}"

if [[ -x "${ENV_PREFIX}/bin/x86_64-conda-linux-gnu-cc" ]]; then
  export CC="${ENV_PREFIX}/bin/x86_64-conda-linux-gnu-cc"
  export CXX="${ENV_PREFIX}/bin/x86_64-conda-linux-gnu-c++"
  export FC="${ENV_PREFIX}/bin/x86_64-conda-linux-gnu-gfortran"
fi

# Prefer conda git on compute nodes where /usr/bin/git is missing
if [[ -x "${ENV_PREFIX}/bin/git" ]]; then
  export POSTERIOR_HCA_GIT="${POSTERIOR_HCA_GIT:-${ENV_PREFIX}/bin/git}"
fi

echo "Activated ${ENV_PREFIX}"
echo "  R_ENVIRON_USER=${R_ENVIRON_USER}"
echo "  R_LIBS_USER=${R_LIBS_USER}"
echo "  CMDSTAN=${CMDSTAN}"
# Avoid `R --version | head` under `set -o pipefail` (SIGPIPE → non-zero → crew worker exit).
Rscript --vanilla -e 'cat(R.version.string, "\n", sep = "")'
Rscript --vanilla -e 'cat("R_LIBS_USER=", Sys.getenv("R_LIBS_USER"), "\n", sep=""); print(.libPaths())'
