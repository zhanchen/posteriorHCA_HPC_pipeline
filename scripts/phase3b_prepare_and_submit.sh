#!/usr/bin/env bash
# Prepare a Git remote for Phase 3B Phoenix multi-coordinator tests and submit jobs.
#
# Prefers GitHub SSH remote if reachable; otherwise creates a group-FS bare remote
# with identical FF-push semantics (documented as GitHub-blocked fallback).
#
# Usage:
#   bash scripts/phase3b_prepare_and_submit.sh
#   POSTERIOR_HCA_REGISTRY_URL=git@github.com:zhanchen/posteriorHCA_registry.git \
#     bash scripts/phase3b_prepare_and_submit.sh

set -euo pipefail
ROOT=/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS
cd "$ROOT"
source "$ROOT/scripts/env/activate_R46_phoenix.sh"
export R_MAKEVARS_USER=/dev/null

GH_URL="${POSTERIOR_HCA_REGISTRY_URL:-git@github.com:zhanchen/posteriorHCA_registry.git}"
FALLBACK_BARE="/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/registry_remotes/posteriorHCA_registry.git"
CLONE_ROOT="/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/registry_remotes/clones"
OUT_ROOT="$ROOT/.tmp/phase3b_dummy"
READY="$ROOT/.tmp/phase3b_ready.barrier"
N_COORD="${POSTERIOR_HCA_N_COORD:-3}"
DURATION="${POSTERIOR_HCA_DURATION_SEC:-40}"

mkdir -p "$ROOT/.tmp/logs" "$(dirname "$FALLBACK_BARE")" "$CLONE_ROOT" "$OUT_ROOT"
rm -f "$READY"

REMOTE_URL=""
if /usr/bin/git ls-remote "$GH_URL" HEAD >/dev/null 2>&1; then
  echo "Using GitHub registry: $GH_URL"
  REMOTE_URL="$GH_URL"
  # Reset test campaign tasks to pending via a temporary clone
  TMPCLONE="$CLONE_ROOT/reset_$$"
  rm -rf "$TMPCLONE"
  /usr/bin/git clone "$REMOTE_URL" "$TMPCLONE"
  Rscript --vanilla -e "
    source('functions/task_registry.R')
    init_registry_scaffold('$TMPCLONE', campaign='test',
      pipeline_commit=system2('/usr/bin/git', c('-C','$ROOT','rev-parse','--short','HEAD'), stdout=TRUE))
  "
  # Only refresh test campaign files; keep history
  cd "$TMPCLONE"
  /usr/bin/git config user.email "posteriorHCA-coordinator@local"
  /usr/bin/git config user.name "posteriorHCA coordinator"
  /usr/bin/git add campaigns/test
  /usr/bin/git commit -m "reset test campaign for phase3b phoenix run $(date -Iseconds)" || true
  /usr/bin/git push origin HEAD:main
  cd "$ROOT"
  rm -rf "$TMPCLONE"
  echo "github" > "$ROOT/.tmp/phase3b_remote_kind.txt"
else
  echo "WARNING: GitHub registry not reachable; using group-FS bare remote"
  echo "  attempted: $GH_URL"
  SEED="$CLONE_ROOT/seed_$$"
  rm -rf "$SEED"
  mkdir -p "$SEED"
  Rscript --vanilla -e "
    source('functions/task_registry.R')
    init_registry_scaffold('$SEED', campaign='test',
      pipeline_commit=system2('/usr/bin/git', c('-C','$ROOT','rev-parse','--short','HEAD'), stdout=TRUE))
  "
  cd "$SEED"
  /usr/bin/git init
  /usr/bin/git config user.email "posteriorHCA-coordinator@local"
  /usr/bin/git config user.name "posteriorHCA coordinator"
  /usr/bin/git add -A
  /usr/bin/git commit -m "phase3b phoenix fallback registry"
  /usr/bin/git branch -M main
  rm -rf "$FALLBACK_BARE"
  /usr/bin/git clone --bare "$SEED" "$FALLBACK_BARE"
  cd "$ROOT"
  rm -rf "$SEED"
  REMOTE_URL="$FALLBACK_BARE"
  echo "fallback_bare" > "$ROOT/.tmp/phase3b_remote_kind.txt"
fi

echo "$REMOTE_URL" > "$ROOT/.tmp/phase3b_remote_url.txt"
echo "Remote: $REMOTE_URL"

JOB_IDS=()
for i in $(seq 1 "$N_COORD"); do
  CLONE="$CLONE_ROOT/phoenix_coord_${i}_$(date +%Y%m%d%H%M%S)"
  rm -rf "$CLONE"
  export POSTERIOR_HCA_REGISTRY_URL="$REMOTE_URL"
  export POSTERIOR_HCA_REGISTRY_DIR="$CLONE"
  export POSTERIOR_HCA_SITE="phoenix_c${i}"
  export POSTERIOR_HCA_CAMPAIGN=test
  export POSTERIOR_HCA_READY_FILE="$READY"
  export POSTERIOR_HCA_DURATION_SEC="$DURATION"
  export POSTERIOR_HCA_OUTPUT_ROOT="$OUT_ROOT"
  # sbatch does not forward all exports unless --export=ALL (script has it)
  JID=$(sbatch --parsable \
    --export=ALL,POSTERIOR_HCA_REGISTRY_URL,POSTERIOR_HCA_REGISTRY_DIR,POSTERIOR_HCA_SITE,POSTERIOR_HCA_CAMPAIGN,POSTERIOR_HCA_READY_FILE,POSTERIOR_HCA_DURATION_SEC,POSTERIOR_HCA_OUTPUT_ROOT \
    "$ROOT/scripts/phase3b_coordinator.slurm")
  echo "Submitted coordinator $i job $JID clone=$CLONE"
  JOB_IDS+=("$JID")
done

printf '%s\n' "${JOB_IDS[@]}" > "$ROOT/.tmp/phase3b_coord_jobids.txt"
echo "Waiting for all coordinators to be PENDING/RUNNING..."
sleep 15
# Synchronise readiness so claim races are genuine
touch "$READY"
echo "Ready barrier touched: $READY"
echo "Monitor: squeue -j $(IFS=,; echo "${JOB_IDS[*]}")"
