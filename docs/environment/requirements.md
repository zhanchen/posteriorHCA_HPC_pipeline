# Platform-independent environment requirements (Phase 2A)

This document is the contract another agent should use to recreate a compatible
scientific stack on a different HPC system.

## Source pins (development packages)

| Package | Required | Proposed / source | Validated? |
|---------|----------|-------------------|------------|
| **brmDE** | R API of 0.1.3 | GitHub `stemangiola/brmDE` @ `492fc89c7c13f15e6cd02ac54a3377d0eded327b` (local checkout `/home/a1237163/lab/chen/brmDE`) | **Untested on Phoenix for this campaign** |
| tidytargets | ≥ 0.0.13 | Remotes: `stemangiola/tidytargets` | Untested |
| tidybulk | ≥ 2.3.4 | Remotes pin `stemangiola/tidybulk@979b92dd68` (brmDE DESCRIPTION) | Installed 2.3.4 under R 4.5.3 `use_R_env` |
| tidySummarizedExperiment | current remotes | `stemangiola/tidySummarizedExperiment` | Present under `use_R_env` |

## Language / core

| Component | Minimum | Notes |
|-----------|---------|-------|
| R | **≥ 4.6.0** | Hard Depends of brmDE 0.1.3. Phoenix `use_R_env` is currently **4.5.3** → blocker. |
| CmdStan | compatible with cmdstanr | Phoenix has cmdstan-2.39.0 under `/hpcfs/users/a1237163/R/.cmdstan/` |
| cmdstanr | ≥ 0.9 | Backend for brms |
| Compilers | C++17-capable GCC/Clang | Needed for CmdStan / package builds |

## Modelling / workflow packages

| Package | Role | Notes |
|---------|------|-------|
| brms | Bayesian regression | Required |
| targets / tarchetypes | Pipeline | Required |
| crew / crew.cluster | Slurm workers | GLIBC/`nanonext` sensitive on old login nodes |
| callr | Watchdog child process | Required |
| qs / qs2 | targets format | Pipeline uses `format = "qs"` |
| zellkonverter | H5AD → SE | HDF5-backed reads |
| SummarizedExperiment / HDF5Array / DelayedArray | Assay storage | Do not realise full matrix on login nodes |
| edgeR / limma | Dispersion prior (optional) | Suggests of brmDE; required if `use_dispersion_prior: true` |
| tidyverse / yaml / cli / glue | Orchestration | Required |

## Installation sketch (generic)

```bash
# After activating an R >= 4.6 environment with compilers:
Rscript -e 'install.packages("pak")'
Rscript -e 'pak::pak(c(
  "stan-dev/cmdstanr",
  "stemangiola/tidytargets",
  "stemangiola/tidybulk@979b92dd68",
  "stemangiola/tidySummarizedExperiment",
  "stemangiola/brmDE"
))'
# Bioconductor deps
Rscript -e 'BiocManager::install(c(
  "SummarizedExperiment","HDF5Array","DelayedArray",
  "zellkonverter","edgeR","limma"
))'
```

Record exact versions after install into `package_versions.csv`.

## Distinctions

- **Minimum required** — versions that must be met for the Phase 2A code to load.
- **Currently installed (Phoenix `use_R_env`)** — see `package_versions.csv` (R 4.5.3 stack; **not** sufficient for brmDE 0.1.3).
- **Proposed** — R ≥ 4.6 env + brmDE @ `492fc89`.
- **Validated** — none yet for the V2A campaign (this phase forbids runtime fitting).
