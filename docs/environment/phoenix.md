# Phoenix deployment notes (Phase 2A)

## Current known stack

| Item | Value | Status |
|------|-------|--------|
| Login host observed | `p2-log-2` | Phase 1 |
| `use_R_env` R | **4.5.3** | **Insufficient** for brmDE 0.1.3 (`Depends: R (>= 4.6.0)`) |
| Installed brmDE | 0.1.0 (scratch libs) | Too old vs source 0.1.3 |
| brmDE source pin | `492fc89` | Intended integration version |
| CmdStan | 2.39.0 at `/hpcfs/users/a1237163/R/.cmdstan/cmdstan-2.39.0` | Present |
| Account | `saigencir003` | From existing crew scripts |
| GLIBC / nanonext | Login node missing `GLIBC_2.32` for some crew builds | Master must not rely on broken login `crew` |

No dedicated R 4.6 conda env or Singularity image for this campaign was found under the usual home/miniconda paths during Phase 2A inspection. Prefer **reusing** an existing lab R≥4.6 environment or container if one is identified by the group; otherwise build a new user env (do not modify shared production libraries in this phase).

## Proposed activation (PENDING)

```bash
# Replace with the approved R>=4.6 activation once available, e.g.:
#   source /path/to/R46/bin/activate
#   export R_LIBS_USER=...
#   export CMDSTAN=/hpcfs/users/a1237163/R/.cmdstan/cmdstan-2.39.0

bash -lc 'use_R_env && Rscript -e "packageVersion(\"brmDE\")"'  # currently insufficient
```

Workers must inherit the same `R_LIBS_*`, `CMDSTAN`, and compiler env via Slurm `#SBATCH --export=ALL` / crew `script_lines`.

## Filesystem

| Path | Role |
|------|------|
| Input H5AD | `.../HCA_2024_2025/hca2024_2025_pseudobulk_se_v2.h5ad` |
| Pipeline | `.../TAR_SCRIPTS` |
| Campaign output | `.../NEW_CELL_TYPE_V2A/V2A_<ct>/_targets` |
| Historical V1 | `Nectar/V1`, old `NEW_CELL_TYPE` — **do not write** |

## Master vs workers

- Prefer a **compute or workflow-capable session** for `batch_run.R` / `tar_make` master (login `crew`/`nanonext` fragile).
- Workers: no internet; packages and CmdStan must be local.
- `deployment = "main"` targets (`feature_df`) still run on the master — size carefully.

## Network

- Coordination node may need GitHub for future task registry.
- Compute workers must remain offline-capable.

## Do not do in Phase 2A

- Install into shared production libraries.
- Submit Slurm jobs / compile Stan as “testing”.
- Overwrite V1 stores.
