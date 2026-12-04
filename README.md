# posteriorHCA HPC pipeline (Phase 3B.1)

Targets-based gene-expression modelling for posteriorHCA with
[`brmDE`](https://github.com/stemangiola/brmDE) (`492fc89`) and the agreed
tissue fixed-effects ZINB specification.

**Phase 2G** completes controller/config simplification, dual reference-SE
storage, legacy adjustment safeguards, and restores five independent
downstream targets (no standalone `model_diagnostics`). See
`reports/phase_02g_final_code_review.md`.

Reviewed baselines: Phase 2F `f710a25` · original production `27f34fc`.

## Layout

```text
TAR_SCRIPTS/
├── batch_run.R                 # CLI driver (non-zero exit on cell-type failure)
├── dynamic_tar_script.R        # per–cell-type _targets.R + graph (brmDE fits)
├── config/
│   ├── phoenix.yml             # v2 H5AD + NEW_CELL_TYPE_V2A campaign
│   ├── phoenix_pilot_2d.yml    # bounded plasma pilot (authorised runs only)
│   ├── pawsey.yml              # Setonix template
│   └── cell_type_manifest.csv  # 34 published types retained
├── functions/
│   ├── contrast_utils.R        # contrasts + sample alignment
│   ├── load_pipeline_config.R  # thin YAML loader
│   ├── fit_to_age_monotonic_changes.R
│   ├── fit_to_sex_differ_at_decades.R
│   └── …                       # covariates, watchdog, helpers
├── docs/
│   ├── input_contract.md
│   └── environment/            # requirements, phoenix, pawsey, package_versions
└── reports/
    └── phase_02*.md
```

## Quick start (Phoenix) — preflight / static only until authorised

```bash
cd /hpcfs/groups/phoenix-hpc-mangiola_laboratory/chen/HPC_posterior/TAR_SCRIPTS
source scripts/env/activate_R46_phoenix.sh

# Preflight: write targets script, inspect graph (no sampling)
Rscript batch_run.R --config config/phoenix.yml --cell-type plasma --preflight

# After explicit authorisation — single cell type on a compute node
Rscript batch_run.R --config config/phoenix.yml --cell-type plasma
```

Cell-type names may be raw labels (`cd4 th1/th17 em`) or storage forms
(`cd4.th1.th17.em`).

## Model (locked scientific settings in `dynamic_tar_script.R`)

Abundance (brmDE appends `offset(offset)`):

```r
~ 1 + assay_groups_altered + (1 | dataset_id_altered) + tissue_groups +
  age_decade:tissue_groups + sex:tissue_groups +
  age_decade:sex:tissue_groups + ethnicity_groups:tissue_groups
```

Dispersion: `shape ~ 1`. Family: ZINB. Priors: coefficient scale 1.4, df 3.
MCMC: 2 chains, 400 warmup, 500 sampling, cmdstanr.
Fitting cores: `parallelly::availableCores()` (scheduler requests 8 CPUs).

## Configuration architecture

| Location | Contents |
|----------|----------|
| Site YAML | Paths, campaign ID, complete `slurm.script_lines`, optional resource overrides (differences only), optional pilot gene list |
| `dynamic_tar_script.R` | Scientific model; three controllers with production defaults and lifecycle knobs defined once |

Production YAML omits `controllers:` when all defaults apply. Do **not** put MCMC / formula / prior knobs in YAML.



## Deployment verification (Phase 3B.1)

Shared registry: `config/registry.yml`. Canonical input: `config/input_dataset.yml`.
Portable guide: `docs/deployment.md`. Agent prompt: `docs/prompts/deploy_unfamiliar_hpc.md`.

```bash
source scripts/env/activate_R46_phoenix.sh
Rscript --vanilla scripts/check_environment.R --config config/phoenix.yml --full
```

## Campaign isolation

| Item | Value |
|------|-------|
| Input | `…/hca2024_2025_pseudobulk_se_v2.h5ad` |
| Output | `…/NEW_CELL_TYPE_V2A/V2A_<ct>/_targets` |
| Cue | `tar_cue(mode = "never")` within a campaign |
| Storage format | `rds` (`qs` not installed in R46 env) |
| Rule | Input or model changes → **new** campaign directory; never overwrite V1 |

## Downstream targets (five independent branches)

1. `hypothesis_age`
2. `hypothesis_tissue` (includes `Rhat_tissue` from tissue fixed-effect coefficients)
3. `hypothesis_sex`
4. `adjust_tissue`
5. `adjust_age` (tissue + age/sex retained; not age-only)

## Environment (Phoenix)

```bash
source scripts/env/activate_R46_phoenix.sh   # R 4.6.2; ignores ~/.Renviron
```

- Do **not** use production `use_R_env` (R 4.5.3) for this campaign.
- Do **not** `module load R`.
- Docs: `docs/environment/`.

## Review reports

- Phase 2E–2F: `reports/phase_02e_code_simplification.md`, `reports/phase_02f_pipeline_simplification.md`
- Phase 2G: `reports/phase_02g_final_code_review.md`
