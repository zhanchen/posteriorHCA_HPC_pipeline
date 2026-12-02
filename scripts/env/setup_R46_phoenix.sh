#!/usr/bin/env bash
# Create an isolated conda env with R>=4.6 for brmDE 0.1.3 on Phoenix.
# Does not modify use_R_env / R_env production libraries.
#
# This script may require network on a build-capable node.
# It does NOT compile Stan models or submit Slurm jobs.

set -euo pipefail

ENV_NAME="${POSTERIOR_HCA_R46_ENV:-R46_brmDE}"
CONDA_ROOT="${POSTERIOR_HCA_CONDA_ROOT:-${HOME}/miniconda3}"
ENV_PREFIX="${POSTERIOR_HCA_R46_PREFIX:-${CONDA_ROOT}/envs/${ENV_NAME}}"
R46_LIBS="${POSTERIOR_HCA_R46_LIBS:-/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/RLibs_R46_brmDE}"
PIPELINE_ROOT="${POSTERIOR_HCA_PIPELINE_ROOT:-/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS}"
BRMDE_SRC="${POSTERIOR_HCA_BRMDE_SRC:-/home/a1237163/lab/chen/brmDE}"
BRMDE_COMMIT="492fc89c7c13f15e6cd02ac54a3377d0eded327b"

# shellcheck disable=SC1091
source "${CONDA_ROOT}/etc/profile.d/conda.sh"

if [[ -d "${ENV_PREFIX}" ]]; then
  echo "Env already exists: ${ENV_PREFIX}"
else
  echo "Creating conda env ${ENV_NAME} with R>=4.6 (no r-essentials — conflicts with 4.6) ..."
  conda create -y -p "${ENV_PREFIX}" \
    -c conda-forge \
    "r-base=4.6.2" \
    compilers \
    pkg-config \
    cmake \
    make \
    hdf5 \
    libxml2 \
    openssl \
    zlib \
    libcurl \
    libiconv
fi

conda activate "${ENV_PREFIX}"
# Phoenix GLIBC 2.28: nanonext links -lnsl
conda install -y -p "${ENV_PREFIX}" -c conda-forge libnsl harfbuzz fribidi freetype || true
mkdir -p "${R46_LIBS}"
export R_LIBS_USER="${R46_LIBS}"
export LIBRARY_PATH="${ENV_PREFIX}/lib${LIBRARY_PATH:+:${LIBRARY_PATH}}"
export LD_LIBRARY_PATH="${ENV_PREFIX}/lib${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"
export PKG_CONFIG_PATH="${ENV_PREFIX}/lib/pkgconfig${PKG_CONFIG_PATH:+:${PKG_CONFIG_PATH}}"


# Verify R version
Rscript -e 'v <- getRversion(); cat(as.character(v), "\n"); if (v < "4.6.0") quit(status=2)'

# Install core packages into isolated library
Rscript -e 'install.packages(c("pak","remotes","yaml","cli","glue"), repos="https://cloud.r-project.org")'

# Pin brmDE from local checkout at required commit if present
if [[ -d "${BRMDE_SRC}/.git" ]]; then
  cur=$(git -C "${BRMDE_SRC}" rev-parse HEAD)
  echo "brmDE checkout HEAD=${cur} (expected ${BRMDE_COMMIT})"
fi

Rscript -e "
  Sys.setenv(R_LIBS_USER='${R46_LIBS}')
  .libPaths(c('${R46_LIBS}', .libPaths()))
  if (!requireNamespace('pak', quietly=TRUE)) install.packages('pak', repos='https://cloud.r-project.org')
  # Avoid tidyverse metapackage (textshaping/harfbuzz). Install crew stack + Bioc separately.
  pak::pak(c(
    'stan-dev/cmdstanr',
    'stemangiola/tidytargets',
    'stemangiola/tidybulk@979b92dd68',
    'stemangiola/tidySummarizedExperiment',
    'nanonext', 'crew', 'crew.cluster',
    'dplyr', 'tidyr', 'readr', 'purrr', 'stringr', 'forcats', 'tibble', 'ggplot2', 'cli', 'glue', 'yaml',
    'local::${BRMDE_SRC}'
  ))
  BiocManager <- if (requireNamespace('BiocManager', quietly=TRUE)) BiocManager else { install.packages('BiocManager', repos='https://cloud.r-project.org'); BiocManager }
  BiocManager::install(c('SummarizedExperiment','HDF5Array','DelayedArray','SingleCellExperiment','zellkonverter','edgeR','limma','BiocParallel','rhdf5'), ask=FALSE, update=FALSE)
  # Verify brmDE pin
  sha <- system('git -C \"${BRMDE_SRC}\" rev-parse HEAD', intern=TRUE)
  stopifnot(identical(sha, '${BRMDE_COMMIT}'))
"

echo "Setup finished. Activate with:"
echo "  source ${PIPELINE_ROOT}/scripts/env/activate_R46_phoenix.sh"
echo "Record versions into docs/environment/package_versions.csv after validation."
