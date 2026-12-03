#!/usr/bin/env bash
# Create / repair the isolated conda env with R 4.6.2 for brmDE 0.1.3 on Phoenix.
# Does not modify use_R_env / R_env production libraries.
#
# Idempotent: skips conda create and package installs when validated pins already match.
# May require network on a build-capable node. Does NOT compile Stan models or submit jobs.

set -euo pipefail

ENV_NAME="${POSTERIOR_HCA_R46_ENV:-R46_brmDE}"
CONDA_ROOT="${POSTERIOR_HCA_CONDA_ROOT:-${HOME}/miniconda3}"
ENV_PREFIX="${POSTERIOR_HCA_R46_PREFIX:-${CONDA_ROOT}/envs/${ENV_NAME}}"
R46_LIBS="${POSTERIOR_HCA_R46_LIBS:-/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/RLibs_R46_brmDE}"
PIPELINE_ROOT="${POSTERIOR_HCA_PIPELINE_ROOT:-/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS}"
BRMDE_SRC="${POSTERIOR_HCA_BRMDE_SRC:-/home/a1237163/lab/chen/brmDE}"
BRMDE_COMMIT="492fc89c7c13f15e6cd02ac54a3377d0eded327b"
CMDSTAN_DEFAULT="/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/cmdstan-2.40.0"
FORCE_REINSTALL="${POSTERIOR_HCA_FORCE_REINSTALL:-0}"

# shellcheck disable=SC1091
source "${CONDA_ROOT}/etc/profile.d/conda.sh"

if [[ -d "${ENV_PREFIX}" ]]; then
  echo "Env already exists: ${ENV_PREFIX}"
else
  echo "Creating conda env ${ENV_NAME} with R 4.6.2 (no r-essentials — conflicts with 4.6) ..."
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
export CMDSTAN="${CMDSTAN:-${CMDSTAN_DEFAULT}}"

Rscript -e 'v <- getRversion(); cat(as.character(v), "\n"); if (v < "4.6.0") quit(status=2)'

pins_ok="$(Rscript --vanilla -e "
  Sys.setenv(R_LIBS_USER='${R46_LIBS}', CMDSTAN='${CMDSTAN}')
  .libPaths(c('${R46_LIBS}', .libPaths()))
  ok <- TRUE
  check <- function(pkg, ver) {
    if (!requireNamespace(pkg, quietly=TRUE)) return(FALSE)
    identical(as.character(packageVersion(pkg)), ver)
  }
  ok <- ok && check('brms','2.24.0')
  ok <- ok && check('cmdstanr','0.9.0')
  ok <- ok && check('brmDE','0.1.3')
  ok <- ok && check('targets','1.12.1')
  ok <- ok && check('crew','1.3.3')
  sha_file <- file.path('${R46_LIBS}', 'brmDE_SOURCE_SHA.txt')
  if (!file.exists(sha_file)) ok <- FALSE else {
    sha <- readLines(sha_file, warn=FALSE)[1]
    if (!startsWith(sha, '492fc89')) ok <- FALSE
  }
  cs <- tryCatch(as.character(cmdstanr::cmdstan_version()), error=function(e) NA_character_)
  if (!identical(cs, '2.40.0')) ok <- FALSE
  cat(if (isTRUE(ok)) 'yes' else 'no')
")"

if [[ "${pins_ok}" == "yes" && "${FORCE_REINSTALL}" != "1" ]]; then
  echo "Validated pins already present — skipping package installs (set POSTERIOR_HCA_FORCE_REINSTALL=1 to force)."
  echo "Activate with: source ${PIPELINE_ROOT}/scripts/env/activate_R46_phoenix.sh"
  exit 0
fi

echo "Installing / repairing packages into ${R46_LIBS} (update=FALSE) ..."
Rscript -e 'install.packages(c("pak","remotes","yaml","cli","glue"), repos="https://cloud.r-project.org")'

if [[ -d "${BRMDE_SRC}/.git" ]]; then
  cur=$(/usr/bin/git -C "${BRMDE_SRC}" rev-parse HEAD)
  echo "brmDE checkout HEAD=${cur} (expected ${BRMDE_COMMIT})"
  if [[ "${cur}" != "${BRMDE_COMMIT}" ]]; then
    echo "WARNING: brmDE source HEAD differs from pin; checkout ${BRMDE_COMMIT} before install" >&2
  fi
fi

Rscript -e "
  Sys.setenv(R_LIBS_USER='${R46_LIBS}')
  .libPaths(c('${R46_LIBS}', .libPaths()))
  if (!requireNamespace('pak', quietly=TRUE)) install.packages('pak', repos='https://cloud.r-project.org')
  # Pin Git refs; avoid unintended upgrades of already-correct CRAN packages where possible.
  pak::pak(c(
    'stan-dev/cmdstanr@v0.9.0',
    'stemangiola/tidytargets',
    'stemangiola/tidybulk@979b92dd68',
    'stemangiola/tidySummarizedExperiment',
    'nanonext', 'crew', 'crew.cluster',
    'dplyr', 'tidyr', 'readr', 'purrr', 'stringr', 'forcats', 'tibble', 'ggplot2', 'cli', 'glue', 'yaml', 'brms',
    'local::${BRMDE_SRC}'
  ))
  if (!requireNamespace('BiocManager', quietly=TRUE)) install.packages('BiocManager', repos='https://cloud.r-project.org')
  BiocManager::install(
    c('SummarizedExperiment','HDF5Array','DelayedArray','SingleCellExperiment','zellkonverter','edgeR','limma','BiocParallel','rhdf5'),
    ask=FALSE, update=FALSE
  )
  sha <- system2('/usr/bin/git', c('-C', '${BRMDE_SRC}', 'rev-parse', 'HEAD'), stdout=TRUE)
  stopifnot(identical(sha, '${BRMDE_COMMIT}'))
  writeLines(sha, file.path('${R46_LIBS}', 'brmDE_SOURCE_SHA.txt'))
  stopifnot(identical(as.character(packageVersion('brmDE')), '0.1.3'))
  stopifnot(identical(as.character(packageVersion('brms')), '2.24.0'))
  stopifnot(identical(as.character(packageVersion('cmdstanr')), '0.9.0'))
"

echo "Setup finished. Activate with:"
echo "  source ${PIPELINE_ROOT}/scripts/env/activate_R46_phoenix.sh"
echo "Verify with:"
echo "  Rscript --vanilla ${PIPELINE_ROOT}/scripts/check_environment.R --config ${PIPELINE_ROOT}/config/phoenix.yml"
