# Phoenix deployment notes (Phase 2B)

## Environment status (2026-12-02)

| Item | Value | Status |
|------|-------|--------|
| Production `use_R_env` | R **4.5.3**, brmDE **0.1.0** | Insufficient for brmDE 0.1.3 |
| Site modules | R/4.2.3 … R/4.5.3-gfbf-2025b | **No R 4.6 module** |
| Dedicated env (this phase) | conda `R46_brmDE` via `scripts/env/setup_R46_phoenix.sh` | Setup script prepared; activation documented |
| brmDE pin | local `/home/a1237163/lab/chen/brmDE` @ `492fc89` (0.1.3) | Install into isolated `RLibs_R46_brmDE` |
| CmdStan | 2.39.0 at `/hpcfs/users/a1237163/R/.cmdstan/cmdstan-2.39.0` | Present; sampling **untested** in 2B |
| Account | `saigencir003` | From existing crew scripts |
| GLIBC / nanonext | Login `p2-log-2` fragile for crew | Master on compute/workflow node |

Policy: do **not** `module load R` for this campaign; do **not** write into production `R_env` libraries.

## Activation (verified command once setup completes)

```bash
source /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/scripts/env/activate_R46_phoenix.sh
Rscript -e 'R.version.string; packageVersion("brmDE"); cmdstanr::cmdstan_version()'
```

First-time create (network required on a build-capable node):

```bash
bash /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS/scripts/env/setup_R46_phoenix.sh
```

## Paths

| Role | Path |
|------|------|
| Pipeline | `.../TAR_SCRIPTS` |
| Input H5AD | `.../HCA_2024_2025/hca2024_2025_pseudobulk_se_v2.h5ad` |
| Production campaign | `.../NEW_CELL_TYPE_V2A` |
| Pilot campaign | `.../NEW_CELL_TYPE_V2A_PILOT` |
| Isolated R libs | `/hpcfs/users/a1237163/local/RLibs_R46_brmDE` |
| Disease mapping CSV | `config/resources/disease_data_grouped_further.csv` |

## Master vs workers

- Run `batch_run.R` / `tar_make` master on a **compute or workflow-capable** session (not fragile login crew/nanonext).
- Workers inherit env via Slurm `#SBATCH --export=ALL` plus `script_lines` that `source activate_R46_phoenix.sh` if needed.
- Exporting `R_LIBS_USER` alone is **not** enough if the worker node must also activate conda for the R binary — document the full activation in crew `script_lines` before Phase 2C.

## Fitting cores vs Slurm CPUs

| Setting | Default pilot |
|---------|---------------|
| `model.fitting_cores` | 2 |
| `model` chains | 2 |
| brmDE threads/chain | `floor(fitting_cores / chains)` = 1 |
| `elastic_multi_cores.cpus_per_task` | 2 (must be ≥ fitting_cores) |

Production phoenix.yml previously requested 8 CPUs while only 2 chains ran — corrected to 2; Phase 2C may compare 2/4/8.

## Offline workers

Packages and CmdStan must be local. No GitHub access on compute nodes for installs.
