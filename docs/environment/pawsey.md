# Setonix (Pawsey) preliminary checklist (Phase 2A)

Do **not** invent account IDs, project codes, module names, or filesystem roots. Fill these only after Pawsey onboarding.

## Transferable from Phoenix requirements

- Same R / package pin list (`requirements.md`, `package_versions.csv`).
- Same brmDE commit (`492fc89`) and model formulas.
- Same CmdStan major line once a compatible binary is built on Setonix.
- Same campaign layout: independent `NEW_CELL_TYPE_V2A/V2A_<ct>/_targets` stores; never reuse Phoenix stores.
- Same CLI: `Rscript batch_run.R --config config/pawsey.yml --cell-type <ct>`.

## Platform-specific items to resolve on Setonix

| Topic | Status |
|-------|--------|
| R ≥ 4.6 (module, Spack, or container) | TBD |
| Compiler / OpenBLAS / OpenMP modules | TBD |
| User or project R library path | TBD |
| CmdStan install + `CMDSTAN` | TBD |
| Container (if used) + bind mounts for `/scratch`, `/group`, `/home` | TBD |
| Input H5AD path under Pawsey filesystem | TBD — update `config/pawsey.yml` |
| Output root for `NEW_CELL_TYPE_V2A` | TBD |
| Slurm account / partition / QOS | TBD — do not copy Phoenix `saigencir003` |
| Workflow-node vs compute-node restrictions | TBD |
| Crew worker script_lines / env inheritance | TBD |
| External network on login vs compute | TBD |
| GLIBC / nanonext binary compatibility | Retest on Setonix |

## Explicitly out of scope for Phase 2A

- Installing or testing the stack on Pawsey.
- Gadi / PBS integration.
- Cross-HPC failover or GitHub task coordination.

## Suggested first actions when authorised

1. Confirm R ≥ 4.6 and install pinned packages from `requirements.md`.
2. Build or locate CmdStan; set `CMDSTAN`.
3. Copy or stage the v2 H5AD; set `paths.hdf5_abs` in `config/pawsey.yml`.
4. Smoke-test package load + `cmdstanr::cmdstan_version()` on a compute node.
5. Run the Phase 2B staged validation plan on a single cell type.
