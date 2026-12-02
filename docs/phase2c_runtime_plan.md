# Phase 2C — bounded Phoenix runtime plan (do not execute in Phase 2B)

All commands assume the isolated R≥4.6 env and a compute/workflow-capable node.

```bash
source /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/scripts/env/activate_R46_phoenix.sh
cd /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS
export POSTERIOR_HCA_PIPELINE_ROOT="$PWD"
```

| Step | Command / action | Expected |
|------|------------------|----------|
| 1 | Confirm v2 H5AD exists + size/checksum (compute node) | File present; metadata OK |
| 2 | `Rscript -e 'R.version.string; packageVersion("brmDE"); cmdstanr::cmdstan_version()'` | R≥4.6; brmDE 0.1.3; CmdStan 2.39 |
| 3 | Minimal CmdStan smoke (tiny model; **Phase 2C only**) | Compiles and samples |
| 4 | `Rscript batch_run.R --config config/phoenix_pilot.yml --cell-type plasma --preflight` | `_targets.R` written; graph OK |
| 5 | Preprocess only via targets (if split later) / inspect design diagnostics | Rank/coverage report |
| 6–8 | Single-gene then 5-gene pilot: `Rscript batch_run.R --config config/phoenix_pilot.yml --cell-type plasma` | Pilot store under `NEW_CELL_TYPE_V2A_PILOT`; gene_status rows |
| 9 | Validate hypotheses + adjust outputs | schema_version `phase2b_v1` |
| 10 | Resource profiling notes (wall time, CPU-h/gene, ESS/s, peak mem) | Written to pilot report |
| 11 | Interrupt + restart with `cue=never` | Resumes without overwrite of completed genes |
| 12 | Load pilot `brmsfit` in local posteriorHCA | Compatibility notes |

**Hard limits:** `phoenix_pilot.yml` uses `gene_limit: 5`, ≤4 workers, separate output root. Do not point production `NEW_CELL_TYPE_V2A` at pilot runs.
