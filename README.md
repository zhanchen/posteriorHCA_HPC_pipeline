# posteriorHCA HPC pipeline (Phase 1 portable baseline)

Targets-based gene-expression modelling for posteriorHCA, configured to run
from YAML on Phoenix (Adelaide) and, once placeholders are filled, Setonix
(Pawsey). Gadi/PBS is out of scope for Phase 1.

## Layout

```text
TAR_SCRIPTS/
├── batch_run.R                 # CLI driver (single or multi cell type)
├── dynamic_tar_script.R        # writes per–cell-type _targets.R + graph
├── config/
│   ├── phoenix.yml             # Phoenix paths + Slurm/crew settings
│   ├── pawsey.yml              # Setonix template (placeholders)
│   └── cell_type_manifest.csv  # published / historical / eligible types
├── functions/                  # covariates, fit helpers, watchdog, config
├── scripts/
│   ├── audit_input_h5ad.R      # H5AD metadata audit (+ optional checksum)
│   ├── audit_input_h5ad.slurm  # compute-node wrapper for SHA256
│   ├── build_cell_type_manifest.R
│   └── check_environment.R
└── reports/
    ├── phase_01_audit.md
    ├── catalog_snapshots/      # dated Nectar catalogs
    └── audit_scratch/          # H5AD audit outputs
```

## Quick start (Phoenix)

```bash
cd /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS

# Prefer a login shell so use_R_env is available
bash -lc 'use_R_env && Rscript scripts/check_environment.R --config config/phoenix.yml'

# Preflight (no sampling): resolve paths, write targets script, inspect names
bash -lc 'use_R_env && Rscript batch_run.R --config config/phoenix.yml --cell-type plasma --preflight'

# Single cell type (production sampling + crew watchdog)
bash -lc 'use_R_env && Rscript batch_run.R --config config/phoenix.yml --cell-type plasma'

# All include_in_v2=TRUE rows from the manifest
bash -lc 'use_R_env && Rscript batch_run.R --config config/phoenix.yml --from-manifest'
```

Cell-type names may be raw labels (`cd4 th1/th17 em`) or storage forms
(`cd4.th1.th17.em`). Ambiguous `make.names()` collisions are rejected.

## Configuration

| Key | Purpose |
|-----|---------|
| `input.h5ad` | Merged HCA 2024–2025 pseudobulk |
| `output.root` | **Must** be a new V2 root (default `.../NEW_CELL_TYPE_V2`) |
| `output.version_prefix` | Directory prefix (`V2`) |
| `slurm.account` / `partition` | Injected into crew `#SBATCH` lines |
| `controllers.*` | Preserves `elastic_mini`, `elastic_multi_cores`, `elastic_big_mem`, `elastic_big_30_cores` |
| `targets.cue_mode` | Default `never`; isolation from V1 is via **new stores**, not cue alone |
| `manifest` | Cell-type campaign table |

Pawsey: copy `config/pawsey.yml`, replace every `<PLACEHOLDER_*>`, then validate
on a Setonix workflow node. Do not invent account or filesystem paths.

## Outputs

Each cell type writes:

`{output.root}/{version_prefix}_{make.names(cell_type)}/_targets/`

Example: `.../NEW_CELL_TYPE_V2/V2_plasma/_targets/`.

This is intentionally separate from historical `NEW_CELL_TYPE` / `Nectar/V1`
production stores. The driver refuses to use a bare `NEW_CELL_TYPE` root.

## Input audit

Metadata-only (login/workflow-safe):

```bash
bash -lc 'use_R_env && Rscript scripts/audit_input_h5ad.R --config config/phoenix.yml'
```

SHA256 + DelayedArray matrix probe (compute allocation):

```bash
sbatch scripts/audit_input_h5ad.slurm
```

## Environment notes

- Phoenix: activate with `use_R_env` (do **not** `module load R`).
- Compute workers must not require internet.
- Login node `crew` / `nanonext` may fail with GLIBC mismatches; run production
  `tar_make` from an approved compute/workflow session.
- Watchdog (`functions/watchdog_tar_make.R`) still detects user-wide
  `crew-worker` Slurm jobs — see `reports/phase_01_audit.md` for concurrency caveats.

## Phase 2 (not implemented here)

`brmDE` (`estimate_gene`, `hypothesis_gene`, `adjust_gene`,
`estimate_dispersion_prior`) is inventoried only. Statistical model,
formulas, priors, and output structures are unchanged in Phase 1.
