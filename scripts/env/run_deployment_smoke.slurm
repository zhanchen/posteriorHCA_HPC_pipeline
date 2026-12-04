#!/bin/bash
#SBATCH -A saigencir003
#SBATCH -p icelake
#SBATCH -N 1
#SBATCH -n 1
#SBATCH -c 2
#SBATCH --mem=16G
#SBATCH -t 01:00:00
#SBATCH -J phase3b2_smoke
#SBATCH --export=ALL
#SBATCH -o /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase3b2_smoke_%j.out
#SBATCH -e /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/.tmp/logs/phase3b2_smoke_%j.err
#
# Orchestrated by check_environment.R --full (compute node).
# Writes deployment smoke evidence JSON. Does NOT contact GitHub.

set -euo pipefail
ROOT="${POSTERIOR_HCA_PIPELINE_ROOT:-/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS}"
cd "$ROOT"
mkdir -p .tmp/logs
# shellcheck disable=SC1091
source "$ROOT/scripts/env/activate_R46_phoenix.sh"
export R_MAKEVARS_USER=/dev/null
export R_PROFILE_USER=/dev/null

EVIDENCE="${POSTERIOR_HCA_SMOKE_EVIDENCE:-$ROOT/.tmp/deployment_smoke_evidence.json}"
PROBE_RDS="${POSTERIOR_HCA_SMOKE_PROBE_RDS:-$ROOT/.tmp/deployment_smoke_worker_probe.rds}"
INPUT_JSON="${POSTERIOR_HCA_INPUT_SMOKE_JSON:-$ROOT/.tmp/deployment_input_smoke.json}"
H5AD="${POSTERIOR_HCA_INPUT_H5AD:-}"
MANIFEST="${POSTERIOR_HCA_INPUT_MANIFEST:-$ROOT/config/input_dataset.yml}"
CACHE="${POSTERIOR_HCA_CHECKSUM_CACHE:-$ROOT/.tmp/input_checksum_cache.json}"
export POSTERIOR_HCA_SMOKE_PROBE_RDS="$PROBE_RDS"
export POSTERIOR_HCA_INPUT_SMOKE_JSON="$INPUT_JSON"

echo "HOST=$(hostname) JOB=${SLURM_JOB_ID:-NA}"
echo "DATE=$(date -Is)"
MASTER_R="$(which Rscript)"
MASTER_LIBS="$(Rscript --vanilla -e 'cat(paste(.libPaths(), collapse="|"))')"
MASTER_ENV="${POSTERIOR_HCA_ENV_NAME:-${CONDA_DEFAULT_ENV:-}}"
MASTER_CMDSTAN="${CMDSTAN:-}"
MASTER_BRMDE="$(Rscript --vanilla -e 'cat(as.character(packageVersion("brmDE")))')"
MASTER_ACCOUNT="${SLURM_JOB_ACCOUNT:-${POSTERIOR_HCA_SLURM_ACCOUNT:-}}"
MASTER_PARTITION="${SLURM_JOB_PARTITION:-${POSTERIOR_HCA_SLURM_PARTITION:-}}"

# 1) Input identity + H5AD structure (MD5 on compute, not login)
Rscript --vanilla "$ROOT/scripts/env/smoke_input_dataset.R" \
  --h5ad "$H5AD" \
  --manifest "$MANIFEST" \
  --checksum-cache "$CACHE" \
  --out "$INPUT_JSON"

# 2) CmdStan compile + minimal sample
Rscript --vanilla "$ROOT/scripts/env/smoke_cmdstan.R"

# 3) Crew Slurm worker probe (shared FS + env consistency)
Rscript --vanilla "$ROOT/scripts/env/smoke_crew_slurm.R"

Rscript --vanilla -e "
\`%||%\` <- function(a, b) if (!is.null(a) && length(a)) a else b
suppressPackageStartupMessages(library(jsonlite))
probe <- if (file.exists('${PROBE_RDS}')) readRDS('${PROBE_RDS}') else NULL
input <- if (file.exists('${INPUT_JSON}')) jsonlite::fromJSON('${INPUT_JSON}', simplifyVector = FALSE) else NULL
master <- list(
  hostname = Sys.info()[['nodename']],
  Rscript = '${MASTER_R}',
  libPaths = strsplit('${MASTER_LIBS}', '|', fixed = TRUE)[[1]],
  env_name = '${MASTER_ENV}',
  CMDSTAN = '${MASTER_CMDSTAN}',
  brmDE = '${MASTER_BRMDE}',
  slurm_job_id = Sys.getenv('SLURM_JOB_ID', unset = NA_character_),
  account = '${MASTER_ACCOUNT}',
  partition = '${MASTER_PARTITION}'
)
legacy <- grepl('R_env|local/RLibs|/users/.*/R/', unlist(master\$libPaths), ignore.case = TRUE)
env_ok <- identical(master\$env_name, 'R46_brmDE')
worker_env <- if (!is.null(probe)) {
  as.character(probe\$POSTERIOR_HCA_ENV_NAME %||% probe\$CONDA_DEFAULT_ENV %||% '')
} else ''
worker_ok <- !is.null(probe) &&
  isTRUE(probe\$pipeline_root_exists) &&
  identical(as.character(probe\$brmDE), '0.1.3') &&
  identical(worker_env, 'R46_brmDE')
input_ok <- !is.null(input) && identical(toupper(as.character(input\$status %||% '')), 'PASS')
status <- if (env_ok && !any(legacy) && isTRUE(worker_ok) && isTRUE(input_ok)) 'PASS' else 'FAIL'
ev <- list(
  schema_version = 2L,
  status = status,
  timestamp = format(Sys.time(), '%Y-%m-%dT%H:%M:%S%z'),
  smoke_input = if (isTRUE(input_ok)) 'SMOKE_INPUT_OK' else 'SMOKE_INPUT_FAIL',
  smoke_cmdstan = 'SMOKE_CMDSTAN_OK',
  smoke_crew = if (isTRUE(worker_ok)) 'SMOKE_CREW_SLURM_OK' else 'SMOKE_CREW_FAIL',
  master = master,
  worker = probe,
  input = input,
  problems = c(
    if (!env_ok) 'master env identity mismatch',
    if (any(legacy)) 'legacy library paths on master',
    if (!isTRUE(worker_ok)) 'worker probe failed / env mismatch',
    if (!isTRUE(input_ok)) 'input smoke failed'
  )
)
dir.create(dirname('${EVIDENCE}'), recursive = TRUE, showWarnings = FALSE)
jsonlite::write_json(ev, '${EVIDENCE}', auto_unbox = TRUE, pretty = TRUE, null = 'null')
cat('Wrote ${EVIDENCE} status=', status, '\n', sep = '')
if (!identical(status, 'PASS')) quit(save = 'no', status = 1)
"
echo "PHASE3B2_SMOKE_DONE $(date -Is)"
