# Platform-independent environment requirements (Phase 3A)

Phoenix R46_brmDE is the **reference software stack**. Other sites must match these pins before distributed execution.

## Source pins (validated on Phoenix 2026-12-04)

| Component | Required | Source / pin | Notes |
|-----------|----------|--------------|-------|
| **R** | **4.6.2** | conda `r-base=4.6.2` | Hard Depends of brmDE 0.1.3 |
| **brmDE** | **0.1.3** | local / Git `@ 492fc89` (`492fc89c7c13f15e6cd02ac54a3377d0eded327b`) | Stamp `RLibs_R46_brmDE/brmDE_SOURCE_SHA.txt` |
| **brms** | **2.24.0** | CRAN | |
| **cmdstanr** | **0.9.0** | `stan-dev/cmdstanr@v0.9.0` (`da99e2ba…`) | |
| **CmdStan** | **2.40.0** | group FS install | 2.39.0 retained for rollback on Phoenix |
| tidytargets | 0.0.15 | `stemangiola/tidytargets` @ `5865ac57…` | |
| tidybulk | 2.3.4 | `@979b92dd68` (`979b92dd68e320a3…`) | |
| tidySummarizedExperiment | 1.23.2 | `stemangiola/tidySummarizedExperiment` @ `cb3f3a8f…` | |
| targets | 1.12.1 | CRAN | |
| tarchetypes | 0.14.2 | CRAN | |
| crew | 1.3.3 | CRAN | |
| crew.cluster | 0.4.0 | CRAN | |
| nanonext | 1.10.4 | CRAN | |
| qs2 | 0.5.0 | CRAN | `qs` not required (pipeline uses `rds`) |

Full inventory: `docs/environment/package_versions.csv` (`r46_validated` column).

## Compilers / linking

| Item | Requirement |
|------|-------------|
| C++ | C++17 via conda env compilers |
| Makevars | Prefer `R_MAKEVARS_USER=/dev/null`; avoid production `~/.R/Makevars` |
| Phoenix GLIBC 2.28 | `libnsl` (conda) required to link `nanonext` |

## Installation principle

1. Dedicated env (do **not** modify production `use_R_env` / R 4.5.3 libraries).
2. Isolated `R_LIBS_USER` on project/group filesystem when home quotas are tight.
3. Campaign `R_ENVIRON_USER` (see `scripts/env/Renviron.R46_phoenix`).
4. Idempotent setup: `scripts/env/setup_R46_phoenix.sh` skips work when pins already match.
5. Prevent unintended upgrades: install with `update = FALSE` / pinned refs; verify with `scripts/check_environment.R`.

## Distinctions

- **Reference (Phoenix R46_brmDE)** — validated for V2A pilots through Phase 2J.
- **Legacy production `use_R_env`** — R 4.5.3 / brmDE 0.1.0; **preserve**, do not use for V2A.
- **Pawsey / Gadi** — same pins; site paths TBD (see `pawsey.md`, `gadi.md`).
