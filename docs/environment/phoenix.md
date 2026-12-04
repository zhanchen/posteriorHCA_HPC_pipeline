# Phoenix deployment (Phase 3A reference)

## Environment status (validated 2026-12-04)

| Item | Value | Status |
|------|-------|--------|
| Production `use_R_env` | R **4.5.3**, brmDE **0.1.0** | Insufficient for brmDE 0.1.3; **do not modify** |
| Dedicated env | conda `R46_brmDE` @ `~/miniconda3/envs/R46_brmDE` | **Working** |
| R version | **4.6.2** | Verified |
| Isolated libs | `/hpcfs/groups/.../chen/HPC_posterior/RLibs_R46_brmDE` | Verified |
| brmDE | **0.1.3** @ `492fc89…` | SHA stamped in `brmDE_SOURCE_SHA.txt` |
| brms / cmdstanr / CmdStan | **2.24.0** / **0.9.0** / **2.40.0** | Verified |
| Account | `saigencir003` | Use `-p icelake` for CPU pilots / Phase 3B coordinators |
| GLIBC | 2.28 | `libnsl` (conda) required to link `nanonext` |
| GitHub SSH (login) | user key → `zhanchen` | Pipeline read + registry R/W OK |
| GitHub from compute | **BLOCKED** | icelake nodes timeout to `github.com:22` and `ssh.github.com:443` — use group-FS bare remote for compute coordinators |
| Conda git | `R46_brmDE` (`POSTERIOR_HCA_GIT`) | `/usr/bin/git` missing on some CPU nodes |

Policy: do **not** `module load R`; do **not** write into production `R_env` libraries.

## Working activation

```bash
source /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/scripts/env/activate_R46_phoenix.sh
# or from repo checkout:
source scripts/env/activate_R46_phoenix.sh

Rscript --vanilla -e 'R.version.string; packageVersion("brmDE"); packageVersion("brms"); cmdstanr::cmdstan_version()'
```

## Idempotent setup / repair

```bash
bash scripts/env/setup_R46_phoenix.sh
# Skips conda create and package installs when pins already match.
```

Pin inventory: `docs/environment/package_versions.csv`. Requirements: `docs/environment/requirements.md`.

## GitHub authentication (control plane)

Shared registry settings: `config/registry.yml`  
Site-local clone/state/output paths: `config/phoenix.yml` → `registry:`

See `scripts/env/github_auth.md`. Control-plane coordinators use SSH remotes from a **login/workflow node**; never put tokens in YAML/logs. Compute jobs must not access GitHub.

```bash
ssh -o BatchMode=yes -T git@github.com
bash scripts/env/bootstrap_registry_repo.sh   # once, if the private repo needs re-bootstrap
```

## Environment verification

```bash
source scripts/env/activate_R46_phoenix.sh
# Lightweight (login OK)
Rscript --vanilla scripts/check_environment.R --config config/phoenix.yml

# Full deployment gate (control plane — GitHub write + scheduler smoke;
# MD5 uses checksum cache produced on a compute/data-transfer node)
Rscript --vanilla scripts/check_environment.R --config config/phoenix.yml --full

# Compute node (offline — GitHub unreachable is PASS)
Rscript --vanilla scripts/check_environment.R --config config/phoenix.yml --role compute
```

Critical `FAIL` or mandatory `NOT_TESTED` in `--full` → non-zero exit.
`distributed_run.R` requires a matching PASS verification JSON (see `verification.result_path` in `config/phoenix.yml`).

See also `docs/deployment.md`.

## Paths

| Role | Path |
|------|------|
| Pipeline | `/hpcfs/groups/.../chen/HPC_posterior/TAR_SCRIPTS` |
| Input H5AD v2 | `/hpcfs/groups/.../chen/HPC_posterior/HCA_2024_2025/hca2024_2025_pseudobulk_se_v2.h5ad` |
| Production campaign | `.../NEW_CELL_TYPE_V2A` |
| Pilot 2I store | `.../NEW_CELL_TYPE_V2A_PILOT_2I` (**do not overwrite**) |
| Isolated R libs | `.../RLibs_R46_brmDE` |
| CmdStan | `.../cmdstan-2.40.0` (2.39.0 retained) |
| TMPDIR | `.../tmp_r46` |
| Registry clones (Phase 3B) | `.../registry_remotes/` |

## Master vs workers (scientific `batch_run`)

- Submit scientific `batch_run.R` masters on a **compute node**, not login `p2-log-*`.
- Crew Slurm `script_lines` come from site YAML; workers source `activate_R46_phoenix.sh`.
- Do **not** propagate registry credentials to gene-level crew workers.
- Crew host resolution: `functions/crew_listen_host.R` (override `POSTERIOR_HCA_CREW_HOST`).

## Phase 3B.1 control / compute separation

```bash
# On login/workflow node with GitHub egress (after check_environment --full PASS):
bash scripts/phase3b_prepare_and_submit.sh
# Control plane: distributed_run.R claims on GitHub, sbatch offline dummy jobs
# Compute: scripts/phase3b_dummy_compute.slurm (1 CPU, 2 GB; no GitHub)
```

Local claim/job state: `registry_remotes/coordinator_state/` (survives coordinator restart).
Do **not** run `distributed_run.R` as a Slurm compute job for registry coordination.
