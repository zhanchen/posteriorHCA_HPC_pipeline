# Phoenix deployment notes (Phase 2C)

## Environment status (2026-12-04)

| Item | Value | Status |
|------|-------|--------|
| Production `use_R_env` | R **4.5.3**, brmDE **0.1.0** | Insufficient for brmDE 0.1.3; **do not modify** |
| Dedicated env | conda `R46_brmDE` @ `~/miniconda3/envs/R46_brmDE` | **Working** |
| R version | **4.6.2** | Verified |
| Isolated libs | `/hpcfs/groups/.../chen/HPC_posterior/RLibs_R46_brmDE` | Verified |
| brmDE | **0.1.3** from `/home/a1237163/lab/chen/brmDE` @ `492fc89c7c13f15e6cd02ac54a3377d0eded327b` | SHA stamped in `RLibs_R46_brmDE/brmDE_SOURCE_SHA.txt` |
| CmdStan | **2.40.0** at group path (below); 2.39.0 retained for rollback | Compile + sample OK |
| Account | `saigencir003` | Use `-p icelake` for CPU pilots |
| GLIBC | 2.28 | `libnsl` (conda) required to link `nanonext` |

Policy: do **not** `module load R`; do **not** write into production `R_env` libraries.

## Working activation (verified)

```bash
source /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/scripts/env/activate_R46_phoenix.sh
# or from repo checkout:
source scripts/env/activate_R46_phoenix.sh

Rscript --vanilla -e 'R.version.string; packageVersion("brmDE"); packageVersion("crew"); cmdstanr::cmdstan_version()'
```

First-time / repair install (network; build-capable node):

```bash
# libnsl is required before nanonext compiles on Phoenix
conda install -y -p ~/miniconda3/envs/R46_brmDE -c conda-forge libnsl harfbuzz fribidi freetype
bash scripts/env/setup_R46_phoenix.sh
# If crew/nanonext still missing after setup:
Rscript --vanilla .tmp/phase2c_install_minimal.R
# Then with libnsl present:
Rscript --vanilla -e 'install.packages(c("nanonext","mirai","crew","crew.cluster"))'
```

## Paths

| Role | Path |
|------|------|
| Pipeline | `/hpcfs/groups/.../chen/HPC_posterior/TAR_SCRIPTS` |
| Input H5AD v2 | `/hpcfs/groups/.../chen/HPC_posterior/HCA_2024_2025/hca2024_2025_pseudobulk_se_v2.h5ad` |
| Production campaign | `.../NEW_CELL_TYPE_V2A` |
| Pilot 1-gene | `.../NEW_CELL_TYPE_V2A_PILOT_1GENE` |
| Pilot 5-gene | `.../NEW_CELL_TYPE_V2A_PILOT_5GENE` |
| Isolated R libs | `/hpcfs/groups/.../chen/HPC_posterior/RLibs_R46_brmDE` |
| CmdStan | `/hpcfs/groups/.../chen/HPC_posterior/cmdstan-2.40.0` (2.39.0 retained) |
| TMPDIR | `/hpcfs/groups/.../chen/HPC_posterior/tmp_r46` |

**Do not** keep CmdStan under `/hpcfs/users/a1237163/...` — user quota blocks PCH writes (`Disk quota exceeded`).

## Master vs workers

- Submit `batch_run.R` master on a **compute node** (`sbatch -p icelake -A saigencir003 ...`), not login `p2-log-*`.
- Crew Slurm `script_lines` are the complete site YAML block `slurm.script_lines` (all `#SBATCH` first, then `source activate_R46_phoenix.sh` and exports). Passed directly to `crew_options_slurm(script_lines=)`.
- Pilot YAML embeds `-p icelake` in `script_lines` so workers inherit the same CPU partition as the master.
- Verified worker inheritance separately with `.tmp/phase2c_smoke_crew_slurm.R` (worker logs under `.tmp/logs/phase2c_smoke_crew_worker_*.log`).
- **Activate pitfall (fixed):** do not use `R --version | head` under `set -o pipefail` in `activate_R46_phoenix.sh` — SIGPIPE can abort crew workers intermittently.
- **Crew host pitfall (fixed):** `nanonext::ip_addr()[1]` may be a link-local USB NIC (`169.254.*`) on some compute nodes; InfiniBand may be named `ibs1` not `ib0`. Controllers call `resolve_crew_listen_host()` from `functions/crew_listen_host.R` when `_targets.R` is evaluated on the master (prefer `^ib*`, then `10.34.41.*` / `10.34.33.*`). Override with `POSTERIOR_HCA_CREW_HOST` if needed. Pawsey returns `NULL` (crew default).

## Pilot commands

```bash
source scripts/env/activate_R46_phoenix.sh
cd /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS

# Preflight (login OK; crew disabled)
Rscript --vanilla batch_run.R --config config/phoenix_pilot_1gene.yml --cell-type plasma --preflight

# Smoke (CmdStan + local targets + 1-worker crew on icelake)
sbatch -p icelake scripts/phase2c_smoke_only.slurm

# Single-gene then five-gene pilots (compute node; independent stores)
sbatch -p icelake scripts/phase2c_1gene_only.slurm
sbatch -p icelake scripts/phase2c_5gene_only.slurm
```

Gene IDs in pilot YAML are **Ensembl** (v2 H5AD has empty `rowData` / no symbols). Example: MZB1 = `ENSG00000170476`.

## Fitting cores vs Slurm CPUs

| Setting | Production / authorised pilot |
|---------|-------------------------------|
| Fitting cores | `parallelly::availableCores()` inside `estimate_gene()` |
| chains | 2 |
| `elastic_multi_cores.cpus_per_task` | 8 (YAML resource override) |
| Controller lifecycle (`tasks_max`, idle, crashes) | Hard-coded in `dynamic_tar_script.R` |
| Storage format | `rds` (`qs` not installed in R46) |
| Pilot workers | ≤4 |

## Package versions (R46_brmDE; CmdStan updated 2026-12-04)

| Package | Version |
|---------|---------|
| brmDE | 0.1.3 |
| brms | 2.24.0 |
| cmdstanr | 0.9.0 |
| CmdStan | 2.40.0 |
| targets | 1.12.1 |
| tarchetypes | 0.14.2 |
| crew | 1.3.3 |
| crew.cluster | 0.4.0 |
| nanonext | 1.10.4 |
| tidytargets | 0.0.15 |
| tidybulk | 2.3.4 |
| zellkonverter | 1.24.0 |
| tidyverse | 2.0.0 |
