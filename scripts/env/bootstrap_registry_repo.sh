#!/usr/bin/env bash
# Bootstrap posteriorHCA_registry (private) and push the test campaign scaffold.
#
# Preferred remote: git@github.com:zhanchen/posteriorHCA_registry.git
# Requires: SSH auth to GitHub (BatchMode) and permission to create the repo
# via `gh` OR a pre-created empty private repository.
#
# Never prints tokens. Does not store credentials in the pipeline repo.

set -euo pipefail

OWNER="${POSTERIOR_HCA_REGISTRY_OWNER:-zhanchen}"
REPO_NAME="${POSTERIOR_HCA_REGISTRY_NAME:-posteriorHCA_registry}"
SSH_URL="${POSTERIOR_HCA_REGISTRY_URL:-git@github.com:${OWNER}/${REPO_NAME}.git}"
WORK="${POSTERIOR_HCA_REGISTRY_BOOTSTRAP_DIR:-/tmp/${REPO_NAME}_bootstrap_$$}"
PIPELINE_ROOT="${POSTERIOR_HCA_PIPELINE_ROOT:-/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS}"
PIPELINE_COMMIT="$(/usr/bin/git -C "${PIPELINE_ROOT}" rev-parse --short HEAD 2>/dev/null || echo PLACEHOLDER)"

echo "SSH probe (no secrets):"
ssh -o BatchMode=yes -o ConnectTimeout=15 -T git@github.com 2>&1 | head -3 || true

if /usr/bin/git ls-remote "${SSH_URL}" HEAD >/dev/null 2>&1; then
  echo "Remote already exists: ${SSH_URL}"
else
  echo "Remote missing. Attempting gh repo create (needs valid gh auth)..."
  if gh auth status -h github.com >/dev/null 2>&1; then
    gh repo create "${OWNER}/${REPO_NAME}" --private --description "posteriorHCA distributed task registry (metadata only)" || {
      echo "ERROR: gh repo create failed. Create the empty private repo manually, then re-run." >&2
      exit 2
    }
  else
    echo "ERROR: gh API auth unavailable (token invalid / not logged in)." >&2
    echo "Create private repo ${OWNER}/${REPO_NAME} on GitHub, then re-run this script to push scaffold." >&2
    exit 2
  fi
fi

rm -rf "${WORK}"
mkdir -p "${WORK}"
# Use R helper for scaffold when R46 available; else pure shell
if command -v Rscript >/dev/null 2>&1; then
  Rscript --vanilla -e "
    source('${PIPELINE_ROOT}/functions/task_registry.R')
    init_registry_scaffold(
      '${WORK}',
      campaign = 'test',
      pipeline_commit = '${PIPELINE_COMMIT}'
    )
  "
else
  mkdir -p "${WORK}/campaigns/test"
  printf '%s\n' '# posteriorHCA_registry' '' 'Coordination metadata only.' > "${WORK}/README.md"
  cat > "${WORK}/campaigns/test/campaign.yml" <<EOF
campaign_id: test
description: Isolated Phase 3B concurrency test campaign (dummy tasks only)
pipeline_commit: "${PIPELINE_COMMIT}"
dataset_version: "dummy-none"
scientific_config: "dummy"
status: inactive
created_at: "$(date -I)"
notes: Do not use for production.
EOF
  cat > "${WORK}/campaigns/test/tasks.csv" <<'EOF'
"cell_type","status","site","job_id","claim_id","attempt","updated_at","message"
"dummy_01","pending","","","" ,0,"",""
"dummy_02","pending","","","" ,0,"",""
"dummy_03","pending","","","" ,0,"",""
"dummy_04","pending","","","" ,0,"",""
"dummy_05","pending","","","" ,0,"",""
"dummy_06","pending","","","" ,0,"",""
"dummy_07","pending","","","" ,0,"",""
"dummy_08","pending","","","" ,0,"",""
"dummy_09","pending","","","" ,0,"",""
"dummy_10","pending","","","" ,0,"",""
EOF
fi

cd "${WORK}"
/usr/bin/git init
/usr/bin/git config user.email "posteriorHCA-coordinator@local"
/usr/bin/git config user.name "posteriorHCA coordinator"
/usr/bin/git add -A
/usr/bin/git commit -m "Initial registry: test campaign scaffold"
/usr/bin/git branch -M main
/usr/bin/git remote add origin "${SSH_URL}"
/usr/bin/git push -u origin main
echo "Bootstrap complete: ${SSH_URL}"
