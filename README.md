# posteriorHCA HPC pipeline (Phase 2A — brmDE integration)

Targets-based gene-expression modelling for posteriorHCA. Phase 2A integrates
[`brmDE`](https://github.com/stemangiola/brmDE) (`492fc89`), implements the
agreed tissue fixed-effects ZINB specification, and prepares Phoenix/Pawsey
environment documentation. **No production Bayesian fitting in this phase —
await internal human review** (`reports/phase_02a_brmde_integration.md`).

Phase 1 baseline: commit `2c9a998`.

## Layout

```text
TAR_SCRIPTS/
├── batch_run.R                 # CLI driver (non-zero exit on cell-type failure)
├── dynamic_tar_script.R        # per–cell-type _targets.R + graph (brmDE fits)
├── config/
│   ├── phoenix.yml             # v2 H5AD + NEW_CELL_TYPE_V2A campaign
│   ├── pawsey.yml              # Setonix template (placeholders)
│   └── cell_type_manifest.csv  # 34 published types retained
├── functions/
│   ├── model_spec.R            # formulas, priors, MCMC, offset, fit_gene_brmde()
│   ├── adjust_expression.R     # brmDE::adjust_gene wrappers
│   ├── design_diagnostics.R    # design-matrix / coverage helpers
│   ├── fit_to_age_monotonic_changes.R
│   ├── fit_to_sex_differ_at_decades.R
│   └── …                       # covariates, watchdog, config loaders
├── docs/
│   ├── input_contract.md
│   └── environment/            # requirements, phoenix, pawsey, package_versions
└── reports/
    ├── phase_01_audit.md
    └── phase_02a_brmde_integration.md
```

## Quick start (Phoenix) — review / preflight only until approved

```bash
cd /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS

# Environment check (R >= 4.6 required for brmDE 0.1.3 — see docs/environment/)
bash -lc 'use_R_env && Rscript scripts/check_environment.R --config config/phoenix.yml'

# Preflight: write targets script, inspect names (no sampling)
bash -lc 'use_R_env && Rscript batch_run.R --config config/phoenix.yml --cell-type plasma --preflight'

# After group approval + R>=4.6 env — single cell type
bash -lc '<R46_ACTIVATE> && Rscript batch_run.R --config config/phoenix.yml --cell-type plasma'
```

Cell-type names may be raw labels (`cd4 th1/th17 em`) or storage forms
(`cd4.th1.th17.em`).

## Model (approved formula; priors/MCMC proposed)

Abundance (one-sided; brmDE appends `offset(offset)`):

```r
~ 1 + assay_groups_altered + (1 | dataset_id_altered) + tissue_groups +
  age_decade:tissue_groups + sex:tissue_groups +
  age_decade:sex:tissue_groups + ethnicity_groups:tissue_groups
```

Dispersion: `shape ~ 1`. Family: ZINB. Explicit settings live in
`functions/model_spec.R` and `config/phoenix.yml` (`mcmc_profile`,
`use_dispersion_prior`, `offset_convention`, `coefficient_prior_scale`).

## Campaign isolation

| Item | Value |
|------|-------|
| Input | `…/hca2024_2025_pseudobulk_se_v2.h5ad` |
| Output | `…/NEW_CELL_TYPE_V2A/V2A_<ct>/_targets` |
| Cue | `tar_cue(mode = "never")` within a campaign |
| Rule | Input or model changes → **new** campaign directory; never overwrite V1 |

## Configuration highlights

| Key | Purpose |
|-----|---------|
| `input.h5ad` | Merged HCA 2024–2025 v2 pseudobulk |
| `output.root` / `version_prefix` | `NEW_CELL_TYPE_V2A` / `V2A` |
| `model.mcmc_profile` | `pilot` \| `production` \| `legacy_like` |
| `model.use_dispersion_prior` | Optional edgeR→shape prior (default `false`) |
| `model.coefficient_prior_scale` | Proposed `1.4` (~2 log2FC) |
| `targets.cue_mode` | `never` |
| `manifest` | All 34 published types |

See `docs/input_contract.md` and `docs/environment/`.

## Environment

- **Blocker:** brmDE 0.1.3 requires **R ≥ 4.6**; current `use_R_env` is R 4.5.3.
- Docs: `docs/environment/requirements.md`, `phoenix.md`, `pawsey.md`, `package_versions.csv`.
- Login-node `crew`/`nanonext` GLIBC issues remain; prefer compute/workflow master.
- Do **not** `module load R` on Phoenix; do not modify shared production libraries in this phase.

## Review report

Internal review deliverable: [`reports/phase_02a_brmde_integration.md`](reports/phase_02a_brmde_integration.md).
Runtime validation starts only after checklist approval.
