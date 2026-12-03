# Platform-independent environment requirements (Phase 2B)

## Source pins

| Package | Required | Proposed / source | Phoenix 2B status |
|---------|----------|-------------------|-------------------|
| **brmDE** | 0.1.3 API | GitHub / local `@ 492fc89` | Install into isolated R46 lib (complete before 2C) |
| tidytargets | ≥ 0.0.13 | `stemangiola/tidytargets` | Untested on R 4.6 |
| tidybulk | ≥ 2.3.4 | `@979b92dd68` | Untested on R 4.6 |
| tidySummarizedExperiment | remotes | `stemangiola/tidySummarizedExperiment` | Untested on R 4.6 |

## Language / core

| Component | Minimum | Notes |
|-----------|---------|-------|
| R | **≥ 4.6.0** | Hard Depends of brmDE 0.1.3 |
| CmdStan | cmdstanr-compatible | Phoenix R46 uses 2.40.0 (2.39.0 retained) |
| Compilers | C++17 | Prefer conda env compilers; avoid production `~/.R/Makevars` |

## Phoenix established (partial)

| Item | Value | Verified? |
|------|-------|-----------|
| Conda env | `~/miniconda3/envs/R46_brmDE` | Yes — R 4.6.2 |
| Activation | `scripts/env/activate_R46_phoenix.sh` | Yes (loads campaign `R_ENVIRON_USER`) |
| Isolated libs | `.../HPC_posterior/RLibs_R46_brmDE` (group FS) | Writable |
| Production `use_R_env` | R 4.5.3 | **Insufficient** — do not use |

## Installation sketch

```bash
bash scripts/env/setup_R46_phoenix.sh   # creates conda env if missing
source scripts/env/activate_R46_phoenix.sh
export R_MAKEVARS_USER=/dev/null
Rscript --vanilla -e 'remotes::install_local("/path/to/brmDE@492fc89", lib=Sys.getenv("R_LIBS_USER"), dependencies=TRUE)'
```

Record versions after successful load into `package_versions.csv`.

## Distinctions

- **Minimum required** — must load for Phase 2C.
- **Currently installed (`use_R_env`)** — R 4.5.3 snapshot (legacy).
- **Proposed / partial** — R 4.6.2 conda env + group RLibs.
- **Validated for V2A sampling** — none yet.
