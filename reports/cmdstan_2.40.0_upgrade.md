# CmdStan 2.40.0 upgrade (R46_brmDE / Phoenix)

**Date:** 2026-12-04  
**Scope:** Dedicated posteriorHCA `R46_brmDE` environment only. No scientific pipeline changes, pilots, or production jobs.

## Installation

| Item | Path / value |
|------|----------------|
| New install | `/hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/cmdstan-2.40.0` |
| Retained rollback | `…/cmdstan-2.39.0` (unchanged; `stanc3 v2.39.0`) |
| Toolchain | conda `R46_brmDE` `x86_64-conda-linux-gnu-{gcc,g++}` via `make/local` |
| Extra make flag | `TBB_CXX_TYPE=gcc` (required: conda compiler names are not detected as gcc/clang) |

**Procedure**

1. `cmdstanr::install_cmdstan(version = "2.40.0", dir = …/HPC_posterior)` downloaded and unpacked the release.
2. Initial `make` failed with `Need to set TBB_CXX_TYPE for non-standard compiler`.
3. Wrote `cmdstan-2.40.0/make/local` (R46 compilers + `TBB_CXX_TYPE=gcc`) and ran `make build -j8` successfully (`--- CmdStan v2.40.0 built ---`; `stanc3 v2.40.0`).

## Environment path updates

| File | Change |
|------|--------|
| `scripts/env/activate_R46_phoenix.sh` | `CMDSTAN_DEFAULT` → `cmdstan-2.40.0` (comment notes 2.39.0 rollback) |
| `scripts/env/Renviron.R46_phoenix` | `CMDSTAN=` → `cmdstan-2.40.0` |
| `docs/environment/phoenix.md` | Documented 2.40.0; 2.39.0 retained |
| `docs/environment/requirements.md` | CmdStan note updated |
| `docs/environment/package_versions.csv` | Appended verified 2.40.0 row for R 4.6.2 |

`export CMDSTAN="${CMDSTAN:-${CMDSTAN_DEFAULT}}"` still allows an explicit override (e.g. point at 2.39.0 for rollback). Unset any stale shell `CMDSTAN` before re-sourcing activate after this change.

## Package versions (unchanged)

| Component | Version |
|-----------|---------|
| R | 4.6.2 |
| brms | 2.24.0 |
| cmdstanr | 0.9.0 |
| brmDE | 0.1.3 |
| CmdStan (new default) | **2.40.0** |
| CmdStan (rollback) | 2.39.0 |

## Compatibility smoke test

Minimal normal model: compile with `cmdstan_model()`, sample 2 chains × 50 warmup + 50 sampling.

```
cmdstan_path=…/cmdstan-2.40.0
cmdstan_version=2.40.0
SMOKE_CMDSTAN_OK
```

Summary returned finite `mu` / `sigma` with Rhat ≈ 1. One transient Metropolis rejection for `sigma = 0` during warmup (benign for this toy model).

## Issues encountered

1. **TBB_CXX_TYPE:** conda compiler wrappers are not recognised as gcc/clang by Stan Math’s TBB build; fixed with `TBB_CXX_TYPE=gcc` in `make/local`.
2. **Stale shell `CMDSTAN`:** after editing activate, an already-exported `CMDSTAN=…/2.39.0` prevented the new default from applying until `unset CMDSTAN` and re-source. Fresh worker shells that source activate are unaffected.
3. **TBB C++20 warnings** during build (template-id constructors); build completed successfully despite warnings.

## Not done (by design)

- No changes to `dynamic_tar_script.R` or scientific targets  
- No pilot / Slurm / production sampling  
- Production `use_R_env` / CmdStan under other workflows untouched  
