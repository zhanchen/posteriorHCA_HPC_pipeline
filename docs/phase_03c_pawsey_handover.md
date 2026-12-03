# Phase 3C handover — Pawsey agent (dummy registry participation)

**Phoenix completed Phase 3A–3B. Pawsey and Gadi are NOT validated.**  
This document lets a separate Pawsey agent join the **same GitHub test campaign** (`campaigns/test`) without live chat with the Phoenix agent.

## 0. Preconditions

- Pipeline clone of `zhanchen/posteriorHCA_HPC_pipeline` (read via SSH).
- Private registry `zhanchen/posteriorHCA_registry` (read/write via SSH).
- Dedicated R **4.6.2** environment matching `docs/environment/package_versions.csv`.
- Site paths filled in `config/pawsey.yml` and `scripts/env/activate_R46_pawsey.sh` (create when verified — do not invent).

## 1. Environment setup and activation

```bash
# UNVERIFIED on Pawsey — replace with site-provisioned R 4.6.2 + isolated libs
# Preserve any legacy modules/envs; do not overwrite them.

source scripts/env/activate_R46_pawsey.sh   # once written with real paths
export R_MAKEVARS_USER=/dev/null
Rscript --vanilla -e 'stopifnot(getRversion() >= \"4.6.0\"); stopifnot(packageVersion(\"brmDE\") == \"0.1.3\")'
```

Pins: `docs/environment/requirements.md`.

## 2. GitHub authentication

```bash
ssh -o BatchMode=yes -o ConnectTimeout=15 -T git@github.com
/usr/bin/git ls-remote git@github.com:zhanchen/posteriorHCA_HPC_pipeline.git HEAD
/usr/bin/git ls-remote git@github.com:zhanchen/posteriorHCA_registry.git HEAD
```

Never store PATs in YAML, commits, reports, or Slurm logs.  
Do not export registry credentials into gene-level crew workers.

## 3. Environment verification

```bash
Rscript --vanilla scripts/check_environment.R --config config/pawsey.yml
# Expect FAIL until site paths/modules are real; fix FAILs before distributed runs.
```

On a **compute** coordinator node:

```bash
export POSTERIOR_HCA_REGISTRY_URL=git@github.com:zhanchen/posteriorHCA_registry.git
Rscript --vanilla scripts/check_environment.R --config config/pawsey.yml \
  --registry-url "$POSTERIOR_HCA_REGISTRY_URL" \
  --registry-write-test
```

## 4. Registry access verification

Write probe must create a real commit on `campaigns/test/env_write_probes.txt` and push FF.

## 5. Dummy coordinator submission

Use a **unique** registry clone per job and site label `pawsey` (or `pawsey_c1`, …):

```bash
CLONE=$MYSCRATCH/posteriorHCA_registry_clone_$SLURM_JOB_ID   # use real scratch/project path
OUTPUT=$MYSCRATCH/phase3b_dummy_pawsey

# Site Slurm script: 1 CPU, ~2 GB, 30–60 min — fill account/partition only with verified values
sbatch --export=ALL,POSTERIOR_HCA_REGISTRY_URL,POSTERIOR_HCA_REGISTRY_DIR,POSTERIOR_HCA_SITE,POSTERIOR_HCA_CAMPAIGN,POSTERIOR_HCA_DURATION_SEC,POSTERIOR_HCA_OUTPUT_ROOT \
  scripts/phase3b_coordinator_pawsey.slurm   # create from phoenix template with verified #SBATCH lines
```

```bash
export POSTERIOR_HCA_REGISTRY_URL=git@github.com:zhanchen/posteriorHCA_registry.git
export POSTERIOR_HCA_REGISTRY_DIR="$CLONE"
export POSTERIOR_HCA_SITE=pawsey
export POSTERIOR_HCA_CAMPAIGN=test
export POSTERIOR_HCA_DURATION_SEC=40
export POSTERIOR_HCA_OUTPUT_ROOT="$OUTPUT"

Rscript --vanilla distributed_run.R \
  --registry-url "$POSTERIOR_HCA_REGISTRY_URL" \
  --registry-dir "$POSTERIOR_HCA_REGISTRY_DIR" \
  --campaign test --site pawsey --mode dummy \
  --output-root "$OUTPUT" --duration-sec 40
```

No brms fitting; do not read the full HCA dataset.

## 6. Cross-HPC readiness synchronisation (no live chat)

Use the registry itself as the coordination channel:

1. Phoenix agent (or human) resets `campaigns/test/tasks.csv` to ten `pending` dummy_* rows and pushes.
2. Pawsey agent opens a readiness PR-less marker file in-repo:
   - Append one line to `campaigns/test/ready_sites.txt`: `pawsey $(date -Is) ready`
   - Commit + FF push.
3. Coordinators may wait until `ready_sites.txt` contains both `phoenix` and `pawsey` **or** start at an agreed UTC time written in that file’s header by the first agent.
4. Each site uses distinct `--site` values and distinct clone directories.

If the test campaign is mid-run, **do not** reset tasks without verifying no `running` jobs remain (`squeue` / `qstat` on each site).

## 7. Interruption and recovery

1. Cancel the Pawsey coordinator only after noting `cell_type` + `claim_id` from logs.
2. Confirm the Slurm/PBS job and child R processes are **terminated**.
3. Authorised release (never time-based):

```bash
Rscript --vanilla distributed_run.R \
  --registry-url "$POSTERIOR_HCA_REGISTRY_URL" \
  --registry-dir "$CLONE" \
  --campaign test --site pawsey \
  --authorise-recovery \
  --recover-cell-type dummy_XX \
  --recover-claim-id <uuid>
```

4. Resubmit coordinator to reclaim pending work.
5. Verify GitHub history: no duplicate `done` executions for the same cell without a failed/recovered cycle; claim_ids must change after recovery.

## 8. Evidence to collect

- `check_environment` CSV (PASS/FAIL/WARNING).
- Coordinator stdout/err and `coordinator_logs/`.
- Final `campaigns/test/tasks.csv` + `git log --oneline -20`.
- Dummy outputs under the site output root (completion JSON, genes, adjust matrix).
- Note explicitly: **Pawsey not previously validated**; record any module/path blockers.

## 9. Out of scope

- Production campaigns, scientific `batch_run` mode, Phase 3D completion validation against real models.
- Force-push / rebase of the registry.
- Auto-reassign of `running` tasks by walltime alone.
